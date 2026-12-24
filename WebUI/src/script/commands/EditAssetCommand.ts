import Command from '@/script/libs/three/Command';
import { replacePrefab } from '@/script/commands/ReplacePrefabCommand';
import { EditAssetMessage } from '@/script/messages/MessagesIndex';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';

export interface EditAssetExtras {
	/** Commands that belong to the edit, such as the delete of an object that became a member. */
	others?: Command[];
	/** A placed prefab before the edit. Undo puts it back, because the edit took local changes from it. */
	use?: GameObjectTransferData;
}

// One edit of an editor-authored asset (ext/Server/AssetManager.lua). Each send is one new version on
// the server. Undo sends `undoOps`, which address members and connections by the keys and ids the
// editor chose, so they stay correct after another user's edit moved array positions.
export default class EditAssetCommand extends Command {
	constructor(
		public asset: string,
		public ops: any[],
		public undoOps: any[],
		name: string,
		private extras: EditAssetExtras = {}
	) {
		super('EditAssetCommand');
		this.name = name;
	}

	public execute() {
		this.send(this.ops, this.name, false, () => this.extras.others?.forEach((command) => command.execute()));
	}

	public undo() {
		this.send(this.undoOps, 'Undo ' + this.name, true, () => {
			this.extras.others?.forEach((command) => command.undo());

			if (this.extras.use) {
				replacePrefab(this.extras.use);
			}
		});
	}

	private send(ops: any[], change: string, undo: boolean, others: () => void) {
		const history = { id: this.id, undo, generation: this.generation };
		window.vext.SendMessage(new EditAssetMessage(this.asset, ops, change, history, window.vext.Collect(others)));
	}
}
