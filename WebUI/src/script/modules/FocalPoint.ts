// The point the camera orbits and zooms around (THREEManager: F, Alt+LMB, Alt+RMB).
// Imports nothing on purpose: tests/run.sh compiles and tests it on its own.

export interface IPoint {
	x: number;
	y: number;
	z: number;
}

/** Orbit distance when there is nothing in front of the camera to take it from. */
const DEFAULT_DEPTH = 10;
const MIN_DEPTH = 0.5;
/** Still "looking at" a point when it is within this fraction of its distance from the view line. */
const TOLERANCE = 0.01;

function depthOf(camera: IPoint, direction: IPoint, p: IPoint): number {
	return (p.x - camera.x) * direction.x + (p.y - camera.y) * direction.y + (p.z - camera.z) * direction.z;
}

function ahead(camera: IPoint, direction: IPoint, depth: number): IPoint {
	return {
		x: camera.x + direction.x * depth,
		y: camera.y + direction.y * depth,
		z: camera.z + direction.z * depth
	};
}

function distance(a: IPoint, b: IPoint): number {
	return Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z);
}

/** Whether the camera looks straight at `point`. `direction` is the unit view direction. */
export function isLookingAt(camera: IPoint, direction: IPoint, point: IPoint | null): boolean {
	if (!point) return false;
	const depth = depthOf(camera, direction, point);
	return depth > 0 && distance(ahead(camera, direction, depth), point) <= depth * TOLERANCE;
}

/**
 * The camera's focal point: `current` while the camera still looks at it. After flying elsewhere it is the
 * point straight ahead, as far away as `target` (the selection). It is on the view line either way, so
 * starting an orbit or a zoom does not turn or move the camera.
 */
export function focalPointFor(
	camera: IPoint,
	direction: IPoint,
	current: IPoint | null,
	target: IPoint | null
): IPoint {
	if (current && isLookingAt(camera, direction, current)) return current;
	const depth = target ? depthOf(camera, direction, target) : 0;
	return ahead(camera, direction, depth >= MIN_DEPTH ? depth : DEFAULT_DEPTH);
}

/** What F focuses: the centre of the selection, or its origin when the centre already has the focus. */
export function nextFocus(center: IPoint, origin: IPoint, current: IPoint | null, looking: boolean): IPoint {
	return looking && current && distance(current, center) < 1e-3 ? origin : center;
}
