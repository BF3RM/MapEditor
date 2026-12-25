import CameraControls from 'camera-controls';
import { Vec2 } from '@/script/types/primitives/Vec2';
import { GIZMO_MODE, KEYCODE, MOUSE_BUTTONS } from '@/script/types/Enums';
import { TeleportMouseMessage } from '@/script/messages/TeleportMouseMessage';
import { signals } from '@/script/modules/Signals';
import { Hotkey, HOTKEY_TYPE } from './Hotkey';
import { HOTKEYS } from './HotkeyConfig';
import { desktopWindows } from '@/script/modules/DesktopWindows';

export class InputControls {
	public keys: boolean[] = [];
	private lastPressed: HTMLElement | null = null;

	constructor(element: HTMLCanvasElement) {
		// Keys on the window, not the canvas: in game the canvas is a stub that never has the focus.
		window.addEventListener('keydown', this.onKeyDown.bind(this));
		window.addEventListener('keyup', this.onKeyUp.bind(this));
		window.addEventListener('mousedown', (e) => (this.lastPressed = e.target as HTMLElement), true);
		window.addEventListener('mousemove', this.onMouseMove.bind(this));
		element.addEventListener('mousemove', this.onCanvasMouseMove.bind(this));
		element.addEventListener('mouseup', this.onMouseUp.bind(this));
		element.addEventListener('mousedown', this.onMouseDown.bind(this));
	}

	public static getMousePos(e: MouseEvent): Vec2 {
		const mousePos = new Vec2();
		mousePos.x = (e.clientX / desktopWindows.width) * 2 - 1;
		mousePos.y = -(e.clientY / desktopWindows.height) * 2 + 1;
		return mousePos;
	}

	onMouseDown(e: MouseEvent) {
		let selectionEnabled = false;
		let multiSelection = false;

		switch (e.buttons) {
			case MOUSE_BUTTONS.LEFT_CLICK:
				if (e.shiftKey) {
					// Box selection
					editor.threeManager.selectionWrapper.initBoxSelection(e);
					return;
				}
				selectionEnabled = !e.altKey; // Alt key is used for rotating camera
				multiSelection = e.ctrlKey;
				break;
			case MOUSE_BUTTONS.MIDDLE_CLICK:
				break;
			case MOUSE_BUTTONS.RIGHT_CLICK:
				editor.threeManager.enableFreecamMovement();
				break;
			default:
				// alert('You have a strange Mouse!');
				break;
		}

		editor.threeManager.onMouseDown(selectionEnabled, multiSelection, InputControls.getMousePos(e));
	}

	onMouseUp(e: MouseEvent) {
		const scope = this;
		if (e.button === 0) {
			editor.threeManager.enableCameraControls();
		}
	}

	prevX = 0;
	prevY = 0;

	public movementX = 0;
	public movementY = 0;
	// Mouse is teleporting to the other side
	isTeleporting = false;

	onMouseMove(e: MouseEvent) {
		if (!this.isTeleporting) {
			this.movementX = this.prevX ? e.screenX - this.prevX : 0;
			this.movementY = this.prevY ? e.screenY - this.prevY : 0;
			this.prevX = e.screenX;
			this.prevY = e.screenY;
		}
	}

	public TeleportMouse(e: MouseEvent, direction: string) {
		const message = new TeleportMouseMessage(new Vec2(e.clientX, e.clientY), direction);
		if (direction === 'right') {
			this.prevX = e.screenX - 5;
			this.movementX = 0;
		}
		if (direction === 'left') {
			this.prevX = 5;
			this.movementX = 0;
		}
		this.isTeleporting = true;
		setTimeout(() => {
			this.isTeleporting = false;
		}, 1);
		window.vext.SendMessage(message);
	}

	onCanvasMouseMove(e: MouseEvent) {
		if (e.buttons === 0) {
			editor.threeManager.highlight(InputControls.getMousePos(e));
		}
	}

	onKeyUp(e: KeyboardEvent) {
		this.keys[e.which] = false;
		this.runHotkey(e, HOTKEY_TYPE.Up);
	}

	onKeyDown(e: KeyboardEvent) {
		const element = e.target as HTMLElement;
		if (
			element &&
			element.tagName &&
			(element.tagName.toUpperCase() === 'INPUT' || element.tagName.toUpperCase() === 'TEXTAREA')
		) {
			return;
		}

		const isHeld = e.repeat || this.keys[e.which];
		this.keys[e.which] = true;
		this.runHotkey(e, HOTKEY_TYPE.Down);
		// A key held since a flight of the camera repeats into the page after it.
		if (!isHeld && !this.isInDocument(element)) this.runHotkey(e, HOTKEY_TYPE.ViewportDown);
	}

	// A weapon, a blueprint or another document has its own keys, and the level behind it must not change. A click
	// on a part of it that takes no focus leaves the focus on the body.
	private isInDocument(focused: HTMLElement) {
		const element = focused === document.body ? this.lastPressed : focused;
		// The click can have removed what it hit, for example a row of the document that is closed since.
		return !!element && element.isConnected !== false && !!element.closest?.('.dock-document');
	}

	/** The page saw no keys during a flight of the camera. `letters` are the keys that are down after it. */
	public setHeldKeys(letters: string) {
		this.keys = [];
		for (const letter of letters) this.keys[letter.charCodeAt(0)] = true;
	}

	// Runs the first hotkey of this type that matches the event. The modifiers have to match EXACTLY, so a
	// bare X (toggle world space) does not run on Ctrl+X (cut). A modifier pressed as the key itself says
	// nothing: ctrlKey is already true in the keydown of Ctrl.
	private runHotkey(e: KeyboardEvent, type: HOTKEY_TYPE) {
		const hotkey = HOTKEYS.find(
			(h: Hotkey) =>
				h.type === type &&
				h.key === e.which &&
				(h.key === KEYCODE.CTRL || h.needsCtrl === e.ctrlKey) &&
				(h.key === KEYCODE.SHIFT || h.needsShift === e.shiftKey)
		);
		if (hotkey) hotkey.callback();
	}

	public IsKeyDown(keycode: KEYCODE): boolean {
		if (typeof keycode === 'string') {
			return false;
		}
		return this.keys[keycode] === true; // Can also be undefined
	}
}
