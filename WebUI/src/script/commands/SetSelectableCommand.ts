import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { Guid } from '@/script/types/Guid';
import Command from '@/script/libs/three/Command';

/** Makes an object selectable, or not, with a click in the viewport. */
export default class SetSelectableCommand extends Command {
	constructor(private guid: Guid, private isSelectable: boolean) {
		super('SetSelectableCommand');
		this.name = isSelectable ? 'Make GameObject selectable' : 'Make GameObject unselectable';
	}

	public execute() {
		this.send(this.isSelectable);
	}

	public undo() {
		this.send(!this.isSelectable);
	}

	private send(isSelectable: boolean) {
		window.vext.SendCommand(
			new VextCommand(this.type, new GameObjectTransferData({ guid: this.guid, isSelectable }))
		);
	}
}
