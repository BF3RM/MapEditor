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
		'modules/FocalPoint',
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

done();
