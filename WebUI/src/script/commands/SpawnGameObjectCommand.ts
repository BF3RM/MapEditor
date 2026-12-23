import Command from '../libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { getFilename } from '@/script/modules/Utils';

export default class SpawnGameObjectCommand extends Command {
	constructor(public gameObjectTransferData: GameObjectTransferData) {
		super('SpawnGameObjectCommand');
		this.name = 'Place ' + getFilename(gameObjectTransferData.name);
	}

	public execute() {
		window.vext.SendCommand(new VextCommand(this.type, this.gameObjectTransferData));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid
		});
		window.vext.SendCommand(new VextCommand('DeleteGameObjectCommand', gameObjectTransferData));
	}
}
