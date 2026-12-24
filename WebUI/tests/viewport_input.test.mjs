// Mouse and keys in the level, with the real THREEManager and InputControls as they run in the game (without WebGL).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { pageLoader, runner, Target } from './page.mjs';

const THREE = createRequire(import.meta.url)('three');
const { test, done } = runner();

const load = pageLoader(
	[
		'modules/THREEManager',
		'modules/InputControls',
		'modules/Hotkey',
		'modules/HotkeyConfig',
		'modules/GizmoHandles',
		'types/Enums',
		'types/primitives/Vec2'
	],
	{
		'@/script/modules/DesktopWindows': { desktopWindows: { width: 1000, height: 1000 } },
		'@/script/modules/LevelView': { levelView: { left: -1, right: 1, bottom: -1, top: 1 } },
		'@/script/types/primitives/LinearTransform': { LinearTransform: class { setFromMatrix = () => this; } },
		'modules/AssetPreview': { renderTarget: {} },
		'camera-controls': { default: { ACTION: {} } },
		'@/script/modules/Graph': { keyName: (e) => String.fromCharCode(e.which).toLowerCase() }
	}
);
const { THREEManager } = load('modules/THREEManager');
const { GIZMO_MODE, KEYCODE } = load('types/Enums');
console.warn = () => {}; // no WebGL here, as in the game

const element = (panelClass = '') => ({
	tagName: 'DIV',
	className: panelClass,
	parentElement: null,
	focus() {},
	blur() {},
	closest: (selector) => (panelClass && selector === '.' + panelClass ? {} : null)
});

function setup(position = [0, 0, 0]) {
	const page = new Target();
	const keyboard = new Target();
	const events = [];
	const canvas = Object.assign(new Target(), { style: {}, focus() {}, setAttribute() {} });
	globalThis.window = Object.assign(keyboard, {
		vext: { SendEvent: (name, value) => events.push([name, value]) },
		Log() {}
	});
	globalThis.document = Object.assign(page, { createElement: () => canvas, body: element(), activeElement: null });
	const object = new THREE.Object3D();
	object.position.set(...position);
	const group = Object.assign(new THREE.Object3D(), {
		selectedGameObjects: [object],
		rotated: 0,
		rotateBy() {
			this.rotated++;
		},
		setPosition(x, y, z) {
			this.position.set(x, y, z);
		},
		onClientOnlyMove() {},
		onClientOnlyMoveEnd() {
			events.push(['moved']);
		}
	});
	group.position.copy(object.position);
	const terrainBrush = { active: false, setActive() {}, onMouseUp() {}, scaleRadius() {} };
	const editor = (globalThis.editor = { selectionGroup: group, terrainBrush, editorCore: { unhighlight() {} } });
	editor.undone = 0;
	editor.undo = () => editor.undone++;
	const manager = (editor.threeManager = new THREEManager(false));
	manager.setFov(90);
	manager.camera.position.set(0, 0, 10);
	manager.camera.updateMatrixWorld();
	manager.pushGizmoCenter();
	events.length = 0;

	const mouse = (type, x, y, more = {}) =>
		page.emit(type, {
			clientX: x,
			clientY: y,
			button: 0,
			buttons: type === 'mouseup' ? 0 : 1,
			target: element('fx-main'),
			preventDefault() {},
			...more
		});
	const key = (type, which, more = {}) => {
		const event = { which, target: document.body, preventDefault() {}, ctrlKey: false, shiftKey: false, ...more };
		window.emit(type, event);
	};
	const press = (which, more) => (key('keydown', which, more), key('keyup', which, more));
	const picks = () => events.filter(([name]) => name === 'NativePick').length;
	return { manager, group, object, editor, events, mouse, key, press, picks };
}

// ---- Ctrl on the gizmo ----

const ctrlKey = true;

test('Ctrl+click on the gizmo adds the object under the mouse', () => {
	const { manager, mouse, picks, events } = setup();
	mouse('mousedown', 500, 500, { ctrlKey });
	mouse('mousemove', 502, 500, { ctrlKey });
	mouse('mouseup', 502, 500, { ctrlKey });
	assert.equal(picks(), 1);
	assert.equal(manager.pendingPickMulti, true);
	assert.ok(!events.some(([name]) => name === 'controlStart'));
});

test('Ctrl+drag on the gizmo moves in steps, from where the mouse went down', () => {
	const { manager, group, mouse, picks, events } = setup();
	const x = 500 + 0.4 * manager.gizmoWorldScale(group.position) * 50; // on the X axis, 50 px a metre
	assert.equal(manager.gizmoHandleAt({ clientX: x, clientY: 500 }), 'X');
	mouse('mousedown', x, 500, { ctrlKey });
	mouse('mousemove', x + 60, 500, { ctrlKey });
	assert.deepEqual(group.position.toArray(), [1, 0, 0]); // 1.2 m
	mouse('mouseup', x + 60, 500, { ctrlKey });
	assert.equal(picks(), 0);
	assert.ok(events.some(([name]) => name === 'moved'));
});

