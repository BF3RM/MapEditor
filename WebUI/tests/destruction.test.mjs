// Offline test of src/script/modules/Destruction.ts, run by WebUI/tests/run.sh.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const D = createRequire(import.meta.url)(process.argv[2]);

let failures = 0;
function test(name, run) {
	try {
		run();
		console.log('ok   ' + name);
	} catch (e) {
		failures++;
		console.log('FAIL ' + name + '\n' + e.stack);
	}
}

const NONE = 4294967295;
const value = (path, type, v) => ({ path, type, value: v });

function part(states, shapes) {
	const path = ['components', { guid: 'C', index: 1 }, 'healthStates'];
	return {
		name: 'Part 1',
		path,
		states: states.map(([health, partIndex, support], i) => {
			const at = [...path, { guid: 'S' + i, index: i + 1 }];
			return {
				health: value([...at, 'health'], 'Float32', health),
				partIndex: value([...at, 'partIndex'], 'Uint32', partIndex),
				physicsEnabled: value([...at, 'physicsEnabled'], 'Boolean', true),
				canSupportOtherParts: value([...at, 'canSupportOtherParts'], 'Boolean', support)
			};
		}),
		shapes: shapes.map((v, i) => value(['physicsPartInfos', i + 1, 'healthStateIndex'], 'Uint32', v))
	};
}

const changed = (drafts) =>
	Object.fromEntries(drafts.filter((d) => d.value !== d.stock).map((d) => [d.path.slice(-2).map((s) => s.guid || s).join('.'), d.value]));

test('the intact state changes nothing', () => {
	const drafts = D.startIn(part([[100, 0, true], [0, NONE, false]], [0]), 0);
	assert.deepEqual(changed(drafts), {});
	assert.equal(drafts.length, 5);
});

test('a destroyed part has the look of the last state and no collision of the first', () => {
	const drafts = D.startIn(part([[100, 0, true], [0, NONE, false]], [0]), 1);
	assert.deepEqual(changed(drafts), {
		'S0.partIndex': NONE,
		'S0.canSupportOtherParts': false,
		'S0.health': 10000000,
		'1.healthStateIndex': 1
	});
});

test('the shape of the ruin takes the place of the intact one, and other states keep theirs', () => {
	const drafts = D.startIn(part([[100, 0, true], [50, 1, true], [0, 2, true]], [0, 1, 2]), 2);
	assert.deepEqual(drafts.slice(-3).map((d) => d.value), [2, 1, 0]);
});

test('names', () => {
	assert.deepEqual(D.stateNames(part([[1, 0], [1, 0], [1, 0]], [])), ['Intact', 'Damaged', 'Destroyed']);
	assert.deepEqual(D.stateNames(part([[1, 0], [1, 0], [1, 0], [1, 0]], [])), ['Intact', 'Damaged 1', 'Damaged 2', 'Destroyed']);
});

test('only a single part without a network id can become destructible', () => {
	const network = (count, first) => ({ count: value(['c'], 'Uint32', count), first: value(['f'], 'Uint32', first), last: value(['l'], 'Uint32', first) });
	const solid = part([[100, 0, true]], [0]);
	assert.equal(D.canBecomeDestructible([solid], network(0, NONE)), true);
	assert.equal(D.canBecomeDestructible([solid], network(0, -1)), true);
	assert.equal(D.canBecomeDestructible([solid], network(1, 0)), false);
	assert.equal(D.canBecomeDestructible([solid], null), false);
	assert.equal(D.canBecomeDestructible([solid, solid], network(0, NONE)), false);

	const [state, ...ids] = D.makeDestructible(solid, network(0, NONE), 'NEW');
	assert.deepEqual(state.path, solid.path);
	assert.equal(state.element.type, 'HealthStateData');
	assert.equal(state.element.fields.partIndex.value, NONE);
	assert.deepEqual(ids.map((d) => d.value), [1, 0, 0]);
});

process.exit(failures ? 1 : 0);
