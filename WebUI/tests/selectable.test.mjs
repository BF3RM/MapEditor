// An object that a click cannot select: the undo step, the answer of the server, and a copy or an undone delete.
// Loads the real Editor, GameObject and command from <src>. Everything else they import is a stub.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';

const src = process.argv[2];
const require = createRequire(import.meta.url);
const ts = require('typescript');
const REAL = ['Editor', 'types/GameObject', 'types/GameObjectTransferData', 'types/VextCommand', 'commands/SetSelectableCommand'];

const stub = new Proxy(class {}, { get: (t, key) => (key in t ? t[key] : stub), apply: () => stub });
class Command {
	constructor(type) {
		this.type = type;
	}
}
const loaded = {};
function load(name) {
	if (loaded[name]) return loaded[name];
	const { outputText } = ts.transpileModule(readFileSync(join(src, 'script', name + '.ts'), 'utf8'), {
		compilerOptions: { target: 'es2019', module: 'commonjs', esModuleInterop: true }
	});
	const exports = (loaded[name] = {});
	new Function('exports', 'require', outputText)(exports, (id) => {
		const wanted = id.replace(/^@\/script\//, '').replace(/^(\.\.?\/)+/, '');
		if (wanted === 'three') return require('three');
		if (wanted === 'libs/three/Command') return { __esModule: true, default: Command };
		if (wanted === 'modules/Signals') return { signals: { objectChanged: { emit() {} } } };
		if (wanted === 'modules/Utils') return { getFilename: (path) => path };
		if (wanted === 'types/Enums') return { GAMEOBJECT_ORIGIN: { VANILLA: 1, CUSTOM: 2, CUSTOM_CHILD: 3 }, REALM: {} };
		return REAL.includes(wanted) ? load(wanted) : stub;
	});
	return exports;
}

const sent = [];
globalThis.window = {
	addEventListener() {},
	vext: { SendCommand: (command) => sent.push(command) },
	LogError: assert.fail
};

const { GameObject } = load('types/GameObject');
const { GameObjectTransferData } = load('types/GameObjectTransferData');
const Editor = load('Editor').default;
GameObject.prototype.setWorldMatrix = () => {};
const { Matrix4 } = require('three');
const make = (guid, isSelectable) =>
	GameObject.CreateWithTransferData(
		new GameObjectTransferData({ guid, name: guid, isSelectable, origin: 2, transform: { toMatrix: () => new Matrix4() } })
	);

assert.equal(make('A').raycastEnabled, true, 'an object is selectable without the field');
assert.equal(make('A', false).raycastEnabled, false);

const camp = make('CAMP');
const tent = make('TENT');
camp.add(tent);
const objects = { CAMP: camp, TENT: tent };
const editor = Object.create(Editor.prototype);
let step;
Object.assign(editor, { getGameObjectByGuid: (guid) => objects[guid], execute: (command) => (step = command).execute() });

editor.SetSelectable('TENT', false);
assert.equal(sent[0].type, 'SetSelectableCommand');
assert.equal(sent[0].gameObjectTransferData.isSelectable, false);
step.undo();
assert.equal(sent[1].gameObjectTransferData.isSelectable, true, 'undo switches it back');

editor.onSetSelectable({ gameObjectTransferData: { guid: 'TENT', isSelectable: false, origin: 2 } });
assert.equal(tent.isSelectableWithRaycast(), false);
assert.equal(camp.isSelectableWithRaycast(), true, 'the prefab around it does not change');
assert.equal(camp.getSpawnData().isSelectable, true);
assert.equal(camp.getSpawnData().parts[0].isSelectable, false, 'a copy and an undone delete keep it on the part');

editor.onSetSelectable({ gameObjectTransferData: { guid: 'CAMP', isSelectable: false, origin: 2 } });
assert.equal(camp.getSpawnData().isSelectable, false);
editor.onSetSelectable({ gameObjectTransferData: { guid: 'CAMP', isSelectable: true, origin: 2 } });
assert.equal(tent.isSelectableWithRaycast(), true, 'the parts follow their prefab');

// The undo of a prefab gives its parts back what they had.
const answer = () => {
	for (const { gameObjectTransferData } of sent.splice(0)) {
		editor.onSetSelectable({ gameObjectTransferData: { ...gameObjectTransferData, origin: 2 } });
	}
	return [camp.raycastEnabled, tent.raycastEnabled];
};
sent.length = 0;
editor.SetSelectable('TENT', false);
assert.deepEqual(answer(), [true, false]);
editor.SetSelectable('CAMP', false);
assert.deepEqual(answer(), [false, false]);
step.undo();
assert.deepEqual(answer(), [true, false], 'a part that was off stays off');
step.execute();
editor.SetSelectable('TENT', true);
answer();
editor.SetSelectable('CAMP', true);
assert.deepEqual(answer(), [true, true]);
step.undo();
assert.deepEqual(answer(), [false, true], 'a part that was on stays on');

console.log('selectable tests: all passed');