test('without Ctrl a gizmo drag starts at once', () => {
	const { manager, mouse, picks } = setup();
	mouse('mousedown', 500, 500);
	assert.equal(manager.isGizmoDragging, true);
	mouse('mouseup', 500, 500);
	assert.equal(manager.isGizmoDragging, false);
	assert.equal(picks(), 0);
});

test('Ctrl+drag next to the gizmo still moves along X', () => {
	const { manager, group, mouse } = setup();
	mouse('mousedown', 100, 100, { ctrlKey });
	mouse('mousemove', 150, 100, { ctrlKey });
	assert.equal(manager.isGizmoDragging, false);
	assert.ok(group.position.x > 0);
	mouse('mouseup', 150, 100, { ctrlKey });
});

// ---- Alt + mouse ----

const altKey = true;
const screenOf = (manager, point) => point.clone().project(manager.camera);
const heading = (manager) => manager.camera.getWorldDirection(new THREE.Vector3());

function orbit({ mouse }, dx, dy = 0, more = {}) {
	mouse('mousedown', 300, 300, { altKey, ...more });
	mouse('mousemove', 300 + dx, 300 + dy, { altKey, ...more, buttons: more.button || 1 });
	mouse('mouseup', 300 + dx, 300 + dy, { altKey, ...more });
}

test('Alt+LMB orbits a selection that is not in the middle, without a jump', () => {
	const page = setup([4, 1, 0]);
	const { manager, object } = page;
	const before = heading(manager);
	const place = screenOf(manager, object.position);
	const distance = manager.camera.position.distanceTo(object.position);
	orbit(page, 1);
	assert.ok(heading(manager).angleTo(before) < 0.02, 'the view turned by ' + heading(manager).angleTo(before));
	orbit(page, 80, 30);
	assert.ok(heading(manager).angleTo(before) > 0.5);
	assert.ok(Math.abs(manager.camera.position.distanceTo(object.position) - distance) < 1e-6);
	assert.ok(screenOf(manager, object.position).distanceTo(place) < 1e-6, 'it stays at its place on the screen');
	assert.ok(Math.abs(new THREE.Vector3(1, 0, 0).applyQuaternion(manager.camera.quaternion).y) < 1e-9, 'no roll');
});

test('Alt+LMB turns to a selection out of view, and orbits it', () => {
	const page = setup([0, 0, 30]); // behind the camera
	const { manager, object } = page;
	orbit(page, 1);
	assert.ok(heading(manager).angleTo(object.position.clone().sub(manager.camera.position)) < 1e-6);
	assert.ok(Math.abs(manager.camera.position.distanceTo(object.position) - 20) < 1e-6);
});

test('Alt+RMB zooms to a selection that is not in the middle, without a turn', () => {
	const page = setup([4, 1, 0]);
	const { manager, object } = page;
	const before = heading(manager);
	const place = screenOf(manager, object.position);
	const distance = manager.camera.position.distanceTo(object.position);
	orbit(page, 50, 0, { button: 2 });
	assert.ok(heading(manager).angleTo(before) < 1e-6);
	assert.ok(Math.abs(manager.camera.position.distanceTo(object.position) - distance * 0.8) < 1e-6);
	assert.ok(Math.abs(screenOf(manager, object.position).x - place.x) < 1e-6);
});

test('the focal point follows another selection and a moved selection', () => {
	const page = setup();
	const { manager, group } = page;
	manager.focus();
	const other = new THREE.Object3D();
	for (const z of [-90, -60]) {
		other.position.set(0, 0, z); // straight ahead, so the old point is in view too
		group.selectedGameObjects = [other];
		const distance = manager.camera.position.distanceTo(other.position);
		orbit(page, 40);
		assert.ok(Math.abs(manager.camera.position.distanceTo(other.position) - distance) < 1e-6);
		manager.camera.position.set(0, 0, 10);
		manager.camera.quaternion.identity();
		manager.camera.updateMatrixWorld();
	}
});

test('without a selection the zoom does not get stuck', () => {
	const page = setup();
	page.group.selectedGameObjects = [];
	orbit(page, 400, 0, { button: 2 });
	const { z } = page.manager.camera.position;
	orbit(page, 100, 0, { button: 2 });
	assert.ok(z - page.manager.camera.position.z > 3);
});

done();
