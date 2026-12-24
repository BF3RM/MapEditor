/**
 * Terrain mode: a circular brush that raises, lowers, flattens or smooths the level's terrain.
 *
 * The engine API (VU TerrainEditing) is one primitive: ApplyHeightEdit(x, z, radius, delta, height?), a raise
 * or lower with a smoothstep falloff, plus RevertEdit / RevertAll. Every brush here is built from
 * those "dabs" ([x, z, radius, delta]); flatten adds the height that it moves toward, and smooth picks its
 * deltas from sampled heights.
 * A STROKE (mouse down to up) is one list of dabs and one undoable command
 * (ApplyTerrainStrokeCommand / RevertTerrainStrokeCommand), replicated like every other edit.
 * See ext/Shared/Modules/TerrainEdits.lua for the measured engine behaviour.
 *
 * Two places the brush lives, one set of settings:
 *
 *  - IN GAME (Gameface, no canvas): this side owns the settings and the mouse. It sends the world
 *    ray under the cursor and button state to the client Lua (MapEditor:TerrainBrush*), which
 *    raycasts the real terrain, draws the circle with DebugRenderer and paints a live preview.
 *    On release Lua hands the stroke back (TerrainStrokeFinished) and it becomes a command here.
 *  - STANDALONE (browser, three.js): the same brush is drawn and painted here, on the heightfield
 *    patches of modules/Terrain.ts, with the same dab rules, and commands go through VEXTemulator.
 */
import * as THREE from 'three';
import { signals } from '@/script/modules/Signals';
import { Terrain } from '@/script/modules/Terrain';
import {
	DeleteTerrainStrokeCommand,
	TerrainStrokeCommand,
	ITerrainStroke
} from '@/script/commands/TerrainStrokeCommand';
import { GIZMO_MODE } from '@/script/types/Enums';
import { Guid } from '@/script/types/Guid';
import { desktopWindows } from '@/script/modules/DesktopWindows';

export type TerrainOp = 'raise' | 'lower' | 'flatten' | 'smooth' | 'paint' | 'color' | 'material';

export const TERRAIN_OPS: { op: TerrainOp; label: string; hint: string }[] = [
	{ op: 'raise', label: 'Raise', hint: 'Raise the ground (Shift: lower)' },
	{ op: 'lower', label: 'Lower', hint: 'Lower the ground (Shift: raise)' },
	{ op: 'flatten', label: 'Flatten', hint: 'Pull the ground to the height where the stroke started' },
	{ op: 'smooth', label: 'Smooth', hint: 'Pull the ground toward the average around it' }
];

const PAINT_OPS: TerrainOp[] = ['paint', 'color', 'material'];

/** Whether the strength of the op is a coverage in percent. */
export function usesCoverage(op: TerrainOp): boolean {
	return op === 'paint' || op === 'color';
}

function isHeightOp(op: any): boolean {
	return TERRAIN_OPS.some((o) => o.op === op);
}

function isTerrainOp(op: any): boolean {
	return isHeightOp(op) || PAINT_OPS.includes(op);
}

/** Same limits and rules as ext/Shared/Modules/TerrainEdits.lua and ext/Client/TerrainBrush.lua. */
export const TERRAIN_LIMITS = {
	minRadius: 2.5,
	maxRadius: 200,
	minStrength: 0.05,
	maxStrength: 50,
	maxDabsPerStroke: 150,
	spacing: 0.25,
	maxNewDabs: 64
};

/** 1 - smoothstep: the engine's falloff, measured (docs/terrain-editing.md). 0.5 at half the radius. */
export function terrainFalloff(t: number): number {
	if (t >= 1) {
		return 0;
	}
	const c = Math.max(0, t);
	return 1 - c * c * (3 - 2 * c);
}

/** "x,z,r,d;..." with the same rounding as the Lua side (cm, cm, cm, mm). A flatten dab ends with its height (cm). */
export function encodeDabs(dabs: number[][]): string {
	return dabs.map((dab) => dab.map((n, i) => n.toFixed(i === 3 ? 3 : 2)).join(',')).join(';');
}

