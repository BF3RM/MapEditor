// Offline tests for src/script/modules/StructuralOverrides.ts: the EbxEdits record helpers the inspector, the
// Overrides panel and SetEBXFieldCommand share with the ext (ext/Shared/EbxEdits.lua). No browser, no game:
// `tests/run.sh` compiles the module with tsc and runs this with node.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const modPath = process.argv[2];
if (!modPath) {
	console.error('usage: node structural_overrides.test.mjs <compiled StructuralOverrides.js>');
	process.exit(2);
}
const S = require(modPath);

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

test('recordId joins the steps and appends the op suffix', () => {
	const set = { op: 'set', path: ['object', 'components', { guid: '5a1e', index: 2 }, 'radius'], value: 2 };
	assert.equal(S.recordId(set), 'object.components.5A1E.radius');
	assert.equal(S.recordId({ op: 'set', path: ['object', 'points', 3, 'x'] }), 'object.points.3.x');

	const add = S.addRecord(['object', 'components'], 'BoolEntityData', {}, 'K');
	assert.equal(S.recordId(add), 'object.components#add:K');

	assert.equal(S.recordId(S.removeRecord(['eventConnections'], 'a_1_b_2')), 'eventConnections#remove:A_1_B_2');
});

test('addRecord and removeRecord have the shape the ext applies', () => {
	const fields = { realm: { value: 2 }, 'sourceEvent.id': { value: 7 } };
	assert.deepEqual(S.addRecord(['object', 'components'], 'BoolEntityData', fields, 'K'), {
		op: 'add',
		path: ['object', 'components'],
		element: { type: 'BoolEntityData', guid: 'K', fields }
	});
	assert.deepEqual(S.removeRecord(['object', 'components'], 'abcd-ef'), {
		op: 'remove',
		path: ['object', 'components'],
		key: 'ABCD-EF'
	});
});

test('newElementKey is a v4-shaped upper-case guid and differs per call', () => {
	const a = S.newElementKey();
	const b = S.newElementKey();
	assert.match(a, /^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/);
	assert.notEqual(a, b);
	assert.equal(S.newElementKey(() => 0), '00000000-0000-4000-8000-000000000000');
});

test('fieldStep names fields, indexes elements and keeps the guid of a reference element', () => {
	assert.equal(S.fieldStep('radius'), 'radius');
	assert.equal(S.fieldStep('3'), 3);
	assert.deepEqual(S.fieldStep('3', 'ab-cd'), { guid: 'AB-CD', index: 3 });
	assert.equal(S.fieldStep('radius', 'ab-cd'), 'radius');
});

test('withSteps prepends and withId sets the id of the whole path', () => {
	const leaf = { op: 'set', path: ['radius'], type: 'Float32', value: 2, stock: 1 };
	const record = S.withId(S.withSteps(['object', 'components', { guid: 'g', index: 1 }], leaf));
	assert.deepEqual(record.path, ['object', 'components', { guid: 'g', index: 1 }, 'radius']);
	assert.equal(record.id, 'object.components.G.radius');
	assert.deepEqual(leaf.path, ['radius']);
});

test('isRecord tells a record from a value', () => {
	assert.equal(S.isRecord({ op: 'set', path: [] }), true);
	assert.equal(S.isRecord({ x: 1, y: 2, z: 3 }), false);
	assert.equal(S.isRecord(5), false);
	assert.equal(S.isRecord(null), false);
});

test('isStock is true for a set back to its stock value only', () => {
	assert.equal(S.isStock({ op: 'set', path: ['a'], value: { x: 1, y: 2 }, stock: { x: 1, y: 2 } }), true);
	assert.equal(S.isStock({ op: 'set', path: ['a'], value: 2, stock: 1 }), false);
	assert.equal(S.isStock(S.addRecord(['a'], 'T', {}, 'K')), false);
});

test('describe labels sets, adds and removes', () => {
	const set = S.withId({ op: 'set', path: ['object', 'components', { guid: 'g', index: 4 }, 'radius'], value: 2, stock: 1 });
	assert.deepEqual(S.describe(set), { path: 'object.components.4.radius', label: 'radius', newValue: 2, oldValue: 1 });
	const add = S.describe(S.withId(S.addRecord(['object', 'components'], 'BoolEntityData', {}, 'K')));
	assert.equal(add.label, 'components + BoolEntityData');
	const remove = S.describe(S.withId(S.removeRecord(['object', 'components'], 'ABCDEFGH-1234')));
	assert.match(remove.label, /ABCDEFGH/);
	assert.equal(remove.newValue, 'removed');
});

test('addToTree puts set values at the index of a guid step and ops under __ops', () => {
	const out = {};
	const set = S.withId({ op: 'set', path: ['object', 'components', { guid: 'g', index: 2 }, 'radius'], value: 5 });
	const add = S.withId(S.addRecord(['object', 'components'], 'BoolEntityData', {}, 'K'));
	S.addToTree(out, set.path, set);
	S.addToTree(out, add.path, add);
	assert.equal(out.object.components[2].radius, 5);
	assert.deepEqual(out.object.components.__ops, [add]);
});

console.log(passed + ' passed');
