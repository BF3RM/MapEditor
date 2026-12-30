// Offline tests for src/script/modules/ObjectPainter.ts: a stroke from the press to the one command, with a stand-in
// for the game. The level is a flat floor, and the direction of the camera is the point on it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const load = require('./load.cjs');
const { Box3, Matrix4, Vector3 } = require('three');

async function test(name, fn) {
	try {
		await fn();
		console.log('PASS ' + name);
	} catch (e) {
		console.log('FAIL ' + name + ': ' + (e && e.stack));
		process.exitCode = 1;
	}
}

function signal() {
	const all = [];
	return { connect: (fn) => all.push(fn), emit: (...args) => all.forEach((fn) => fn(...args)) };
}

const wait = (time) => new Promise((resolve) => setTimeout(resolve, time));
let unanswered = 0;

// Until the game has answered all, also what an answer led to.
async function settled() {
	do await wait(2);
	while (unanswered);
}

const at = (x, z, more = {}) => ({ button: 0, x, z, ...more });

function setUp({ ground = () => true, delay = 0, settings = {} } = {}) {
	const signals = { terrainBrushChanged: signal(), objectPainterChanged: signal(), levelLoaded: signal() };
	const executed = [];
	const previews = [];
	const requests = [];
	const box = (name) => ({
		matrixWorld: new Matrix4(),
		getSpawnData: () => ({ name, parentData: 'prefab', blueprintCtrRef: { instanceGuid: name } })
	});
	const window = {
		editor: {
			threeManager: {
				getMouse3D: ({ x, z }) => ({ x, y: 0, z }),
				getBounds: () => new Box3(new Vector3(0, 0, 0), new Vector3(3, 1, 0.5))
			},
			terrainBrush: { setActive() {} },
			editorCore: {
				unhighlight() {},
				CopyTo: (data, transform) => ({ name: 'Place ' + data.name, data, transform })
			},
			selectionGroup: { selectedGameObjects: [box('rock'), box('bush')] },
			gameObjects: { values: () => [] },
			execute: (command) => executed.push(command)
		},
		vext: {
			SendEvent: (name, preview) => previews.push(preview),
			async request(name, args) {
				requests.push({ name, args });
				unanswered++;
				await wait(delay);
				unanswered--;
				const surface = (p) => (ground(p) ? { position: { ...p, y: 0 }, normal: { x: 0, y: 1, z: 0 } } : false);
				if (name === 'SurfacePoints') return { surfaces: args.points.map(surface) };
				return surface(args.direction) || { position: args.direction };
			}
		},
		LogError: (text) => assert.fail(text)
	};
	Object.assign(globalThis, { window, localStorage: { getItem: () => null, setItem() {} } });

	const { ObjectPainter } = load('script/modules/ObjectPainter', {
		'@/script/modules/Signals': { signals },
		'@/script/modules/Utils': { getFilename: (name) => name },
		'@/script/types/GameObjectParentData': { GameObjectParentData: { GetRootParentData: () => 'root' } }
	});
	const painter = new ObjectPainter();
	painter.setActive(true);
	painter.update(settings);
	return { painter, signals, executed, previews, requests, window };
}

const places = (command) => command.commands.map(({ transform }) => transform.trans);

await test('a click places one object, below the level itself', async () => {
	const { painter, executed } = setUp();
	assert.equal(painter.entries.length, 2);
	assert.ok(painter.onMouseDown(at(3, 4)));
	painter.onMouseUp();
	await settled();
	assert.equal(executed.length, 1);
	assert.equal(places(executed[0]).length, 1);
	assert.equal(places(executed[0])[0].x, 3);
	assert.equal(places(executed[0])[0].z, 4);
	assert.equal(executed[0].commands[0].data.parentData, 'root');
});

await test('a stroke is one command, with nothing placed before the release', async () => {
	const { painter, executed, previews } = setUp({ settings: { spacing: 2 } });
	painter.onMouseDown(at(0, 0));
	for (let x = 1; x <= 10; x++) {
		painter.onMouseMove(at(x, 0), false);
		await settled();
	}
	assert.equal(executed.length, 0);
	assert.equal(previews.flatMap(({ marks }) => marks).length, 6);
	painter.onMouseUp();
	await settled();
	assert.equal(executed.length, 1);
	assert.deepEqual(
		places(executed[0]).map(({ x }) => Math.round(x)),
		[0, 2, 4, 6, 8, 10]
	);
	assert.equal(previews[previews.length - 1].clear, true);
});

await test('a release and moves before the answer of the game do not lose the click', async () => {
	const { painter, executed } = setUp({ delay: 5 });
	painter.onMouseMove(at(90, 90), false);
	painter.onMouseDown(at(3, 4));
	painter.onMouseUp();
	painter.onMouseMove(at(50, 50), false);
	await settled();
	await settled();
	assert.deepEqual(
		places(executed[0]).map(({ x, z }) => [x, z]),
		[[3, 4]]
	);
});

