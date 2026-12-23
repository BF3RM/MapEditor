// Offline tests for the camera's focal point (src/script/modules/FocalPoint.ts).
// `tests/run.sh` compiles the module and passes its path.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { focalPointFor, isLookingAt, nextFocus } = createRequire(import.meta.url)(process.argv[2]);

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

const camera = { x: 0, y: 2, z: 20 };
const forward = { x: 0, y: 0, z: -1 };
const center = { x: 0, y: 2, z: 0 }; // straight ahead
const origin = { x: 0, y: 0, z: 0 }; // the object's origin, at its foot

test('right after F the focal point is the centre that was focused, not the origin', () => {
	assert.deepEqual(focalPointFor(camera, forward, center, origin), center);
});

test('after flying away it is straight ahead, as far as the selection', () => {
	const moved = { x: 5, y: 9, z: 20 };
	assert.deepEqual(focalPointFor(moved, forward, center, center), { x: 5, y: 9, z: 0 });
	assert.deepEqual(focalPointFor(moved, forward, null, center), { x: 5, y: 9, z: 0 });
});

test('nothing selected, or the selection behind the camera: a point ahead', () => {
	assert.deepEqual(focalPointFor(camera, forward, null, null), { x: 0, y: 2, z: 10 });
	assert.deepEqual(focalPointFor(camera, forward, null, { x: 0, y: 2, z: 50 }), { x: 0, y: 2, z: 10 });
});

test('isLookingAt: small rounding passes, another direction or behind does not', () => {
	assert.equal(isLookingAt(camera, forward, { x: 0.01, y: 2, z: 0 }), true);
	assert.equal(isLookingAt(camera, forward, origin), false);
	assert.equal(isLookingAt(camera, forward, { x: 0, y: 2, z: 40 }), false);
	assert.equal(isLookingAt(camera, forward, null), false);
});

test('F: centre first, again: origin, again: centre', () => {
	assert.equal(nextFocus(center, origin, null, false), center);
	assert.equal(nextFocus(center, origin, center, true), origin);
	assert.equal(nextFocus(center, origin, origin, true), center);
	assert.equal(nextFocus(center, origin, center, false), center); // looked away since: centre again
});

console.log(passed + ' passed');
