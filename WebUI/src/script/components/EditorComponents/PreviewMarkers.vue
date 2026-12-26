<template>
	<div>
		<div
			v-for="marker in shown"
			:key="marker.id"
			class="marker"
			:class="{ open: marker.isOpen }"
			:style="marker.style"
			:title="marker.label"
			@mousedown.stop="$emit('grab', marker.id, $event)"
			@click="$emit('pick', marker.id)"
		>
			{{ marker.text }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { projectPoint } from './EnginePreview';
import type { PreviewCameraView, PreviewMarker } from './EnginePreview';

// In pixels, as in the style.
const markerSize = 20;

// Places of the previewed asset, drawn over its picture.
@Component
export default class PreviewMarkers extends Vue {
	@Prop({ required: true }) markers!: PreviewMarker[];
	// The camera of the last rendered view.
	@Prop({ required: true }) camera!: PreviewCameraView;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;

	// A marker that would cover another one goes to the right of it. The open one stays, because its handle is there.
	get shown() {
		const placed: { x: number; y: number }[] = [];
		return this.markers
			.slice()
			.sort((a, b) => Number(!!b.isOpen) - Number(!!a.isOpen))
			.map((marker) => ({ marker, at: projectPoint(this.camera, this.width, this.height, marker.at) }))
			.filter(({ at }) => at.depth > 0)
			.map(({ marker, at: { x, y } }) => {
				const covered = () => placed.find((other) => Math.hypot(other.x - x, other.y - y) < markerSize);
				// One pixel more, because the sum can round to a place that is still covered.
				for (let other = covered(); other; other = covered()) x = other.x + markerSize + 1;
				placed.push({ x, y });
				return { ...marker, style: { left: x + 'px', top: y + 'px' } };
			});
	}
}
</script>
<style lang="scss" scoped>
.marker {
	position: absolute;
	display: flex;
	align-items: center;
	justify-content: center;
	width: 20px;
	height: 20px;
	margin: -10px 0 0 -10px;
	background-color: rgba(30, 33, 37, 0.85);
	border: 2px solid #abb3bd;
	border-radius: 10px;
	color: #f2f6fb;
	font-size: 12px;
	font-weight: 700;
	cursor: pointer;
}
.marker:hover {
	border-color: #fff;
}
.marker.open {
	background-color: #2566a8;
	border-color: #65b5ed;
}
</style>