export function decodeDabs(text: string): number[][] {
	if (typeof text !== 'string' || text.length === 0) {
		return [];
	}
	return text
		.split(';')
		.map((part) => part.split(',').map(Number))
		.filter((d) => (d.length === 4 || d.length === 5) && d.every((n) => !Number.isNaN(n)));
}

/** Red, green and blue of the outlines of the painted materials. A terrain has at most 16 materials. */
const MATERIAL_COLORS = [
	[255, 225, 25],
	[60, 180, 75],
	[230, 25, 75],
	[67, 99, 216],
	[70, 240, 240],
	[145, 30, 180],
	[245, 130, 49],
	[240, 50, 230],
	[188, 246, 12],
	[250, 190, 190],
	[0, 128, 128],
	[230, 190, 255],
	[154, 99, 36],
	[255, 250, 200],
	[128, 0, 0],
	[170, 255, 195]
];

/** The color of the material at a place in the list of the terrain's materials. */
export function materialColor(place: number): string {
	return `rgb(${MATERIAL_COLORS[place].join(', ')})`;
}

const round = (v: number, step: number) => Math.round(v / step) * step;

interface ILiveStroke {
	id: string;
	op: TerrainOp;
	radius: number;
	dabs: number[][];
	target: number;
}

const STORAGE_KEY = 'mapeditor.terrainBrush';
const RAY_INTERVAL_MS = 30;

/** ext TerrainBrush:SendStatus: can this game and the server still change their terrain (VU: first level only). */
export interface ITerrainStatus {
	clientLive: boolean | null;
	clientFrozen: boolean;
	/** the selected layer is painted at the brush, but the game cannot draw it there */
	layerHidden: boolean;
	serverLive: boolean | null;
	serverFrozen: boolean;
	levelLoads: number;
	serverLevelLoads: number;
	/** strokes in the server's terrain */
	serverCount: number;
	/** strokes of the loaded project when they are not what the (frozen) server has */
	projectCount: number | null;
	/** the project armed for the next server start */
	boot: { id: number; projectName: string; mapName: string } | null;
	/** the loaded project's id (null: never saved) */
	project: number | null;
}

export class TerrainBrush {
	public active = false;
	public op: TerrainOp = 'raise';
	public radius = 12;
	public strength = 2;
	/** Strength of the paint ops in percent. At 100 the centre of the brush is covered in a fifth of a second. */
	public coverage = 40;
	/** Flatten target elevation in metres. null: the height under the first press. */
	public target: number | null = null;
	/** Native visual layer index for op 'paint'. */
	public paintLayer: number | null = null;
	/** Color of the color map for op 'color'. #808080 leaves the ground as it is. */
	public color = '#808080';
	/** Material grid index for op 'material'. */
	public material: number | null = null;
	/** The material grid indices that the terrain has. */
	public materials: number[] = [];
	/** The strokes of the layer in their order, as the WebUI knows them (command echoes and layer syncs). */
	public strokes = new Map<string, ITerrainStroke>();
	/** The stroke that is selected in the panel. */
	public selectedStroke: string | null = null;
	/** Last report from the client Lua (tests / support): window.__terrainReport too. */
	public lastReport: any = null;
	/**
	 * Whether an edit takes on the current level, per realm (null = not known yet). VU applies
	 * terrain edits on the first level a game process loads only (ext TerrainEdits.lua).
	 */
	public status: ITerrainStatus = {
		clientLive: null,
		clientFrozen: false,
		layerHidden: false,
		serverLive: null,
		serverFrozen: false,
		levelLoads: 0,
		serverLevelLoads: 0,
		serverCount: 0,
		projectCount: null,
		boot: null,
		project: null
	};
	/** performance.now() of the last click the client refused to paint (a frozen realm): the Terrain panel flashes. */
	public refusedAt = 0;
	/** A Test Build runs. The server drops every edit until the project is loaded again. */
	public testing = false;

