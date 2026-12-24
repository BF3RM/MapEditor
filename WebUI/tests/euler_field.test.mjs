// Offline test of the rotation fields: typed angles stay as typed (GH #179).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { EulerField, isSameRotation, simplest, toRotation } = createRequire(import.meta.url)(process.argv[2]);
const deg = (x, y, z) => ({ x, y, z });
const near = (a, b, message) => {
	for (const k of Object.keys(b)) assert.ok(Math.abs(a[k] - b[k]) < 1e-9, `${message || ''} ${k}: ${a[k]} != ${b[k]}`);
};

const h = Math.SQRT1_2;
near(toRotation(deg(90, 0, 0)), { x: h, y: 0, z: 0, w: h });
near(toRotation(deg(0, 90, 0)), { x: 0, y: h, z: 0, w: h });
near(toRotation(deg(90, 0, 90)), { x: 0.5, y: -0.5, z: 0.5, w: 0.5 });

// The same rotation, written in other ways.
assert.ok(isSameRotation(toRotation(deg(0, 120, 0)), toRotation(deg(-180, 60, -180))));
assert.ok(isSameRotation(toRotation(deg(0, 0, 10)), toRotation(deg(0, 0, 370)))); // q and -q
assert.ok(!isSameRotation(toRotation(deg(0, 120, 0)), toRotation(deg(0, 120.01, 0))));

near(simplest(deg(-180, 60, -180)), deg(0, 120, 0));
near(simplest(deg(180, -60, 180)), deg(0, -120, 0));
near(simplest(deg(10, 20, 30)), deg(10, 20, 30));
for (const a of [deg(-170, 80, 175), deg(100, -45, -120), deg(0, 0, 180), deg(180, 0, 0)]) {
	assert.ok(isSameRotation(toRotation(a), toRotation(simplest(a))));
}

// Typing: the rotation that comes back is the typed one, also when it is reported twice.
let field = new EulerField();
let q = field.type(deg(0, 120, 0));
assert.ok(field.isTyped(q));
assert.ok(field.isTyped({ x: -q.x, y: -q.y, z: -q.z, w: -q.w }));

// Dragging a value: the answers are a step behind the input.
field = new EulerField();
const steps = [88, 89, 90, 91, 92].map((y) => field.type(deg(5, y, 0)));
assert.ok(field.isTyped(steps[1]));
assert.ok(field.isTyped(steps[4]));
// Past it, an earlier step is a change from elsewhere (undo).
assert.ok(!field.isTyped(steps[1]));

// Another object, the gizmo, undo: not typed.
field.type(deg(0, 120, 0));
assert.ok(!field.isTyped(toRotation(deg(0, 50, 0))));

console.log('euler_field: all passed');
