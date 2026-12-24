import Command from '@/script/libs/three/Command';
import { EditAssetMessage } from '@/script/messages/MessagesIndex';

// One edit of an editor-authored asset (ext/Server/AssetManager.lua). Each send is one new version on
// the server. Undo sends `undoOps`, which address members and connections by the keys and ids the
// editor chose, so they stay correct after another user's edit moved array positions.
export default class EditAssetCommand extends Command {
	constructor(public asset: string, public ops: any[], public undoOps: any[], name: string) {
		super('EditAssetCommand');
		this.name = name;
	}

	public execute() {
		window.vext.SendMessage(new EditAssetMessage(this.asset, this.ops, this.name));
	}

	public undo() {
		window.vext.SendMessage(new EditAssetMessage(this.asset, this.undoOps, 'Undo ' + this.name));
	}
}
