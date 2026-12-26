// Offline tests for src/script/modules/StructuralOverrides.ts: the override grammar for component
// add/remove/revert that the inspector, the Overrides panel and SetEBXFieldCommand share with the
// ext (EBXManager:ApplyArrayOp, GameObject:SetOverrides). No browser, no game: `tests/run.sh`
// compiles the module with tsc and runs this with node.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const modPath = process.argv[2];
if (!modPath) {
	console.error('usage: node structural_overrides.test.mjs <compiled StructuralOverrides.js>');
	process.exit(2);
}
const S = require(modPath);

// The ext's printable test: a scalar type name (the real one lives in modules/Utils.ts).
const PRINTABLE = new Set(['boolean', 'float32', 'int32', 'cstring', 'guid', 'vec3']);
const isPrintable = (t) => PRINTABLE.has(String(t).toLowerCase());

let passed = 0;
function test(name, fn) {
	try {
		fn();
		passed++;
		console.log('PASS ' + name);
	} catch (e) {
		console.log('FAIL ' + name + ': ' + (e && e.message));
		process.exitCode = 1;
	}
}

test('addComponentNode has the shape ApplyArrayOp consumes', () => {
	const n = S.addComponentNode('components', 'BoolEntityData', { defaultValue: { type: 'Boolean', value: true } }, 'K');
	assert.deepEqual(n, {
		field: 'components',
		op: 'add',
		typeName: 'BoolEntityData',
		key: 'K',
		fields: { defaultValue: { type: 'Boolean', value: true } }
	});
	assert.equal(S.isStructuralNode(n), true);
});

test('removeComponentNode upper-cases the element guid', () => {
	assert.deepEqual(S.removeComponentNode('components', 'abcd-ef'), { field: 'components', op: 'remove', guid: 'ABCD-EF' });
});

test('newElementKey is a v4-shaped upper-case guid and differs per call', () => {
	const a = S.newElementKey();
	const b = S.newElementKey();
	assert.match(a, /^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/);
	assert.notEqual(a, b);
	// deterministic with an injected rng
	assert.equal(S.newElementKey(() => 0), '00000000-0000-4000-8000-000000000000');
});

test('chainPath matches the ext key for value chains and structural chains', () => {
	const valueChain = {
		field: 'object',
		type: 'GameObjectData',
		value: { field: 'components', value: { field: '1', value: { field: 'radius', type: 'Float32', value: 2 } } }
	};
	assert.equal(S.chainPath(valueChain, isPrintable), 'object.components.1.radius');

	const addChain = { field: 'object', type: 'GameObjectData', value: S.addComponentNode('components', 'BoolEntityData', {}, 'K') };
	assert.equal(S.chainPath(addChain, isPrintable), 'object.components#add:K');

	const rmChain = { field: 'object', type: 'GameObjectData', value: S.removeComponentNode('components', 'g') };
	assert.equal(S.chainPath(rmChain, isPrintable), 'object.components#remove:G');

	// a nested array (components.2.components) keeps the whole path
	const nested = {
		field: 'object',
		value: { field: 'components', value: { field: '2', value: S.addComponentNode('components', 'BoolEntityData', {}, 'K2') } }
	};
	assert.equal(S.chainPath(nested, isPrintable), 'object.components.2.components#add:K2');

	// a reference assignment terminates like a leaf
	const refChain = { field: 'object', type: 'GameObjectData', value: { field: 'mesh', ref: true, value: { partitionGuid: 'P', instanceGuid: 'I' } } };
	assert.equal(S.chainPath(refChain, isPrintable), 'object.mesh');
});

test('structuralLeaf finds the op node through any depth, null for value chains', () => {
	const add = S.addComponentNode('components', 'BoolEntityData', {}, 'K');
	const chain = { field: 'object', value: { field: 'components', value: { field: '3', value: add } } };
	assert.equal(S.structuralLeaf(chain), add);
	assert.equal(S.structuralLeaf({ field: 'object', value: { field: 'x', type: 'Float32', value: 1 } }), null);
	assert.equal(S.structuralLeaf(null), null);
});

