<template>
	<TransformHandle
		ref="axes"
		:camera="camera"
		:width="width"
		:height="height"
		:mode="rotates ? 'rotate' : 'translate'"
		:position="position"
		:space="handle.space"
		:angles="handle.placement"
		:turns="handle.turns"
		:begin="begin"
	>
		<div v-if="eyeLine" class="eye-line" :style="eyeLine"></div>
	</TransformHandle>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { Matrix4, Vector3 } from 'three';
import TransformHandle, { lineStyle } from './TransformHandle.vue';
import type { Angle, Axis } from './TransformHandle.vue';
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

// How far ahead of the weapon's root the eye line goes, in metres.
const eyeLineEnd = 1.5;
// Centimetres and degrees: the steps of a drag, and those with Ctrl held.
const positionSteps = { free: 0.01, ctrl: 0.1 };
const angleSteps = { free: 0.1, ctrl: 5 };
const wrapAngle = (degrees: number) => degrees - 360 * Math.round(degrees / 360);
const round = (value: number, step: number) => Number((Math.round(value / step) * step).toFixed(2));

@Component({ components: { TransformHandle } })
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

	get position() {
		const { forward, up, right } = this.handle.placement;
		return new Vector3(-right / 100, up / 100, forward / 100);
	}

	get eyeLine() {
		if (!this.eye) return null;
		const [from, to] = [this.eye.position.z, eyeLineEnd].map((z) => {
			const point = pointAt(this.eye!, z);
			return projectPoint(this.camera, this.width, this.height, point, this.handle.space);
		});
		if (from.depth <= 0 || to.depth <= 0) return null;
		return lineStyle(from, to);
	}

	dragPlacement(dragged: Axis, steps: { free: number; ctrl: number }) {
		const { handle } = this;
		let placement: Placement | null = null;
		return {
			change: (values: Partial<Placement>, { ctrlKey }: MouseEvent) => {
				placement = { ...handle.placement };
				for (const [key, value] of Object.entries(values))
					placement[key as keyof Placement] = round(value!, ctrlKey ? steps.ctrl : steps.free);
				handle.drag(placement);
			},
			end: (released: boolean) => {
				if (released && placement) handle.drop(placement, dragged);
				else handle.cancel();
			}
		};
	}

	begin(e: MouseEvent, name: Axis) {
		if (name === 'middle') return null;
		const start = this.handle.placement[name];
		const turns = this.rotates;
		const { change, end } = this.dragPlacement(name, turns ? angleSteps : positionSteps);
		return {
			update: (amount: number, event: MouseEvent) =>
				change({ [name]: turns ? wrapAngle(start + amount) : start + amount * 100 }, event),
			end
		};
	}

	// Moves it with the mouse, as far from the camera as it is now.
	grab(e: MouseEvent) {
		const { camera, height, handle, position } = this;
		const axes = this.$refs.axes as TransformHandle;
		const axis = ({ x, y, z }: { x: number; y: number; z: number }) => {
			const direction = new Vector3(x, y, z);
			return handle.space ? direction.transformDirection(new Matrix4().copy(handle.space).invert()) : direction;
		};
		const [across, up] = [axis(camera.left), axis(camera.up)];
		const metresPerPixel = axes.origin.depth / focalLength(camera, height);
		const { change, end } = this.dragPlacement('middle', positionSteps);
		const update = (dx: number, dy: number, event: MouseEvent) => {
			const to = position
				.clone()
				.addScaledVector(across, dx * metresPerPixel)
				.addScaledVector(up, -dy * metresPerPixel);
			change({ forward: to.z * 100, up: to.y * 100, right: -to.x * 100 }, event);
		};
		axes.track(e, 'middle', update, end);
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
</style>