	private painting = false;
	private invert = false;
	private lastRaySent = 0;
	private rayHidden = true;

	// Standalone state
	private hit: THREE.Vector3 | null = null;
	private live: ILiveStroke | null = null;
	private lastTick = 0;
	private visual: THREE.Group | null = null;
	private lastNormals = 0;
	private mouse = new THREE.Vector2();
	private mouseInWorld = false;

	constructor() {
		this.restoreSettings();
		signals.setProjectTest.connect(({ canReturn }) => {
			this.testing = canReturn === true;
			this.setActive(this.active);
			signals.terrainBrushChanged.emit({ testing: this.testing });
		});
		signals.selectedGameObject.connect(() => this.selectStroke(null));
	}

	private get standalone(): boolean {
		return !!(window as any).editor && editor.debug;
	}

	// -------------------------------------------------------------------------------------------
	// Settings

	public setActive(active: boolean) {
		active = active && !this.testing;
		if (this.active === active) {
			return;
		}
		this.active = active;
		if (active) {
			// The gizmo would fight the brush for the left button: hide it while painting terrain.
			if (editor.threeManager.gizmoMode !== GIZMO_MODE.select) {
				editor.threeManager.setGizmoMode(GIZMO_MODE.select);
			}
		} else {
			this.endPaint();
			this.hit = null;
			this.selectedStroke = null;
			this.updateVisual();
		}
		this.pushSettings();
	}

	public toggle() {
		this.setActive(!this.active);
	}

	public setOp(op: TerrainOp) {
		if (isTerrainOp(op)) {
			this.op = op;
			this.pushSettings();
		}
	}

	public setRadius(radius: number) {
		if (!Number.isFinite(radius)) {
			return;
		}
		this.radius =
			Math.round(Math.min(TERRAIN_LIMITS.maxRadius, Math.max(TERRAIN_LIMITS.minRadius, radius)) * 100) / 100;
		this.pushSettings();
	}

	public setTarget(target: number | null) {
		this.target = target !== null && Number.isFinite(target) ? Math.round(target * 100) / 100 : null;
		this.pushSettings();
	}

	public setPaintLayer(layer: number | null) {
		this.paintLayer = layer;
		this.pushSettings();
	}

	public setColor(color: string) {
		this.color = color;
		this.pushSettings();
	}

	public setMaterial(material: number | null) {
		this.material = material;
		this.pushSettings();
	}

	public selectStroke(id: string | null) {
		if (this.selectedStroke !== id) {
			this.selectedStroke = id;
			this.pushSettings();
		}
	}

	/** Returns false when no stroke is selected. */
	public deleteSelectedStroke(): boolean {
		const ids = Array.from(this.strokes.keys());
		const index = ids.indexOf(this.selectedStroke as string);
		if (index === -1) {
			return false;
		}
		editor.execute(new DeleteTerrainStrokeCommand(this.strokes.get(ids[index])!, ids[index + 1]));
		return true;
	}

	public setStrength(strength: number) {
		if (!Number.isFinite(strength)) {
			return;
		}
		this.strength =
			Math.round(Math.min(TERRAIN_LIMITS.maxStrength, Math.max(TERRAIN_LIMITS.minStrength, strength)) * 100) /
			100;
		this.pushSettings();
	}

	public setCoverage(percent: number) {
		if (!Number.isFinite(percent)) {
			return;
		}
		this.coverage = Math.round(Math.min(100, Math.max(1, percent)));
		this.pushSettings();
	}

	/** [ and ]: bigger/smaller in steps that feel the same at 3 m and at 150 m. */
	public scaleRadius(factor: number) {
		this.setRadius(this.radius * factor);
	}

	public scaleStrength(factor: number) {
		if (usesCoverage(this.op)) {
			this.setCoverage(this.coverage * factor);
		} else {
			this.setStrength(this.strength * factor);
		}
	}

