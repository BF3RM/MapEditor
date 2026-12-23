// Offline test of the mini brush: it paints at the answer to its own click, and nowhere else.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { MiniBrush } = createRequire(import.meta.url)(process.argv[2]);

let selected = true;
let nextId = 0;
const rays = [];
const painted = [];
const brush = new MiniBrush(
	() => selected,
	(cursor) => {
		rays.push(cursor);
		return ++nextId;
	},
	(position) => painted.push(position)
);

// Nothing is painted before the ray is answered, nor by an answer to another ray.
brush.click('a');
assert.deepEqual(rays, ['a']);
brush.onRayPosition('other', 99);
brush.onRayPosition('no id');
assert.deepEqual(painted, []);
brush.onRayPosition('A', 1);
assert.deepEqual(painted, ['A']);

// One copy per click.
brush.onRayPosition('A', 1);
assert.deepEqual(painted, ['A']);

// Two quick clicks: only the last ray counts.
brush.click('b');
brush.click('c');
brush.onRayPosition('B', 2);
brush.onRayPosition('C', 3);
assert.deepEqual(painted, ['A', 'C']);

// Nothing to copy: no ray; and a selection that went away before the answer paints nothing.
selected = false;
brush.click('d');
assert.equal(rays.length, 3);
selected = true;
brush.click('e');
selected = false;
brush.onRayPosition('E', 4);
selected = true;
assert.deepEqual(painted, ['A', 'C']);

// Leaving the mode drops an open click.
brush.click('f');
brush.cancel();
brush.onRayPosition('F', 5);
assert.deepEqual(painted, ['A', 'C']);

console.log('mini_brush: all passed');
