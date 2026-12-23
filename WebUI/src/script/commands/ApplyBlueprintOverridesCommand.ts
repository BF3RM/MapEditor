import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import type { GameObject } from '@/script/types/GameObject';
import type { IEbxRecord } from '@/script/modules/StructuralOverrides';
import { Guid } from '@/script/types/Guid';

// "Apply to Blueprint": the ext moves an instance's own records to the shared records of its blueprint, and every
// instance of it rebuilds. Undo puts both maps back as they were before the Apply.
export default class ApplyBlueprintOverridesCommand extends Command {
	private guid: Guid;
	private overrides: { [id: string]: IEbxRecord };
	private blueprintOverrides: { [id: string]: IEbxRecord };

	constructor(object: GameObject) {
		super('ApplyBlueprintOverridesCommand');
		this.name = 'Apply Overrides to Blueprint';
		this.guid = object.guid;
		this.overrides = object.overrides;
		this.blueprintOverrides = object.blueprintOverrides;
	}

	public execute() {
		window.vext.SendCommand(new VextCommand(this.type, new GameObjectTransferData({ guid: this.guid })));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.guid,
			overrides: this.overrides,
			blueprintOverrides: this.blueprintOverrides
		});
		window.vext.SendCommand(new VextCommand('UndoApplyBlueprintOverridesCommand', gameObjectTransferData));
	}
}
