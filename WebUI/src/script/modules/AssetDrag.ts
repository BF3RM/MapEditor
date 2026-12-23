import { SetScreenToWorldTransformMessage } from '@/script/messages/SetScreenToWorldTransformMessage';
import { InputControls } from '@/script/modules/InputControls';
import { LogError } from '@/script/modules/Logger';
import { Blueprint } from '@/script/types/Blueprint';
import { Vec3 } from '@/script/types/primitives/Vec3';

// Mouse travel (px) that turns a press on a library item into a drag.
const DRAG_THRESHOLD = 5;
// Time between two rays while dragging, and how long to wait for one that gets no answer.
const RAY_INTERVAL_MS = 50;
const RAY_TIMEOUT_MS = 1000;

/**
 * Dragging a blueprint from the asset library to a place in the world. While dragging, a label
 * follows the cursor and the ext marks the point under it (its physics ray, so the real surface).
 * The object is spawned once, on release. Release over the UI, or Escape, cancels.
 *
 * Built on plain mouse events: HTML drag events do not work in the WebUI.
 */
export class AssetDrag {
	private blueprint: Blueprint | null = null;
	private pressed: HTMLElement | null = null;
	private onClick: () => void = () => {};
	private startX = 0;
	private startY = 0;
	private dragging = false;
	private label: HTMLElement | null = null;
	private lastMove: MouseEvent | null = null;
	private rayTimer = 0;
	private rayId = 0;
	private position: Vec3 | null = null;
	// A released drag that waits for the ray of the release point.
	private drop: { id: number; blueprint: Blueprint; timer: number } | null = null;

	public get active(): boolean {
		return this.dragging;
	}

	/** Mouse went down on `element`, the library item of `blueprint`. A plain click calls `onClick`. */
	public press(e: MouseEvent, element: HTMLElement, blueprint: Blueprint, onClick: () => void) {
		this.finish();
		this.blueprint = blueprint;
		this.pressed = element;
		this.onClick = onClick;
		this.startX = e.clientX;
		this.startY = e.clientY;
		// Without this a browser starts its own drag of the icon. It also keeps the focus where it
		// was, so take it off the search box by hand.
		e.preventDefault();
		const focused = document.activeElement as HTMLElement | null;
		if (focused && focused !== document.body) {
			focused.blur();
		}
		window.addEventListener('mousemove', this.onMouseMove, true);
		window.addEventListener('mouseup', this.onMouseUp, true);
		window.addEventListener('keydown', this.onKeyDown, true);
	}

	/** Answer to a ray (VEXT.SetScreenToWorldPosition). */
	public onRayPosition(position: Vec3, id?: number) {
		if (this.drop) {
			if (id === this.drop.id) {
				this.spawnDrop(position);
			}
			return;
		}
		if (this.dragging && this.lastMove && !editor.threeManager.isOverUi(this.lastMove)) {
			this.position = position;
			window.vext.SendEvent('SetDropMarker', [position.x, position.y, position.z]);
		}
	}

	private onMouseMove = (e: MouseEvent) => {
		// Gameface can lose the mouseup: no button down means it was released.
		if (e.buttons === 0) {
			this.onMouseUp(e);
			return;
		}
		if (!this.dragging) {
			if (Math.abs(e.clientX - this.startX) + Math.abs(e.clientY - this.startY) <= DRAG_THRESHOLD) {
				return;
			}
			this.dragging = true;
			editor.editorCore.unhighlight();
			this.label = this.createLabel();
		}
		// Nothing else reacts to the mouse during the drag.
		e.stopPropagation();
		this.lastMove = e;
		const overUi = editor.threeManager.isOverUi(e);
		if (this.label) {
			this.label.style.left = e.clientX + 14 + 'px';
			this.label.style.top = e.clientY + 14 + 'px';
			this.label.style.opacity = overUi ? '0.5' : '1';
		}
		if (overUi) {
			this.clearMarker();
		} else if (!this.rayTimer) {
			// The first move sends at once, the ones after it at most every RAY_INTERVAL_MS.
			this.sendRay(e);
			this.rayTimer = window.setTimeout(this.onRayTimer, RAY_INTERVAL_MS, e);
		}
	};

	private onRayTimer = (sent: MouseEvent) => {
		this.rayTimer = 0;
		const e = this.lastMove;
		if (this.dragging && e && e !== sent && !editor.threeManager.isOverUi(e)) {
			this.sendRay(e);
			this.rayTimer = window.setTimeout(this.onRayTimer, RAY_INTERVAL_MS, e);
		}
	};

	private onMouseUp = (e: MouseEvent) => {
		// `button` says nothing on a mousemove that stands in for a lost mouseup.
		if (e.type === 'mouseup' && e.button !== 0) {
			return;
		}
		const { blueprint, dragging, pressed, onClick, position: last } = this;
		const onItem = pressed !== null && pressed.contains(e.target as Node);
		this.finish();
		if (!blueprint) {
			return;
		}
		if (!dragging || onItem) {
			onClick();
			return;
		}
		e.stopPropagation();
		if (editor.threeManager.isOverUi(e)) {
			return;
		}
		const id = this.sendRay(e);
		this.drop = {
			id,
			blueprint,
			timer: window.setTimeout(() => {
				if (last) {
					this.spawnDrop(last);
				} else {
					this.drop = null;
					LogError('Could not place ' + blueprint.name + ': no position under the cursor');
				}
			}, RAY_TIMEOUT_MS)
		};
	};

	private onKeyDown = (e: KeyboardEvent) => {
		if (this.dragging && (e.key === 'Escape' || e.code === 'Escape')) {
			e.preventDefault();
			e.stopPropagation();
			this.finish();
		}
	};

	private sendRay(e: MouseEvent): number {
		const direction = editor.threeManager.getMouse3D(e);
		window.vext.SendMessage(
			new SetScreenToWorldTransformMessage(
				new Vec3(direction.x, direction.y, direction.z),
				InputControls.getMousePos(e),
				Vec3.Zero,
				++this.rayId
			)
		);
		return this.rayId;
	}

	private spawnDrop(position: Vec3) {
		if (!this.drop) {
			return;
		}
		const { blueprint, timer } = this.drop;
		clearTimeout(timer);
		this.drop = null;
		const transform = editor.editorCore.getRaycastTransform();
		transform.trans = position;
		editor.SpawnBlueprint(blueprint, transform);
	}

	private clearMarker() {
		if (this.position) {
			this.position = null;
			window.vext.SendEvent('SetDropMarker', []);
		}
	}

	// Ends the press or the drag; whatever was being dragged is not placed.
	private finish() {
		window.removeEventListener('mousemove', this.onMouseMove, true);
		window.removeEventListener('mouseup', this.onMouseUp, true);
		window.removeEventListener('keydown', this.onKeyDown, true);
		this.clearMarker();
		clearTimeout(this.rayTimer);
		this.rayTimer = 0;
		if (this.label) {
			this.label.remove();
			this.label = null;
		}
		this.dragging = false;
		this.blueprint = null;
		this.pressed = null;
		this.lastMove = null;
	}

	private createLabel(): HTMLElement {
		const label = document.createElement('div');
		label.className = 'asset-drag-label';
		label.textContent = this.blueprint ? this.blueprint.name.split('/').pop() || '' : '';
		label.style.cssText =
			'position:absolute;z-index:10000;pointer-events:none;padding:4px 8px;border-radius:3px;' +
			'background:#292e3c;color:#dfe6ee;font-size:12px;white-space:nowrap;';
		document.body.appendChild(label);
		return label;
	}
}
