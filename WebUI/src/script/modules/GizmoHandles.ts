// Hit-testing and snapping for the native gizmo (drawn by ext/Client/NativeViewport.lua).
// Imports nothing on purpose: tests/run.sh compiles and tests it on its own.

export interface IPoint3 {
	x: number;
	y: number;
	z: number;
}

export interface IPoint2 {
	x: number;
	y: number;
}

/**
 * Handle names, as in three.js TransformControls: an axis, a plane, XYZ = the centre (free move / uniform
 * scale), E = the outer ring (rotate around the view direction), XYZE = the inner ring (free rotation).
 */
export type GizmoHandle = 'X' | 'Y' | 'Z' | 'XY' | 'YZ' | 'XZ' | 'XYZ' | 'E' | 'XYZE';

export interface IGizmoView {
	mode: 'translate' | 'rotate' | 'scale';
	center: IPoint3;
	/** The gizmo's X, Y and Z directions (unit vectors). */
	basis: [IPoint3, IPoint3, IPoint3];
	/** World units per gizmo unit. */
	scale: number;
	/** Unit vector from the centre to the camera. */
	eye: IPoint3;
	/** Camera view direction: the E and XYZE rings lie perpendicular to it. */
	viewDirection: IPoint3;
	/** World position to screen pixels. */
	project: (p: IPoint3) => IPoint2;
}

/** How close (px) the cursor must be to a line or ring to grab it. */
const GRAB_PX = 9;
/** The centre handle is never smaller than this on screen (px). */
const CENTER_MIN_PX = 12;

// Handle sizes in gizmo units. NativeViewport.lua draws the same ones.
const AXIS_LENGTH = 0.5;
const CENTER_RADIUS = 0.1;
const PLANE_OFFSET = 0.15;
const PLANE_HALF = 0.075;
const RING_RADIUS = 0.5;
const OUTER_RING_RADIUS = 0.75;
/** A plane seen this close to edge-on is hidden and cannot be grabbed. */
const PLANE_HIDE = 0.2;
const RING_SEGMENTS = 32;

export const AXES: GizmoHandle[] = ['X', 'Y', 'Z'];
const PLANES: { name: GizmoHandle; a: number; b: number; normal: number }[] = [
	{ name: 'XY', a: 0, b: 1, normal: 2 },
	{ name: 'YZ', a: 1, b: 2, normal: 0 },
	{ name: 'XZ', a: 0, b: 2, normal: 1 }
];

