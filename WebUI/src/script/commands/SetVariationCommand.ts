import Command from '../libs/three/Command';
import { LogError } from '@/script/modules/Logger';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { getFilename } from '@/script/modules/Utils';

export default class SetVariationCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData, private newVariationKey: number) {
		super('SetVariationCommand');
		this.name = 'Change variation of ' + getFilename(gameObjectTransferData.name);
	}

	public execute() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			variation: this.newVariationKey
		});

		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			variation: this.gameObjectTransferData.variation
		});

		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
