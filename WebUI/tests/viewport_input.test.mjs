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
	isConnected: true,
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

// ---- Keys ----

test('W, E and R choose the gizmo and [ turns the selection, wherever the focus is in the level', () => {
	const { manager, press, group } = setup();
	press(KEYCODE.KEY_E);
	assert.equal(manager.gizmoMode, GIZMO_MODE.rotate);
	press(KEYCODE.KEY_W, { target: element('dock-tool') }); // the Outliner, for example
	assert.equal(manager.gizmoMode, GIZMO_MODE.translate);
	press(KEYCODE.OPEN_BRACKET);
	press(KEYCODE.OPEN_BRACKET);
	assert.equal(group.rotated, 2);
});

test('a hotkey needs its modifiers', () => {
	const { manager, editor, press } = setup();
	press(KEYCODE.KEY_E, { ctrlKey: true });
	assert.equal(manager.gizmoMode, GIZMO_MODE.translate);
	press(KEYCODE.KEY_Z, { ctrlKey: true });
	assert.equal(editor.undone, 1);
});

test('keys in a document do not reach the level, other hotkeys do', () => {
	const { manager, editor, group, press, mouse } = setup();
	const target = element('dock-document');
	press(KEYCODE.KEY_E, { target });
	press(KEYCODE.OPEN_BRACKET, { target });
	assert.equal(manager.gizmoMode, GIZMO_MODE.translate);
	assert.equal(group.rotated, 0);
	press(KEYCODE.KEY_Z, { target, ctrlKey: true });
	assert.equal(editor.undone, 1);
	// A click on a part that takes no focus leaves the focus on the body.
	window.emit('mousedown', { target });
	press(KEYCODE.OPEN_BRACKET);
	assert.equal(group.rotated, 0);
	window.emit('mousedown', { target: element('fx-main') });
	press(KEYCODE.OPEN_BRACKET);
	assert.equal(group.rotated, 1);
	// The click closed the document.
	window.emit('mousedown', { target: { ...target, isConnected: false } });
	press(KEYCODE.OPEN_BRACKET);
	assert.equal(group.rotated, 2);
	mouse('mouseup', 0, 0);
});

test('a held key runs once in the level, and Ctrl+Z repeats', () => {
	const { editor, group, key } = setup();
	key('keydown', KEYCODE.OPEN_BRACKET);
	key('keydown', KEYCODE.OPEN_BRACKET);
	key('keydown', KEYCODE.OPEN_BRACKET, { repeat: true });
	assert.equal(group.rotated, 1);
	key('keydown', KEYCODE.KEY_Z, { ctrlKey: true });
	key('keydown', KEYCODE.KEY_Z, { ctrlKey: true, repeat: true });
	assert.equal(editor.undone, 2);
});

test('a key held since the flight does not change the gizmo', () => {
	const { manager, key, press } = setup();
	manager.setGizmoMode(GIZMO_MODE.scale);
	key('keydown', KEYCODE.KEY_E, { repeat: true });
	assert.equal(manager.gizmoMode, GIZMO_MODE.scale);
	key('keyup', KEYCODE.KEY_E);
	manager.mouseEnabled('W');
	key('keydown', KEYCODE.KEY_W); // an engine without `repeat`
	assert.equal(manager.gizmoMode, GIZMO_MODE.scale);
	key('keyup', KEYCODE.KEY_W);
	press(KEYCODE.KEY_W);
	assert.equal(manager.gizmoMode, GIZMO_MODE.translate);
});

test('a key released during the flight works again', () => {
	const { manager, key, press } = setup();
	key('keydown', KEYCODE.KEY_W);
	manager.mouseEnabled('');
	manager.setGizmoMode(GIZMO_MODE.scale);
	press(KEYCODE.KEY_W);
	assert.equal(manager.gizmoMode, GIZMO_MODE.translate);
});

done();
