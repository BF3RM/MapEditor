<template>
	<div class="preview-view">
		<img v-if="viewId" :src="'fb://render-target/' + viewId" draggable="false" alt="" />
		<slot v-if="viewId" />
		<div v-if="message || !viewId" class="status">{{ message || 'Loading preview...' }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';

export interface PreviewCamera {
	yaw: number;
	pitch: number;
	zoom: number;
	panX: number;
	panY: number;
}

// Shows an engine render target and turns mouse input on it into camera changes.
@Component
export default class PreviewView extends Vue {
	@Prop({ required: true }) value!: PreviewCamera;
	@Prop({ default: 0 }) viewId!: number;
	@Prop({ default: '' }) message!: string;
	// The zoom the render target is drawn at, which sets how far a pan moves per pixel.
	@Prop({ required: true }) panZoom!: number;

	observer: ResizeObserver | null = null;
	stopDrag: (() => void) | null = null;

	mounted() {
		// Gameface drops Vue template listeners for some child events, so listen natively on the view.
		const view = this.$el as HTMLElement;
		view.addEventListener('mousedown', this.press);
		view.addEventListener('wheel', this.wheel, { passive: false });
		view.addEventListener('contextmenu', this.preventDefault);

		// An inactive dock tab is hidden with display: none, which reports a zero size here.
		if (typeof ResizeObserver !== 'undefined') {
			this.observer = new ResizeObserver(this.measure);
			this.observer.observe(view);
		} else {
			window.addEventListener('resize', this.measure);
		}
		this.measure();
	}

	beforeDestroy() {
		this.stopDrag?.();
		this.observer?.disconnect();
		window.removeEventListener('resize', this.measure);
	}

	measure() {
		const view = this.$el as HTMLElement;
		this.$emit('resize', Math.round(view.clientWidth), Math.round(view.clientHeight));
	}

	// Left drag orbits, right drag pans. Stopping the press keeps the level camera and picking out of it.
	press(e: MouseEvent) {
		if (e.button !== 0 && e.button !== 2) return;
		e.stopPropagation();
		this.stopDrag?.();

		const view = this.$el as HTMLElement;
		const start = this.value;
		const degrees = 180 / Math.max(1, view.clientWidth);
		const viewHeight = Math.max(1, view.clientHeight) * this.panZoom;
		this.stopDrag = trackDrag(e, (dx, dy) => {
			if (e.button === 2) {
				const panX = start.panX + dx / viewHeight;
				const panY = start.panY + dy / viewHeight;
				this.$emit('input', { ...this.value, panX, panY });
				return;
			}
			const angle = start.yaw - dx * degrees;
			const yaw = angle - 360 * Math.floor((angle + 180) / 360);
			const pitch = Math.max(-89, Math.min(89, start.pitch + dy * degrees));
			this.$emit('input', { ...this.value, yaw, pitch });
		});
	}

	wheel(e: WheelEvent) {
		e.preventDefault();
		e.stopPropagation();
		if (!e.deltaY) return;
		this.zoomBy(-Math.sign(e.deltaY));
	}

	zoomBy(steps: number) {
		const zoom = this.value.zoom * Math.pow(1.15, steps);
		this.$emit('input', { ...this.value, zoom: Math.max(0.25, Math.min(8, zoom)) });
	}

	preventDefault(e: Event) {
		e.preventDefault();
	}
}
</script>
<style lang="scss" scoped>
.preview-view {
	position: relative;
	flex: 1 1 auto;
	min-height: 0;
	overflow: hidden;
	background-color: #17191c;
	border: 1px solid #15181b;
	cursor: grab;
}
.preview-view:active {
	cursor: grabbing;
}
.preview-view img {
	position: absolute;
	left: 0;
	top: 0;
	width: 100%;
	height: 100%;
}
.status {
	position: absolute;
	left: 0;
	top: 0;
	padding: 4px 8px;
	font-size: 12px;
	color: #abb3bd;
}
</style>