	private pushSettings() {
		const settings = {
			active: this.active,
			op: this.op,
			radius: this.radius,
			strength: usesCoverage(this.op) ? this.coverage / 20 : this.strength,
			target: this.target,
			// Layer 0 is the ground under all others, so paint of it does not show.
			layer: this.paintLayer || null,
			color: this.color,
			material: this.material,
			materialColors: Object.fromEntries(
				this.materials.map((material, place) => [material, MATERIAL_COLORS[place]])
			),
			stroke: this.selectedStroke
		};
		try {
			window.localStorage.setItem(
				STORAGE_KEY,
				JSON.stringify({
					op: this.op,
					radius: this.radius,
					strength: this.strength,
					coverage: this.coverage
				})
			);
		} catch (e) {
			/* storage is a convenience: Gameface wipes it, private windows refuse it */
		}
		window.vext.SendEvent('TerrainBrush', settings);
		signals.terrainBrushChanged.emit(settings);
		this.updateVisual();
	}

	private restoreSettings() {
		try {
			const raw = window.localStorage.getItem(STORAGE_KEY);
			if (raw) {
				const s = JSON.parse(raw);
				if (TERRAIN_OPS.some((o) => o.op === s.op)) this.op = s.op;
				if (Number.isFinite(s.radius))
					this.radius = Math.min(TERRAIN_LIMITS.maxRadius, Math.max(TERRAIN_LIMITS.minRadius, s.radius));
				if (Number.isFinite(s.strength))
					this.strength = Math.min(
						TERRAIN_LIMITS.maxStrength,
						Math.max(TERRAIN_LIMITS.minStrength, s.strength)
					);
				if (Number.isFinite(s.coverage)) this.coverage = Math.min(100, Math.max(1, s.coverage));
			}
		} catch (e) {
			/* defaults */
		}
	}

	/** The brush's effective operation: Shift swaps raise and lower while painting. */
	public effectiveOp(): TerrainOp {
		if (this.invert && this.op === 'raise') return 'lower';
		if (this.invert && this.op === 'lower') return 'raise';
		return this.op;
	}

	// -------------------------------------------------------------------------------------------
	// Mouse (THREEManager routes the viewport's mouse here while the mode is on)

	public onMouseMove(e: MouseEvent, overUi: boolean) {
		if (!this.active) {
			return;
		}
		if (this.standalone) {
			this.mouseInWorld = !overUi || this.painting;
			this.mouse.set((e.clientX / desktopWindows.width) * 2 - 1, -(e.clientY / desktopWindows.height) * 2 + 1);
			this.updateHitStandalone();
			return;
		}
		if (overUi && !this.painting) {
			if (!this.rayHidden) {
				// The cursor went onto a panel: hide the brush in the world.
				window.vext.SendEvent('TerrainBrushRay', {});
				this.rayHidden = true;
			}
			return;
		}
		const now = Date.now();
		if (now - this.lastRaySent < RAY_INTERVAL_MS) {
			return;
		}
		this.lastRaySent = now;
		this.rayHidden = false;
		const dir = editor.threeManager.getMouse3D(e);
		window.vext.SendEvent('TerrainBrushRay', { x: dir.x, y: dir.y, z: dir.z });
	}

	/** Returns true when the brush took the click. */
	public onMouseDown(e: MouseEvent): boolean {
		if (!this.active || e.button !== 0 || e.altKey || e.ctrlKey) {
			return false;
		}
		if (this.standalone && PAINT_OPS.includes(this.op)) {
			// The browser preview has no layer masks or material grid to paint.
			return false;
		}
		if (!this.standalone && !this.canPaint) {
			// A stroke would change nothing here or on the server (VU: first level only): the Terrain panel says why.
			this.onPaintRefused();
			return true;
		}
		this.painting = true;
		this.selectStroke(null);
		this.invert = e.shiftKey;
		// Make sure the brush ray is current before the first paint frame.
		this.lastRaySent = 0;
		this.onMouseMove(e, false);
		if (this.standalone) {
			this.lastTick = performance.now();
		} else {
			window.vext.SendEvent('TerrainBrushPaint', { down: true, invert: this.invert });
		}
		signals.terrainBrushChanged.emit({ painting: true });
		return true;
	}

