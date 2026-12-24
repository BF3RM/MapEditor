import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { getFilename } from '@/script/modules/Utils';

export default class SetSelectableCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData, private isSelectable: boolean) {
		super('SetSelectableCommand');
		this.name = `Make ${getFilename(gameObjectTransferData.name)} ${isSelectable ? 'selectable' : 'unselectable'}`;
	}

	public execute() {
		this.send(this.isSelectable);
	}

	public undo() {
		this.send(!this.isSelectable);
	}

	private send(isSelectable: boolean) {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			isSelectable
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
