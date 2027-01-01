// Moves a multi-selection with the real SelectionGroup, GameObject and Editor.onSetTransform. The rest is stubbed.
// Needs Node 22.15+, three and typescript: WebUI/node_modules, or THREE_DIR=<folder of the three package>, next to typescript.
// Run from the repo root: node WebUI/tests/multi_selection_move.test.mjs
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire, registerHooks } from 'node:module';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SRC = fileURLToPath(new URL('../src/', import.meta.url));
const THREE_DIR = resolve(process.env.THREE_DIR ?? join(SRC, '../node_modules/three'));
const THREE_URL = pathToFileURL(join(THREE_DIR, 'build/three.module.js')).href;
const REAL = [
	'script/Editor',
	'script/types/SelectionGroup',
	'script/libs/three/Command',
	'script/commands/BulkCommand',
	'script/commands/SetTransformCommand',
	'script/types/VextCommand',
	'script/types/GameObjectTransferData',
	'script/types/GameObject',
	'script/modules/Ancestry',
	'script/modules/StructuralOverrides',
	'script/types/Guid',
	'script/types/primitives/LinearTransform',
	'script/types/primitives/Vec3',
	'script/types/primitives/Quat'
].map((path) => join(SRC, path + '.ts'));

if (!existsSync(join(THREE_DIR, 'build/three.module.js'))) {
	console.error('three not found in ' + THREE_DIR + ', set THREE_DIR');
	process.exit(2);
}

const ts = createRequire(import.meta.url)(join(THREE_DIR, '../typescript'));

// Every module that is not in REAL becomes a stub, which exports a recording class for each imported name.
const stubNames = new Set();
for (const file of REAL) {
	for (const [, names] of readFileSync(file, 'utf8').matchAll(/import \{([^}]*)\} from/g)) {
		names.split(',').forEach((name) => name.trim() && stubNames.add(name.trim()));
	}
}
stubNames.delete('signals');
stubNames.delete('isPrintable');
const STUB =
	[...stubNames].map((name) => `export class ${name} { constructor(...args) { this.args = args; } }`).join('\n') +
	`\nexport default class { constructor(...args) { this.args = args; } }
	export const signals = new Proxy({}, { get: () => ({ emit() {}, connect() {} }) });
	export const isPrintable = () => false;`;

registerHooks({
	resolve(specifier, context, next) {
		if (specifier === 'three') return { url: THREE_URL, shortCircuit: true };
		if (!context.parentURL?.startsWith(pathToFileURL(SRC).href)) return next(specifier, context);
		const path = specifier.startsWith('@/')
			? join(SRC, specifier.slice(2))
			: fileURLToPath(new URL(specifier, context.parentURL));
		const url = REAL.includes(path + '.ts') ? pathToFileURL(path + '.ts').href : 'stub:all';
		return { url, shortCircuit: true };
	},
	load(url, context, next) {
		if (url === 'stub:all') return { format: 'module', source: STUB, shortCircuit: true };
		if (!url.endsWith('.ts')) return next(url, context);
		const source = readFileSync(fileURLToPath(url), 'utf8');
		const { outputText } = ts.transpileModule(source, { compilerOptions: { target: 'es2021', module: 'es2020' } });
		return {
			format: 'module',
			source: outputText,
			shortCircuit: true
		};
	}
});

// Before window exists, or Vue takes this for a browser.
const { default: Vue } = await import('vue/dist/vue.runtime.common.js');
const vext = { executing: false, lastCommandId: 0, Pause() {}, Resume() {}, SendCommand: () => ++vext.lastCommandId };
globalThis.window = { addEventListener() {}, vext };
const load = (path) => import(pathToFileURL(join(SRC, 'script', path)).href);
const THREE = await import('three');
const { SelectionGroup } = await load('types/SelectionGroup.ts');
const { GameObject } = await load('types/GameObject.ts');
const { LinearTransform } = await load('types/primitives/LinearTransform.ts');
const { Vec3 } = await load('types/primitives/Vec3.ts');
const { default: Editor } = await load('Editor.ts');