test('invertStructuralChain toggles revert without touching the rest of the chain', () => {
	const add = S.addComponentNode('components', 'BoolEntityData', { a: { type: 'Int32', value: 1 } }, 'K');
	const chain = { field: 'object', type: 'GameObjectData', value: add };
	const inv = S.invertStructuralChain(chain);
	assert.equal(inv.field, 'object');
	assert.equal(inv.type, 'GameObjectData');
	assert.equal(inv.value.revert, true);
	assert.equal(inv.value.key, 'K');
	assert.deepEqual(inv.value.fields, add.fields);
	// the original is untouched
	assert.equal(add.revert, undefined);
	// inverting again drops the flag (redo)
	const back = S.invertStructuralChain(inv);
	assert.equal('revert' in back.value, false);
	// the key is the same both ways: the revert addresses the recorded override
	assert.equal(S.chainPath(inv, isPrintable), S.chainPath(chain, isPrintable));
});

test('describeStructural labels adds and removes', () => {
	const d1 = S.describeStructural(S.addComponentNode('components', 'BoolEntityData', {}, 'K'));
	assert.equal(d1.label, 'components + BoolEntityData');
	const d2 = S.describeStructural(S.removeComponentNode('components', 'ABCDEFGH-1234'));
	assert.match(d2.label, /ABCDEFGH/);
	assert.equal(d2.newValue, 'removed');
});

test('physicsBoundComponents counts the components the physics names by position', () => {
	const part = (index) => ({ value: { partComponentIndex: { value: index } } });
	const fields = { physicsPartInfos: { value: [part(0), part(2), part(4294967295)] } };
	assert.equal(S.physicsBoundComponents(fields, 5), 3);
	assert.equal(S.physicsBoundComponents({ physicsPartInfos: { value: [] } }, 5), 0);
	assert.equal(S.physicsBoundComponents({}, 5), 0);
});

const target = (guid) => ({ partitionGuid: 'P', instanceGuid: guid });
const repoint = (field, to) => ({
	field: 'object',
	type: 'GameObjectData',
	value: { field, type: 'MeshAsset', ref: true, value: target(to), oldValue: target('BASE') }
});

test('mergeOverride keeps a replaced reference next to the other edits', () => {
	const tree = {};
	const radius = { field: 'object', value: { field: 'light', value: { field: 'radius', type: 'Float32', value: 5 } } };
	const add = { field: 'object', value: S.addComponentNode('components', 'BoolEntityData', {}, 'K') };
	for (const chain of [repoint('mesh', 'NEW'), repoint('light', 'NEW'), radius, add]) {
		S.mergeOverride(tree, chain, isPrintable);
	}
	assert.deepEqual(tree.object.mesh, { __ref: target('NEW') });
	assert.deepEqual(tree.object.light, { __ref: target('NEW'), radius: 5 });
	assert.equal(tree.object.components.__ops.length, 1);
});

test('revertValueChain sends a reference and a value back to the blueprint', () => {
	const back = S.revertValueChain(repoint('mesh', 'NEW'), isPrintable);
	assert.deepEqual(S.valueLeaf(back, isPrintable).value, target('BASE'));
	assert.equal(S.valueLeaf(back, isPrintable).ref, true);
	assert.ok(S.sameReference(S.valueLeaf(back, isPrintable).value, target('base')));
	const value = { field: 'object', value: { field: 'radius', type: 'Float32', value: 5, oldValue: 2 } };
	assert.equal(S.valueLeaf(S.revertValueChain(value, isPrintable), isPrintable).value, 2);
});

test('an enum is a value: its type is the name of the enum', () => {
	const chain = { field: 'object', value: { field: 'realm', type: 'Realm', value: 0, oldValue: 2 } };
	const tree = {};
	S.mergeOverride(tree, chain, isPrintable);
	assert.deepEqual(tree, { object: { realm: 0 } });
	assert.equal(S.valueLeaf(chain, isPrintable).value, 0);
	assert.equal(S.valueLeaf(S.revertValueChain(chain, isPrintable), isPrintable).value, 2);
	assert.equal(S.chainPath(chain, isPrintable), 'object.realm');
});

console.log(passed + ' passed');
