// Offline tests for the native gizmo's hit-testing and snapping (src/script/modules/GizmoHandles.ts).
// `tests/run.sh` compiles the module and passes its path.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { pickGizmoHandle, pickRotateAxis, snap, snapPosition } = createRequire(import.meta.url)(process.argv[2]);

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

const X = { x: 1, y: 0, z: 0 };
const Y = { x: 0, y: 1, z: 0 };
const Z = { x: 0, y: 0, z: 1 };

// An orthographic camera looking along (-1, -1, -1): the centre is at (500, 500), one gizmo unit is 200 px.
const n = 1 / Math.sqrt(3);
const right = { x: Math.SQRT1_2, y: 0, z: -Math.SQRT1_2 };
const up = { x: -1 / Math.sqrt(6), y: 2 / Math.sqrt(6), z: -1 / Math.sqrt(6) };
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const project = (p) => ({ x: 500 + 200 * dot(p, right), y: 500 - 200 * dot(p, up) });
const view = (mode, extra = {}) => ({
	mode,
	center: { x: 0, y: 0, z: 0 },
	basis: [X, Y, Z],
	scale: 1,
	eye: { x: n, y: n, z: n },
	viewDirection: { x: -n, y: -n, z: -n },
	project,
	...extra
});
const at = (x, y, z) => project({ x, y, z });

test('the centre dot is the free-move handle, not the nearest axis', () => {
	assert.equal(pickGizmoHandle(view('translate'), at(0, 0, 0)), 'XYZ');
	const c = at(0, 0, 0);
	assert.equal(pickGizmoHandle(view('translate'), { x: c.x + 6, y: c.y - 6 }), 'XYZ');
	assert.equal(pickGizmoHandle(view('scale'), at(0, 0, 0)), 'XYZ');
});

test('axes, on both sides of the centre', () => {
	for (const mode of ['translate', 'scale']) {
		assert.equal(pickGizmoHandle(view(mode), at(0.45, 0, 0)), 'X');
		assert.equal(pickGizmoHandle(view(mode), at(0, 0.45, 0)), 'Y');
		assert.equal(pickGizmoHandle(view(mode), at(0, 0, -0.45)), 'Z');
	}
});

test('plane squares move along two axes', () => {
	assert.equal(pickGizmoHandle(view('translate'), at(0.17, 0.17, 0)), 'XY');
	assert.equal(pickGizmoHandle(view('translate'), at(0, 0.17, 0.17)), 'YZ');
	assert.equal(pickGizmoHandle(view('translate'), at(0.17, 0, 0.17)), 'XZ');
	assert.notEqual(pickGizmoHandle(view('scale'), at(0.17, 0.17, 0)), 'XY'); // not drawn when scaling
});

test('a plane seen edge-on is not a handle', () => {
	const flat = view('translate', { eye: X, viewDirection: { x: -1, y: 0, z: 0 } });
	assert.notEqual(pickGizmoHandle(flat, at(0.17, 0.17, 0)), 'XY');
	assert.equal(pickGizmoHandle(flat, at(0, 0.17, 0.17)), 'YZ');
});

test('rotate: coloured rings, the grey ring and the outer yellow ring', () => {
	assert.equal(pickGizmoHandle(view('rotate'), at(0, 0.5, 0.05)), 'X');
	assert.equal(pickGizmoHandle(view('rotate'), { x: 500 + 150, y: 500 }), 'E');
	assert.equal(pickGizmoHandle(view('rotate'), { x: 500, y: 500 - 150 }), 'E');
	assert.equal(pickGizmoHandle(view('rotate'), { x: 500, y: 500 - 100 }), 'XYZE');
});

test('right click: only the coloured rings of the rotate gizmo name an axis', () => {
	assert.equal(pickRotateAxis(view('rotate'), at(0, 0.5, 0.05)), 0);
	assert.equal(pickRotateAxis(view('rotate'), at(0.5, 0, 0.05)), 1);
	assert.equal(pickRotateAxis(view('rotate'), at(0.5, 0.05, 0)), 2);
	assert.equal(pickRotateAxis(view('rotate'), { x: 500 + 150, y: 500 }), -1); // the yellow ring
	assert.equal(pickRotateAxis(view('rotate'), { x: 900, y: 100 }), -1);
	assert.equal(pickRotateAxis(view('translate'), at(0.45, 0, 0)), -1);
});

test('a miss is no handle', () => {
	for (const mode of ['translate', 'rotate', 'scale']) {
		assert.equal(pickGizmoHandle(view(mode), { x: 900, y: 100 }), null);
	}
});

test('snapping: whole steps, only along the axes the handle moves', () => {
	const step = (5 * Math.PI) / 180;
	assert.ok(Math.abs(snap((12.6 * Math.PI) / 180, step) - 3 * step) < 1e-9);
	assert.deepEqual(snapPosition({ x: 1.2, y: 3.3, z: 7.7 }, 'X', [X, Y, Z], 0.5), { x: 1, y: 3.3, z: 7.7 });
	assert.deepEqual(snapPosition({ x: 1.2, y: 3.3, z: 7.7 }, 'XZ', [X, Y, Z], 0.5), { x: 1, y: 3.3, z: 7.5 });
	assert.deepEqual(snapPosition({ x: 1.2, y: 3.3, z: 7.7 }, 'XYZ', [X, Y, Z], 0.5), { x: 1, y: 3.5, z: 7.5 });
});

console.log(passed + ' passed');
