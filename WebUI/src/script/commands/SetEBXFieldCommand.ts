import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { Guid } from '@/script/types/Guid';
import { GameObject, typedTable } from '@/script/types/GameObject';
import { IEbxRecord, IEbxRecordDraft, isStock, withId } from '@/script/modules/StructuralOverrides';

/** One record change. `expect` is what the object holds for `id` before it, null for nothing. */
export interface IEbxEdit {
	id: string;
	record: IEbxRecord | null;
	expect: IEbxRecord | null;
}

/** The edit that makes `object` hold `draft`. A set back to the value of the blueprint removes the record. */
export function recordEdit(object: GameObject, { restores, ...draft }: IEbxRecordDraft): IEbxEdit {
	const record = withId(draft);
	const shared = object.blueprintOverrides[record.id];
	if (shared) record.stock = typedTable(shared.type || '', shared.value);
	return {
		id: record.id,
		record: restores || isStock(record) ? null : record,
		expect: object.overrides[record.id] || null
	};
}

/** The edit that drops the record `id` of `object`. */
export function dropEdit(object: GameObject, id: string): IEbxEdit {
	return { id, record: null, expect: object.overrides[id] || null };
}

/** The edits that drop `record` of `object`, for an added element with the values set in it. */
export function dropEdits(object: GameObject, record: IEbxRecord): IEbxEdit[] {
	const guid = record.element?.guid;
	const isBelow = ({ path }: IEbxRecord) => path.some((step) => typeof step === 'object' && step.guid === guid);
	const below = Object.values(object.overrides).filter(isBelow);
	return [...below, record].map(({ id }) => dropEdit(object, id));
}

// Several edits are one step: the ext applies all of them or refuses the command.
export default class SetEBXFieldCommand extends Command {
	// The edits of the tick merged in last: the ext holds the tick before it, not `edits[0].expect`.
	private merged: IEbxEdit[] | null = null;

	constructor(public guid: Guid, public edits: IEbxEdit[], name = 'Change property') {
		super('SetEBXFieldCommand');
		this.name = name;
		// Dragging a slider or typing in a numeric field sends one command per tick. Consecutive sets of the same
		// records on the same object merge into one History entry.
		this.updatable = edits.every(({ record, expect }) => (record || expect)?.op === 'set');
		this.mergeKey = String(guid) + ':' + edits.map((edit) => edit.id);
	}

	// Keeps the first tick's expect, so that undo returns to the value from before the drag.
	public update(cmd: SetEBXFieldCommand) {
		this.edits.forEach((edit, index) => (edit.record = cmd.edits[index].record));
		this.merged = cmd.edits;
		this.timeStamp = cmd.timeStamp;
	}

	public execute() {
		const edits = this.merged || this.edits;
		this.merged = null;
		this.send(edits, false);
	}

	public undo() {
		const edits = this.edits.map(({ id, record, expect }) => ({ id, record: expect, expect: record })).reverse();
		this.send(edits, true);
	}

	private send(edits: IEbxEdit[], undo: boolean) {
		// The object's map follows each step before the ext echoes it, so the next edit expects the right record.
		const object = window.editor.getGameObjectByGuid(this.guid);
		if (object) {
			edits.forEach((edit) => object.setOverride(edit.id, edit.record));
			object.unansweredSteps++;
		}
		const command = new VextCommand(this.type, new GameObjectTransferData({ guid: this.guid, edits }));
		// The server echoes this in CommandRefused so History can reconcile this entry.
		command.history = { id: this.id, undo, generation: this.generation };
		window.vext.SendCommand(command);
	}
}
