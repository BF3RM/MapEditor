// Offline tests for src/script/modules/PlacementMath.ts: where the tools that place many objects put them.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const M = createRequire(import.meta.url)(process.argv[2]);

function test(name, fn) {
	try {
		fn();
		console.log('PASS ' + name);
	} catch (e) {
		console.log('FAIL ' + name + ': ' + (e && e.message));
		process.exitCode = 1;
	}
}

// The same numbers in each run.
function seeded(seed = 1) {
	return () => {
		seed = (seed * 16807) % 2147483647;
		return seed / 2147483647;
	};
}

const p = (x, y, z) => ({ x, y, z });
const near = (a, b, by = 1e-6) => assert.ok(M.distance(a, b) < by, JSON.stringify([a, b]));
const UP = p(0, 1, 0);
const plain = { heading: 0, turn: 0, tilt: 0, minScale: 1, maxScale: 1, align: false, offset: 0 };

test('pickWeighted follows the weights and never picks weight 0', () => {
	const random = seeded();
	const counts = [0, 0, 0];
	for (let i = 0; i < 10000; i++) counts[M.pickWeighted([3, 0, 1], random)]++;
	assert.equal(counts[1], 0);
	assert.ok(Math.abs(counts[0] / 10000 - 0.75) < 0.02, counts.join());
	assert.equal(M.pickWeighted([0, 0], random), -1);
	assert.equal(M.pickWeighted([], random), -1);
	assert.equal(
		M.pickWeighted([1, 0], () => 1),
		0
	);
});

test('strokeSteps goes on from the last centre and waits for a whole step', () => {
	assert.deepEqual(M.strokeSteps(p(0, 0, 0), p(1, 0, 0), 2), []);
	const steps = M.strokeSteps(p(0, 0, 0), p(7, 0, 0), 2);
	assert.equal(steps.length, 3);
	near(steps[2], p(6, 0, 0));
	assert.deepEqual(M.strokeSteps(p(1, 1, 1), p(1, 1, 1), 2), []);
});

test('pointsInCircle keeps to the circle, the spacing, the taken points and the limit', () => {
	for (const normal of [UP, M.normalized(p(1, 1, 0)), p(1, 0, 0), p(0, -1, 0)]) {
		const center = p(10, 5, -3);
		const taken = [center];
		const points = M.pointsInCircle(center, normal, 6, 1, taken, 200, seeded());
		assert.ok(points.length > 40, 'only ' + points.length);
		points.forEach((point, i) => {
			assert.ok(M.distance(point, center) <= 6 + 1e-6);
			assert.ok(Math.abs(M.dot(M.add(point, center, -1), normal)) < 1e-6, 'off the plane');
			assert.ok(M.isFree(point, [...points.slice(0, i), ...taken], 1));
		});
	}
	assert.equal(M.pointsInCircle(p(0, 0, 0), UP, 20, 1, [], 7, seeded()).length, 7);
	assert.equal(M.pointsInCircle(p(0, 0, 0), UP, 20, 1, [], 0, seeded()).length, 0);
});

test('poseOn without anything random stands as the level does', () => {
	const pose = M.poseOn(p(1, 2, 3), M.normalized(p(1, 1, 0)), { ...plain, offset: -0.5 }, seeded());
	near(pose.left, p(1, 0, 0));
	near(pose.up, UP);
	near(pose.forward, p(0, 0, 1));
	near(pose.trans, p(1, 1.5, 3));
});

test('poseOn follows the slope, also of a wall and of a ceiling', () => {
	for (const normal of [M.normalized(p(1, 1, 0)), p(0, 0, 1), p(0, 0, -1), p(1, 0, 0), p(0, -1, 0)]) {
		const pose = M.poseOn(p(0, 0, 0), normal, { ...plain, align: true, offset: 2 }, seeded());
		near(pose.up, normal);
		near(pose.trans, M.scaled(normal, 2));
	}
});

test('poseOn keeps right angles, the scale and the tilt within their limits', () => {
	const random = seeded(7);
	const settings = { heading: 0, turn: 180, tilt: 20, minScale: 0.5, maxScale: 2, align: false, offset: 0 };
	for (let i = 0; i < 500; i++) {
		const { left, up, forward } = M.poseOn(p(0, 0, 0), UP, settings, random);
		const scale = Math.hypot(up.x, up.y, up.z);
		assert.ok(scale >= 0.5 - 1e-6 && scale <= 2 + 1e-6);
		assert.ok(Math.abs(M.dot(left, up)) + Math.abs(M.dot(up, forward)) + Math.abs(M.dot(left, forward)) < 1e-6);
		// A mirrored object would show its inside.
		near(M.cross(M.normalized(left), M.normalized(up)), M.normalized(forward));
		assert.ok(up.y / scale >= Math.cos((20 * Math.PI) / 180) - 1e-6);
	}
});

test('curveThrough goes through each point, and closes a loop', () => {
	const points = [p(0, 0, 0), p(10, 0, 0), p(10, 0, 10)];
	const line = M.curveThrough(points, true, false);
	points.forEach((point) => assert.ok(line.some((other) => M.distance(point, other) < 1e-6)));
	near(line[line.length - 1], points[2]);
	assert.deepEqual(M.curveThrough(points, false, false), points);

	const loop = M.curveThrough(points, true, true);
	near(loop[loop.length - 1], points[0]);
	assert.ok(loop.length > line.length);
	// No jump on the way.
	loop.slice(1).forEach((point, i) => assert.ok(M.distance(point, loop[i]) < 3));
	// A straight row of points stays straight.
	M.curveThrough([p(0, 0, 0), p(5, 0, 0), p(10, 0, 0)], true, false).forEach(({ y, z }) => assert.equal(y + z, 0));
	assert.deepEqual(M.curveThrough([], true, true), []);
	assert.equal(M.curveThrough(points.slice(0, 2), true, true).length, 13);
});

test('pointsAlong keeps the distance along the line, over its corners too', () => {
	const line = [p(0, 0, 0), p(5, 0, 0), p(5, 0, 5)];
	const points = M.pointsAlong(line, 2, 200);
	assert.equal(points.length, 6);
	near(points[2].position, p(4, 0, 0));
	near(points[3].position, p(5, 0, 1));
	near(points[3].direction, p(0, 0, 1));
	near(points[5].position, p(5, 0, 5));
	assert.equal(M.pointsAlong(line, 2, 3).length, 3);
	assert.equal(M.pointsAlong([], 2, 3).length, 0);
	// Two clicks on the same point.
	assert.equal(M.pointsAlong([p(0, 0, 0), p(0, 0, 0), p(4, 0, 0)], 2, 9).length, 3);
});

test('pointsAlong puts no object into the first one of a loop', () => {
	const square = M.curveThrough([p(0, 0, 0), p(4, 0, 0), p(4, 0, 4), p(0, 0, 4)], false, true);
	assert.equal(M.pointsAlong(square, 2, 200, true).length, 8);
	assert.equal(M.pointsAlong(square, 2, 200, false).length, 9);
});

test('poseOn faces along the path, plus the turn', () => {
	const stand = (direction, heading = 0) =>
		M.poseOn(p(0, 0, 0), UP, { ...plain, heading }, seeded(), M.normalized(direction)).forward;
	near(stand(p(1, 0, 0)), p(1, 0, 0));
	near(stand(p(1, 1, 0)), p(1, 0, 0));
	near(stand(p(0, 0, 1), 90), p(1, 0, 0));
	const steep = stand(p(0, 1, 0));
	assert.ok(Math.abs(Math.hypot(steep.x, steep.y, steep.z) - 1) < 1e-6);
});
