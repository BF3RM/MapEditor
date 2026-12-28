import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { CtrRef } from '@/script/types/CtrRef';
import { Guid } from '@/script/types/Guid';
import { isPrintable } from '@/script/modules/Utils';
import {
	chainPath,
	invertStructuralChain,
	revertValueChain,
	structuralLeaf
} from '@/script/modules/StructuralOverrides';

export interface IEBXFieldData {
	guid?: Guid;
	reference?: CtrRef | undefined;
	field: string;
	type: string;
	/** Terminal "point this field at that instance"; value is {partitionGuid, instanceGuid}. */
	ref?: boolean;
	value?: any;
	oldValue?: any | undefined;
	/**
	 * Terminal STRUCTURAL op on an array field (see modules/StructuralOverrides.ts): `add` builds a
	 * new `typeName` element under `key` with initial `fields`; `remove` drops the element whose
	 * instanceGuid is `guid` (a string here -- the element, not the object). `revert` undoes a
	 * recorded op. Such a node has no `value`.
	 */
	op?: 'add' | 'remove';
	typeName?: string;
	key?: string;
	fields?: { [name: string]: { type: string; value: any } };
	revert?: boolean;
}

/** Dot-path of the edited leaf (e.g. "objects.2.radius"), used as the merge identity. */
function describePath(node: any): string {
	return chainPath(node, isPrintable);
}

export default class SetEBXFieldCommand extends Command {
	/** The change that this field of the object had before the edit; none when it had the blueprint's value. */
	private readonly previous?: IEBXFieldData;

	/** Make the command before the page applies the edit: it reads what the field is now, for undo. */
	constructor(public EBXFieldUpdateData: IEBXFieldData) {
		super('SetEBXFieldCommand');
		const gameObject = window.editor.getGameObjectByGuid(EBXFieldUpdateData.guid!);
		this.previous = gameObject && gameObject.overrides[describePath(EBXFieldUpdateData)];
		this.name = 'Change EBX Data';
		// Dragging a slider or typing in a numeric field fires one command per tick/keystroke,
		// which used to flood History with near-identical entries. Consecutive edits to the SAME
		// field on the SAME object now merge into one entry (History's 500ms window).
		// A structural op (add/remove a component) is one discrete step; never fold two together.
		this.updatable = structuralLeaf(EBXFieldUpdateData.value) === null;
		this.mergeKey = `${EBXFieldUpdateData.guid}:${describePath(EBXFieldUpdateData.value)}`;
		if (!this.updatable) {
			const op = structuralLeaf(EBXFieldUpdateData.value)!;
			this.name =
				(op.revert ? 'Revert ' : '') +
				(op.op === 'add' ? `Add ${op.typeName}` : `Remove ${String(op.guid).slice(0, 8)}`);
		}
	}

	/**
	 * Fold a newer edit of the same field into this command. Deliberately keeps its own `previous`,
	 * so undoing the merged entry returns to the value the field had before the drag started rather
	 * than to the previous tick.
	 */
	public update(cmd: SetEBXFieldCommand) {
		this.EBXFieldUpdateData.value = cmd.EBXFieldUpdateData.value;
		this.timeStamp = cmd.timeStamp;
	}

	public execute() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.EBXFieldUpdateData.guid,
			overrides: [
				{
					field: this.EBXFieldUpdateData.field,
					value: this.EBXFieldUpdateData.value,
					type: this.EBXFieldUpdateData.type,
					ref: this.EBXFieldUpdateData.ref,
					oldValue: this.EBXFieldUpdateData.oldValue,
					reference: this.EBXFieldUpdateData.reference
				}
			]
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}

	public undo() {
		// A structural op has no oldValue to send back: its undo is the SAME op with `revert`
		// toggled, which makes the ext drop the recorded add/remove and re-clone (and the undo of a
		// revert re-applies the op).
		if (structuralLeaf(this.EBXFieldUpdateData.value) !== null) {
			const gameObjectTransferData = new GameObjectTransferData({
				guid: this.EBXFieldUpdateData.guid,
				overrides: [
					{
						field: this.EBXFieldUpdateData.field,
						value: invertStructuralChain(this.EBXFieldUpdateData.value),
						type: this.EBXFieldUpdateData.type,
						reference: this.EBXFieldUpdateData.reference
					}
				]
			});
			window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
			return;
		}
		// Back to the change that was there. Without one, back to the blueprint: the value and its
		// oldValue are then the same, which tells the page and the ext that there is no change to keep.
		const before = this.previous || revertValueChain(this.EBXFieldUpdateData, isPrintable);
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.EBXFieldUpdateData.guid,
			overrides: [
				{
					field: before.field,
					value: before.value,
					oldValue: before.oldValue,
					type: before.type,
					ref: before.ref,
					reference: this.EBXFieldUpdateData.reference
				}
			]
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
