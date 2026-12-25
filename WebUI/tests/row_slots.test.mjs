// Offline tests for the rows of the Outliner (src/script/modules/RowSlots.ts).
// `tests/run.sh` compiles the module and passes its path.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { runner } from './page.mjs';

const { assignRowSlots } = createRequire(import.meta.url)(process.argv[2]);
const { test, done } = runner();
const range = (from, to) => Array.from({ length: to - from }, (_, i) => 'row' + (from + i));

test('a row keeps its element when a row comes in above it', () => {
	const slots = new Map();
	assignRowSlots(slots, ['b', 'd', 'f']);
	const before = new Map(slots);
	assignRowSlots(slots, ['b', 'c', 'd', 'f']);
	for (const id of ['b', 'd', 'f']) assert.equal(slots.get(id), before.get(id));
	assert.equal(new Set(slots.values()).size, 4);
});

test('scrolling makes no new elements and changes only the new rows', () => {
	const slots = new Map();
	assignRowSlots(slots, range(0, 30));
	for (let top = 1; top < 200; top++) {
		const before = new Map(slots);
		assignRowSlots(slots, range(top, top + 30));
		assert.equal([...slots].filter(([id, slot]) => before.get(id) !== slot).length, 1);
		assert.ok(Math.max(...slots.values()) < 30);
	}
	assignRowSlots(slots, range(1000, 1030)); // a jump
	assert.deepEqual([...slots.values()].sort((a, b) => a - b), [...Array(30).keys()]);
});

test('no other row takes the element that is pressed', () => {
	const slots = new Map();
	assignRowSlots(slots, range(0, 30));
	const pressed = slots.get('row3');
	assignRowSlots(slots, range(100, 130), 'row3');
	assert.ok(range(100, 130).every((id) => slots.get(id) !== pressed));
	assignRowSlots(slots, range(0, 30), 'row3');
	assert.equal(slots.get('row3'), pressed);
});

done();
