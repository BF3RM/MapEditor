/**
 * The X/Y/Z angles shown for a rotation. One rotation has many: (0, 120, 0) and (-180, 60, -180)
 * are the same one. So angles worked out again from the rotation can differ from the typed ones,
 * and the next edit then starts from numbers nobody entered.
 *
 * Imports nothing, so WebUI/tests can run it offline.
 */
export interface IAngles {
	x: number;
	y: number;
	z: number;
}

export interface IRotation extends IAngles {
	w: number;
}

const RAD = Math.PI / 180;
// Largest difference of a quaternion that is still the same rotation (about 0.002 degrees).
const SAME = 2e-5;
const MAX_SENT = 100;

/** Angles in degrees, applied in the order of three's Euler 'XYZ'. */
export function toRotation(a: IAngles): IRotation {
	const [c1, c2, c3] = [a.x, a.y, a.z].map((d) => Math.cos((d * RAD) / 2));
	const [s1, s2, s3] = [a.x, a.y, a.z].map((d) => Math.sin((d * RAD) / 2));
	return {
		x: s1 * c2 * c3 + c1 * s2 * s3,
		y: c1 * s2 * c3 - s1 * c2 * s3,
		z: c1 * c2 * s3 + s1 * s2 * c3,
		w: c1 * c2 * c3 - s1 * s2 * s3
	};
}

export function isSameRotation(a: IRotation, b: IRotation): boolean {
	const distance = (sign: number) =>
		Math.hypot(a.x - sign * b.x, a.y - sign * b.y, a.z - sign * b.z, a.w - sign * b.w);
	return Math.min(distance(1), distance(-1)) < SAME;
}

/** Of the two sets of angles for a rotation, the one that turns least: (0, 120, 0) over (-180, 60, -180). */
export function simplest(a: IAngles): IAngles {
	const wrap = (d: number) => (d > 180 ? d - 360 : d <= -180 ? d + 360 : d);
	const other = { x: wrap(a.x + 180), y: wrap(180 - a.y), z: wrap(a.z + 180) };
	const size = (v: IAngles) => Math.abs(v.x) + Math.abs(v.y) + Math.abs(v.z);
	return size(other) < size(a) - 1e-6 ? other : a;
}

export class EulerField {
	// Typed angles whose rotation has not come back yet, oldest first. It comes back a frame later;
	// while a value is dragged the next ones have been sent by then.
	private sent: IRotation[] = [];

	/** The user entered these angles. */
	public type(angles: IAngles): IRotation {
		const rotation = toRotation(angles);
		this.sent.push(rotation);
		if (this.sent.length > MAX_SENT) {
			this.sent.shift();
		}
		return rotation;
	}

	/** Is this rotation what the user entered? Then the fields already show it and must not change. */
	public isTyped(rotation: IRotation): boolean {
		for (let i = this.sent.length - 1; i >= 0; i--) {
			if (isSameRotation(this.sent[i], rotation)) {
				// Keep this one: the server reports it once more.
				this.sent.splice(0, i);
				return true;
			}
		}
		this.sent = [];
		return false;
	}
}
