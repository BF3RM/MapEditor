import { signals } from '@/script/modules/Signals';
import { on } from '@/script/modules/VEXT';

export interface OutlinePoint {
	x: number;
	z: number;
}

export interface Outline {
	id: string;
	points: OutlinePoint[];
	// Red, green and blue from 0 to 1.
	color: [number, number, number];
	// The outline is flat at this height. Without it the outline is on the ground.
	height?: number;
	// A second line above the outline at this height, with a post at each corner.
	ceiling?: number;
}

export interface OutlineView {
	outlines: Outline[];
	// The outline whose corners can be moved.
	edited?: string;
	// Called once for each change: at the end of a drag, after a new corner and after a removed one.
	onChange?: (id: string, points: OutlinePoint[]) => void;
	// Called with the corner that Delete removes, from 0, or null.
	onSelect?: (corner: number | null) => void;
	// Set while the author draws a new outline with clicks.
	draw?: {
		color: [number, number, number];
		height?: number;
		onDone: (points: OutlinePoint[]) => void;
		onCancel: () => void;
	};
}

const MOVE_INTERVAL = 30;

/**
 * Shows outlines in the level and lets the author change the corners of one. ext/Client/OutlineEditor.lua draws them and
 * finds what is under the cursor. One panel page at a time shows its outlines.
 */
export class OutlineEditor {
	// The corner that Delete removes, from 0.
	public selected: number | null = null;
	private owner: object | null = null;
	private view: OutlineView = { outlines: [] };
	private isOver = false;
	private isPressed = false;
	private isHidden = true;
	private lastSent = 0;

	constructor() {
		on('OutlineState', ({ over, selected }: { over: boolean; selected?: number }) => {
			this.isOver = over;
			if (this.selected === (selected ?? null)) return;
			this.selected = selected ?? null;
			this.view.onSelect?.(this.selected);
		});
		on('OutlineChanged', ({ id, points }: { id: string; points: OutlinePoint[] }) =>
			this.view.onChange?.(id, points)
		);
		on('OutlineDrawn', ({ points }: { points: OutlinePoint[] }) => this.view.draw?.onDone(points));
		// Delete then removes the object.
		signals.selectedGameObject.connect(() => {
			if (this.selected !== null) window.vext.SendEvent('OutlineDeselect');
		});
	}

	public get isDrawing() {
		return !!this.view.draw;
	}

	/** Shows the outlines of a page. A page calls it again when one of them changes. */
	public show(owner: object, view: OutlineView) {
		this.owner = owner;
		this.view = view;
		const { outlines, edited, draw } = view;
		if (draw) window.editor.terrainBrush.setActive(false);
		window.vext.SendEvent('Outlines', {
			outlines,
			edited,
			draw: draw && { color: draw.color, height: draw.height }
		});
	}

	/** Only the page that shows its outlines can hide them. */
	public hide(owner: object) {
		if (this.owner !== owner) return;
		this.show(owner, { outlines: [] });
		this.owner = null;
		this.isOver = false;
		this.selected = null;
	}

	/** Returns true when a drag of a corner or the drawing owns the mouse. */
	public onMouseMove(event: MouseEvent, overUi: boolean) {
		const { edited, draw } = this.view;
		if (!edited && !draw) return false;
		if (overUi && !this.isPressed) {
			if (!this.isHidden) window.vext.SendEvent('OutlineRay', {});
			this.isHidden = true;
			this.isOver = false;
			return false;
		}
		const now = Date.now();
		if (now - this.lastSent >= MOVE_INTERVAL) this.sendRay(event);
		return this.isPressed || !!draw;
	}

	public get takesPress() {
		return this.isOver || this.isDrawing;
	}

	/** Returns true when the outline took the click. */
	public onMouseDown(event: MouseEvent) {
		if (event.button !== 0 || event.altKey || !this.takesPress) return false;
		this.sendRay(event);
		window.vext.SendEvent('OutlinePress', { down: true });
		this.isPressed = true;
		return true;
	}

	public onMouseUp() {
		if (!this.isPressed) return;
		this.isPressed = false;
		window.vext.SendEvent('OutlinePress', { down: false });
	}

	/** Removes the selected corner. Returns false when there is none. */
	public deleteCorner() {
		if (this.selected === null) return false;
		window.vext.SendEvent('OutlineDelete');
		return true;
	}

	/** Closes the outline that the author draws. */
	public finish() {
		if (this.isDrawing) window.vext.SendEvent('OutlineFinish');
	}

	/** Stops the drawing. Returns false when there is none. */
	public cancel() {
		const { draw } = this.view;
		draw?.onCancel();
		return !!draw;
	}

	private sendRay(event: MouseEvent) {
		const { x, y, z } = window.editor.threeManager.getMouse3D(event);
		window.vext.SendEvent('OutlineRay', { x, y, z });
		this.lastSent = Date.now();
		this.isHidden = false;
	}
}
