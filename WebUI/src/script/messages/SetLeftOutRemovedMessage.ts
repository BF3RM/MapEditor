import { Message } from '@/script/messages/Message';

/** Takes the objects that a line of the Output Log names out of the project, or puts them back (LeftOutObjects.lua). */
export class SetLeftOutRemovedMessage extends Message {
	constructor(public line: string, public isRemoved: boolean) {
		super('SetLeftOutRemovedMessage');
	}
}