await test('a brush keeps the spacing, the limit and off what has no ground', async () => {
	const { painter, executed, requests } = setUp({
		settings: { radius: 15, spacing: 0.5 },
		ground: ({ x }) => x < 20
	});
	painter.onMouseDown(at(0, 0));
	painter.onMouseMove(at(15, 0), false);
	await settled();
	painter.onMouseMove(at(19, 0), false);
	await settled();
	painter.onMouseUp();
	await settled();
	const all = places(executed[0]);
	assert.equal(all.length, 200);
	assert.ok(all.every(({ x }) => x < 20));
	all.forEach((a, i) => all.slice(i + 1).forEach((b) => assert.ok(Math.hypot(a.x - b.x, a.z - b.z) >= 0.5 - 1e-6)));
	assert.ok(requests.every(({ args }) => !args.points || args.points.length <= 200));
});

await test('a click into the sky, or closing the painter in a stroke, places nothing', async () => {
	const sky = setUp({ ground: () => false });
	sky.painter.onMouseDown(at(1, 1));
	sky.painter.onMouseUp();
	await settled();
	assert.equal(sky.executed.length, 0);

	const { painter, executed, requests } = setUp({ delay: 20, settings: { radius: 5 } });
	painter.onMouseDown(at(1, 1));
	while (requests.length < 2) await wait(1);
	painter.setActive(false);
	await settled();
	painter.onMouseUp();
	await settled();
	assert.equal(executed.length, 0);
	assert.equal(painter.entries.length, 2);
});

await test('other buttons, terrain mode and another level', async () => {
	const { painter, signals } = setUp();
	assert.equal(painter.onMouseDown(at(1, 1, { altKey: true })), false);
	assert.equal(painter.onMouseDown(at(1, 1, { button: 2 })), false);
	signals.terrainBrushChanged.emit({ active: true });
	assert.equal(painter.active, false);
	signals.levelLoaded.emit();
	assert.equal(painter.entries.length, 0);
});

await test('settings that make no sense are held in their limits', async () => {
	const { painter } = setUp();
	painter.update({ spacing: 0, radius: 1e9, tilt: NaN, minScale: 2, maxScale: 1, align: 'yes' });
	const { spacing, radius, tilt, minScale, maxScale, align } = painter.settings;
	assert.deepEqual([spacing, radius, tilt, minScale, maxScale, align], [0.1, 50, 5, 2, 2, false]);
});

async function drawPath(set, points) {
	for (const [x, z] of points) {
		set.painter.onMouseDown(at(x, z));
		set.painter.onMouseUp();
		// The mouse moves on before the game has answered.
		set.painter.onMouseMove(at(70, 70), false);
		await settled();
	}
}

await test('a path places what the author sees, as one command', async () => {
	const set = setUp();
	const { painter, executed, previews } = set;
	painter.setTool('path');
	painter.update({ spacing: 2 });
	await drawPath(set, [
		[0, 0],
		[10, 0]
	]);
	assert.equal(painter.path.length, 2);
	assert.equal(painter.planned, 6);
	assert.equal(executed.length, 0);
	const shown = previews.filter(({ path }) => path).pop();
	assert.equal(shown.marks.length, 6);

	painter.placePath();
	assert.equal(executed.length, 1);
	assert.deepEqual(
		places(executed[0]).map(({ x }) => Math.round(x)),
		[0, 2, 4, 6, 8, 10]
	);
	assert.equal(executed[0].commands[0].transform.forward.x, 1);
	assert.equal(painter.path.length + painter.planned, 0);
	painter.placePath();
	assert.equal(executed.length, 1);
});

await test('fitting the spacing puts the long side along the path', async () => {
	const { painter } = setUp();
	painter.setTool('path');
	painter.fitSpacing();
	assert.deepEqual([painter.settings.spacing, painter.settings.heading], [3, 90]);
	painter.setTool('brush');
	assert.equal(painter.settings.spacing, 1);
});

await test('only the last change of a path counts, and a removed point is gone', async () => {
	const set = setUp({ delay: 3 });
	const { painter } = set;
	painter.setTool('path');
	await drawPath(set, [
		[0, 0],
		[10, 0],
		[20, 0]
	]);
	painter.update({ spacing: 1 });
	painter.update({ spacing: 5 });
	painter.setPath(painter.path.slice(0, -1));
	await settled();
	assert.equal(painter.planned, 3);
	painter.update({ spacing: 0.1 });
	painter.setActive(false);
	await settled();
	assert.equal(painter.planned, 0);
});

await test('dropped objects lie on the ground, and big strokes are asked for in parts', async () => {
	const settings = { radius: 15, spacing: 1, drop: true, minScale: 1, maxScale: 1 };
	const { painter, executed, requests } = setUp({ settings });
	painter.onMouseDown(at(0, 0));
	painter.onMouseUp();
	await settled();
	assert.equal(executed.length, 1);
	assert.ok(executed[0].commands.length > 60);
	assert.ok(requests.filter(({ name }) => name === 'SurfacePoints').every(({ args }) => args.points.length <= 200));
	assert.ok(requests.length > 3);
	for (const { transform } of executed[0].commands) {
		// The box of the test objects is 3 x 1 x 0.5 with its origin in a corner.
		const matrix = transform.toMatrix();
		const box = new Box3(new Vector3(0, 0, 0), new Vector3(3, 1, 0.5)).applyMatrix4(matrix);
		assert.ok(Math.abs(box.min.y) < 1e-6, 'lowest at ' + box.min.y);
	}
});
