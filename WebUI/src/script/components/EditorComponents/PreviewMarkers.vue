<template>
	<div>
		<div
			v-for="marker in shown"
			:key="marker.id"
			class="marker"
			:class="{ open: marker.isOpen }"
			:style="marker.style"
			:title="marker.label"
			@mousedown.stop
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

// Places of the previewed asset, drawn over its picture.
@Component
export default class PreviewMarkers extends Vue {
	@Prop({ required: true }) markers!: PreviewMarker[];
	// The camera of the last rendered view.
	@Prop({ required: true }) camera!: PreviewCameraView;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;

	get shown() {
		return this.markers
			.map((marker) => {
				const { x, y, depth } = projectPoint(this.camera, this.width, this.height, marker.at);
				return { ...marker, depth, style: { left: x + 'px', top: y + 'px' } };
			})
			.filter(({ depth }) => depth > 0)
			.sort((a, b) => b.depth - a.depth);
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
