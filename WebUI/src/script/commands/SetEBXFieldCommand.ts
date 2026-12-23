import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { Guid } from '@/script/types/Guid';
import type { GameObject } from '@/script/types/GameObject';
import { IEbxRecord, IEbxRecordDraft, isStock, withId } from '@/script/modules/StructuralOverrides';

/** One record change. `expect` is what the object holds for `id` before it, null for nothing. */
export interface IEbxEdit {
	id: string;
	record: IEbxRecord | null;
	expect: IEbxRecord | null;
}

/** The edit that makes `object` hold `draft`. A set back to stock removes the record. */
export function recordEdit(object: GameObject, draft: IEbxRecordDraft): IEbxEdit {
	const record = withId(draft);
	return {
		id: record.id,
		record: isStock(record) ? null : record,
		expect: object.overrides[record.id] || null
	};
}

/** The edit that drops the record `id` of `object`. */
export function dropEdit(object: GameObject, id: string): IEbxEdit {
	return { id, record: null, expect: object.overrides[id] || null };
}

// Several edits are one step: the ext applies all of them or refuses the command.
export default class SetEBXFieldCommand extends Command {
	// The edits of the tick merged in last: the ext holds the tick before it, not `edits[0].expect`.
	private merged: IEbxEdit[] | null = null;

	constructor(public guid: Guid, public edits: IEbxEdit[], name = 'Change EBX Data') {
		super('SetEBXFieldCommand');
		this.name = name;
		// Dragging a slider or typing in a numeric field sends one command per tick. Consecutive sets of the same
		// record on the same object merge into one History entry.
		const edit = edits[0];
		const op = (edit.record || edit.expect)?.op;
		this.updatable = edits.length === 1 && op === 'set';
		this.mergeKey = String(guid) + ':' + edit.id;
	}

	// Keeps the first tick's expect, so that undo returns to the value from before the drag.
	public update(cmd: SetEBXFieldCommand) {
		this.edits[0].record = cmd.edits[0].record;
		this.merged = cmd.edits;
		this.timeStamp = cmd.timeStamp;
	}

	public execute() {
		const edits = this.merged || this.edits;
		this.merged = null;
		this.apply(edits.map((edit) => [edit.id, edit.record]));
		this.send(edits, false);
	}

	public undo() {
		const edits = this.edits.map(({ id, record, expect }) => ({ id, record: expect, expect: record })).reverse();
		this.apply(edits.map((edit) => [edit.id, edit.record]));
		this.send(edits, true);
	}

	public onRefused(undo: boolean) {
		this.apply(this.edits.map((edit) => [edit.id, undo ? edit.record : edit.expect]));
	}

	// The object's map follows each step before the ext echoes it, so the next edit expects the right record.
	private apply(records: [string, IEbxRecord | null][]) {
		const object = window.editor.getGameObjectByGuid(this.guid);
		if (!object) {
			return;
		}
		for (const [id, record] of records) {
			object.setOverride(id, record);
		}
	}

	private send(edits: IEbxEdit[], undo: boolean) {
		const command = new VextCommand(this.type, new GameObjectTransferData({ guid: this.guid, edits }));
		// The server echoes this in CommandRefused so History can reconcile this entry.
		command.history = { id: this.id, undo, generation: this.generation };
		window.vext.SendCommand(command);
	}
}
