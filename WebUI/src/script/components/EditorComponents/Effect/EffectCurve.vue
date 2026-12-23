<template>
	<div class="curve">
		<div ref="area" class="area" :style="{ backgroundImage: background }">
			<canvas ref="canvas" width="560" height="140"></canvas>
			<div
				v-for="(value, index) in handles"
				:key="index"
				class="handle"
				:style="{ left: times[index] * 100 + '%', top: top(value) }"
				title="Drag up or down"
				@mousedown.prevent="startDrag($event, index)"
			></div>
		</div>
		<div class="axis">
			<span>{{ start }}</span>
			<span class="grow"></span>
			<span>{{ end }}</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { curveColor } from '@/script/modules/Chart';
import { trackDrag } from '@/script/modules/Drag';
import { cubicAt, cubicThrough, curveTimes } from '@/script/modules/EffectFields';
import type { Cubic } from '@/script/modules/EffectFields';

const steps = 80;

// A cubic curve from 0 to 1 with four points to drag. The game holds it between low and high.
@Component
export default class EffectCurve extends Vue {
	@Prop({ required: true }) value!: Cubic;
	@Prop({ required: true }) low!: number;
	@Prop({ required: true }) high!: number;
	@Prop({ default: '' }) background!: string;
	@Prop({ default: 'Start' }) start!: string;
	@Prop({ default: 'End' }) end!: string;

	times = curveTimes;
	dragged: number[] | null = null;
	stopDrag: (() => void) | null = null;

	get points() {
		return this.dragged || curveTimes.map((time) => cubicAt(this.value, time));
	}

	get cubic() {
		return this.dragged ? cubicThrough(this.dragged) : this.value;
	}

	get span() {
		return this.high - this.low || 1;
	}

	limit(value: number) {
		return Math.min(this.high, Math.max(this.low, value));
	}

	get handles() {
		return this.points.map(this.limit);
	}

	top(value: number) {
		return (1 - (value - this.low) / this.span) * 100 + '%';
	}

	mounted() {
		this.draw();
	}

	@Watch('cubic', { deep: true })
	@Watch('low')
	@Watch('high')
	draw() {
		const canvas = this.$refs.canvas as HTMLCanvasElement;
		const context = canvas.getContext('2d')!;
		context.clearRect(0, 0, canvas.width, canvas.height);
		context.strokeStyle = curveColor;
		context.lineWidth = 3;
		context.beginPath();
		for (let i = 0; i <= steps; i++) {
			const value = this.limit(cubicAt(this.cubic, i / steps));
			const x = (i / steps) * canvas.width;
			const y = 2 + (1 - (value - this.low) / this.span) * (canvas.height - 4);
			if (i) context.lineTo(x, y);
			else context.moveTo(x, y);
		}
		context.stroke();
	}

	startDrag(event: MouseEvent, index: number) {
		if (event.button !== 0) return;
		this.stopDrag = trackDrag(
			event,
			(dx, dy) => this.move(index, event.clientY + dy),
			(released) => released && this.endDrag()
		);
	}

	move(index: number, y: number) {
		const { top, height } = (this.$refs.area as HTMLElement).getBoundingClientRect();
		const values = this.points.slice();
		values[index] = this.limit(this.high - ((y - top) / height) * this.span);
		this.dragged = values;
	}

	endDrag() {
		if (this.dragged) this.$emit('commit', cubicThrough(this.dragged));
	}

	// The edit has arrived.
	@Watch('value')
	arrived() {
		this.dragged = null;
	}

	beforeDestroy() {
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
.curve {
	margin: 8px 8px 8px;
}
.area {
	position: relative;
	height: 70px;
	background-color: #17191c;
	border: 1px solid #15181b;
}
canvas {
	position: absolute;
	left: 0;
	top: 0;
	width: 100%;
	height: 100%;
}
.handle {
	position: absolute;
	width: 9px;
	height: 9px;
	margin: -5px 0 0 -5px;
	background-color: #f2b354;
	border: 1px solid #15181b;
	border-radius: 50%;
	cursor: ns-resize;
}
.handle:hover {
	background-color: #fff;
}
.axis {
	display: flex;
	margin-top: 6px;
	color: #8d96a0;
	font-size: 11px;
}
.grow {
	flex: 1 1 auto;
}
</style>
