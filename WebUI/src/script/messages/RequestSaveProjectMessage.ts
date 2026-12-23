import { Message } from '@/script/messages/Message';

export class RequestSaveProjectMessage extends Message {
	constructor(private projectHeaderJSON: string) {
		super('RequestSaveProjectMessage');
	}
}

/** Save the project, then load the saved revision if the save succeeded. A failure answers DependencyResult op 'reload'. */
export class RequestSaveAndLoadProjectMessage extends Message {
	constructor(private projectHeaderJSON: string) {
		super('RequestSaveAndLoadProjectMessage');
	}
}