	public onMouseUp() {
		if (this.painting) {
			this.endPaint();
		}
	}

	private endPaint() {
		if (!this.painting) {
			return;
		}
		this.painting = false;
		if (this.standalone) {
			this.finishLiveStroke();
		} else {
			window.vext.SendEvent('TerrainBrushPaint', { down: false });
		}
		this.invert = false;
		signals.terrainBrushChanged.emit({ painting: false });
	}

	public get isPainting(): boolean {
		return this.painting;
	}

	// -------------------------------------------------------------------------------------------
	// Strokes -> commands

	/** A finished stroke (from the client Lua in game, from finishLiveStroke standalone). */
	public onStrokeFinished(stroke: ITerrainStroke) {
		if (!stroke || !stroke.id || !stroke.dabs) {
			return;
		}
		editor.execute(new TerrainStrokeCommand(stroke));
	}

	/** Echo of an applied stroke (any client's): CommandActionResult TerrainStrokeApplied. */
	public onStrokeApplied(raw: any) {
		const data = raw && raw.gameObjectTransferData;
		if (!data || !data.guid) {
			return;
		}
		const id = String(data.guid).toUpperCase();
		const source = data.terrainStroke || {};
		const stroke: ITerrainStroke = {
			id,
			op: source.op || 'raise',
			dabs: source.dabs || '',
			layer: source.layer,
			color: source.color,
			material: source.material,
			source: source.source
		};
		this.insertStroke(stroke, source.before);
		if (this.standalone && Terrain.current && isHeightOp(stroke.op)) {
			Terrain.current.removeEdit('preview:' + id);
			Terrain.current.setEdit(id, decodeDabs(stroke.dabs));
			editor.threeManager.setPendingRender();
		}
		signals.terrainLayerChanged.emit(this.strokes.size);
	}

	private insertStroke(stroke: ITerrainStroke, before?: string) {
		const strokes = Array.from(this.strokes.values());
		const index = strokes.findIndex(({ id }) => id === before);
		strokes.splice(index === -1 ? strokes.length : index, 0, stroke);
		this.strokes = new Map(strokes.map((s): [string, ITerrainStroke] => [s.id, s]));
	}

	public onStrokeReverted(raw: any) {
		const data = raw && raw.gameObjectTransferData;
		if (!data || !data.guid) {
			return;
		}
		const id = String(data.guid).toUpperCase();
		this.strokes.delete(id);
		if (this.selectedStroke === id) {
			this.selectStroke(null);
		}
		if (this.standalone && Terrain.current) {
			Terrain.current.removeEdit('preview:' + id);
			Terrain.current.removeEdit(id);
			editor.threeManager.setPendingRender();
		}
		signals.terrainLayerChanged.emit(this.strokes.size);
	}

	/** The whole layer, from the server (join / project load): ext TerrainBrush:OnLayer. */
	public setLayer(strokes: any) {
		const list: any[] = Array.isArray(strokes) ? strokes : Object.values(strokes || {});
		this.strokes.clear();
		for (const s of list) {
			if (s && s.id) {
				this.strokes.set(String(s.id).toUpperCase(), {
					id: String(s.id).toUpperCase(),
					op: s.op,
					dabs: s.dabs,
					layer: s.layer,
					color: s.color,
					material: s.material,
					source: s.source
				});
			}
		}
		signals.terrainLayerChanged.emit(this.strokes.size);
	}

	/** ext TerrainBrush:SendStatus. */
	public onStatus(status: any) {
		if (!status) {
			return;
		}
		const bool = (v: any) => (typeof v === 'boolean' ? v : null);
		this.status = {
			clientLive: bool(status.clientLive),
			clientFrozen: status.clientFrozen === true,
			layerHidden: status.layerHidden === true,
			serverLive: bool(status.serverLive),
			serverFrozen: status.serverFrozen === true,
			levelLoads: Number(status.levelLoads) || 0,
			serverLevelLoads: Number(status.serverLevelLoads) || 0,
			serverCount: Number(status.serverCount) || 0,
			projectCount: typeof status.projectCount === 'number' ? status.projectCount : null,
			boot: status.boot && typeof status.boot === 'object' ? status.boot : null,
			project: typeof status.project === 'number' ? status.project : null
		};
		(window as any).__terrainStatus = this.status;
		signals.terrainBrushChanged.emit({ status: this.status });
	}

