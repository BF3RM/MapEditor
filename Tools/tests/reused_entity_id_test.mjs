// Spawns two objects whose entities have the same instanceId, which happens when the game reuses the address of a
// destroyed entity, and picks both. Editor, EditorCore, InstanceManager, GameObject, SpatialGameEntity and Guid are the
// real files, the rest is stubbed. Needs Node 22.15+, no packages.
// Run from the repo root: node Tools/tests/reused_entity_id_test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SRC = fileURLToPath(new URL('../../WebUI/src/', import.meta.url));
const REAL = [
	'script/Editor',
	'script/EditorCore',
	'script/modules/InstanceManager',
	'script/types/GameObject',
	'script/types/SpatialGameEntity',
	'script/types/Guid'
].map((path) => join(SRC, path + '.ts'));

// The part of three that these files use. A matrix only holds a translation.
class Vector3 {
	constructor(x = 0, y = 0, z = 0) {
		Object.assign(this, { x, y, z });
	}
	copy(v) {
		return Object.assign(this, { x: v.x, y: v.y, z: v.z });
	}
	clone() {
		return new Vector3().copy(this);
	}
	add(v) {
		return this.multiplyAdd(v, 1);
	}
	sub(v) {
		return this.multiplyAdd(v, -1);
	}
	multiplyAdd(v, n) {
		return Object.assign(this, { x: this.x + v.x * n, y: this.y + v.y * n, z: this.z + v.z * n });
	}
	multiplyScalar(n) {
		return Object.assign(this, { x: this.x * n, y: this.y * n, z: this.z * n });
	}
}
class Matrix4 {
	t = new Vector3();
	copy(m) {
		this.t.copy(m.t);
		return this;
	}
	clone() {
		return new Matrix4().copy(this);
	}
	makeTranslation(x, y, z) {
		this.t = new Vector3(x, y, z);
		return this;
	}
	invert() {
		this.t.multiplyScalar(-1);
		return this;
	}
	multiplyMatrices(a, b) {
		this.t = a.t.clone().add(b.t);
		return this;
	}
	multiply(m) {
		return this.multiplyMatrices(this, m);
	}
	scale() {
		return this;
	}
	decompose(position) {
		position.copy(this.t);
	}
}
let nextId = 0;
class Object3D {
	id = nextId++;
	children = [];
	parent = null;
	position = new Vector3();
	matrix = new Matrix4();
	matrixWorld = new Matrix4();
	add(child) {
		child.parent = this;
		this.children.push(child);
	}
	updateMatrix() {
		this.matrix.t.copy(this.position);
	}
	updateMatrixWorld() {
		this.matrixWorld.copy(this.matrix);
		if (this.parent) this.matrixWorld.multiplyMatrices(this.parent.matrixWorld, this.matrix);
		this.children.forEach((child) => child.updateMatrixWorld());
	}
}
class InstancedMesh {
	matrices = [];
	instanceMatrix = {};
	getMatrixAt(index, matrix) {
		matrix.copy(this.matrices[index]);
	}
	setMatrixAt(index, matrix) {
		this.matrices[index] = matrix.clone();
	}
	setColorAt() {}
}
class LinearTransform {
	constructor(x = 0) {
		this.x = x;
	}
	toMatrix() {
		return new Matrix4().makeTranslation(this.x, 0, 0);
	}
	setFromMatrix(matrix) {
		this.x = matrix.t.x;
		return this;
	}
}
class Dictionary {
	map = new Map();
	getValue = (key) => this.map.get(String(key));
	setValue = (key, value) => void this.map.set(String(key), value);
	containsKey = (key) => this.map.has(String(key));
	remove = (key) => void this.map.delete(String(key));
}
globalThis.testStubs = { Vector3, Matrix4, Object3D, InstancedMesh, LinearTransform, Dictionary };

// Every module that is not in REAL becomes a stub: the classes above, or an empty class for any other name.
const names = new Set(['Dictionary']);
for (const file of REAL) {
	const source = readFileSync(file, 'utf8');
	for (const [, list] of source.matchAll(/import \{([^}]*)\} from/g)) {
		list.split(',').forEach((name) => name.trim() && names.add(name.trim()));
	}
	for (const [, name] of source.matchAll(/\bTHREE\.(\w+)/g)) names.add(name);
}
names.delete('signals');
const STUB =
	[...names].map((name) => `export const ${name} = globalThis.testStubs.${name} ?? class {};`).join('\n') +
	`\nexport default class { showPanel() {} };
	export const signals = new Proxy({}, { get: () => ({ emit() {}, connect() {}, Ready: { connect() {} } }) });`;

