<template>
	<div>
		<div v-for="line in shown" :key="line.label" class="line" :class="line.axis" :style="line.style">
			<div class="label">{{ line.label }}</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { projectPoint } from './EnginePreview';
import type { PreviewLook } from './EnginePreview';

// The horizon and the limits of a look, as lines over the picture.
@Component
export default class PreviewGuides extends Vue {
	@Prop({ required: true }) look!: PreviewLook;
	@Prop({ required: true }) width!: number;
	@Prop({ required: true }) height!: number;

	get shown() {
		const { guides = [], transform, fov } = this.look;
		return guides.flatMap(({ label, axis, at }) => {
			const { x, y, depth } = projectPoint({ ...transform, fov }, this.width, this.height, at);
			const place = axis === 'across' ? y : x;
			if (depth <= 0 || place < 0 || place > (axis === 'across' ? this.height : this.width)) return [];
			return { label, axis, style: { [axis === 'across' ? 'top' : 'left']: Math.round(place) + 'px' } };
		});
	}
}
</script>
<style lang="scss" scoped>
.line {
	position: absolute;
	background-color: rgba(171, 179, 189, 0.45);
	pointer-events: none;
}
.across {
	left: 0;
	right: 0;
	height: 1px;
}
.down {
	top: 0;
	width: 1px;
	height: 100%;
}
.label {
	position: absolute;
	top: 4px;
	left: 6px;
	color: #d4d8dd;
	font-size: 12px;
	white-space: nowrap;
}
</style>
