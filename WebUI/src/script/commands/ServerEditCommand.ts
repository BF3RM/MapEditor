import Command from '@/script/libs/three/Command';

// Requests of these commands go one at a time in History order, so an undo is sent after the reply it takes back.
let queue: Promise<unknown> = Promise.resolve();

export function queueServerEdit<T>(send: () => Promise<T>): Promise<T> {
	const sent = queue.then(send);
	queue = sent.catch(() => undefined);
	return sent;
}

/** Resolves when every request queued so far is answered. */
export function settleServerEdits() {
	return queue;
}

export interface EditMerge {
	key: string;
	late?: boolean;
}

/**
 * A History entry for an edit that the server makes and checks: gameplay ops and level connection edits. The first
 * execute sends the edit, and its reply holds the server's states before and after it. Undo and redo send those states
 * back. The server refuses a step when its state is no longer the one the step left, because another author changed it.
 *
 * With `merge`, quick edits with the same key, such as the ticks of a drag, are one entry. A `late` one finishes the last
 * entry, however long ago that was.
 */
export default class ServerEditCommand<T> extends Command {
	/** The reply to the first execute. */
	public reply!: Promise<T>;
	private next: ServerEditCommand<T> | null = null;

	constructor(
		name: string,
		private first: () => Promise<T>,
		private set: (reply: T, undo: boolean) => Promise<unknown>,
		private refused: (error: unknown) => void,
		private merge?: EditMerge & { join: (earlier: T, later: T) => T }
	) {
		super('ServerEditCommand', name);
		this.updatable = !!merge;
		this.mergeKey = merge && merge.key;
		this.mergesLate = !!merge?.late;
	}

	public update(command: ServerEditCommand<T>) {
		this.next = command;
	}

	public execute() {
		if (!this.reply) {
			const generation = this.generation;
			this.reply = queueServerEdit(this.first);
			this.reply.catch((error) => this.refuse(error, false, generation));
			return;
		}
		if (this.next) {
			this.append(this.next);
			this.next = null;
			return;
		}
		this.send(false);
	}

	public undo() {
		this.send(true);
	}

	// A refused edit leaves the reply of the others.
	private append(command: ServerEditCommand<T>) {
		const generation = this.generation;
		const earlier = this.reply.catch(() => null);
		const later = queueServerEdit(command.first);
		command.reply = later;

		this.reply = earlier.then((reply) => {
			if (reply === null) return later;
			return later.then(
				(next) => this.merge!.join(reply, next),
				() => reply
			);
		});
		later.catch((error) => this.refuse(error, false, generation));
		this.reply.catch(() => undefined);
	}

	private send(undo: boolean) {
		const generation = this.generation;
		// An entry whose first execute was refused changed nothing, so its undo and redo send nothing.
		const reply = this.reply.catch(() => null);
		queueServerEdit(async () => {
			const result = await reply;
			if (result !== null) {
				await this.set(result, undo);
			}
		}).catch((error) => this.refuse(error, undo, generation));
	}

	private refuse(error: unknown, undo: boolean, generation: number) {
		this.refused(error);
		window.editor.history.onCommandRefused({ history: { id: this.id, undo, generation } });
	}
}
