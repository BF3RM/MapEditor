import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { getFilename } from '@/script/modules/Utils';
import { Guid } from '@/script/types/Guid';

export default class SetSelectableCommand extends Command {
	/** `others` are the objects below it that did not have its value (GameObject.getOwnSelectables). */
	constructor(
		private gameObjectTransferData: GameObjectTransferData,
		private isSelectable: boolean,
		private others: { guid: Guid; isSelectable: boolean }[]
	) {
		super('SetSelectableCommand');
		this.name = `Make ${getFilename(gameObjectTransferData.name)} ${isSelectable ? 'selectable' : 'unselectable'}`;
	}

	public execute() {
		this.send(this.gameObjectTransferData.guid, this.isSelectable);
	}

	public undo() {
		// The objects below follow the first command.
		this.send(this.gameObjectTransferData.guid, !this.isSelectable);
		this.others.forEach((other) => this.send(other.guid, other.isSelectable));
	}

	private send(guid: Guid, isSelectable: boolean) {
		const gameObjectTransferData = new GameObjectTransferData({ guid, isSelectable });
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
