// Deleted objects have to return to their old place in the hierarchy when they are respawned (undo/redo).
// Runs the script of HierarchyComponent.vue with a small fake of infinite-tree.
// Usage, from the repo root (Node 22.13 or newer): node Tools/tests/hierarchy_order_test.mjs
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const SRC = new URL('../../WebUI/src/', import.meta.url);

// Imports become stubs, except for the modules listed here, which are loaded for real.
const REAL_MODULES = ['@/script/modules/HierarchyOrder'];
const importModule = (code) => import('data:text/javascript,' + encodeURIComponent(code));
const stripTypes = (code) => stripTypeScriptTypes(code);

const STUBS = {
	EditorComponent: 'class {}',
	GAMEOBJECT_ORIGIN: '{ VANILLA: 1, CUSTOM: 2, CUSTOMCHILD: 3, NOHAVOK: 4 }',
	REALM: '{ CLIENT_AND_SERVER: 2 }'
};

async function loadComponent() {
	const vue = readFileSync(new URL('script/components/EditorComponents/HierarchyComponent.vue', SRC), 'utf8');
	let script = vue.match(/<script lang="ts">([\s\S]*?)<\/script>/)[1];
	let header = '';
	const real = {};

	script = script.replace(/^import (.+) from '(.+)';$/gm, (_, names, path) => {
		for (const name of names.match(/\w+/g)) {
			if (REAL_MODULES.includes(path)) {
				real[name] = path;
				header += `const ${name} = globalThis.__real.${name};\n`;
			} else {
				header += `const ${name} = ${STUBS[name] || '{}'};\n`;
			}
		}
		return '';
	});
	script = script.replace(/^@Component\(\{[\s\S]*?^\}\)$/m, '').replace(/^\t@Ref\(.*\)$/gm, '');

	globalThis.__real = {};
	for (const [name, path] of Object.entries(real)) {
		const file = new URL(path.replace('@/', '') + '.ts', SRC);
		assert.ok(existsSync(file), 'missing ' + file);
		globalThis.__real[name] = (await importModule(stripTypes(readFileSync(file, 'utf8'))))[name];
	}
	return (await importModule(header + stripTypes(script))).default;
}

// The parts of infinite-tree that the component uses, with the same index rules.
class FakeTree {
	constructor(data) {
		this.table = new Map();
		this.root = { id: null, parent: null, children: [] };
		this.addChildNodes(data, undefined, this.root);
	}

	register(node, parent) {
		node.parent = parent;
		this.table.set(node.id, node);
		node.children.forEach((child) => this.register(child, node));
	}

	unregister(node) {
		this.table.delete(node.id);
		node.children.forEach((child) => this.unregister(child));
	}

	getNodeById(id) {
		return this.table.get(id) || null;
	}

	addChildNodes(nodes, index, parent) {
		if (nodes.length === 0) return false;
		parent.children.splice(typeof index === 'number' ? index : parent.children.length, 0, ...nodes);
		nodes.forEach((node) => this.register(node, parent));
		return true;
	}

	removeNode(node) {
		if (!node) return false;
		node.parent.children.splice(node.parent.children.indexOf(node), 1);
		this.unregister(node);
		return true;
	}
}

const HierarchyComponent = await loadComponent();
console.log = () => {};

const VANILLA = 1;
const CUSTOM = 2;
const NO_PARENT = '0000';

function setup() {
	const component = new HierarchyComponent();
	component.tree = new FakeTree(component.data);
	const gameObjects = new Map();
	globalThis.window = {
		vext: { executing: false },
		editor: { getGameObjectByGuid: (guid) => gameObjects.get(guid) }
	};

	const result = (id) => ({ gameObjectTransferData: { guid: id } });
	return {
		// One response from the game: all but the last result are handled with executing = true
		spawn(ids, { parent = NO_PARENT, origin = CUSTOM } = {}) {
			ids.forEach((entry, i) => {
				const [id, parentId] = Array.isArray(entry) ? entry : [entry, parent];
				gameObjects.set(id, {
					guid: id,
					origin,
					parentData: { guid: parentId, typeName: '' },
					blueprintCtrRef: { typeName: 'ObjectBlueprint' },
					getCleanName: () => id
				});
				window.vext.executing = i < ids.length - 1;
				component.onSpawnedGameObject(result(id));
			});
		},
		remove: (...ids) => ids.forEach((id) => component.onDeletedGameObject(result(id))),
		children: (id = 'custom_root') => component.tree.getNodeById(id).children.map((node) => node.id).join(' ')
	};
}

const tests = {
	'delete and undo puts the object back'() {
		const h = setup();
		h.spawn(['A', 'B', 'C']);
		h.remove('B');
		assert.equal(h.children(), 'A C');
		h.spawn(['B']);
		assert.equal(h.children(), 'A B C');
	},
	'first and last object'() {
		const h = setup();
		h.spawn(['A', 'B', 'C']);
		h.remove('A');
		h.spawn(['A']);
		assert.equal(h.children(), 'A B C');
		h.remove('C');
		h.spawn(['C']);
		assert.equal(h.children(), 'A B C');
	},
	'several objects deleted together, restored in any order'() {
		for (const deleted of ['AB', 'BA', 'BC', 'AC', 'ABC', 'CBA']) {
			for (const restored of [[...deleted], [...deleted].reverse()]) {
				const h = setup();
				h.spawn(['A', 'B', 'C']);
				h.remove(...deleted);
				restored.forEach((id) => h.spawn([id]));
				assert.equal(h.children(), 'A B C', `deleted ${deleted}, restored ${restored}`);
			}
		}
	},
	'restored in a single response'() {
		const h = setup();
		h.spawn(['A', 'B', 'C']);
		h.remove('A', 'B');
		h.spawn(['B', 'A']);
		assert.equal(h.children(), 'A B C');
	},
	'undo and redo of a spawn'() {
		const h = setup();
		h.spawn(['A', 'B', 'C']);
		h.remove('C');
		h.remove('B');
		h.spawn(['B']);
		h.spawn(['C']);
		assert.equal(h.children(), 'A B C');
	},
	'new objects go to the end, also when siblings changed in between'() {
		const h = setup();
		h.spawn(['A', 'B', 'C']);
		h.remove('B');
		h.spawn(['D']);
		assert.equal(h.children(), 'A C D');
		h.remove('A');
		h.spawn(['B']);
		assert.equal(h.children(), 'B C D');
		h.spawn(['E', 'A']);
		assert.equal(h.children(), 'A B C D E');
	},
	'vanilla object with children, under another object'() {
		const h = setup();
		const vanilla = { origin: VANILLA };
		// The game sends children before their parent
		h.spawn([['A', 'P'], ['B1', 'B'], ['B2', 'B'], ['B', 'P'], ['C', 'P'], ['P', NO_PARENT]], vanilla);
		assert.equal(h.children('P'), 'A B C');
		h.remove('B');
		h.spawn([['B1', 'B'], ['B2', 'B'], ['B', 'P']], vanilla);
		assert.equal(h.children('P'), 'A B C');
		assert.equal(h.children('B'), 'B1 B2');
	},
	'deleting an object that is not in the hierarchy'() {
		const h = setup();
		h.spawn(['A']);
		h.remove('X');
		assert.equal(h.children(), 'A');
	}
};

let failed = 0;
for (const [name, test] of Object.entries(tests)) {
	try {
		test();
		console.info('ok   ' + name);
	} catch (error) {
		failed++;
		console.info('FAIL ' + name + ': ' + error.message);
	}
}
process.exit(failed ? 1 : 0);
