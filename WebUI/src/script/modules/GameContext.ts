import * as Collections from 'typescript-collections';
import { Guid } from '@/script/types/Guid';
import { signals } from '@/script/modules/Signals';

interface LevelRef {
	partitionGuid: string;
	instanceGuid: string;
	name: string;
}

export default class GameContext {
	public levelData: Collections.Dictionary<Guid, LevelRef>;

	constructor() {
		this.levelData = new Collections.Dictionary<Guid, LevelRef>();
	}

	public loadLevel(levelData: any) {
		this.levelData.setValue(levelData.instanceGuid, levelData);
		signals.levelLoaded.emit(levelData);
		// signals.levelLoaded.dispatch(this.data);
	}
}
