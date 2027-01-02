import Command from '../libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';

export class SetTransformCommand extends Command {
	constructor(private gameObjectTransferData: GameObjectTransferData, private newTransform: LinearTransform) {
		super('SetTransformCommand');
		this.name = 'Set transform';
	}

	public execute() {
		this.send(this.newTransform);
	}

	public undo() {
		this.send(this.gameObjectTransferData.transform);
	}

	private send(transform: LinearTransform) {
		const guid = this.gameObjectTransferData.guid;
		window.vext.SendCommand(new VextCommand(this.type, new GameObjectTransferData({ guid, transform })));

		const gameObject = editor.getGameObjectByGuid(guid);
		if (gameObject) {
			gameObject.pendingTransformId = window.vext.lastCommandId;
		}
	}
}