	/** ext TerrainBrush:OnPaint refused a click: this game or the server can no longer change its terrain. */
	public onPaintRefused() {
		this.refusedAt = performance.now();
		this.endPaint();
		signals.terrainBrushChanged.emit({ refused: true });
	}

	/** Whether a stroke painted now changes the terrain on this game and the server. */
	public get canPaint(): boolean {
		return !this.status.serverFrozen && !this.status.clientFrozen;
	}

	public onReport(report: any) {
		this.lastReport = report;
		(window as any).__terrainReport = report;
		signals.terrainBrushChanged.emit({ report });
	}

	// -------------------------------------------------------------------------------------------
	// Standalone: brush, painting and preview on the three.js heightfield

	/** Called every frame from THREEManager.RenderLoop. */
	public tick() {
		if (!this.standalone || !this.active) {
			return;
		}
		const now = performance.now();
		const dt = Math.min(0.1, Math.max(0, (now - this.lastTick) / 1000));
		this.lastTick = now;
		if (!this.painting) {
			return;
		}
		// The ground moved under a still cursor: re-hit so the brush rides the new surface.
		const wasOnGround = this.hit !== null;
		this.updateHitStandalone();
		if (this.hit !== null && dt > 0) {
			this.paintStep(dt, wasOnGround);
		}
		editor.threeManager.setPendingRender();
	}

	private updateHitStandalone() {
		const terrain = Terrain.current;
		if (!terrain || !this.mouseInWorld) {
			this.hit = null;
			this.updateVisual();
			return;
		}
		const raycaster = new THREE.Raycaster();
		raycaster.setFromCamera(this.mouse, editor.threeManager.camera);
		const hits = raycaster.intersectObjects(terrain.patches(), false);
		this.hit = hits.length > 0 ? hits[0].point.clone() : null;
		this.updateVisual();
		editor.threeManager.setPendingRender();
	}

	private groundAt(x: number, z: number): number | null {
		return Terrain.current ? Terrain.current.editedHeightAt(x, z) : null;
	}

	private dabDelta(dab: number[], dt: number): number {
		const op = this.effectiveOp();
		let step = this.strength * dt;
		if (op === 'raise' || op === 'flatten') return step;
		if (op === 'lower') return -step;

		const [x, z] = dab;
		const here = this.groundAt(x, z);
		const h = here === null ? (this.hit as THREE.Vector3).y : here;
		let sum = h;
		let n = 1;
		const r = this.radius * 0.5;
		for (let i = 0; i < 8; i++) {
			const a = (i * Math.PI) / 4;
			const y = this.groundAt(x + Math.cos(a) * r, z + Math.sin(a) * r);
			if (y !== null) {
				sum += y;
				n++;
			}
		}
		step *= 0.5;
		return Math.max(-step, Math.min(step, sum / n - h));
	}

	private beginLiveStroke() {
		const hit = this.hit as THREE.Vector3;
		const ground = this.groundAt(hit.x, hit.z);
		this.live = {
			id: Guid.create().toString().toUpperCase(),
			op: this.effectiveOp(),
			radius: round(this.radius, 0.01),
			dabs: [],
			target: this.target !== null ? this.target : ground === null ? hit.y : ground
		};
	}

