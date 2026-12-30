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

// The corners of a box that stands as the pose says.
function corners({ min, max }, { left, up, forward, trans }) {
	const all = [];
	for (const x of [min.x, max.x])
		for (const y of [min.y, max.y])
			for (const z of [min.z, max.z]) all.push(M.add(M.add(M.add(trans, left, x), up, y), forward, z));
	return all;
}
// A plank whose origin is at one of its ends.
const plank = { min: p(0, -0.1, -0.5), max: p(4, 0.1, 0.5) };

test('pickSide lays a plank flat most of the time and seldom on its end', () => {
	const random = seeded();
	const counts = [0, 0, 0, 0, 0, 0];
	for (let i = 0; i < 5000; i++) counts[M.pickSide(plank, random)]++;
	assert.ok(counts[1] + counts[4] > 4500, counts.join());
	assert.ok(counts[0] + counts[3] < 50, counts.join());
	assert.ok(Math.abs(counts[1] - counts[4]) < 300, counts.join());
});

test('restOn puts the lowest side of the box on the ground, for each side, turn and slope', () => {
	const random = seeded(3);
	for (const normal of [UP, M.normalized(p(1, 2, 0.5)), p(1, 0, 0), p(0, 0, -1)]) {
		for (let side = 0; side < 6; side++) {
			const rest = { side, turn: 360 * random(), scale: 0.5 + random() };
			const point = p(7, -3, 2);
			const ground = M.footprint(point, normal, plank, rest);
			const pose = M.restOn(point, normal, ground, plank, rest, 0);
			const all = corners(plank, pose);
			const heights = all.map((corner) => M.dot(M.add(corner, point, -1), normal)).sort((a, b) => a - b);
			heights.slice(0, 4).forEach((height) => assert.ok(Math.abs(height) < 1e-6, heights.join()));
			assert.ok(heights[4] > 0.01);
			// It stands over the footprint that the ground was asked for, and is no mirror image.
			ground.forEach((corner) => assert.ok(all.some((other) => M.distance(corner, other) < 1e-6)));
			near(M.cross(M.normalized(pose.left), M.normalized(pose.up)), M.normalized(pose.forward));
			assert.ok(Math.abs(M.distance(pose.left, p(0, 0, 0)) - rest.scale) < 1e-6);
		}
	}
});

test('restOn follows the ground below the corners and never sinks into the highest', () => {
	const rest = { side: 1, turn: 30, scale: 1 };
	const flat = M.footprint(p(0, 0, 0), UP, plank, rest);
	const slope = flat.map((corner) => ({ ...corner, y: corner.x * 0.3 }));
	const lying = M.restOn(p(0, 0, 0), UP, slope, plank, rest, 0);
	near(M.normalized(lying.up), M.normalized(p(-0.3, 1, 0)));

	const bump = flat.map((corner, i) => ({ ...corner, y: i === 0 ? 0.4 : 0 }));
	const above = M.restOn(p(0, 0, 0), UP, bump, plank, rest, 0);
	const up = M.normalized(above.up);
	const lowest = Math.min(...corners(plank, above).map((corner) => M.dot(corner, up)));
	bump.forEach((corner) => assert.ok(M.dot(corner, up) <= lowest + 1e-6));
});

test('restOn stays on the slope of the middle at an edge, and Height pushes it in', () => {
	const rest = { side: 1, turn: 0, scale: 1 };
	const flat = M.footprint(p(0, 0, 0), UP, plank, rest);
	near(M.restOn(p(0, 0, 0), UP, [flat[0], null, flat[2], flat[3]], plank, rest, 0).up, UP);
	const wall = flat.map((corner, i) => ({ ...corner, y: i % 2 ? 9 : 0 }));
	assert.ok(M.restOn(p(0, 0, 0), UP, wall, plank, rest, 0).up.y > 0.7);
	const pushed = M.restOn(p(0, 0, 0), UP, flat, plank, rest, -0.05);
	assert.ok(Math.abs(Math.min(...corners(plank, pushed).map(({ y }) => y)) + 0.05) < 1e-6);
});
