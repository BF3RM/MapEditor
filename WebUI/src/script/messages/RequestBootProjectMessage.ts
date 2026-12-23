import { Message } from '@/script/messages/Message';

/** Arm (projectId) or disarm (-1) the project the next server start loads with its first level. */
export class RequestBootProjectMessage extends Message {
	constructor(private projectId: number) {
		super('RequestBootProjectMessage');
	}
}
