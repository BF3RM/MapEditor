import Command from '@/script/libs/three/Command';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { VextCommand } from '@/script/types/VextCommand';

/** Puts a placed prefab in the place of the one with the same guid. */
export function replacePrefab(use: GameObjectTransferData) {
	window.editor.editorCore.setPendingSelection(use.guid);
	window.vext.SendCommand(
		new VextCommand('DeleteGameObjectCommand', new GameObjectTransferData({ guid: use.guid, origin: use.origin }))
	);
	window.vext.SendCommand(new VextCommand('SpawnGameObjectCommand', use));
}

/** Changes the local changes of a placed prefab as a whole. */
export default class ReplacePrefabCommand extends Command {
	constructor(private before: GameObjectTransferData, private after: GameObjectTransferData, name: string) {
		super('ReplacePrefabCommand');
		this.name = name;
	}

	public execute() {
		replacePrefab(this.after);
	}

	public undo() {
		replacePrefab(this.before);
	}
}
