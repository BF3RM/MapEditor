import { VextCommand } from '@/script/types/VextCommand';
import Command from '@/script/libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { getFilename } from '@/script/modules/Utils';

export default class DisableGameObjectCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData) {
		super('DisableGameObjectCommand');
		this.name = 'Disable ' + getFilename(gameObjectTransferData.name);
	}

	public execute() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid
		});
		window.vext.SendCommand(new VextCommand('EnableGameObjectCommand', gameObjectTransferData));
	}
}
