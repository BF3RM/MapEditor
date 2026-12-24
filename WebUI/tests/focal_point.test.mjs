// Offline tests for the camera's focal point (src/script/modules/FocalPoint.ts).
// `tests/run.sh` compiles the module and passes its path.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { focalPointFor } = createRequire(import.meta.url)(process.argv[2]);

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

test('small rounding does not move the focal point', () => {
	const near = { x: 0.01, y: 2, z: 0 };
	assert.equal(focalPointFor(camera, forward, near, null), near);
});

console.log(passed + ' passed');
