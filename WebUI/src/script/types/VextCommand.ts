import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';

/**
 * The history entry a command was sent for, whether it was sent to undo that entry, and the
 * entry's generation (incremented on each redo) so a late reply only matches the send it was for.
 */
export interface ICommandHistory {
	id: number;
	undo: boolean;
	generation: number;
}

export class VextCommand {
	public sender: string;
	public history?: ICommandHistory;

	constructor(public type: string, public gameObjectTransferData: GameObjectTransferData) {
		this.type = type;
		this.sender = '';
		// The GameObjectTransferData can be incomplete, it gets merged with existing data on lua side
		// Only send the minimal info required by the CommandActions
		this.gameObjectTransferData = gameObjectTransferData;
	}
}
