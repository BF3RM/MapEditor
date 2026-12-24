// A command that the server refused leaves the history. Loads the real History, VEXTInterface and
// commands from <src>; Everything else they import is a stub.
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const src = process.argv[2];
const ts = createRequire(import.meta.url)('typescript');
const REAL = ['libs/three/History', 'libs/three/Command', 'modules/VEXT', 'modules/WebUpdates', 'types/VextCommand', 'commands/BulkCommand'];

// Any property, call or `new` of a stub is a stub again.
const stub = new Proxy(function () {}, {
	get: (t, key) => (key === 'prototype' ? t[key] : stub),
	apply: () => stub,
	construct: () => ({})
});
const emitted = [];
const signals = new Proxy({}, { get: (_, name) => (name === 'editor' ? stub : { emit: () => emitted.push(name) }) });
const loaded = {};

function load(name) {
	if (loaded[name]) return loaded[name];
	const file = ['.ts', '.js'].map((ext) => join(src, 'script', name + ext)).find(existsSync);
	const { outputText } = ts.transpileModule(readFileSync(file, 'utf8'), {
		compilerOptions: { target: 'es2019', module: 'commonjs', esModuleInterop: true }
	});
	const exports = (loaded[name] = {});
	new Function('exports', 'require', outputText)(exports, (id) => {
		const wanted = id.replace(/^@\/script\//, '').replace(/^(\.\.?\/)+/, '');
		if (wanted === 'modules/Signals') return { signals };
		return REAL.includes(wanted) ? load(wanted) : stub;
	});
	return exports;
}

const errors = [];
const sent = [];
const editor = { playerName: 'ALICE' };
Object.assign(globalThis, { editor, window: { editor, Log() {}, LogError: (m) => errors.push(m) }, setTimeout() {} });
globalThis.WebUI = { Call: (_, event, json) => sent.push(...JSON.parse(json)) };

const History = load('libs/three/History').default;
const Command = load('libs/three/Command').default;
const Bulk = load('commands/BulkCommand').default;
const { VextCommand } = load('types/VextCommand');
const vext = Object.create(load('modules/VEXT').default.prototype);
Object.assign(vext, { paused: false, queued: { commands: [], messages: [] } });
window.vext = vext;

class Move extends Command {
	constructor(guid) {
		super('SetTransformCommand', 'Move ' + guid);
		this.guid = guid;
	}
	execute() {
		window.vext.SendCommand(new VextCommand(this.type, { guid: this.guid }));
	}
	undo() {
		this.execute();
	}
}

function reset() {
	editor.history = new History(editor);
	sent.length = errors.length = 0;
	return editor.history;
}
const refuse = (command, final = false) =>
	editor.history.onCommandRefused({ type: command.type, reason: 'no', history: command.history, final });

let history = reset();
history.execute(new Move('A'));
history.execute(new Move('B'));
refuse(sent[1]);
assert.deepEqual(history.undos.map((c) => c.name), ['Move A'], 'a refused step leaves the history');

history = reset();
history.execute(new Bulk([new Move('A'), new Move('B')]));
assert.equal(sent.length, 2);
refuse(sent[0]);
assert.equal(history.undos.length, 1, 'a group stays while one of its parts applied');
refuse(sent[1]);
assert.equal(history.undos.length, 0, 'a group leaves when all of its parts were refused');

history = reset();
history.execute(new Move('A'));
history.undo();
refuse(sent[1]);
assert.equal(history.undos.length, 1, 'a refused undo puts the step back');
history.undo();
refuse(sent[2], true);
assert.equal(history.undos.length + history.redos.length, 0, 'the undo of an object that is gone does not come back');

history = reset();
history.execute(new Bulk([new Move('A'), new Move('B')]));
history.undo();
refuse(sent[2]);
assert.equal(history.redos.length, 1, 'a group stays undone when one part of its undo was refused');

console.log('failed command tests: all passed');
