<template>
	<div :class="{ 'dragging-handle': dragged }">
		<div v-if="eyeLine" class="eye-line" :style="eyeLine"></div>
		<template v-if="rotates">
			<div
				v-for="ring in rings"
				:key="ring.name"
				class="ring"
				:class="[ring.name, { dragged: dragged === ring.name }]"
			>
				<div
					v-for="(piece, index) in ring.pieces"
					:key="index"
					class="piece"
					:class="{ behind: piece.isBehind }"
					:style="piece.style"
					:title="'Drag to ' + ring.name"
					@mousedown="turn($event, ring, piece)"
				>
					<div class="shaft"></div>
				</div>
			</div>
		</template>
		<template v-else>
			<div
				v-for="arm in arms"
				:key="arm.name"
				class="arm"
				:class="[arm.name, { dragged: dragged === arm.name }]"
				:title="'Drag to move ' + arm.name"
				:style="arm.style"
				@mousedown="move($event, arm)"
			>
				<div class="shaft"></div>
				<div class="tip"></div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { Euler, Matrix4, Vector3 } from 'three';
import { trackDrag } from '@/script/modules/Drag';
import { keyName } from '@/script/modules/Graph';
import { focalLength, projectPoint } from './EnginePreview';
import type { PreviewCameraView } from './EnginePreview';
import { pointAt } from './Weapon/WeaponSight';
import type { Eye } from './Weapon/WeaponSight';

// Centimetres and degrees in the space of a handle.
export interface Placement {
	forward: number;
	up: number;
	right: number;
	turn: number;
	tilt: number;
	roll: number;
}

// Something that the author can drag in an engine preview. drag and drop get the placement of the press with the
// dragged value changed.
export interface MoveHandle {
	placement: Placement;
	// The rotations that can change. All of them when it is not set.
	turns?: Angle[];
	// Its space in that of the previewed asset, when it is another one.
	space?: Matrix4;
	// The marker at its place, which moves it too.
	marker?: string;
	drag: (placement: Placement) => void;
	// dragged is 'middle' when several distances changed.
	drop: (placement: Placement, dragged: keyof Placement | 'middle') => void;
	// The drag ended without a drop.
	cancel: () => void;
}

type Side = 'forward' | 'up' | 'right';
type Angle = 'turn' | 'tilt' | 'roll';

interface ScreenVector {
	x: number;
	y: number;
}

interface Arm {
	name: Side;
	// Pixels for each metre along the axis.
	perMetre: ScreenVector;
	length: number;
	style: Record<string, string>;
}

interface Ring {
	name: Angle;
	axis: Vector3;
	// Where the ring is at 0 and at 90 degrees, in pixels from its centre.
	start: ScreenVector;
	quarter: ScreenVector;
	pieces: { angle: number; isBehind: boolean; style: Record<string, string> }[];
}

const DEGREES = 180 / Math.PI;
const handleSize = 70;
const piecesOfRing = 48;
// How far ahead of the weapon's root the eye line goes, in metres.
const eyeLineEnd = 1.5;
// An axis that points at the camera has no direction to drag in.
const shortestArm = 12;
// Below this cosine of the angle to the camera the mouse follows the front of a ring, not its circle.
const flatRing = 0.35;
// Centimetres and degrees: the steps of a drag, and those with Ctrl held.
const positionSteps = { free: 0.01, ctrl: 0.1 };
const angleSteps = { free: 0.1, ctrl: 5 };
const directions: Record<Side, Vector3> = {
	forward: new Vector3(0, 0, 1),
	up: new Vector3(0, 1, 0),
	right: new Vector3(-1, 0, 0)
};

const cross = (a: ScreenVector, b: ScreenVector) => a.x * b.y - a.y * b.x;
const wrapAngle = (degrees: number) => degrees - 360 * Math.round(degrees / 360);
const round = (value: number, step: number) => Number((Math.round(value / step) * step).toFixed(2));

function lineStyle(from: ScreenVector, to: ScreenVector) {
	const x = to.x - from.x;
	const y = to.y - from.y;
	return {
		left: from.x + 'px',
		top: from.y + 'px',
		width: Math.hypot(x, y) + 'px',
		transform: 'rotate(' + Math.atan2(y, x) * DEGREES + 'deg)'
	};
}

@Component
export default class PreviewMoveHandle extends Vue {
	@Prop({ required: true }) handle!: MoveHandle;
	// The camera of the last rendered view, in the space of the previewed asset.
	@Prop({ required: true }) camera!: PreviewCameraView;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;
	// Shows rings to turn it in place of the arms to move it.
	@Prop({ default: false }) rotates!: boolean;
	// Drawn as a line from the eye over the weapon.
	@Prop({ default: null }) eye!: Eye | null;

