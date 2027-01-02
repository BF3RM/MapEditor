import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';

export class CommandActionResult {
	public type: string;
	public sender: string;
	/** Id of the VextCommand this answers. Only on SetTransform results, and not on those of a resync. */
	public id?: number;
	public gameObjectTransferData: GameObjectTransferData;
	/** The result as it arrived. GameObjectTransferData.FromTable keeps only known fields; commands
	 * that carry more (terrain strokes) read them from here. */
	public raw?: any;

	constructor(type: string, name: string, gameObjectTransferData: GameObjectTransferData) {
		this.type = type;
		this.sender = name;
		this.gameObjectTransferData = gameObjectTransferData;
	}

	public static FromObject(table: any) {
		const type = table.type;
		const sender = table.sender;
		const gameObjectTransferData = GameObjectTransferData.FromTable(table.gameObjectTransferData);

		const result = new CommandActionResult(type, sender, gameObjectTransferData);
		result.id = table.id;
		result.raw = table;
		return result;
	}
}
