/**
 * @author dforrer / https://github.com/dforrer
 * Developed as part of a project at University of Applied Sciences and Arts Northwestern Switzerland (www.fhnw.ch)
 */

import { signals } from '../../modules/Signals';
import { LogError } from '../../modules/Logger';

export default class History {
	constructor(editor) {
		this.editor = editor;
		this.undos = [];
		this.redos = [];
		this.lastCmdTime = new Date();
		this.idCounter = 0;

		this.historyDisabled = false;
		this.config = editor.config;

		// True while goToState is walking the stack: suppresses the per-step historyChanged
		// (see emitChanged) and lets listeners tell time-travel apart from a new action.
		this.suppressSignal = false;
		this.timeTravelling = false;

		// Set editor-reference in Command

		// signals

		const scope = this;
	}

	execute(cmd, optionalName) {
		const lastCmd = this.undos[ this.undos.length - 1 ];
		const timeDifference = new Date().getTime() - this.lastCmdTime.getTime();

		// Merge consecutive edits of the SAME field into one history entry (three.js's
		// updatable-command optimisation). The original predicate compared `object`, `script` and
		// `attributeName` — none of which exist on this port's Command — so every comparison was
		// `undefined === undefined` and the guard was meaningless. Compare a real mergeKey instead;
		// commands that don't set one (mergeKey undefined) never merge.
		const isUpdatableCmd = lastCmd &&
			lastCmd.updatable &&
			cmd.updatable &&
			lastCmd.type === cmd.type &&
			lastCmd.mergeKey !== undefined &&
			lastCmd.mergeKey === cmd.mergeKey;
		if (isUpdatableCmd && (cmd.mergesLate || timeDifference < 500)) {
			lastCmd.update(cmd);
			cmd = lastCmd;
			cmd.executeSends++;
		} else {
			// the command is not updatable and is added as a new part of the history

			this.undos.push(cmd);
			cmd.id = ++this.idCounter;
			cmd.executeSends = 1;
		}
		cmd.name = (optionalName !== undefined) ? optionalName : cmd.name;
		this.send(cmd, false);
		cmd.inMemory = true;

		this.lastCmdTime = new Date();

		// clearing all the redo-commands

		this.redos = [];
		signals.historyChanged.emit(cmd);
	}

	undo() {
		var cmd;

		if (this.undos.length > 0) {
			cmd = this.undos.pop();

			if (cmd.inMemory === false) {
				cmd.fromJSON(cmd.json);
			}
		}

		if (cmd !== undefined) {
			this.send(cmd, true);
			this.redos.push(cmd);
			this.emitChanged(cmd);
		}

		return cmd;
	}

	redo() {
		var cmd;

		if (this.redos.length > 0) {
			cmd = this.redos.pop();

			if (cmd.inMemory === false) {
				cmd.fromJSON(cmd.json);
			}
		}

		if (cmd !== undefined) {
			cmd.executeSends = 1;
			cmd.generation++;
			this.send(cmd, false);
			this.undos.push(cmd);
			this.emitChanged(cmd);
		}

		return cmd;
	}

	/**
	 * Run a step. VEXT.SendCommand tags what it sends with `sending`, so a refusal finds the entry. A group sends one
	 * command for each part, and only a refusal of all of them drops it. The undo of a group has no tag: a refusal of
	 * one part would put the whole group back.
	 */
	send(cmd, undo) {
		const parts = cmd.commands;

		if (parts && !undo) {
			cmd.executeSends = parts.length;
		}

		this.sending = parts && undo ? undefined : { id: cmd.id, undo, generation: cmd.generation };

		try {
			undo ? cmd.undo() : cmd.execute();
		} finally {
			this.sending = undefined;
		}
	}

	/**
	 * The server refused a command sent for an entry, so that step did not happen. A refused
	 * execute or redo leaves the entry undone: drop it once every execute sent for it was refused,
	 * so a merged edit keeps the ticks that applied. A refused undo leaves it applied: put it back
	 * on the undo stack. Entries the user undid before the refusal arrived are then redone on top
	 * of it, so the stacks no longer follow id order. A refusal from an earlier generation of the
	 * entry (sent before a redo) is ignored, so it cannot drop or move the current execution.
	 */
	onCommandRefused(refusal) {
		const tag = refusal.history;

		if (!tag) {
			return;
		}

		const stack = tag.undo ? this.redos : this.undos;
		const index = stack.findIndex((cmd) => cmd.id === tag.id && cmd.generation === tag.generation);

		if (index === -1) {
			return;
		}

		if (!tag.undo && --stack[index].executeSends > 0) {
			return;
		}

		const [cmd] = stack.splice(index, 1);

		// A final refusal would come again at each undo and keep the author from the steps before it.
		if (tag.undo && !refusal.final) {
			this.undos.push(cmd);
		}

		this.emitChanged(this.undos[ this.undos.length - 1 ]);
	}

