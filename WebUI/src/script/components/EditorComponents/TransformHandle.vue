<template>
	<div class="transform-handle" :class="{ 'dragging-handle': dragged }">
		<slot />
		<template v-if="mode === 'rotate'">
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
					:title="title(ring)"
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
				:title="title(arm)"
				:style="arm.style"
				@mousedown="move($event, arm)"
			>
				<div class="shaft"></div>
				<div class="tip" :class="{ square: mode === 'scale' }"></div>
			</div>
			<div
				v-if="hasCentre && origin.depth > 0"
				class="centre"
				:class="{ dragged: dragged === 'middle' }"
				:style="{ left: origin.x + 'px', top: origin.y + 'px' }"
				:title="mode === 'scale' ? 'Drag to scale all axes' : 'Shift and drag to place on a surface'"
				@mousedown="centre"
			></div>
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

type Side = 'forward' | 'up' | 'right';
export type Angle = 'turn' | 'tilt' | 'roll';
export type Axis = Side | Angle | 'middle';

export interface HandleDrag {
	update: (amount: number, e: MouseEvent) => void;
	end: (released: boolean) => void;
}

interface ScreenVector {
	x: number;
	y: number;
}

interface Arm {
	name: Side;
	axis: Vector3;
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
// An axis that points at the camera has no direction to drag in.
const shortestArm = 18;
// Below this cosine of the angle to the camera the mouse follows the front of a ring, not its circle.
const flatRing = 0.35;
const directions: Record<Side, Vector3> = {
	forward: new Vector3(0, 0, 1),
	up: new Vector3(0, 1, 0),
	right: new Vector3(-1, 0, 0)
};

const cross = (a: ScreenVector, b: ScreenVector) => a.x * b.y - a.y * b.x;

export function lineStyle(from: ScreenVector, to: ScreenVector) {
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
export default class TransformHandle extends Vue {
	@Prop({ required: true }) camera!: PreviewCameraView;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;
	@Prop({ required: true }) mode!: string;
	@Prop({ default: false }) canPlace!: boolean;
	@Prop({ default: () => new Vector3() }) position!: Vector3;
	// The space of the position and the axes, when it is not that of the camera.
	@Prop({ default: null }) space!: Matrix4 | null;
	@Prop({ required: true }) begin!: (event: MouseEvent, name: Axis, axis: Vector3) => HandleDrag | null;
	// In the preview, right is negative X. Its rings follow the angles of the fields.
	@Prop({ default: null }) angles!: { turn: number; tilt: number } | null;
	@Prop({ default: null }) turns!: Angle[] | null;

	stopDrag: (() => void) | null = null;
	dragged: Axis | null = null;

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
				const axis = directions[name].clone();
				if (!this.angles && name === 'right') axis.negate();
				const end = this.project(position.clone().addScaledVector(axis, reach));
				const x = end.x - origin.x;
				const y = end.y - origin.y;
				return {
					name,
					axis,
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
		const { turn, tilt } = this.angles ?? { turn: 0, tilt: 0 };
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
		return rings.filter(({ name }) => this.turns?.includes(name) ?? true);
	}

	get hasCentre() {
		return this.mode === 'scale' || (this.canPlace && this.mode === 'translate');
	}

	project(point: Vector3) {
		return projectPoint(this.camera, this.width, this.height, point, this.space);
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
		const along = (dx: number, dy: number) => (dx * x + dy * y) / (x * x + y * y);
		if (this.mode === 'scale') {
			const rect = this.$el.getBoundingClientRect();
			const start = along(e.clientX - rect.left - this.origin.x, e.clientY - rect.top - this.origin.y);
			if (start <= 0) return;
			this.press(e, arm.name, arm.axis, (dx, dy) => 1 + along(dx, dy) / start);
		} else {
			this.press(e, arm.name, arm.axis, along);
		}
	}

	centre(e: MouseEvent) {
		if (this.mode === 'translate' && !e.shiftKey) return;
		this.press(e, 'middle', new Vector3(), (dx, dy) => 1 - dy / 200);
	}

	title({ name }: Arm | Ring) {
		if (this.angles) return 'Drag to ' + (this.mode === 'translate' ? 'move ' : '') + name;
		const axis = { right: 'X', up: 'Y', forward: 'Z', tilt: 'X', turn: 'Y', roll: 'Z' }[name];
		return 'Drag to ' + this.mode + ' ' + axis;
	}

	turn(e: MouseEvent, ring: Ring, piece: Ring['pieces'][number]) {
		const turnedBy = this.turning(ring, piece.angle);
		this.press(e, ring.name, ring.axis, (dx, dy) => turnedBy(dx, dy) * DEGREES);
	}

	// How far a mouse that grabbed the ring at an angle turns it, in radians.
	turning({ axis, start, quarter }: Ring, grabbed: number): (dx: number, dy: number) => number {
		const { trans } = this.camera;
		const camera = new Vector3(trans.x, trans.y, trans.z);
		if (this.space) camera.applyMatrix4(new Matrix4().copy(this.space).invert());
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

	press(e: MouseEvent, name: Axis, axis: Vector3, change: (dx: number, dy: number) => number) {
		if (e.button !== 0 || this.stopDrag) return;
		const drag = this.begin(e, name, axis);
		if (!drag) return;
		this.track(e, name, (dx, dy, event) => drag.update(change(dx, dy), event), drag.end);
	}

	track(
		e: MouseEvent,
		name: Axis,
		update: (dx: number, dy: number, event: MouseEvent) => void,
		end: (released: boolean) => void
	) {
		if (e.button !== 0) return;
		e.stopPropagation();
		this.stopDrag?.();

		this.dragged = name;
		this.stopDrag = trackDrag(e, update, (released) => {
			this.stopDrag = null;
			this.dragged = null;
			end(released);
		});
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
.transform-handle {
	position: absolute;
	left: 0;
	top: 0;
	width: 100%;
	height: 100%;
	pointer-events: none;
}
.arm,
.piece,
.centre {
	pointer-events: auto;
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
.square {
	border-radius: 0;
}
.centre {
	position: absolute;
	width: 16px;
	height: 16px;
	margin: -8px;
	background-color: #e0e4e9;
	cursor: move;
}
// Gameface has no currentColor.
@each $name, $color in (forward: #65b5ed, roll: #65b5ed, up: #7bc96f, turn: #7bc96f, right: #e8705f, tilt: #e8705f) {
	.#{$name} .shaft,
	.#{$name} .tip {
		background-color: $color;
	}
}
// The mouse can cross the other axes during a drag.
.dragging-handle .arm,
.dragging-handle .piece,
.dragging-handle .centre {
	pointer-events: none;
}
.centre:hover,
.centre.dragged,
.ring:hover .shaft,
.arm:hover .shaft,
.arm:hover .tip,
.dragged .shaft,
.dragged .tip {
	background-color: #fff;
}
</style>
