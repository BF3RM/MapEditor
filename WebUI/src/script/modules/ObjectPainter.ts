import { Matrix4, Vector3 } from 'three';
import BulkCommand from '@/script/commands/BulkCommand';
import {
	Box,
	curveThrough,
	distance,
	footprint,
	isFree,
	pickSide,
	pickWeighted,
	Point,
	pointsAlong,
	pointsInCircle,
	Pose,
	poseOn,
	restOn,
	strokeSteps
} from '@/script/modules/PlacementMath';
import { signals } from '@/script/modules/Signals';
import { getFilename } from '@/script/modules/Utils';
import { GameObject } from '@/script/types/GameObject';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';

/** The most objects of one stroke, and so of one step of the History. */
export const MAX_OBJECTS = 200;
/** The most points that the author gives a path. */
const MAX_PATH_POINTS = 100;
const MAX_RADIUS = 50;
// The ground below a path is searched this far above and below it.
const PATH_REACH = 5;
// The game takes no more points in one request (ext/Client/PlacementTools.lua).
const POINTS_PER_REQUEST = 200;
const MIN_SPACING = 0.1;
const STORAGE_KEY = 'objectPainter';

/** What the painter picks from. */
export interface PaintEntry {
	name: string;
	weight: number;
	data: GameObjectTransferData;
	/** The box of the object along its own axes, in metres. */
	size: Point;
	/** The same box with its place around the origin of the object. Null when the object has none, as a light. */
	box: Box | null;
}

export type PlacementTool = 'brush' | 'path';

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
	heading: 0,
	turn: 180,
	tilt: 5,
	minScale: 0.75,
	maxScale: 1.25,
	align: false,
	offset: 0,
	// Only for the brush: the objects lie on any of their sides, as if they had fallen there.
	drop: false,
	// Only for a path.
	smooth: true,
	closed: false,
	ground: true
};
export type PainterSettings = typeof DEFAULTS;

/** Along a path the objects stand in line, as those of a fence do. */
const PATH_DEFAULTS: PainterSettings = { ...DEFAULTS, spacing: 5, turn: 0, tilt: 0, minScale: 1, maxScale: 1 };

/** The next point for the brush: the direction from the camera, and whether the button is down. */
interface Target {
	direction: Point;
	paint: boolean;
}

/**
 * Paints objects of a list onto whatever is under the pointer. While the button is down there are only marks, which
 * the game draws for this author (ext/Client/PlacementTools.lua). The release places all objects as one command.
 *
 * The other tool places them along a path. Each click adds a point to it, and Place makes the command.
 */
export class ObjectPainter {
	public active = false;
	public entries: PaintEntry[] = [];
	public tool: PlacementTool = 'brush';
	/** The points that the author has given the path. */
	public path: Point[] = [];
	/** The number of objects that Place puts along the path. */
	public planned = 0;

