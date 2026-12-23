<template>
	<div>
		<div v-if="eyeLine" class="eye-line" :style="eyeLine"></div>
		<div
			v-for="arm in arms"
			:key="arm.name"
			class="arm"
			:class="arm.name"
			:title="'Drag to move ' + arm.name"
			:style="{
				left: origin.x + 'px',
				top: origin.y + 'px',
				width: arm.length + 'px',
				transform: 'rotate(' + arm.angle + 'deg)'
			}"
			@mousedown="press($event, arm)"
		>
			<div class="shaft"></div>
			<div class="tip"></div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { Vector3 } from 'three';
import { trackDrag } from '@/script/modules/Drag';
import type { PreviewCameraView } from './EnginePreview';
import { pointAt } from './Weapon/WeaponSight';
import type { Eye } from './Weapon/WeaponSight';

// A position in centimetres that the author can drag in an engine preview.
export interface MoveHandle {
	forward: number;
	up: number;
	right: number;
	drag: (position: MovePosition) => void;
	drop: (position: MovePosition) => void;
}

export type MovePosition = Pick<MoveHandle, 'forward' | 'up' | 'right'>;

type Axis = keyof MovePosition;

interface Arm {
	name: Axis;
	// Pixels for each metre along the axis.
	perMetre: { x: number; y: number };
	length: number;
	angle: number;
}

const armLength = 70;
// How far ahead of the weapon's root the eye line goes, in metres.
const eyeLineEnd = 1.5;
// An axis that points at the camera has no direction to drag in.
const shortestArm = 12;
const directions: Record<Axis, Vector3> = {
	forward: new Vector3(0, 0, 1),
	up: new Vector3(0, 1, 0),
	right: new Vector3(-1, 0, 0)
};

@Component
export default class PreviewMoveHandle extends Vue {
	@Prop({ required: true }) handle!: MoveHandle;
	// The camera of the last rendered view, in the space of the handle's position.
	@Prop({ required: true }) camera!: PreviewCameraView;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;
	// Drawn as a line from the eye over the weapon.
	@Prop({ default: null }) eye!: Eye | null;

	stopDrag: (() => void) | null = null;

	get position() {
		const { forward, up, right } = this.handle;
		return new Vector3(-right / 100, up / 100, forward / 100);
	}

	get focalLength() {
		return this.height / 2 / Math.tan(this.camera.fov / 2);
	}

	get origin() {
		return this.project(this.position);
	}

	get arms(): Arm[] {
		const { origin, position } = this;
		if (origin.depth <= 0) return [];
		const metres = (armLength * origin.depth) / this.focalLength;

		return (Object.keys(directions) as Axis[])
			.map((name) => {
				const end = this.project(position.clone().addScaledVector(directions[name], metres));
				const x = end.x - origin.x;
				const y = end.y - origin.y;
				return {
					name,
					perMetre: { x: x / metres, y: y / metres },
					length: Math.hypot(x, y),
					angle: (Math.atan2(y, x) * 180) / Math.PI
				};
			})
			.filter((arm) => arm.length > shortestArm);
	}

	get eyeLine() {
		if (!this.eye) return null;
		const [from, to] = [this.eye.position.z, eyeLineEnd].map((z) => {
			const point = pointAt(this.eye!, z);
			return this.project(new Vector3(point.x, point.y, point.z));
		});
		if (from.depth <= 0 || to.depth <= 0) return null;
		const x = to.x - from.x;
		const y = to.y - from.y;
		return {
			left: from.x + 'px',
			top: from.y + 'px',
			width: Math.hypot(x, y) + 'px',
			transform: 'rotate(' + (Math.atan2(y, x) * 180) / Math.PI + 'deg)'
		};
	}

	project(point: Vector3) {
		const { left, up, forward, trans } = this.camera;
		const offset = point.clone().sub(new Vector3(trans.x, trans.y, trans.z));
		const along = (axis: { x: number; y: number; z: number }) => offset.dot(new Vector3(axis.x, axis.y, axis.z));
		// The camera looks along -forward, with left to the right of the view.
		const depth = -along(forward);
		const scale = this.focalLength / depth;
		return { x: this.width / 2 + along(left) * scale, y: this.height / 2 - along(up) * scale, depth };
	}

	press(e: MouseEvent, arm: Arm) {
		if (e.button !== 0) return;
		e.stopPropagation();
		this.stopDrag?.();

		const { handle } = this;
		const { x, y } = arm.perMetre;
		const start: MovePosition = { forward: handle.forward, up: handle.up, right: handle.right };
		let moved: MovePosition | null = null;

		this.stopDrag = trackDrag(
			e,
			(dx, dy) => {
				const metres = (dx * x + dy * y) / (x * x + y * y);
				moved = { ...start, [arm.name]: Math.round((start[arm.name] + metres * 100) * 100) / 100 };
				handle.drag(moved);
			},
			(released) => released && moved && handle.drop(moved)
		);
	}

	beforeDestroy() {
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
.arm {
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
.tip {
	position: absolute;
	right: 0;
	top: 2px;
	width: 10px;
	height: 10px;
	border-radius: 5px;
}
// Gameface has no currentColor.
@each $arm, $color in (forward: #65b5ed, up: #7bc96f, right: #e8705f) {
	.#{$arm} .shaft,
	.#{$arm} .tip {
		background-color: $color;
	}
}
.arm:hover .shaft,
.arm:hover .tip {
	background-color: #fff;
}
</style>
