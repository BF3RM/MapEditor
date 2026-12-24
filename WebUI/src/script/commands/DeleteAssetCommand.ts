import Command from '@/script/libs/three/Command';
import { DeleteAssetMessage, RestoreAssetMessage } from '@/script/messages/MessagesIndex';

/** Deletes an editor-authored asset that the level does not use from the library. */
export default class DeleteAssetCommand extends Command {
	constructor(private asset: string) {
		super('DeleteAssetCommand');
		this.name = 'Delete prefab ' + asset;
	}

	public execute() {
		window.vext.SendMessage(new DeleteAssetMessage(this.asset));
	}

	public undo() {
		window.vext.SendMessage(new RestoreAssetMessage(this.asset));
	}
}