	/**
	 * Emit historyChanged unless a multi-step walk (goToState) is in progress.
	 *
	 * The three.js original suppressed these with `signals.historyChanged.active = false`, but
	 * that was a feature of the signals.js library it used. This port uses typed-signals, which
	 * has NO `active` property — so every one of those suppression statements was a silent no-op
	 * and a 40-step walk emitted 41 times, each triggering a full re-render of both history lists.
	 * That is quadratic, and in Cohtml it stalls the UI long enough to look like the click went
	 * to the wrong step.
	 */
	emitChanged(cmd) {
		if (this.suppressSignal) {
			return;
		}

		signals.historyChanged.emit(cmd);
	}

	toJSON() {
		const history = {};
		history.undos = [];
		history.redos = [];

		// Append Undos to History

		for (var i = 0; i < this.undos.length; i++) {
			if (this.undos[ i ].hasOwnProperty('json')) {
				history.undos.push(this.undos[ i ].json);
			}
		}

		// Append Redos to History

		for (var i = 0; i < this.redos.length; i++) {
			if (this.redos[ i ].hasOwnProperty('json')) {
				history.redos.push(this.redos[ i ].json);
			}
		}

		return history;
	}

	fromJSON(json) {
		if (json === undefined) return;

		for (var i = 0; i < json.undos.length; i++) {
			var cmdJSON = json.undos[ i ];
			var cmd = new window[ cmdJSON.type ]();	// creates a new object of type "json.type"
			cmd.json = cmdJSON;
			cmd.id = cmdJSON.id;
			cmd.name = cmdJSON.name;
			this.undos.push(cmd);
			this.idCounter = (cmdJSON.id > this.idCounter) ? cmdJSON.id : this.idCounter; // set last used idCounter
		}

		for (var i = 0; i < json.redos.length; i++) {
			var cmdJSON = json.redos[ i ];
			var cmd = new window[ cmdJSON.type ]();	// creates a new object of type "json.type"
			cmd.json = cmdJSON;
			cmd.id = cmdJSON.id;
			cmd.name = cmdJSON.name;
			this.redos.push(cmd);
			this.idCounter = (cmdJSON.id > this.idCounter) ? cmdJSON.id : this.idCounter; // set last used idCounter
		}

		// Select the last executed undo-command
		signals.historyChanged.emit(this.undos[ this.undos.length - 1 ]);
	}

	// Drops the entries of a document that closed.
	remove(predicate) {
		this.undos = this.undos.filter((cmd) => !predicate(cmd));
		this.redos = this.redos.filter((cmd) => !predicate(cmd));
		signals.historyChanged.emit(this.undos[ this.undos.length - 1 ]);
	}

	clear() {
		this.undos = [];
		this.redos = [];
		// idCounter is deliberately NOT reset: goToState identifies entries purely by id, so
		// reusing ids after a clear could send you to the wrong step if any older Command object
		// is still referenced. Monotonic ids cost nothing.

		signals.historyChanged.emit();
	}

	goToState(id) {
		if (this.historyDisabled) {
			LogError('Undo/Redo disabled while scene is playing.');
			return;
		}

		// Walk the stack in ONE batch: suppress the per-step signal (see emitChanged) and pause the
		// VEXT transport so the N commands go to the ext as a single batch instead of N round-trips
		// (BulkCommand already does this for its children; this walk never did).
		this.suppressSignal = true;
		this.timeTravelling = true;
		window.vext.Pause();

		// Walk by stack position: after a refused undo the stacks need not follow id order.
		try {
			if (this.redos.some((cmd) => cmd.id === id)) {
				let cmd = this.redo();
				while (cmd !== undefined && cmd.id !== id) {
					cmd = this.redo();
				}
			} else {
				while (this.undos.length > 0 && this.undos[ this.undos.length - 1 ].id !== id) {
					this.undo();
				}
			}
		} finally {
			// finally: an exception mid-walk must not leave the panel permanently mute or the
			// transport permanently paused.
			this.suppressSignal = false;
			window.vext.Resume();
		}

		signals.historyChanged.emit(this.undos[ this.undos.length - 1 ]);
		this.timeTravelling = false;
	}

	enableSerialization(id) {
		/**
		 * because there might be commands in this.undos and this.redos
		 * which have not been serialized with .toJSON() we go back
		 * to the oldest command and redo one command after the other
		 * while also calling .toJSON() on them.
		 */

		this.goToState(-1);

		this.suppressSignal = true;

		var cmd = this.redo();
		while (cmd !== undefined) {
			if (!cmd.hasOwnProperty('json')) {
				cmd.json = cmd.toJSON();
			}
			cmd = this.redo();
		}

		this.suppressSignal = false;

		this.goToState(id);
	}
};
