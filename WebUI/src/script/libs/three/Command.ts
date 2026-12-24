/**
 * @author dforrer / https://github.com/dforrer
 * Developed as part of a project at University of Applied Sciences and Arts Northwestern Switzerland (www.fhnw.ch)
 */

/**
 * @param editorRef pointer to main editor object used to initialize
 *        each command object with a reference to the editor
 * @constructor
 */

export default class Command {
	public id: number;
	public inMemory: boolean;
	public updatable: boolean;
	public timeStamp: number;
	// Identifies "the same edit continuing" for History's merge window: two consecutive updatable
	// commands with an equal, defined mergeKey collapse into one history entry. Undefined (the
	// default) never merges.
	public mergeKey?: string;
	// Ids of the vext commands the last run sent, without those that failed on the server.
	public sentIds: number[] = [];

	constructor(public type: string = '', public name: string = '') {
		this.id = -1;
		this.inMemory = false;
		this.updatable = false;
		this.timeStamp = Date.now();
	}

	/** Fold a newer command of the same mergeKey into this one (keeps this command's undo value). */
	public update(_cmd: Command) {
		console.log('missing update action');
	}

	/** Execute or undo, and remember what was sent. */
	public run(action: 'execute' | 'undo') {
		const lastId = window.vext.lastCommandId;
		this[action]();
		this.sentIds = [];
		for (let id = lastId + 1; id <= window.vext.lastCommandId; id++) {
			this.sentIds.push(id);
		}
	}

	/** Vext command `id` failed on the server. True when that leaves nothing of this command. */
	public removeFailed(id: number): boolean {
		if (!this.sentIds.includes(id)) {
			return false;
		}
		this.sentIds = this.sentIds.filter((sentId) => sentId !== id);
		return this.sentIds.length === 0;
	}

	public execute() {
		console.log('missing execute action');
	}
	public undo() {
		console.log('missing undo action');
	}
}
