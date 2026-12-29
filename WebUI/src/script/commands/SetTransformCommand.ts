import Command from '../libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { getFilename } from '@/script/modules/Utils';

export class SetTransformCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData, private newTransform: LinearTransform) {
		super('SetTransformCommand');
		this.name = this.verb() + ' ' + getFilename(gameObjectTransferData.name);
	}

	private verb() {
		const { transform } = this.gameObjectTransferData;

		if (transform.toMatrix().determinant() * this.newTransform.toMatrix().determinant() < 0) return 'Mirror';
		if (transform.position.distanceTo(this.newTransform.position) > 0.001) return 'Move';
		return transform.rotation.angleTo(this.newTransform.rotation) > 0.001 ? 'Rotate' : 'Scale';
	}

	public execute() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			transform: this.newTransform
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}

	public undo() {
		const gameObjectTransferData = new GameObjectTransferData({
			guid: this.gameObjectTransferData.guid,
			transform: this.gameObjectTransferData.transform
		});
		window.vext.SendCommand(new VextCommand(this.type, gameObjectTransferData));
	}
}