function setup() {
	let calls = [];
	const executed = [];
	globalThis.editor = Object.assign(Object.create(Editor.prototype), {
		threeManager: { nextFrame: (fn) => calls.push(fn), setPendingRender() {}, pushGizmoCenter() {} },
		editorCore: { getGameObjectFromGameObjectTransferData: (data) => data.gameObject },
		gameObjects: new Map(),
		getGameObjectByGuid: (guid) => editor.gameObjects.get(guid),
		execute(command) {
			executed.push(command);
			command.run('execute');
		}
	});
	editor.selectionGroup = new SelectionGroup();
	const scene = new THREE.Scene();
	scene.add(editor.selectionGroup);
	const frame = () => {
		scene.updateMatrixWorld();
		const pending = calls;
		calls = [];
		pending.forEach((fn) => fn());
	};
	return { group: editor.selectionGroup, scene, executed, frame };
}

const at = (x, y, z) => new LinearTransform(undefined, undefined, undefined, new Vec3(x, y, z));
function spawn(name, x, y, z, parent) {
	const go = new GameObject(undefined, name, at(x, y, z));
	if (parent) parent.attach(go);
	editor.gameObjects.set(go.guid, go);
	return go;
}
const worldPosition = (go) => new THREE.Vector3().setFromMatrixPosition(go.matrixWorld).toArray();
function assertAt(go, expected) {
	worldPosition(go).forEach((value, i) => {
		assert.ok(Math.abs(value - expected[i]) < 1e-6, `${go.name} is at ${worldPosition(go)}, expected ${expected}`);
	});
}
// What the gizmo does on every mouse move.
function dragTo(group, x, y, z) {
	group.position.set(x, y, z);
	group.onClientOnlyMove();
}
// The commands inside the BulkCommand, or the single command, as guid -> [old transform, new transform].
const sentCommands = ([command]) =>
	new Map(
		(command.commands ?? [command]).map(({ gameObjectTransferData, newTransform }) => [
			gameObjectTransferData.guid,
			[gameObjectTransferData.transform, newTransform]
		])
	);
// The answers of the server to a move, in the order of its commands.
const answersTo = (command) =>
	(command.commands ?? [command]).map(({ gameObjectTransferData, newTransform, sentIds }) => ({
		id: sentIds[0],
		gameObjectTransferData: {
			gameObject: editor.gameObjects.get(gameObjectTransferData.guid),
			transform: newTransform
		}
	}));
const trans = (transform) => transform.trans.toArray();

