// A command the server could not run leaves the history. Loads the real History, VEXTInterface and
// commands from <src>; everything else they import is a stub.
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const src = process.argv[2];
const ts = createRequire(import.meta.url)('typescript');
const REAL = ['libs/three/History', 'libs/three/Command', 'modules/VEXT', 'modules/WebUpdates', 'types/VextCommand'];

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
const editor = { playerName: 'ALICE', onSpawnedGameObject() {}, onSetSelectable() {} };
Object.assign(globalThis, { editor, window: { editor, Log() {}, LogError: (m) => errors.push(m) }, setTimeout() {} });
globalThis.WebUI = { Call: (_, event, json) => sent.push(...JSON.parse(json)) };
console.log = (
	(log) => (line) =>
		typeof line === 'string' && log(line)
)(console.log);

const History = load('libs/three/History').default;
const Command = load('libs/three/Command').default;
const BulkCommand = load('commands/BulkCommand').default;
const { VextCommand } = load('types/VextCommand');
const vext = (window.vext = new (load('modules/VEXT').default)(false));
const history = (editor.history = new History(editor));

class Move extends Command {
	constructor(guid, mergeKey) {
		super('SetTransformCommand', 'Move ' + guid);
		this.guid = guid;
		this.updatable = mergeKey !== undefined;
		this.mergeKey = mergeKey;
	}
	update() {}
	execute() {
		window.vext.SendCommand(new VextCommand(this.type, { guid: this.guid }));
	}
	undo() {
		this.execute();
	}
}

/** The ext's answer when the server could not run the commands sent for these objects. */
function fail(...guids) {
	const failures = sent
		.filter((c) => guids.includes(c.gameObjectTransferData.guid))
		.map((c) => ({ id: c.id, type: c.type, name: c.gameObjectTransferData.guid }));
	sent.length = 0;
	vext.WebUpdateBatch([{ path: 'CommandsFailed', payload: failures }]);
}
const names = (stack) => stack.map((c) => (c.commands ? c.commands.map((p) => p.guid).join('+') : c.guid));

history.execute(new Move('A'));
history.execute(new Move('B'));
history.execute(new Move('C'));
fail('B');
assert.deepEqual(names(history.undos), ['A', 'C'], 'only the failed command leaves the history');
assert.deepEqual(errors, ['The server could not run: SetTransformCommand on B'], 'the page says what failed');
assert.deepEqual(emitted.slice(-2), ['historyChanged', 'commandsFailed'], 'the panels are refreshed');

history.execute(new BulkCommand([new Move('D'), new Move('E')]));
fail('D');
assert.deepEqual(names(history.undos), ['A', 'C', 'E'], 'the part of a bulk command that worked can still be undone');
history.undo();
assert.deepEqual(names(history.redos), ['E']);
fail('E');
assert.deepEqual(
	[names(history.undos), names(history.redos)],
	[['A', 'C'], []],
	'an undo that failed cannot be redone'
);

history.execute(new Move('F', 'F:x'));
sent.length = 0;
history.execute(new Move('F', 'F:x'));
fail('F');
assert.deepEqual(names(history.undos), ['A', 'C', 'F'], 'a merged entry stays while one of its edits was accepted');

vext.CommandsFailed([{ id: 0, type: 'SpawnGameObjectCommand', reason: 'too big' }]);
assert.equal(errors.pop(), 'The server could not run: SpawnGameObjectCommand (too big)', 'the page says why');

console.log('failed_command.test: ok');