	private toolSettings = { brush: { ...DEFAULTS }, path: { ...PATH_DEFAULTS } };
	private plans = 0;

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
			const stored = JSON.parse(localStorage.getItem(STORAGE_KEY) || '{}');
			for (const tool of ['path', 'brush'] as const) {
				this.tool = tool;
				this.update(stored[tool] || {});
			}
		} catch (e) {
			// The storage only spares the author to set it again.
			this.tool = 'brush';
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

	public get settings() {
		return this.toolSettings[this.tool];
	}

	public setTool(tool: PlacementTool) {
		if (tool === this.tool) return;
		this.cancel();
		this.tool = tool;
		signals.objectPainterChanged.emit();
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
		this.toolSettings = { ...this.toolSettings, [this.tool]: settings };

		try {
			localStorage.setItem(STORAGE_KEY, JSON.stringify(this.toolSettings));
		} catch (e) {
			// As above.
		}
		if (this.active) this.showBrush();
		this.plan();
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
			const toObject = new Matrix4().copy(gameObject.matrixWorld).invert();
			const bounds = window.editor.threeManager.getBounds([gameObject], toObject);
			const box = bounds.isEmpty() ? null : { min: bounds.min.clone(), max: bounds.max.clone() };
			const { x, y, z } = bounds.isEmpty() ? new Vector3() : bounds.getSize(new Vector3());
			this.entries.push({ name: getFilename(data.name), weight: 1, data, size: { x, y, z }, box });
		}
		this.plan();
		signals.objectPainterChanged.emit();
	}

	public remove(entry: PaintEntry) {
		this.entries = this.entries.filter((other) => other !== entry);
		this.plan();
		signals.objectPainterChanged.emit();
	}

	public setWeight(entry: PaintEntry, weight: number) {
		entry.weight = Number.isFinite(weight) ? Math.max(0, weight) : 0;
		this.plan();
		signals.objectPainterChanged.emit();
	}

	// THREEManager sends the mouse of the level here while the painter is on.

	public onMouseMove(e: MouseEvent, overUi: boolean) {
		// The rest of a finished stroke comes first, and a click on a path.
		if (this.released || (this.next?.paint && !this.painting)) return;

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
		if (this.tool === 'path') {
			if (this.path.length < MAX_PATH_POINTS) this.goTo(e, true);
			return true;
		}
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
				if (paint && this.tool === 'path' && this.hit) this.setPath([...this.path, this.hit.position]);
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

	public setPath(path: Point[]) {
		this.path = path;
		this.plan();
		signals.objectPainterChanged.emit();
	}

	/** Sets the spacing to the length of the longest object, and turns the objects so that this length is along the path. */
	public fitSpacing() {
		const lengths = this.entries.map(({ size }) => Math.max(size.x, size.z));
		const longest = Math.max(0, ...lengths);
		if (!longest) return;

		const { size } = this.entries[lengths.indexOf(longest)];
		this.update({ spacing: Math.round(longest * 100) / 100, heading: size.x > size.z ? 90 : 0 });
	}

	/** Works out the objects along the path and shows them. What the author sees is what Place then places. */
	private async plan() {
		const plan = ++this.plans;
		const { tool, path, settings } = this;
		if (!this.active || tool !== 'path') return;

		const line = curveThrough(path, settings.smooth, settings.closed);
		const isClosed = settings.closed && path.length > 2;
		const points = path.length > 1 ? pointsAlong(line, settings.spacing, MAX_OBJECTS, isClosed) : [];
		const up = { x: 0, y: 1, z: 0 };
		let surfaces: (Surface | false)[] = [];
		try {
			if (settings.ground) {
				const positions = points.map(({ position }) => position);
				surfaces = await this.surfacesAt(positions, up, PATH_REACH);
			}
		} catch (e) {
			window.LogError('The path got no ground: ' + (e as Error).message);
		}
		// The path has changed in the meantime.
		if (plan !== this.plans) return;

		const placements: Placement[] = [];
		points.forEach(({ position, direction }, i) => {
			const entry = this.pickEntry();
			const surface = surfaces[i] || { position, normal: up };
			if (entry) {
				const pose = poseOn(surface.position, surface.normal, settings, Math.random, direction);
				placements.push({ ...pose, entry });
			}
		});
		this.placements = placements;
		this.planned = placements.length;
		this.showBrush(placements, true, line);
		signals.objectPainterChanged.emit();
	}

	public placePath() {
		if (this.tool === 'path') this.finish();
	}

	private pickEntry(): PaintEntry | undefined {
		const weights = this.entries.map(({ weight }) => weight);
		return this.entries[pickWeighted(weights, Math.random)];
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

		const surfaces = await this.surfacesAt(points, hit.normal, Math.max(radius, 2));
		// The author can have closed the painter by now.
		if (!this.painting) return [];

		const chosen: { surface: Surface; entry: PaintEntry }[] = [];
		for (const surface of surfaces) {
			// On a slope two points can be closer to each other than they were on the circle.
			if (!surface || !isFree(surface.position, this.taken, spacing)) continue;
			const entry = this.pickEntry();
			if (!entry) break;

			chosen.push({ surface, entry });
			this.taken.push(surface.position);
		}

		const poses = this.settings.drop
			? await this.dropped(chosen, hit.normal)
			: chosen.map(({ surface: { position, normal } }) => poseOn(position, normal, this.settings, Math.random));
		if (!this.painting) return [];

		const added = poses.map((pose, i) => ({ ...pose, entry: chosen[i].entry }));
		this.placements.push(...added);
		return added;
	}

	/** Lays each object on the ground below the corners of one of its sides. */
	private async dropped(chosen: { surface: Surface; entry: PaintEntry }[], up: Point): Promise<Pose[]> {
		const { settings } = this;
		const falls = chosen.map(({ surface, entry: { box } }) => {
			if (!box) return null;
			const scale = settings.minScale + (settings.maxScale - settings.minScale) * Math.random();
			const rest = { side: pickSide(box, Math.random), turn: 360 * Math.random(), scale };
			return { box, rest, corners: footprint(surface.position, surface.normal, box, rest) };
		});

		const corners = falls.flatMap((fall) => fall?.corners ?? []);
		// Half the longest diagonal: the ground can fall and rise by this much under an object.
		const reach = Math.max(1, ...falls.map((fall) => (fall ? distance(fall.corners[0], fall.corners[2]) / 2 : 0)));
		const ground = await this.surfacesAt(corners, up, reach);

		return falls.map((fall, i) => {
			const { position, normal } = chosen[i].surface;
			if (!fall) return poseOn(position, normal, settings, Math.random);
			const below = ground.splice(0, 4).map((surface) => surface && surface.position);
			return restOn(
				position,
				normal,
				below.map((corner) => corner || null),
				fall.box,
				fall.rest,
				settings.offset
			);
		});
	}

	/** The surfaces at these points, seen from reach metres above them. */
	private async surfacesAt(points: Point[], up: Point, reach: number): Promise<(Surface | false)[]> {
		if (!points.length) return [];
		const requests = [];
		for (let i = 0; i < points.length; i += POINTS_PER_REQUEST) {
			const some = points.slice(i, i + POINTS_PER_REQUEST);
			requests.push(window.vext.request('SurfacePoints', { points: some, up, reach }));
		}
		return (await Promise.all(requests)).flatMap(({ surfaces }) => surfaces);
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

		const verb = this.tool === 'path' ? 'Place along a path:' : 'Paint';
		const commands = placements.map(({ entry, ...pose }) =>
			window.editor.editorCore.CopyTo(entry.data, LinearTransform.setFromTable(pose))
		);
		const name =
			commands.length === 1 ? `${verb} ${placements[0].entry.name}` : `${verb} ${commands.length} objects`;
		window.editor.execute(new BulkCommand(commands, name));
		signals.objectPainterChanged.emit();
	}

	private cancel() {
		this.painting = false;
		this.released = false;
		this.next = null;
		this.lastCenter = null;
		this.placements = [];
		this.taken = [];
		this.path = [];
		this.planned = 0;
		this.plans++;
		if (!this.active) this.hit = null;
		this.showBrush([], true);
	}

	private showBrush(added: Placement[] = [], clear = false, path?: Point[]) {
		const { hit } = this;
		window.vext?.SendEvent('PlacementPreview', {
			ring: hit ? { center: hit.position, normal: hit.normal, radius: this.settings.radius || 0.25 } : null,
			marks: added.map(({ trans, up, forward }) => ({ trans, up, forward })),
			clear,
			path
		});
	}
}
