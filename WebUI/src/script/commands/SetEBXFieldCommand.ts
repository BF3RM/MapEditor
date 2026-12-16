import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { CtrRef } from '@/script/types/CtrRef';
import { Guid } from '@/script/types/Guid';
import { isPrintable } from '@/script/modules/Utils';
import { chainPath, invertStructuralChain, structuralLeaf } from '@/script/modules/StructuralOverrides';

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
/**
 * The undo of a value edit: the same chain with the leaf's value and oldValue swapped. The inspector sends its edit as a
 * chain whose LEAF carries oldValue (InspectorComponent.onEBXInput); the top-level oldValue is unset, and sending that
 * as the undo made the ext log "SetField: nil field at path '.object'" and keep the edit (vu-devenv mapeditor_check,
 * step "EBX override (inspector) + undo/redo").
 */
function invertValueChain(node: any): any {
	if (node === null || typeof node !== 'object') {
		return node;
	}
	const copy = { ...node };
	const v = node.value;
	if (v !== null && typeof v === 'object' && v.field !== undefined) {
		copy.value = invertValueChain(v);
	} else {
		copy.value = node.oldValue;
		copy.oldValue = node.value;
	}
	return copy;
}

/** Dot-path of the edited leaf (e.g. "objects.2.radius"), used as the merge identity. */
function describePath(node: any): string {
	return chainPath(node, isPrintable);
}

export default class SetEBXFieldCommand extends Command {
	constructor(public EBXFieldUpdateData: IEBXFieldData) {
		super('SetEBXFieldCommand');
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
	 * Fold a newer edit of the same field into this command. Deliberately keeps the ORIGINAL
	 * value chain's oldValue, so undoing the merged entry returns to the value the field had
	 * before the drag started rather than to the previous tick.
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
		// A reference change has to be undone AS a reference change. Without `ref` the ext walks
		// the node as a normal field chain, and oldValue is a {partitionGuid, instanceGuid} table
		// rather than a scalar — so the undo would either do nothing or null the field. Both look
		// like the picker half-worked.
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.EBXFieldUpdateData.guid,
			overrides: [
				{
					field: this.EBXFieldUpdateData.field,
					value:
						this.EBXFieldUpdateData.oldValue !== undefined || this.EBXFieldUpdateData.ref
							? this.EBXFieldUpdateData.oldValue
							: invertValueChain(this.EBXFieldUpdateData.value),
					type: this.EBXFieldUpdateData.type,
					ref: this.EBXFieldUpdateData.ref,
					reference: this.EBXFieldUpdateData.reference
				}
			]
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