registerHooks({
	resolve(specifier, context, next) {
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
		// Node only strips types, so constructor(public x: T) has to become an assignment first.
		const source = readFileSync(fileURLToPath(url), 'utf8').replace(
			/constructor\(([^)]*\bpublic [^)]*)\) \{(\s*super\([^)]*\);)?/g,
			(_, params, superCall = '') =>
				`constructor(${params.replaceAll('public ', '')}) {${superCall}` +
				[...params.matchAll(/public (\w+)/g)].map(([, name]) => `(this as any).${name} = ${name};`).join('')
		);
		return { format: 'module', source: stripTypeScriptTypes(source), shortCircuit: true };
	}
});

globalThis.window = { addEventListener() {}, vext: { executing: false }, LogError() {} };
const errors = [];
console.error = (...args) => errors.push(args.join(' '));
console.log = () => {};

const load = (path) => import(pathToFileURL(join(SRC, 'script', path)).href);
const { default: Editor } = await load('Editor.ts');
const { EditorCore } = await load('EditorCore.ts');
const { Guid } = await load('types/Guid.ts');
const { default: InstanceManager } = await load('modules/InstanceManager.ts');

let calls = [];
globalThis.editor = Object.assign(Object.create(Editor.prototype), {
	threeManager: {
		scene: new Object3D(),
		nextFrame: (fn) => calls.push(fn),
		setPendingRender() {},
		hideGizmo() {},
		deleteObject() {}
	},
	selectionGroup: { selectedGameObjects: [], makeParentsVisible() {}, deselect() {} },
	editorCore: Object.create(EditorCore.prototype),
	gameContext: { levelData: new Dictionary() },
	gameObjects: new Dictionary(),
	missingParent: new Dictionary(),
	spatialGameEntities: new Map()
});
editor.editorCore.selectPendingSelections = () => {};
const frame = () => {
	const pending = calls;
	calls = [];
	pending.forEach((fn) => fn());
};

function spawn(name, instanceId, x) {
	const guid = Guid.create();
	const aabb = { min: new Vector3(-1, -1, -1), max: new Vector3(1, 1, 1) };
	const gameObjectTransferData = {
		guid,
		name,
		transform: new LinearTransform(x),
		parentData: { guid: Guid.createEmpty() },
		blueprintCtrRef: { typeName: 'VehicleBlueprint' },
		gameEntities: [{ instanceId, isSpatial: true, aabb }]
	};
	editor.onSpawnedGameObject({ gameObjectTransferData });
	frame();
	return editor.gameObjects.getValue(guid);
}

const mesh = InstanceManager.getInstance().instancedMesh;
// What the raycast does: the box at a position gives an index, the index gives the object
function pick(x) {
	const index = mesh.matrices.findIndex((matrix, i) => {
		return i < InstanceManager.getInstance().getNumberOfEntities() && matrix.t.x === x;
	});
	return index === -1 ? undefined : editor.editorCore.getGameObjectFromInstanceId(index);
}
// Positions of the boxes that are drawn
const drawn = () => mesh.matrices.slice(0, mesh.count).map((matrix) => matrix.t.x);

const vehicle = spawn('vehicle', 0xe0060040, 10);
assert.equal(pick(10), vehicle, 'a placed vehicle can be picked');

// The vehicle is destroyed in the game, a container placed later gets its address
const container = spawn('container', 0xe0060040, 50);
assert.equal(pick(10), vehicle, 'the vehicle can still be picked where it was placed');
assert.equal(pick(50), container, 'the container can be picked');

vehicle.onSelect();
assert.deepEqual(drawn(), [10], 'selecting the vehicle draws the box of the vehicle');
vehicle.onDeselect();
container.onSelect();
assert.deepEqual(drawn(), [50], 'selecting the container draws the box of the container');
container.onDeselect();
assert.deepEqual(drawn(), []);

// Deleting one of them leaves the other one alone
editor.onDeletedGameObject({ gameObjectTransferData: { guid: vehicle.guid } });
assert.equal(pick(10), undefined, 'the box of the deleted vehicle is gone');
assert.equal(pick(50), container, 'the container can be picked after deleting the vehicle');
editor.onDeletedGameObject({ gameObjectTransferData: { guid: container.guid } });
assert.equal(InstanceManager.getInstance().getNumberOfEntities(), 0);
assert.equal(editor.spatialGameEntities.size, 0);
assert.deepEqual(errors, []);

process.stdout.write('reused_entity_id_test: ok\n');
