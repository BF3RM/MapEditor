import { Message } from '@/script/messages/Message';

/** Ask the server to fetch and import every RealityMod level save as a project (RealityModLevels.lua). */
export class RequestImportRealityModLevelsMessage extends Message {
	constructor() {
		super('RequestImportRealityModLevelsMessage');
	}
}
