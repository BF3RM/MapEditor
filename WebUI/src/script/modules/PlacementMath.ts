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
	/** Turned by this much. */
	heading: number;
	/** And by up to this much more to both sides. */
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

// The straight pieces of a curve between two of its points.
const CURVE_STEPS = 12;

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

/** A smooth line through the points, or the straight one. */
export function curveThrough(points: Point[], smooth: boolean, closed: boolean): Point[] {
	if (points.length < 2) return points;
	const count = points.length;
	const isLoop = closed && count > 2;
	const at = (i: number) => points[isLoop ? (i + count) % count : Math.max(0, Math.min(count - 1, i))];
	const line = [points[0]];

	for (let i = 0; i < (isLoop ? count : count - 1); i++) {
		const [a, b, c, d] = [at(i - 1), at(i), at(i + 1), at(i + 2)];
		for (let step = 1; smooth && step < CURVE_STEPS; step++) {
			// Catmull-Rom: the line goes through b and c, and on the way it turns from a-c to b-d.
			const t = step / CURVE_STEPS;
			const mix = (key: 'x' | 'y' | 'z') =>
				b[key] +
				0.5 *
					t *
					(c[key] -
						a[key] +
						t *
							(2 * a[key] -
								5 * b[key] +
								4 * c[key] -
								d[key] +
								t * (3 * (b[key] - c[key]) + d[key] - a[key])));
			line.push({ x: mix('x'), y: mix('y'), z: mix('z') });
		}
		line.push(c);
	}
	return line;
}

/** Points on the line, each spacing metres of the line after the one before it, and the way the line goes there. */
export function pointsAlong(line: Point[], spacing: number, limit: number, closed = false) {
	const points: { position: Point; direction: Point }[] = [];
	const length = line.slice(1).reduce((sum, point, i) => sum + distance(line[i], point), 0);
	// On a loop the last one would stand in the first one.
	const end = closed ? length - spacing / 2 : length;
	let walked = 0;

	for (let i = 1; i < line.length && points.length < limit; i++) {
		const step = distance(line[i - 1], line[i]);
		const direction = normalized(add(line[i], line[i - 1], -1));
		while (step > 0 && points.length < limit) {
			const next = points.length * spacing;
			if (next > walked + step + 1e-6 || next > end + 1e-6) break;
			points.push({ position: add(line[i - 1], direction, next - walked), direction });
		}
		walked += step;
	}
	return points;
}

/** How an object stands on a point of the ground. Its forward goes along direction as far as the ground allows it. */
export function poseOn(
	point: Point,
	normal: Point,
	settings: PlacementSettings,
	random: Random,
	direction: Point = { x: 0, y: 0, z: 1 }
): Pose {
	const between = (min: number, max: number) => min + (max - min) * random();
	const ground = settings.align ? normal : UP;

	const [side] = planeAxes(ground);
	const lean = rotated(side, ground, between(0, 360));
	const up = rotated(ground, lean, between(0, settings.tilt));

	const isAlongUp = Math.abs(dot(up, direction)) > 0.99;
	const ahead = isAlongUp ? cross(up, Math.abs(up.x) > 0.9 ? UP : { x: 1, y: 0, z: 0 }) : direction;
	const turn = settings.heading + between(-settings.turn, settings.turn);
	const left = rotated(normalized(cross(up, ahead)), up, turn);
	const scale = between(settings.minScale, settings.maxScale);

	return {
		left: scaled(left, scale),
		up: scaled(up, scale),
		forward: scaled(cross(left, up), scale),
		trans: add(point, ground, settings.offset)
	};
}

/** The box of an object along its own axes, before any scale. */
export interface Box {
	min: Point;
	max: Point;
}

/** How an object lies: on which of the six sides of its box, and turned by how much. */
export interface Rest {
	side: number;
	turn: number;
	scale: number;
}

const AXES: Point[] = [{ x: 1, y: 0, z: 0 }, UP, { x: 0, y: 0, z: 1 }];

/** The half length of the box along its three axes. */
function halfSizes(box: Box) {
	return [box.max.x - box.min.x, box.max.y - box.min.y, box.max.z - box.min.z].map((size) => size / 2);
}

/** A side of the box to lie on. A thing that falls ends on a big side that keeps it low, and seldom on a small one. */
export function pickSide(box: Box, random: Random): number {
	const [x, y, z] = halfSizes(box).map((half) => Math.max(half, 0.001));
	const weights = [(y * z) / x, (x * z) / y, (x * y) / z];
	return pickWeighted([...weights, ...weights], random);
}

/** Where the axes of the object point when it lies on the plane with this normal. */
function restAxes(normal: Point, { side, turn }: Rest) {
	const axis = side % 3;
	const up = scaled(AXES[axis], side < 3 ? 1 : -1);
	const ahead = AXES[(axis + 1) % 3];
	const aside = cross(up, ahead);

	const angle = (turn * Math.PI) / 180;
	const direction = { x: Math.cos(angle), y: 0, z: Math.sin(angle) };
	const flat = add(direction, normal, -dot(direction, normal));
	const tangent = dot(flat, flat) > 0.01 ? normalized(flat) : planeAxes(normal)[0];
	const bitangent = cross(normal, tangent);

	const turned = (a: Point) => add(add(scaled(normal, dot(a, up)), tangent, dot(a, ahead)), bitangent, dot(a, aside));
	return { axis, tangent, bitangent, turned };
}

/** The corners of the side that the object lies on, one after the other around it. */
export function footprint(point: Point, normal: Point, box: Box, rest: Rest): Point[] {
	const { axis, tangent, bitangent } = restAxes(normal, rest);
	const halves = halfSizes(box);
	const a = halves[(axis + 1) % 3] * rest.scale;
	const b = halves[(axis + 2) % 3] * rest.scale;
	return [
		[a, b],
		[-a, b],
		[-a, -b],
		[a, -b]
	].map(([along, across]) => add(add(point, tangent, along), bitangent, across));
}

/**
 * How an object lies on the ground. corners is the ground below the four corners of its footprint, or null where there
 * is none. The object lies on the plane through them, and as high as the highest of them holds it.
 */
export function restOn(
	point: Point,
	normal: Point,
	corners: (Point | null)[],
	box: Box,
	rest: Rest,
	offset: number
): Pose {
	const ground = corners.filter((corner): corner is Point => !!corner);
	let plane = normal;
	if (ground.length === 4) {
		const fitted = normalized(cross(add(ground[2], ground[0], -1), add(ground[3], ground[1], -1)));
		const facing = dot(fitted, normal) < 0 ? scaled(fitted, -1) : fitted;
		// At a wall or a step the four corners make no plane to lie on.
		if (dot(facing, normal) > 0.7) plane = facing;
	}

	const { axis, turned } = restAxes(plane, rest);
	const height = Math.max(0, ...ground.map((corner) => dot(add(corner, point, -1), plane)));
	const center = turned(scaled(add(box.min, box.max), rest.scale / 2));
	const middle = add(point, plane, height + halfSizes(box)[axis] * rest.scale + offset);
	const [left, up, forward] = AXES.map((a) => scaled(turned(a), rest.scale));
	return { left, up, forward, trans: add(middle, center, -1) };
}
