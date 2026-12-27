<template>
	<div class="track">
		<div v-for="tick in ticks" :key="'t' + tick" class="tick" :style="{ left: at(tick) }">
			<span>{{ tick }} s</span>
		</div>
		<div
			v-for="(bar, i) in bars"
			:key="'b' + i"
			class="bar"
			:class="bar.type"
			:style="{ left: at(bar.from), width: ((bar.to - bar.from) / span) * 100 + '%' }"
			:title="bar.title || bar.label"
		>
			{{ fits(bar) ? bar.label : '' }}
		</div>
		<div
			v-for="(marker, i) in markers"
			:key="'m' + i"
			class="marker"
			:class="{ drag: marker.edit }"
			:style="{ left: at(marker.time) }"
			:title="marker.edit ? 'Drag to change ' + marker.edit.label.toLowerCase() : marker.title || marker.label"
			@mousedown.prevent="$emit('press', $event, marker)"
		>
			<span
				v-if="markerLines[i] >= 0"
				class="flag"
				:class="{ left: isLeft(marker) }"
				:style="{ top: 4 + markerLines[i] * 16 + 'px' }"
				>{{ marker.label }}</span
			>
		</div>
		<div v-for="(marker, i) in contacts" :key="'c' + i" class="marker contact" :style="{ left: at(marker.time) }">
			<span
				v-if="contactLines[i] >= 0"
				class="flag"
				:class="{ left: isLeft(marker) }"
				:style="{ top: 28 + contactLines[i] * 16 + 'px' }"
				>{{ marker.label }}</span
			>
		</div>
		<div v-if="cursor !== null" class="cursor" :style="{ left: at(cursor) }"></div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';

export interface TimelineBar {
	from: number;
	to: number;
	label: string;
	title?: string;
	type: 'wait' | 'recover' | 'action' | 'repeat' | 'unused';
}

export interface TimelineMarker {
	time: number;
	label: string;
	title?: string;
	// Set when dragging the marker changes a setting.
	edit?: { label: string };
}

// The ruler in seconds with bars and markers on it. Pressing a marker emits press.
@Component
export default class WeaponTimelineTrack extends Vue {
	// The length of the ruler in seconds.
	@Prop({ required: true }) span!: number;
	@Prop({ required: true }) bars!: TimelineBar[];
	@Prop({ required: true }) markers!: TimelineMarker[];
	// The markers of a Blender Action, below the bars.
	@Prop({ default: () => [] }) contacts!: TimelineMarker[];
	@Prop({ default: null }) cursor!: number | null;

	width = 0;
	observer: ResizeObserver | null = null;

	mounted() {
		this.measure();
		if (typeof ResizeObserver === 'undefined') return;
		this.observer = new ResizeObserver(this.measure);
		this.observer.observe(this.$el);
	}

	beforeDestroy() {
		this.observer?.disconnect();
	}

	measure() {
		this.width = this.$el.clientWidth;
	}

	get ticks() {
		const steps = [0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100, 1000];
		const step = steps.find((item) => this.span / item <= 12) || steps[steps.length - 1];
		const ticks: number[] = [];
		// The label of a tick at the very end would be cut.
		for (let i = 0; i * step < this.span * 0.96; i++) ticks.push(Math.round(i * step * 100) / 100);
		return ticks;
	}

	get markerLines() {
		return this.lines(this.markers);
	}

	get contactLines() {
		return this.lines(this.contacts);
	}

	// The seconds that a label covers. A character is about 6.5 pixels wide.
	labelWidth(label: string) {
		return (((label.length + 2) * 6.5) / this.width) * this.span;
	}

	// A label that does not fit is only in the title.
	fits(bar: TimelineBar) {
		return bar.to - bar.from > this.labelWidth(bar.label);
	}

	// A label near the end is to the left of its marker.
	isLeft(marker: TimelineMarker) {
		return marker.time > this.span * 0.8;
	}

	// Each label goes on the first of three lines where it covers no other label. -1 when there is none.
	lines(markers: TimelineMarker[]) {
		const ends = [0, 0, 0];
		return markers.map((marker) => {
			if (!marker.label) return -1;
			const width = this.labelWidth(marker.label);
			const from = this.isLeft(marker) ? marker.time - width : marker.time;
			const line = ends.findIndex((end) => end <= from);
			if (line >= 0) ends[line] = from + width;
			return line;
		});
	}

	at(time: number) {
		return (time / this.span) * 100 + '%';
	}
}
</script>
<style lang="scss" scoped>
.track {
	position: relative;
	background-color: #1e2125;
	border: 1px solid #15181b;
	overflow: hidden;
}
.tick {
	position: absolute;
	top: 0;
	height: 100%;
	border-left: 1px solid #2d3238;
	pointer-events: none;
}
.tick span {
	position: absolute;
	bottom: 2px;
	left: 4px;
	color: #6b737c;
	font-size: 11px;
	white-space: nowrap;
}
.bar {
	position: absolute;
	top: 62px;
	height: 24px;
	padding: 0 6px;
	box-sizing: border-box;
	border-radius: 2px;
	color: #e4e9ef;
	font-size: 12px;
	line-height: 24px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.bar.wait {
	background-color: #5a4a2c;
}
.bar.recover {
	background-color: #34506a;
}
.bar.unused {
	background-color: #2a2f35;
	color: #8d96a0;
}
.bar.action {
	background-color: #3f6687;
}
.bar.repeat {
	background-color: #6b5597;
}
.marker {
	position: absolute;
	top: 0;
	width: 9px;
	height: 100%;
	margin-left: -4px;
}
.marker::before {
	content: '';
	position: absolute;
	top: 0;
	left: 4px;
	width: 1px;
	height: 100%;
	background-color: #f2f6fb;
}
.marker.drag {
	cursor: ew-resize;
}
.marker.drag::before {
	width: 2px;
	background-color: #f2b354;
}
.flag {
	position: absolute;
	left: 9px;
	color: #f2f6fb;
	font-size: 12px;
	white-space: nowrap;
	pointer-events: none;
}
.flag.left {
	left: auto;
	right: 9px;
}
.drag .flag {
	color: #f2b354;
}
.contact {
	top: 62px;
	height: auto;
	bottom: 0;
	pointer-events: none;
}
.contact::before {
	width: 2px;
	background-color: #7fc98b;
}
.contact .flag {
	color: #7fc98b;
}
.cursor {
	position: absolute;
	top: 0;
	bottom: 0;
	width: 2px;
	margin-left: -1px;
	background-color: #65b5ed;
	pointer-events: none;
}
</style>