const tests = {
	// The inspector and the overrides panel keep the selected object in their Vue data.
	'Vue watches only the selected object, not the rest of the level'() {
		const { scene, group, frame } = setup();
		const objects = Array.from({ length: 20 }, (_, i) => spawn('object' + i, i, 0, 0));
		objects.forEach((go) => scene.add(go));
		const child = spawn('child', 1, 1, 0, objects[0]);
		frame();
		group.select(objects[0], false, false, false);
		const panel = new Vue({
			data: { selected: null },
			computed: { overridden: (vm) => Object.keys(vm.selected.overrides) }
		});
		panel.selected = objects[0];
		assert.deepEqual(panel.overridden, []);
		objects[0].overrides = { 'object.color': {} };
		assert.deepEqual(panel.overridden, ['object.color'], 'the panel no longer follows the selected object');
		assert.deepEqual([scene, child, ...objects.slice(1)].filter((o) => '__ob__' in o).map((o) => o.name), []);
		assert.equal(child.parent, objects[0]);
		assert.deepEqual(objects[0].children, [child]);
	},
	'selecting a parent deselects all its children, and they move once'() {
		const { group, executed, frame } = setup();
		const parent = spawn('parent', 10, 0, 0);
		const children = [1, 2, 3].map((i) => spawn('child' + i, 10 + i, 0, 0, parent));
		frame();
		children.forEach((child) => group.select(child, true, false, false));
		group.select(parent, true, false, false);
		assert.deepEqual(
			group.selectedGameObjects.map((go) => go.name),
			['parent']
		);
		frame();
		dragTo(group, 15, 0, 0);
		dragTo(group, 17, 0, 0);
		group.onClientOnlyMoveEnd();
		assertAt(parent, [17, 0, 0]);
		children.forEach((child, i) => assertAt(child, [18 + i, 0, 0]));
		assert.equal(sentCommands(executed).size, 1);
	},
	'a grandchild is a descendant and moves once with its grandparent'() {
		const { group, frame } = setup();
		const grandparent = spawn('grandparent', 0, 0, 0);
		const parent = spawn('parent', 1, 0, 0, grandparent);
		const child = spawn('child', 2, 0, 0, parent);
		const other = spawn('other', 5, 0, 0);
		frame();
		assert.equal(child.descendantOf(grandparent), true);
		assert.equal(child.descendantOf(parent), true);
		assert.equal(grandparent.descendantOf(child), false);
		assert.equal(child.descendantOf(other), false);
		group.select(child, true, false, false);
		group.select(grandparent, true, false, true);
		dragTo(group, 0, 0, 4);
		assertAt(child, [2, 0, 4]);
	},
	'an object that has not moved does not block the commands of the others'() {
		const { group, executed, frame } = setup();
		const [a, b, c] = ['a', 'b', 'c'].map((name, i) => spawn(name, i * 5, 0, 0));
		frame();
		[a, b, c].forEach((go) => group.select(go, true, false, false));
		dragTo(group, 0, 3, 0);
		// b is already confirmed at the place it was moved to.
		b.transform = at(5, 3, 0);
		group.onClientOnlyMoveEnd();
		assert.equal(executed.length, 1, 'no command was sent');
		assert.deepEqual([...sentCommands(executed).keys()], [a.guid, c.guid]);
	},
	'late confirmations of the last move do not change the offsets of the next one'() {
		const { group, executed, frame } = setup();
		const objects = ['a', 'b', 'c'].map((name, i) => spawn(name, i * 5, 0, 0));
		frame();
		objects.forEach((go) => group.select(go, true, false, false));
		frame();
		dragTo(group, 10, 0, 0);
		frame();
		group.onClientOnlyMoveEnd();
		const confirmed = [...sentCommands(executed).values()].map(([, transform]) => transform);
		executed.length = 0;

		dragTo(group, 10, 0, 4);
		frame();
		// Only a part of the first batch is back while the user is dragging again.
		[0, 1].forEach((i) =>
			editor.onSetTransform({ gameObjectTransferData: { gameObject: objects[i], transform: confirmed[i] } })
		);
		frame();
		dragTo(group, 10, 0, 7);
		frame();
		group.onClientOnlyMoveEnd();
		objects.forEach((go, i) => assertAt(go, [10 + i * 5, 0, 7]));
		// Undo goes back to the confirmed transform.
		assert.deepEqual(sentCommands(executed).get(objects[1].guid)[0].trans.toArray(), [15, 0, 0]);

		// Without a move in progress the transform is applied as before.
		editor.onSetTransform({ gameObjectTransferData: { gameObject: objects[0], transform: at(1, 2, 3) } });
		frame();
		assertAt(objects[0], [1, 2, 3]);
		assert.deepEqual(group.position.toArray(), [1, 2, 3]);
	},
	'answers of an older move do not put a part of the selection back'() {
		const { group, executed, frame } = setup();
		const objects = ['a', 'b', 'c'].map((name, i) => spawn(name, i * 5, 0, 0));
		frame();
		objects.forEach((go) => group.select(go, true, false, false));
		const move = (...position) => {
			dragTo(group, ...position);
			frame();
			group.onClientOnlyMoveEnd();
			return answersTo(executed.at(-1));
		};
		const first = move(10, 0, 0);
		const second = move(10, 0, 4);
		// Nobody drags now, and the server is only done with a part of the first move.
		first.slice(0, 2).forEach((answer) => editor.onSetTransform(answer));
		frame();
		objects.forEach((go, i) => assertAt(go, [10 + i * 5, 0, 4]));
		// So the next move keeps the selection together.
		const third = move(10, 0, 7);
		[...first.slice(2), ...second, ...third].forEach((answer) => editor.onSetTransform(answer));
		frame();
		objects.forEach((go, i) => assertAt(go, [10 + i * 5, 0, 7]));
		assert.deepEqual(
			third.map((answer) => trans(answer.gameObjectTransferData.transform)),
			[
				[10, 0, 7],
				[15, 0, 7],
				[20, 0, 7]
			]
		);
		// Every move is undone to the one before it.
		assert.deepEqual(
			[...sentCommands([executed[2]]).values()].map(([old]) => trans(old)[2]),
			[4, 4, 4]
		);
		assert.deepEqual(
			[...sentCommands([executed[1]]).values()].map(([old]) => trans(old)[2]),
			[0, 0, 0]
		);

		// All is answered: a move of somebody else, or a resync (no id), applies again.
		editor.onSetTransform({ id: 1, gameObjectTransferData: { gameObject: objects[1], transform: at(1, 2, 3) } });
		assertAt(objects[1], [1, 2, 3]);
	},
	'moving back before the first move is answered is sent too'() {
		const { group, executed, frame } = setup();
		const go = spawn('a', 0, 0, 0);
		frame();
		group.select(go, true, false, false);
		dragTo(group, 5, 0, 0);
		group.onClientOnlyMoveEnd();
		dragTo(group, 0, 0, 0);
		group.onClientOnlyMoveEnd();
		assert.equal(executed.length, 2, 'the server keeps the object at the first place');
	},
	'children know their new place after their parent was moved'() {
		const { group, executed, frame } = setup();
		const parent = spawn('parent', 10, 0, 0);
		const child = spawn('child', 11, 0, 0, parent);
		const grandchild = spawn('grandchild', 12, 0, 0, child);
		frame();
		group.select(parent, false, false, false);
		dragTo(group, 20, 0, 0);
		group.onClientOnlyMoveEnd();
		answersTo(executed[0]).forEach((answer) => editor.onSetTransform(answer));
		frame();
		// A copy is placed at this transform.
		assert.deepEqual(trans(child.transform), [21, 0, 0]);
		assert.deepEqual(trans(grandchild.transform), [22, 0, 0]);
		// Undo of a move of the child puts it here.
		group.select(child, false, false, false);
		dragTo(group, 21, 5, 0);
		group.onClientOnlyMoveEnd();
		assert.deepEqual(trans(sentCommands([executed[1]]).get(child.guid)[0]), [21, 0, 0]);
	},
	'an answer for the parent does not end the drag of its child'() {
		const { group, executed, frame } = setup();
		const parent = spawn('parent', 10, 0, 0);
		const child = spawn('child', 11, 0, 0, parent);
		frame();
		group.select(child, false, false, false);
		dragTo(group, 11, 5, 0);
		editor.onSetTransform({ gameObjectTransferData: { gameObject: parent, transform: at(10, 0, 0) } });
		frame();
		group.onClientOnlyMoveEnd();
		assert.equal(executed.length, 1, 'the move of the child was lost');
	},
	// The overrides go out with a copy of the parent and with the undo of its delete, which then built a copy of the
	// level's own object. The server keeps the move of a part itself.
	async 'moving a part of a level object is not a change of the object it belongs to'() {
		const { frame } = setup();
		const parent = spawn('house', 10, 0, 0);
		const door = spawn('door', 11, 0, 0, parent);
		const shared = at(1, 0, 0);
		const partition = {
			data: Promise.resolve(),
			getInstance: () => ({ fields: { blueprintTransform: { value: shared } } })
		};
		editor.fbdMan = { registerPartition: () => partition };
		window.editor = editor;
		door.originalRef = { instanceGuid: 'the reference to the door in the blueprint of the house' };
		door.setTransform(at(20, 0, 0));
		frame();
		await new Promise((done) => setTimeout(done));
		assertAt(door, [20, 0, 0]);
		assert.deepEqual(parent.overrides, {});
		// This is the blueprint: other houses have it too.
		assert.deepEqual(shared.trans.toArray(), [1, 0, 0]);
	}
};

let failed = 0;
for (const [name, test] of Object.entries(tests)) {
	try {
		await test();
		console.log('ok   ' + name);
	} catch (error) {
		failed++;
		console.log('FAIL ' + name + '\n     ' + error.message.split('\n').join('\n     '));
	}
}
process.exit(failed ? 1 : 0);