	stopDrag: (() => void) | null = null;
	dragged: Side | Angle | 'middle' | null = null;

	get position() {
		const { forward, up, right } = this.handle.placement;
		return new Vector3(-right / 100, up / 100, forward / 100);
	}

	get origin() {
		return this.project(this.position);
	}

	// The size of the handle in metres.
	get reach() {
		return (handleSize * this.origin.depth) / focalLength(this.camera, this.height);
	}

	get arms(): Arm[] {
		const { origin, position, reach } = this;
		if (origin.depth <= 0) return [];

		return (Object.keys(directions) as Side[])
			.map((name) => {
				const end = this.project(position.clone().addScaledVector(directions[name], reach));
				const x = end.x - origin.x;
				const y = end.y - origin.y;
				return {
					name,
					perMetre: { x: x / reach, y: y / reach },
					length: Math.hypot(x, y),
					style: lineStyle(origin, end)
				};
			})
			.filter((arm) => arm.length > shortestArm);
	}

	// The angles apply in the order turn, tilt, roll, so each ring lies in the plane that only its angle turns.
	get rings(): Ring[] {
		if (this.origin.depth <= 0) return [];
		const { turn, tilt } = this.handle.placement;
		const axesAt = (x: number, y: number) =>
			[new Vector3(1, 0, 0), new Vector3(0, 1, 0), new Vector3(0, 0, 1)].map((axis) =>
				axis.applyEuler(new Euler(x / DEGREES, y / DEGREES, 0, 'YXZ'))
			);
		const [x, y, z] = axesAt(0, 0);
		const [turnedX, turnedY, turnedZ] = axesAt(0, turn);
		const [tiltedX, tiltedY, tiltedZ] = axesAt(tilt, turn);
		const rings = [
			this.ring('turn', y, z, x),
			this.ring('tilt', turnedX, turnedY, turnedZ),
			this.ring('roll', tiltedZ, tiltedX, tiltedY)
		];
		return rings.filter(({ name }) => this.handle.turns?.includes(name) ?? true);
	}

	get eyeLine() {
		if (!this.eye) return null;
		const [from, to] = [this.eye.position.z, eyeLineEnd].map((z) => {
			const point = pointAt(this.eye!, z);
			return this.project(new Vector3(point.x, point.y, point.z));
		});
		if (from.depth <= 0 || to.depth <= 0) return null;
		return lineStyle(from, to);
	}

	project(point: Vector3) {
		const { space } = this.handle;
		return projectPoint(this.camera, this.width, this.height, space ? point.clone().applyMatrix4(space) : point);
	}

	// start and quarter are where the ring is at 0 and at 90 degrees.
	ring(name: Angle, axis: Vector3, start: Vector3, quarter: Vector3): Ring {
		const { origin, position, reach } = this;
		const points = Array.from({ length: piecesOfRing + 1 }, (_, index) => {
			const angle = (index / piecesOfRing) * 2 * Math.PI;
			const direction = start.clone().multiplyScalar(Math.cos(angle)).addScaledVector(quarter, Math.sin(angle));
			return { angle, ...this.project(position.clone().addScaledVector(direction, reach)) };
		});
		return {
			name,
			axis,
			start: this.onScreen(start),
			quarter: this.onScreen(quarter),
			pieces: points.slice(1).map((point, index) => ({
				angle: points[index].angle,
				isBehind: point.depth > origin.depth + reach / 2,
				style: lineStyle(points[index], point)
			}))
		};
	}

	// Pixels from the centre of the handle to its edge in a direction.
	onScreen(direction: Vector3): ScreenVector {
		const end = this.project(this.position.clone().addScaledVector(direction, this.reach));
		return { x: end.x - this.origin.x, y: end.y - this.origin.y };
	}

	move(e: MouseEvent, arm: Arm) {
		const { x, y } = arm.perMetre;
		const start = this.handle.placement[arm.name];
		this.press(e, arm.name, positionSteps, (dx, dy) => {
			const metres = (dx * x + dy * y) / (x * x + y * y);
			return { [arm.name]: start + metres * 100 };
		});
	}

