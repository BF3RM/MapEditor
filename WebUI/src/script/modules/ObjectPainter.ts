import { Vector3 } from 'three';
import BulkCommand from '@/script/commands/BulkCommand';
import { isFree, pickWeighted, Point, pointsInCircle, Pose, poseOn, strokeSteps } from '@/script/modules/PlacementMath';
import { signals } from '@/script/modules/Signals';
import { getFilename } from '@/script/modules/Utils';
import { GameObject } from '@/script/types/GameObject';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';

/** The most objects of one stroke, and so of one step of the History. */
export const MAX_OBJECTS = 200;
const MAX_RADIUS = 50;
const MIN_SPACING = 0.1;
const STORAGE_KEY = 'objectPainter';

/** What the painter picks from. */
export interface PaintEntry {
	name: string;
	weight: number;
	data: GameObjectTransferData;
}

interface Surface {
	position: Point;
	normal: Point;
}

interface Placement extends Pose {
	entry: PaintEntry;
}

/** The defaults are those of the mini brush: one object for a click, turned, a little askew and of another size. */
const DEFAULTS = {
	radius: 0,
	spacing: 1,
	turn: 180,
	tilt: 5,
	minScale: 0.75,
	maxScale: 1.25,
	align: false,
	offset: 0
};
export type PainterSettings = typeof DEFAULTS;

/** The next point for the brush: the direction from the camera, and whether the button is down. */
interface Target {
	direction: Point;
	paint: boolean;
}

/**
 * Paints objects of a list onto whatever is under the pointer. While the button is down there are only marks, which
 * the game draws for this author (ext/Client/PlacementTools.lua). The release places all objects as one command.
 */
export class ObjectPainter {
	public active = false;
	public entries: PaintEntry[] = [];
	public settings: PainterSettings = { ...DEFAULTS };

	private painting = false;
	private released = false;
	private busy = false;
	private next: Target | null = null;
	private hit: Surface | null = null;
	private lastCenter: Point | null = null;
	private placements: Placement[] = [];
	private taken: Point[] = [];

	constructor() {
		try {
			this.update(JSON.parse(localStorage.getItem(STORAGE_KEY) || '{}'));
		} catch (e) {
			// The storage only spares the author to set it again.
		}
		signals.terrainBrushChanged.connect((change) => {
			if (change.active) this.setActive(false);
		});
		// The objects of one level are not in the next one.
		signals.levelLoaded.connect(() => {
			this.entries = [];
			this.setActive(false);
		});
	}

	public setActive(active: boolean) {
		if (active === this.active) return;
		this.active = active;
		this.cancel();

		if (active) {
			window.editor.terrainBrush.setActive(false);
			window.editor.editorCore.unhighlight();
			if (!this.entries.length) this.addSelected();
		}
		signals.objectPainterChanged.emit();
	}

	public toggle() {
		this.setActive(!this.active);
	}

	public update(change: Partial<PainterSettings>) {
		const settings: any = { ...this.settings };
		for (const [key, value] of Object.entries(change)) {
			if (
				typeof value === typeof (DEFAULTS as any)[key] &&
				(typeof value !== 'number' || Number.isFinite(value))
			) {
				settings[key] = value;
			}
		}
		const clamp = (value: number, min: number, max: number) => Math.max(min, Math.min(max, value));
		settings.radius = clamp(settings.radius, 0, MAX_RADIUS);
		settings.spacing = clamp(settings.spacing, MIN_SPACING, 100);
		settings.turn = clamp(settings.turn, 0, 180);
		settings.tilt = clamp(settings.tilt, 0, 90);
		settings.minScale = clamp(settings.minScale, 0.01, 100);
		settings.maxScale = clamp(settings.maxScale, settings.minScale, 100);
		this.settings = settings;

		try {
			localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
		} catch (e) {
			// As above.
		}
		if (this.active) this.showBrush();
		signals.objectPainterChanged.emit();
	}

	/** One notch of [ and ]. */
	public changeRadius(direction: 1 | -1) {
		const { radius } = this.settings;
		if (direction > 0) this.update({ radius: Math.max(0.5, radius * 1.15) });
		else this.update({ radius: radius <= 0.5 ? 0 : radius / 1.15 });
	}

	public addSelected() {
		for (const gameObject of window.editor.selectionGroup.selectedGameObjects) {
			const data = gameObject.getSpawnData();
			// The original and its parent can be gone when the author paints.
			data.parentData = GameObjectParentData.GetRootParentData();
			this.entries.push({ name: getFilename(data.name), weight: 1, data });
		}
		signals.objectPainterChanged.emit();
	}

	public remove(entry: PaintEntry) {
		this.entries = this.entries.filter((other) => other !== entry);
		signals.objectPainterChanged.emit();
	}

	public setWeight(entry: PaintEntry, weight: number) {
		entry.weight = Number.isFinite(weight) ? Math.max(0, weight) : 0;
		signals.objectPainterChanged.emit();
	}

	// THREEManager sends the mouse of the level here while the painter is on.

