import Command from '@/script/libs/three/Command';
import { SetLeftOutRemovedMessage } from '@/script/messages/MessagesIndex';

/** Takes objects that the level could not load out of the project. */
export default class RemoveLeftOutCommand extends Command {
	constructor(private line: string) {
		super('RemoveLeftOutCommand');
		this.name = 'Remove from the project';
	}

	public execute() {
		window.vext.SendMessage(new SetLeftOutRemovedMessage(this.line, true));
	}

	public undo() {
		window.vext.SendMessage(new SetLeftOutRemovedMessage(this.line, false));
	}
}
