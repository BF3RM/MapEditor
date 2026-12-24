// The geometry of the tools that place many objects: which object, where, and how it stands. It imports nothing, so
// tests/run.sh can test it without the game. All directions are unit vectors and all angles are in degrees.

export interface Point {
	x: number;
	y: number;
	z: number;
}

/** The axes and the position of an object, as LinearTransform has them. The scale is in the axes. */
export interface Pose {
	left: Point;
	up: Point;
	forward: Point;
	trans: Point;
}

export interface PlacementSettings {
	/** Turned by up to this much to both sides. */
	turn: number;
	/** Leans over by up to this much. */
	tilt: number;
	minScale: number;
	maxScale: number;
	/** Stands on the slope instead of upright. */
	align: boolean;
	/** Metres above the ground, or below it when negative. */
	offset: number;
}

export type Random = () => number;

const UP: Point = { x: 0, y: 1, z: 0 };

export const add = (a: Point, b: Point, factor = 1): Point => ({
	x: a.x + b.x * factor,
	y: a.y + b.y * factor,
	z: a.z + b.z * factor
});
export const scaled = (a: Point, factor: number): Point => ({ x: a.x * factor, y: a.y * factor, z: a.z * factor });
export const dot = (a: Point, b: Point) => a.x * b.x + a.y * b.y + a.z * b.z;
export const cross = (a: Point, b: Point): Point => ({
	x: a.y * b.z - a.z * b.y,
	y: a.z * b.x - a.x * b.z,
	z: a.x * b.y - a.y * b.x
});
export const distance = (a: Point, b: Point) => Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z);

export function normalized(a: Point): Point {
	const length = Math.hypot(a.x, a.y, a.z);
	return length > 0 ? scaled(a, 1 / length) : { ...UP };
}

/** Two directions on the plane with this normal. */
function planeAxes(normal: Point): [Point, Point] {
	const side = Math.abs(normal.y) > 0.99 ? { x: 1, y: 0, z: 0 } : UP;
	const a = normalized(cross(side, normal));
	return [a, cross(normal, a)];
}

/** Turns a around the axis. */
function rotated(a: Point, axis: Point, degrees: number): Point {
	const angle = (degrees * Math.PI) / 180;
	const along = scaled(axis, dot(axis, a) * (1 - Math.cos(angle)));
	return add(add(scaled(a, Math.cos(angle)), cross(axis, a), Math.sin(angle)), along);
}

/** The index of an entry, more often one with a higher weight. -1 when no entry has a weight. */
export function pickWeighted(weights: number[], random: Random): number {
	const total = weights.reduce((sum, weight) => sum + Math.max(0, weight), 0);
	let rest = random() * total;
	let last = -1;

	for (let i = 0; i < weights.length; i++) {
		if (!(weights[i] > 0)) continue;
		last = i;
		rest -= weights[i];
		if (rest < 0) return i;
	}
	return last;
}

/** Whether a point keeps the spacing to all the others. */
export function isFree(point: Point, others: Point[], spacing: number) {
	return others.every((other) => distance(point, other) >= spacing);
}

/** The centres of the brush on the way to a point, without the start. Empty while the way is shorter than a step. */
export function strokeSteps(from: Point, to: Point, step: number): Point[] {
	const count = Math.floor(distance(from, to) / step + 1e-6);
	const direction = normalized(add(to, from, -1));
	return Array.from({ length: count }, (_, i) => add(from, direction, step * (i + 1)));
}

/** Random points in a circle that keep the spacing to each other and to the taken ones. */
export function pointsInCircle(
	center: Point,
	normal: Point,
	radius: number,
	spacing: number,
	taken: Point[],
	limit: number,
	random: Random
): Point[] {
	const [a, b] = planeAxes(normal);
	const points: Point[] = [];
	const tries = Math.min(400, Math.ceil((8 * radius * radius) / (spacing * spacing)) + 4);
	const near = taken.filter((other) => distance(center, other) < radius + spacing);

	for (let i = 0; i < tries && points.length < limit; i++) {
		// The square root spreads them evenly over the area.
		const length = radius * Math.sqrt(random());
		const angle = random() * 2 * Math.PI;
		const point = add(add(center, a, Math.cos(angle) * length), b, Math.sin(angle) * length);
		if (isFree(point, near, spacing) && isFree(point, points, spacing)) points.push(point);
	}
	return points;
}

/** How an object stands on a point of the ground. */
export function poseOn(point: Point, normal: Point, settings: PlacementSettings, random: Random): Pose {
	const between = (min: number, max: number) => min + (max - min) * random();
	const ground = settings.align ? normal : UP;

	const [side] = planeAxes(ground);
	const lean = rotated(side, ground, between(0, 360));
	const up = rotated(ground, lean, between(0, settings.tilt));

	// Without a turn, forward is the forward of the level as far as the slope allows it.
	const level = Math.abs(up.z) > 0.99 ? { x: 0, y: up.z > 0 ? -1 : 1, z: 0 } : { x: 0, y: 0, z: 1 };
	const left = rotated(normalized(cross(up, level)), up, between(-settings.turn, settings.turn));
	const scale = between(settings.minScale, settings.maxScale);

	return {
		left: scaled(left, scale),
		up: scaled(up, scale),
		forward: scaled(cross(left, up), scale),
		trans: add(point, ground, settings.offset)
	};
}