	/** The dabs that this frame paints: the last one again, or new ones on the way to the cursor. */
	private nextDabs(live: ILiveStroke, wasOnGround: boolean): number[][] {
		const hit = this.hit as THREE.Vector3;
		const last = live.dabs[live.dabs.length - 1];
		let x = 0;
		let z = 0;
		let count = 1;
		if (last !== undefined) {
			x = last[0] - hit.x;
			z = last[1] - hit.z;
			count = Math.ceil(Math.hypot(x, z) / (live.radius * TERRAIN_LIMITS.spacing));
			if (count <= 1) return [last];
			if (count > TERRAIN_LIMITS.maxNewDabs || !wasOnGround) count = 1;
		}
		return Array.from({ length: count }, (_, i) => {
			const way = (count - 1 - i) / count;
			const dab = [round(hit.x + x * way, 0.01), round(hit.z + z * way, 0.01), live.radius, 0];
			if (live.op === 'flatten') dab.push(round(live.target, 0.01));
			return dab;
		});
	}

	private paintStep(dt: number, wasOnGround: boolean) {
		if (this.live === null) {
			this.beginLiveStroke();
		}
		const dabs = this.nextDabs(this.live as ILiveStroke, wasOnGround);
		const deltas = dabs.map((dab) => this.dabDelta(dab, dt));
		dabs.forEach((dab, i) => {
			if (Math.abs(deltas[i]) >= 1e-5) {
				this.paintDab(dab, deltas[i]);
			}
		});
		const now = performance.now();
		if (Terrain.current && now - this.lastNormals > 120) {
			Terrain.current.refreshNormals();
			this.lastNormals = now;
		}
	}

	private paintDab(dab: number[], delta: number) {
		let live = this.live as ILiveStroke;
		if (dab !== live.dabs[live.dabs.length - 1]) {
			if (live.dabs.length >= TERRAIN_LIMITS.maxDabsPerStroke) {
				// Seamless split, as in game: this stroke is committed, painting carries on.
				this.finishLiveStroke();
				this.beginLiveStroke();
				live = this.live as ILiveStroke;
			}
			live.dabs.push(dab);
		}
		dab[3] += delta;
		if (Terrain.current) {
			Terrain.current.previewDab('preview:' + live.id, dab, delta);
		}
	}

	private finishLiveStroke() {
		const live = this.live;
		this.live = null;
		if (live === null) {
			return;
		}
		const dabs = live.dabs
			.map((d) => [d[0], d[1], d[2], round(d[3], 0.001), ...d.slice(4)])
			.filter((d) => d[3] !== 0);
		if (dabs.length === 0) {
			if (Terrain.current) Terrain.current.removeEdit('preview:' + live.id);
			return;
		}
		if (Terrain.current) Terrain.current.refreshNormals();
		this.onStrokeFinished({ id: live.id, op: live.op, dabs: encodeDabs(dabs) });
	}

	private colorFor(op: TerrainOp): number {
		switch (op) {
			case 'lower':
				return 0xff8033;
			case 'flatten':
				return 0x59bfff;
			case 'smooth':
				return 0xffe04d;
			default:
				return 0x59ff73;
		}
	}