	public onMouseMove(e: MouseEvent, overUi: boolean) {
		// The rest of a finished stroke comes first.
		if (this.released) return;

		if (overUi && !this.painting) {
			this.next = null;
			this.hit = null;
			this.showBrush();
			return;
		}
		this.goTo(e, this.painting);
	}

	/** True when the painter takes the press. */
	public onMouseDown(e: MouseEvent): boolean {
		if (e.button !== 0 || e.altKey || e.ctrlKey) return false;
		if (this.painting || !this.entries.some(({ weight }) => weight > 0)) return true;

		this.painting = true;
		this.taken = this.paintedBefore();
		this.goTo(e, true);
		return true;
	}

	public onMouseUp() {
		if (!this.painting) return;
		this.released = true;
		if (!this.busy) this.finish();
	}

	private goTo(e: MouseEvent, paint: boolean) {
		const { x, y, z } = window.editor.threeManager.getMouse3D(e);
		this.next = { direction: { x, y, z }, paint };
		this.follow();
	}

	/** Asks the game about one point at a time, and skips those that the pointer has left again by then. */
	private async follow() {
		if (this.busy) return;
		this.busy = true;

		try {
			while (this.next) {
				const { direction, paint } = this.next;
				this.next = null;
				const { position, normal } = await window.vext.request('LevelPoint', { direction });
				if (!this.active) break;

				// Without a normal there is nothing under the pointer.
				this.hit = position && normal ? { position, normal } : null;
				const added = paint && this.painting && this.hit ? await this.paintAt(this.hit) : [];
				if (!this.active) break;
				this.showBrush(added);
			}
		} catch (e) {
			window.LogError('The object painter got no answer: ' + (e as Error).message);
		}
		this.busy = false;
		if (this.released) this.finish();
	}

	private async paintAt(hit: Surface): Promise<Placement[]> {
		const { radius, spacing } = this.settings;
		const step = Math.max(radius / 2, spacing);
		const centers = this.lastCenter ? strokeSteps(this.lastCenter, hit.position, step) : [hit.position];
		if (!centers.length) return [];
		this.lastCenter = centers[centers.length - 1];

		const room = MAX_OBJECTS - this.placements.length;
		let points: Point[] = [];
		for (const center of centers) {
			const taken = this.taken.concat(points);
			const more = radius
				? pointsInCircle(center, hit.normal, radius, spacing, taken, room - points.length, Math.random)
				: [center].filter((point) => points.length < room && isFree(point, taken, spacing));
			points = points.concat(more);
		}

		const added: Placement[] = [];
		const surfaces = await this.surfacesAt(points, hit.normal, Math.max(radius, 2));
		// The author can have closed the painter by now.
		if (!this.painting) return [];

		for (const surface of surfaces) {
			// On a slope two points can be closer to each other than they were on the circle.
			if (!surface || !isFree(surface.position, this.taken, spacing)) continue;
			const entry =
				this.entries[
					pickWeighted(
						this.entries.map(({ weight }) => weight),
						Math.random
					)
				];
			if (!entry) break;

			const pose = poseOn(surface.position, surface.normal, this.settings, Math.random);
			added.push({ ...pose, entry });
			this.taken.push(surface.position);
		}
		this.placements.push(...added);
		return added;
	}

	/** The surfaces at these points, seen from reach metres above them. */
	private async surfacesAt(points: Point[], up: Point, reach: number): Promise<(Surface | false)[]> {
		if (!points.length) return [];
		const { surfaces } = await window.vext.request('SurfacePoints', { points, up, reach });
		return surfaces;
	}

	/** Where objects of the list stand already, so a second stroke does not put more into them. */
	private paintedBefore(): Point[] {
		const blueprints = new Set(this.entries.map(({ data }) => data.blueprintCtrRef.instanceGuid.toString()));
		return window.editor.gameObjects
			.values()
			.filter((gameObject: GameObject) => blueprints.has(gameObject.blueprintCtrRef.instanceGuid.toString()))
			.map((gameObject: GameObject) => gameObject.getWorldPosition(new Vector3()));
	}

	private finish() {
		const { placements } = this;
		this.cancel();
		if (!placements.length) return;

		const commands = placements.map(({ entry, ...pose }) =>
			window.editor.editorCore.CopyTo(entry.data, LinearTransform.setFromTable(pose))
		);
		const name = commands.length === 1 ? `Paint ${placements[0].entry.name}` : `Paint ${commands.length} objects`;
		window.editor.execute(new BulkCommand(commands, name));
	}

	private cancel() {
		this.painting = false;
		this.released = false;
		this.next = null;
		this.lastCenter = null;
		this.placements = [];
		this.taken = [];
		if (!this.active) this.hit = null;
		this.showBrush([], true);
	}

	private showBrush(added: Placement[] = [], clear = false) {
		const { hit } = this;
		window.vext?.SendEvent('PlacementPreview', {
			ring: hit ? { center: hit.position, normal: hit.normal, radius: this.settings.radius || 0.25 } : null,
			marks: added.map(({ trans, up, forward }) => ({ trans, up, forward })),
			clear
		});
	}
}
