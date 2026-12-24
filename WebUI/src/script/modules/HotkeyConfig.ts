import CameraControls from 'camera-controls';
import { Vector3 } from 'three';
import { GIZMO_MODE, KEYCODE } from '../types/Enums';
import { Hotkey, HOTKEY_TYPE } from './Hotkey';
import { signals } from './Signals';
import { toolSettings } from './ToolSettings';
import { stopPlay, weaponPlay } from './WeaponPlay';

// World axes for the quick-rotate hotkeys below.
const AXIS_X = new Vector3(1, 0, 0);
const AXIS_Y = new Vector3(0, 1, 0);

export const HOTKEYS: Hotkey[] = [
	// KeyDown
	new Hotkey(
		KEYCODE.F1,
		false,
		false,
		() => {
			window.vext.SendEvent('DisableEditorMode');
		},
		HOTKEY_TYPE.Down,
		'Disable free camera and take control of your character again.'
	),
	new Hotkey(
		KEYCODE.F1,
		false,
		true,
		() => {
			window.vext.SendEvent('DisableEditorMode');
		},
		HOTKEY_TYPE.Down,
		'During Play: switch between the game and the panels.'
	),
	new Hotkey(KEYCODE.F2, false, false, () => {}, HOTKEY_TYPE.Lua, 'Teleport the player to the camera position.'),
	new Hotkey(
		KEYCODE.KEY_X,
		false,
		false,
		() => {
			editor.threeManager.toggleWorldSpace();
		},
		HOTKEY_TYPE.Down,
		'Switch between world or local space.'
	),
	new Hotkey(
		KEYCODE.KEY_F,
		false,
		false,
		() => {
			editor.threeManager.focus();
		},
		HOTKEY_TYPE.Down,
		'Focus the camera on the selected object.'
	),
	new Hotkey(
		KEYCODE.NUMPAD_1,
		false,
		false,
		() => {
			editor.threeManager.focusFrom(0, 0);
		},
		HOTKEY_TYPE.Down,
		'Look at the selected object from the front.'
	),
	new Hotkey(
		KEYCODE.NUMPAD_3,
		false,
		false,
		() => {
			editor.threeManager.focusFrom(0, 90);
		},
		HOTKEY_TYPE.Down,
		'Look at the selected object from the right.'
	),
	// Straight down has no heading of its own, so the view stops just before it.
	new Hotkey(
		KEYCODE.NUMPAD_7,
		false,
		false,
		() => {
			editor.threeManager.focusFrom(-89.9, 0);
		},
		HOTKEY_TYPE.Down,
		'Look at the selected object from above.'
	),
	new Hotkey(
		KEYCODE.KEY_P,
		false,
		false,
		() => {
			editor.selectionGroup.selectParent();
		},
		HOTKEY_TYPE.Down,
		'Select objects parent.'
	),
	new Hotkey(
		KEYCODE.ALT,
		false,
		false,
		() => {
			editor.threeManager.cameraControls.mouseButtons.left = CameraControls.ACTION.ROTATE;
		},
		HOTKEY_TYPE.Down,
		'Enable camera rotation.'
	),
	new Hotkey(
		KEYCODE.KEY_D,
		true,
		false,
		() => {
			editor.Duplicate();
		},
		HOTKEY_TYPE.Down,
		'Clone selected entity.'
	),
	new Hotkey(
		KEYCODE.KEY_C,
		true,
		false,
		() => {
			editor.Copy();
		},
		HOTKEY_TYPE.Down,
		'Copy selected entity.'
	),
	new Hotkey(
		KEYCODE.KEY_V,
		true,
		false,
		() => {
			editor.Paste();
		},
		HOTKEY_TYPE.Down,
		'Paste saved entity to the selected group.'
	),
	new Hotkey(
		KEYCODE.KEY_X,
		true,
		false,
		() => {
			editor.Cut();
		},
		HOTKEY_TYPE.Down,
		'Cut selected entity.'
	),
	new Hotkey(
		KEYCODE.KEY_S,
		true,
		false,
		() => {
			signals.saveRequested.emit();
		},
		HOTKEY_TYPE.Down,
		'Open up the save window.'
	),
	new Hotkey(
		KEYCODE.DELETE,
		false,
		false,
		() => {
			if (!editor.terrainBrush.deleteSelectedStroke()) {
				editor.DeleteSelected();
			}
		},
		HOTKEY_TYPE.Down,
		'Delete selected entity or terrain stroke.'
	),
	new Hotkey(
		KEYCODE.F5,
		true,
		false,
		() => {
			window.location = (window as any).location;
		},
		HOTKEY_TYPE.Down,
		'Reload the VeniceEditor interface.'
	),
	new Hotkey(
		KEYCODE.ESCAPE,
		false,
		false,
		() => {
			if (weaponPlay.state !== 'off') {
				stopPlay();
				return;
			}
			if (editor.terrainBrush.active) {
				editor.terrainBrush.setActive(false);
				return;
			}
			editor.DeselectAll();
		},
		HOTKEY_TYPE.Down,
		'Clear selection (in terrain mode: leave terrain mode, during Play: stop).'
	),
	// Terrain mode (modules/TerrainBrush.ts). Global (Down) rather than canvas-only so they still
	// work right after a click in the Terrain tab; inputs are excluded by InputControls.
	new Hotkey(
		KEYCODE.KEY_T,
		false,
		false,
		() => {
			editor.terrainBrush.toggle();
		},
		HOTKEY_TYPE.Down,
		'Terrain mode on / off (paint with the left mouse button, Shift inverts raise/lower).'
	),
	new Hotkey(
		KEYCODE.OPEN_BRACKET,
		false,
		false,
		() => {
			if (editor.terrainBrush.active) editor.terrainBrush.scaleRadius(1 / 1.15);
		},
		HOTKEY_TYPE.Down,
		'Terrain mode: smaller brush.'
	),
	new Hotkey(
		KEYCODE.CLOSE_BRACKET,
		false,
		false,
		() => {
			if (editor.terrainBrush.active) editor.terrainBrush.scaleRadius(1.15);
		},
		HOTKEY_TYPE.Down,
		'Terrain mode: bigger brush.'
	),
	new Hotkey(
		KEYCODE.OPEN_BRACKET,
		false,
		true,
		() => {
			if (editor.terrainBrush.active) editor.terrainBrush.scaleStrength(1 / 1.25);
		},
		HOTKEY_TYPE.Down,
		'Terrain mode: weaker brush.'
	),
	new Hotkey(
		KEYCODE.CLOSE_BRACKET,
		false,
		true,
		() => {
			if (editor.terrainBrush.active) editor.terrainBrush.scaleStrength(1.25);
		},
		HOTKEY_TYPE.Down,
		'Terrain mode: stronger brush.'
	),
	...(['raise', 'lower', 'flatten', 'smooth'] as const).map(
		(op, i) =>
			new Hotkey(
				KEYCODE.KEY_1 + i,
				false,
				false,
				() => {
					if (editor.terrainBrush.active) editor.terrainBrush.setOp(op);
				},
				HOTKEY_TYPE.Down,
				'Terrain mode: ' + op + ' brush.'
			)
	),
	new Hotkey(
		KEYCODE.KEY_M,
		true,
		false,
		() => {
			if (editor.threeManager.miniBrushEnabled) {
				editor.threeManager.DisableMiniBrushMode();
			} else {
				editor.threeManager.EnableMiniBrushMode();
			}
		},
		HOTKEY_TYPE.Down,
		'Enable / disable mini brush mode.'
	),
	new Hotkey(
		KEYCODE.KEY_Z,
		true,
		true,
		() => {
			editor.redo();
		},
		HOTKEY_TYPE.Down,
		'Redo.'
	),
	new Hotkey(
		KEYCODE.KEY_Y,
		true,
		false,
		() => {
			editor.redo();
		},
		HOTKEY_TYPE.Down,
		'Redo.'
	),
	new Hotkey(
		KEYCODE.KEY_Z,
		true,
		false,
		() => {
			editor.undo();
		},
		HOTKEY_TYPE.Down,
		'Undo.'
	),
	// KeyUp
	new Hotkey(
		KEYCODE.ALT,
		false,
		false,
		() => {
			editor.threeManager.cameraControls.mouseButtons.left = CameraControls.ACTION.NONE;
		},
		HOTKEY_TYPE.Up,
		''
	),
	new Hotkey(
		KEYCODE.CTRL,
		false,
		false,
		() => {
			editor.threeManager.disableGridSnap();
		},
		HOTKEY_TYPE.Up,
		''
	),
	// CanvasKeyDown
	new Hotkey(
		KEYCODE.KEY_Q,
		false,
		false,
		() => {
			editor.terrainBrush.setActive(false);
			editor.threeManager.setGizmoMode(GIZMO_MODE.select);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Hide gizmos.'
	),
	new Hotkey(
		KEYCODE.KEY_W,
		false,
		false,
		() => {
			editor.threeManager.setGizmoMode(GIZMO_MODE.translate);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Change gizmo mode to translate.'
	),
	new Hotkey(
		KEYCODE.KEY_E,
		false,
		false,
		() => {
			editor.threeManager.setGizmoMode(GIZMO_MODE.rotate);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Change gizmo mode to rotate.'
	),
	new Hotkey(
		KEYCODE.KEY_R,
		false,
		false,
		() => {
			editor.threeManager.setGizmoMode(GIZMO_MODE.scale);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Change gizmo mode to scale.'
	),
	new Hotkey(
		KEYCODE.CTRL,
		false,
		false,
		() => {
			editor.threeManager.enableGridSnap();
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'While moving gizmo to snap to grid.'
	),
	// Quick rotations of the whole selection around the group pivot. The bracket keys
	// are used because Q/W/E/R are already taken by the gizmo modes and the freecam. Repeated
	// presses compose, so 180 / 270 need no bindings of their own. InputControls matches modifiers
	// EXACTLY, so the plain and the Shift variants can't collide.
	new Hotkey(
		KEYCODE.OPEN_BRACKET,
		false,
		false,
		() => {
			// In terrain mode the brackets size the brush instead.
			if (!editor.terrainBrush.active) editor.selectionGroup.rotateBy(AXIS_Y, -toolSettings.turnStep);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Rotate selection -90 degrees (yaw). The menu Tools of the level changes the angle.'
	),
	new Hotkey(
		KEYCODE.CLOSE_BRACKET,
		false,
		false,
		() => {
			// In terrain mode the brackets size the brush instead.
			if (!editor.terrainBrush.active) editor.selectionGroup.rotateBy(AXIS_Y, toolSettings.turnStep);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Rotate selection +90 degrees (yaw). The menu Tools of the level changes the angle.'
	),
	new Hotkey(
		KEYCODE.OPEN_BRACKET,
		false,
		true,
		() => {
			// In terrain mode the brackets size the brush instead.
			if (!editor.terrainBrush.active) editor.selectionGroup.rotateBy(AXIS_X, -toolSettings.turnStep);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Rotate selection -90 degrees (pitch). The menu Tools of the level changes the angle.'
	),
	new Hotkey(
		KEYCODE.CLOSE_BRACKET,
		false,
		true,
		() => {
			// In terrain mode the brackets size the brush instead.
			if (!editor.terrainBrush.active) editor.selectionGroup.rotateBy(AXIS_X, toolSettings.turnStep);
		},
		HOTKEY_TYPE.CanvasOnlyDown,
		'Rotate selection +90 degrees (pitch). The menu Tools of the level changes the angle.'
	),
	// Freecam
	new Hotkey(KEYCODE.KEY_W, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move forward.'),
	new Hotkey(KEYCODE.KEY_A, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move left.'),
	new Hotkey(KEYCODE.KEY_S, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move backward.'),
	new Hotkey(KEYCODE.KEY_D, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move right.'),
	new Hotkey(KEYCODE.KEY_Q, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move down.'),
	new Hotkey(KEYCODE.KEY_E, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Move up.'),
	new Hotkey(KEYCODE.SHIFT, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Makes the camera move faster.'),
	new Hotkey(KEYCODE.PAGE_DOWN, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Change the camera rotation speed.'),
	new Hotkey(KEYCODE.PAGE_UP, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Change the camera rotation speed.'),
	new Hotkey(KEYCODE.UP_ARROW, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Change the camera FOV.'),
	new Hotkey(KEYCODE.DOWN_ARROW, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Change the camera FOV.'),
	new Hotkey(KEYCODE.SCROLL_WHEEL, false, false, () => {}, HOTKEY_TYPE.Freecam, 'Change the camera speed.')
];