	/** The standalone brush: the same flat rings, cross and arrow the in-game DebugRenderer draws. */
	private updateVisual() {
		if (!this.standalone) {
			return;
		}
		const scene = editor.threeManager.scene;
		if (this.visual === null) {
			this.visual = new THREE.Group();
			this.visual.name = 'terrainBrush';
			this.visual.renderOrder = 999;
			scene.add(this.visual);
		}
		const group = this.visual;
		while (group.children.length > 0) {
			const child = group.children.pop() as THREE.Line;
			child.geometry.dispose();
			(child.material as THREE.Material).dispose();
		}
		if (!this.active || this.hit === null) {
			group.visible = false;
			group.updateMatrixWorld(true);
			return;
		}
		group.visible = true;
		const op = this.effectiveOp();
		const color = this.colorFor(op);
		const hit = this.hit;
		const y = hit.y + 0.06;
		const line = (points: THREE.Vector3[], opacity: number, loop: boolean, c: number = color) => {
			const geometry = new THREE.BufferGeometry().setFromPoints(points);
			const material = new THREE.LineBasicMaterial({ color: c, transparent: true, opacity, depthTest: false });
			const obj = loop ? new THREE.LineLoop(geometry, material) : new THREE.Line(geometry, material);
			obj.renderOrder = 999;
			group.add(obj);
		};
		const ring = (r: number, at: number, segments: number, opacity: number, c?: number) => {
			const pts: THREE.Vector3[] = [];
			for (let i = 0; i < segments; i++) {
				const a = (i / segments) * Math.PI * 2;
				pts.push(new THREE.Vector3(hit.x + Math.cos(a) * r, at, hit.z + Math.sin(a) * r));
			}
			line(pts, opacity, true, c);
		};
		ring(this.radius, y, 72, 1);
		if (this.painting) {
			ring(this.radius * 1.004, y + 0.12, 72, 1);
			ring(this.radius, y + 0.24, 72, 0.9, 0xffffff);
		}
		ring(this.radius * 0.5, y, 48, 0.55);
		const c = this.radius * 0.06 + 0.2;
		line([new THREE.Vector3(hit.x - c, y, hit.z), new THREE.Vector3(hit.x + c, y, hit.z)], 0.9, false, 0xffffff);
		line([new THREE.Vector3(hit.x, y, hit.z - c), new THREE.Vector3(hit.x, y, hit.z + c)], 0.9, false, 0xffffff);
		const len = Math.min(this.radius, Math.max(0.5, this.strength * this.radius * 0.1));
		const dir = op === 'lower' ? -1 : 1;
		if (op === 'raise' || op === 'lower') {
			const tip = new THREE.Vector3(hit.x, y + dir * len, hit.z);
			const h = len * 0.25;
			line([new THREE.Vector3(hit.x, y, hit.z), tip], 1, false);
			for (const [dx, dz] of [
				[0.5, 0],
				[-0.5, 0],
				[0, 0.5],
				[0, -0.5]
			]) {
				line([tip, new THREE.Vector3(tip.x + dx * h, tip.y - dir * h, tip.z + dz * h)], 1, false);
			}
		} else {
			line([new THREE.Vector3(hit.x, y, hit.z), new THREE.Vector3(hit.x, y + len, hit.z)], 1, false);
			ring(this.radius * 0.12, y + len, 16, 1);
			if (op === 'flatten' && this.live !== null) {
				ring(this.radius * 0.75, this.live.target + 0.06, 48, 0.5);
			}
		}
		// Plumb lines from the flat ring to the ground under it.
		for (let i = 0; i < 12; i++) {
			const a = (i / 12) * Math.PI * 2;
			const x = hit.x + Math.cos(a) * this.radius;
			const z = hit.z + Math.sin(a) * this.radius;
			const g = this.groundAt(x, z);
			if (g !== null && Math.abs(g - y) > 0.15) {
				line([new THREE.Vector3(x, y, z), new THREE.Vector3(x, g, z)], 0.45, false);
			}
		}
		group.updateMatrixWorld(true);
	}

	/** For tests: the brush as standalone draws it. */
	public standaloneState() {
		return {
			active: this.active,
			hit: this.hit ? { x: this.hit.x, y: this.hit.y, z: this.hit.z } : null,
			visible: !!(this.visual && this.visual.visible && this.visual.children.length > 0),
			lines: this.visual ? this.visual.children.length : 0,
			painting: this.painting,
			strokes: Array.from(this.strokes.keys())
		};
	}
}

/** A reply to MapEditor:TerrainRequest. ok false always carries a message. */
export interface ITerrainReply {
	ok: boolean;
	message?: string;
	[key: string]: any;
}

/** Asks the game about or changes the level terrain (ext/Client terrain request handler). */
export function terrainRequest(kind: string, args: Record<string, any> = {}): Promise<ITerrainReply> {
	if (editor.debug) {
		return Promise.resolve({ ok: false, message: 'Terrain requests need the game.' });
	}
	return window.vext.request<ITerrainReply>('TerrainRequest', { ...args, kind }, 0).then((reply) => {
		if (!reply.ok && !reply.message) reply.message = 'The terrain request failed.';
		return reply;
	});
}