	// Moves it with the mouse, as far from the camera as it is now.
	grab(e: MouseEvent) {
		const { camera, height, handle, position, origin } = this;
		const axis = ({ x, y, z }: { x: number; y: number; z: number }) => {
			const direction = new Vector3(x, y, z);
			return handle.space ? direction.transformDirection(new Matrix4().copy(handle.space).invert()) : direction;
		};
		const [across, up] = [axis(camera.left), axis(camera.up)];
		const metresPerPixel = origin.depth / focalLength(camera, height);
		this.press(e, 'middle', positionSteps, (dx, dy) => {
			const to = position
				.clone()
				.addScaledVector(across, dx * metresPerPixel)
				.addScaledVector(up, -dy * metresPerPixel);
			return { forward: to.z * 100, up: to.y * 100, right: -to.x * 100 };
		});
	}

	turn(e: MouseEvent, ring: Ring, piece: Ring['pieces'][number]) {
		const start = this.handle.placement[ring.name];
		const turnedBy = this.turning(ring, piece.angle);
		this.press(e, ring.name, angleSteps, (dx, dy) => ({
			[ring.name]: wrapAngle(start + turnedBy(dx, dy) * DEGREES)
		}));
	}

	// How far a mouse that grabbed the ring at an angle turns it, in radians.
	turning({ axis, start, quarter }: Ring, grabbed: number): (dx: number, dy: number) => number {
		const { trans } = this.camera;
		const camera = new Vector3(trans.x, trans.y, trans.z);
		if (this.handle.space) camera.applyMatrix4(new Matrix4().copy(this.handle.space).invert());
		const toCamera = camera.sub(this.position).normalize();
		if (Math.abs(axis.dot(toCamera)) < flatRing) {
			const { x, y } = this.onScreen(new Vector3().crossVectors(axis, toCamera).normalize());
			return (dx, dy) => (dx * x + dy * y) / (x * x + y * y);
		}

		const x = start.x * Math.cos(grabbed) + quarter.x * Math.sin(grabbed);
		const y = start.y * Math.cos(grabbed) + quarter.y * Math.sin(grabbed);
		const area = cross(start, quarter);
		return (dx, dy) => {
			const mouse = { x: x + dx, y: y + dy };
			return Math.atan2(cross(start, mouse) / area, cross(mouse, quarter) / area) - grabbed;
		};
	}

	press(
		e: MouseEvent,
		name: Side | Angle | 'middle',
		steps: { free: number; ctrl: number },
		change: (dx: number, dy: number) => Partial<Placement>
	) {
		if (e.button !== 0) return;
		e.stopPropagation();
		this.stopDrag?.();

		const { handle } = this;
		let placement: Placement | null = null;

		this.dragged = name;
		this.stopDrag = trackDrag(
			e,
			(dx, dy, { ctrlKey }) => {
				placement = { ...handle.placement };
				for (const [key, value] of Object.entries(change(dx, dy)))
					placement[key as keyof Placement] = round(value!, ctrlKey ? steps.ctrl : steps.free);
				handle.drag(placement);
			},
			(released) => {
				this.stopDrag = null;
				this.dragged = null;
				if (released && placement) handle.drop(placement, name);
				else handle.cancel();
			}
		);
	}

	// Takes the drag back before the level sees the key.
	escape(e: KeyboardEvent) {
		if (!this.stopDrag || keyName(e) !== 'escape') return;
		e.stopPropagation();
		this.stopDrag();
	}

	mounted() {
		document.addEventListener('keydown', this.escape, true);
	}

	beforeDestroy() {
		document.removeEventListener('keydown', this.escape, true);
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
.eye-line {
	position: absolute;
	height: 1px;
	transform-origin: 0 50%;
	background-color: #ff5a4a;
	pointer-events: none;
}
.arm,
.piece {
	position: absolute;
	height: 14px;
	margin-top: -7px;
	transform-origin: 0 50%;
	cursor: move;
}
.shaft {
	position: absolute;
	left: 0;
	right: 8px;
	top: 6px;
	height: 2px;
}
.piece .shaft {
	right: 0;
}
.behind {
	opacity: 0.35;
	pointer-events: none;
}
.tip {
	position: absolute;
	right: 0;
	top: 2px;
	width: 10px;
	height: 10px;
	border-radius: 5px;
}
// Gameface has no currentColor.
@each $name, $color in (forward: #65b5ed, roll: #65b5ed, up: #7bc96f, turn: #7bc96f, right: #e8705f, tilt: #e8705f) {
	.#{$name} .shaft,
	.#{$name} .tip {
		background-color: $color;
	}
}
// The mouse can cross the other axes during a drag.
.dragging-handle {
	pointer-events: none;
}
.ring:hover .shaft,
.arm:hover .shaft,
.arm:hover .tip,
.dragged .shaft,
.dragged .tip {
	background-color: #fff;
}
</style>
