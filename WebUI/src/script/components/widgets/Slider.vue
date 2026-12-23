<template>
	<div class="slider" @mousedown="start">
		<div class="fill" :style="{ width: percent }"></div>
		<div class="thumb" :style="{ left: percent }"></div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';

// A track with a thumb. Gameface has no range inputs. input fires with each move of the mouse, done
// when the button is released.
@Component
export default class Slider extends Vue {
	@Prop({ required: true }) value!: number;
	@Prop({ default: 0 }) min!: number;
	@Prop({ required: true }) max!: number;
	@Prop({ default: 1 }) step!: number;

	stopDrag: (() => void) | null = null;

	get percent() {
		const part = (this.value - this.min) / (this.max - this.min);
		return Math.min(1, Math.max(0, part)) * 100 + '%';
	}

	start(event: MouseEvent) {
		if (event.button !== 0) return;
		const track = this.$el.getBoundingClientRect();
		const set = (moved: number) => {
			const part = Math.min(1, Math.max(0, (event.clientX + moved - track.left) / track.width));
			const steps = Math.round((this.min + part * (this.max - this.min)) / this.step);
			const value = Math.round(steps * this.step * 10000) / 10000;
			if (value !== this.value) this.$emit('input', value);
		};
		this.stopDrag = trackDrag(event, set, (released) => released && this.$emit('done'));
		set(0);
	}

	beforeDestroy() {
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
.slider {
	position: relative;
	flex: 1 1 auto;
	min-width: 60px;
	height: 6px;
	border-radius: 3px;
	background-color: #1b1e22;
	cursor: pointer;
	/* a taller hit area than the visible track */
	border-top: 10px solid transparent;
	border-bottom: 10px solid transparent;
	background-clip: padding-box;
}
.fill {
	position: absolute;
	left: 0;
	top: 0;
	height: 6px;
	border-radius: 3px;
	background-color: #65b5ed;
}
.thumb {
	position: absolute;
	top: -4px;
	width: 14px;
	height: 14px;
	margin-left: -7px;
	border-radius: 7px;
	background-color: #fff;
	box-shadow: 0 0 4px rgba(0, 0, 0, 0.6);
}
</style>
