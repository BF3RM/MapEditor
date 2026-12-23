import Command from '@/script/libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { getFilename } from '@/script/modules/Utils';

export default class SetObjectNameCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData, private newGameObjectName: string) {
		super('SetObjectNameCommand');
		this.name = 'Rename ' + getFilename(gameObjectTransferData.name);
	}

	public execute() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			name: this.newGameObjectName
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			name: this.gameObjectTransferData.name
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