function dot(a: IPoint3, b: IPoint3): number {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

function cross(a: IPoint3, b: IPoint3): IPoint3 {
	return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
}

function normalize(a: IPoint3): IPoint3 {
	const l = Math.sqrt(dot(a, a)) || 1;
	return { x: a.x / l, y: a.y / l, z: a.z / l };
}

function offset(p: IPoint3, a: IPoint3, s: number, b?: IPoint3, t = 0): IPoint3 {
	return {
		x: p.x + a.x * s + (b ? b.x * t : 0),
		y: p.y + a.y * s + (b ? b.y * t : 0),
		z: p.z + a.z * s + (b ? b.z * t : 0)
	};
}

/** Two unit vectors spanning the plane perpendicular to `dir`. */
function perpendiculars(dir: IPoint3): [IPoint3, IPoint3] {
	const u = normalize(cross(dir, Math.abs(dir.y) > 0.9 ? { x: 1, y: 0, z: 0 } : { x: 0, y: 1, z: 0 }));
	return [u, normalize(cross(dir, u))];
}

/** Shortest distance (px) from a point to the segment AB. */
export function distanceToSegment(p: IPoint2, a: IPoint2, b: IPoint2): number {
	const dx = b.x - a.x;
	const dy = b.y - a.y;
	const len2 = dx * dx + dy * dy;
	const t = len2 > 0 ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0;
	return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

function insidePolygon(p: IPoint2, corners: IPoint2[]): boolean {
	let inside = false;
	for (let i = 0, j = corners.length - 1; i < corners.length; j = i++) {
		const a = corners[i];
		const b = corners[j];
		if (a.y > p.y !== b.y > p.y && p.x < ((b.x - a.x) * (p.y - a.y)) / (b.y - a.y) + a.x) {
			inside = !inside;
		}
	}
	return inside;
}

/** Distance (px) from the cursor to the circle of `radius` around the centre, perpendicular to `normal`. */
function distanceToRing(view: IGizmoView, cursor: IPoint2, normal: IPoint3, radius: number): number {
	const [u, v] = perpendiculars(normal);
	const r = radius * view.scale;
	let best = Infinity;
	let prev: IPoint2 | null = null;
	for (let i = 0; i <= RING_SEGMENTS; i++) {
		const angle = (i / RING_SEGMENTS) * Math.PI * 2;
		const s = view.project(offset(view.center, u, Math.cos(angle) * r, v, Math.sin(angle) * r));
		if (prev) best = Math.min(best, distanceToSegment(cursor, prev, s));
		prev = s;
	}
	return best;
}

/** The handle under the cursor, or null. */
export function pickGizmoHandle(view: IGizmoView, cursor: IPoint2): GizmoHandle | null {
	const nearest = (names: GizmoHandle[], distance: (i: number) => number): GizmoHandle | null => {
		let best: GizmoHandle | null = null;
		let bestDistance = GRAB_PX;
		names.forEach((name, i) => {
			const d = distance(i);
			if (d < bestDistance) {
				bestDistance = d;
				best = name;
			}
		});
		return best;
	};

	if (view.mode === 'rotate') {
		// The coloured rings win where they cross the grey and yellow ones.
		return (
			nearest(AXES, (i) => distanceToRing(view, cursor, view.basis[i], RING_RADIUS)) ||
			nearest(['XYZE', 'E'], (i) =>
				distanceToRing(view, cursor, view.viewDirection, i === 0 ? RING_RADIUS : OUTER_RING_RADIUS)
			)
		);
	}

	// The centre first: every axis runs through it, so an axis test there always finds one.
	const c = view.project(view.center);
	const edge = view.project(offset(view.center, perpendiculars(view.eye)[0], CENTER_RADIUS * view.scale));
	if (Math.hypot(cursor.x - c.x, cursor.y - c.y) < Math.max(CENTER_MIN_PX, Math.hypot(edge.x - c.x, edge.y - c.y))) {
		return 'XYZ';
	}

	if (view.mode === 'translate') {
		const near = (PLANE_OFFSET - PLANE_HALF) * view.scale;
		const far = (PLANE_OFFSET + PLANE_HALF) * view.scale;
		for (const plane of PLANES) {
			if (Math.abs(dot(view.basis[plane.normal], view.eye)) < PLANE_HIDE) continue;
			const a = view.basis[plane.a];
			const b = view.basis[plane.b];
			const corners = [
				[near, near],
				[far, near],
				[far, far],
				[near, far]
			].map(([s, t]) => view.project(offset(view.center, a, s, b, t)));
			if (insidePolygon(cursor, corners)) return plane.name;
		}
	}

	return nearest(AXES, (i) => {
		const half = AXIS_LENGTH * view.scale;
		return distanceToSegment(
			cursor,
			view.project(offset(view.center, view.basis[i], -half)),
			view.project(offset(view.center, view.basis[i], half))
		);
	});
}

/** Index (X, Y, Z) of the axis whose rotate ring is under the cursor, or -1. */
export function pickRotateAxis(view: IGizmoView, cursor: IPoint2): number {
	return view.mode === 'rotate' ? AXES.indexOf(pickGizmoHandle(view, cursor) as GizmoHandle) : -1;
}

/** `value` rounded to a multiple of `step`. */
export function snap(value: number, step: number): number {
	return Math.round(value / step) * step;
}

/** Moves `position` onto the grid of `step` along those basis directions the handle moves. */
export function snapPosition(position: IPoint3, handle: GizmoHandle, basis: IPoint3[], step: number): IPoint3 {
	let out = position;
	AXES.forEach((name, i) => {
		if (handle.indexOf(name) === -1) return;
		const along = dot(position, basis[i]);
		out = offset(out, basis[i], snap(along, step) - along);
	});
	return out;
}
