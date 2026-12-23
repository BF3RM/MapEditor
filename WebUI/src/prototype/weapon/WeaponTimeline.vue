<template>
	<div class="timeline">
		<div class="head">
			<span>{{ caption }}</span>
			<template v-if="kind === 'reload'">
				<span class="muted spaced">Start with</span>
				<div class="button step" @click="start = Math.max(0, start - 1)">-</div>
				<span class="count">{{ start }}</span>
				<div class="button step" @click="start = Math.min(capacity - 1, start + 1)">+</div>
				<span class="muted">of {{ capacity }} loaded</span>
			</template>
		</div>
		<div ref="track" class="track">
			<div v-for="tick in ticks" :key="'t' + tick" class="tick" :style="{ left: at(tick) }">
				<span>{{ tick }} s</span>
			</div>
			<div
				v-for="(bar, i) in bars"
				:key="'b' + i"
				class="bar"
				:class="bar.type"
				:style="{
					left: at(bar.from),
					width: ((bar.to - bar.from) / span) * 100 + '%',
					top: bar.row * 26 + 18 + 'px'
				}"
			>
				{{ bar.label }}
			</div>
			<div
				v-for="(marker, i) in markers"
				:key="'m' + i"
				class="marker"
				:class="{ drag: marker.drag, blender: marker.blender }"
				:style="{ left: at(marker.time), top: marker.row ? marker.row * 26 + 18 + 'px' : 0 }"
				:title="marker.drag ? 'Drag to change ' + marker.drag : ''"
				@mousedown.prevent="marker.drag && startDrag()"
			>
				<span class="flag" :class="{ second: crowded(i) }">{{ marker.label }}</span>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { fieldOf, gameplayMoment, get, motionOf, num, prototype, secondsPerShot, set } from './state';

interface Bar {
	from: number;
	to: number;
	label: string;
	type: string;
	row: number;
}

interface Marker {
	time: number;
	label: string;
	drag?: string;
	blender?: boolean;
	// The bar a clip's own marker belongs to.
	row?: number;
}

// What happens after a trigger press or a reload, and the motion that plays with it.
@Component
export default class WeaponTimeline extends Vue {
	@Prop({ required: true }) kind!: 'fire' | 'reload' | 'motion';

	start = 0;
	private dragSpan = 0;

	get action() {
		if (this.kind === 'motion') return prototype.motion;
		return this.kind === 'fire' ? 'Fire' : 'Reload';
	}

	get motion() {
		return motionOf('first', this.action);
	}

	// The clips on the game's timing. Both perspectives share it.
	get clips() {
		const first = { motion: this.motion, row: 2, name: 'First person: ' };
		if (this.kind !== 'motion') return this.kind === 'fire' ? [first] : [];
		return [first, { motion: motionOf('third', this.action), row: 3, name: 'Third person: ' }];
	}

	get clipBars(): Bar[] {
		return this.clips.map(({ motion, row, name }) => ({
			from: 0,
			to: motion.seconds,
			label: name + motion.clip,
			type: 'clip',
			row
		}));
	}

	get capacity() {
		return num('capacity');
	}

	get caption() {
		if (this.kind === 'fire') return 'One press';
		if (this.kind === 'reload') return 'Reload';
		return this.action;
	}

	get cycles() {
		return get('reloadKind') === 'rounds' ? Math.min(8, this.capacity - this.start) : 1;
	}

	get cycleTime() {
		const partial = this.start > 0 && get('reloadKind') === 'magazine';
		return num(partial ? 'reloadPartial' : 'reloadTime');
	}

	get lead() {
		return this.start === 0 ? num('emptyDelay') : 0;
	}

	get bars(): Bar[] {
		if (this.action === 'Fire') {
			const moment = gameplayMoment('Fire')!;
			const next = moment + secondsPerShot();
			const pump = get('mode') === 'pump' ? num('pump') : 0;
			const bars: Bar[] = [];
			if (moment > 0) bars.push({ from: 0, to: moment, label: 'Release delay', type: 'wait', row: 1 });
			bars.push({ from: moment, to: next - pump, label: 'Recover', type: 'recover', row: 1 });
			if (pump) bars.push({ from: next - pump, to: next, label: 'Pump', type: 'pump', row: 1 });
			return bars.concat(this.clipBars);
		}
		if (this.kind === 'reload') {
			const bars: Bar[] = [];
			if (this.lead) bars.push({ from: 0, to: this.lead, label: 'Empty delay', type: 'wait', row: 1 });
			for (let i = 0; i < this.cycles; i++) {
				const from = this.lead + i * this.cycleTime;
				const label = get('reloadKind') === 'rounds' ? 'Round ' + (this.start + i + 1) : 'Magazine';
				bars.push({ from, to: from + this.cycleTime, label, type: i % 2 ? 'recover' : 'pump', row: 1 });
			}
			return bars;
		}
		return this.clipBars;
	}

	get markers(): Marker[] {
		const markers: Marker[] = [];
		if (this.action === 'Fire') {
			const moment = gameplayMoment('Fire')!;
			markers.push({ time: moment, label: 'Projectile leaves', drag: 'the release delay' });
			markers.push({ time: moment + secondsPerShot(), label: 'Can fire again' });
		} else if (this.kind === 'reload') {
			for (let i = 0; i < this.cycles; i++) {
				const time = this.lead + (i + num('transfer')) * this.cycleTime;
				const loaded = get('reloadKind') === 'rounds' ? this.start + i + 1 : this.capacity;
				markers.push({ time, label: loaded + ' loaded', drag: i === 0 ? 'when a round is usable' : undefined });
			}
		} else if (this.action === 'Reload') {
			markers.push({ time: gameplayMoment('Reload')!, label: 'Round usable', drag: 'when a round is usable' });
		}
		for (const { motion, row } of this.clips) {
			if (motion.contact !== undefined)
				markers.push({ time: motion.contact, label: 'contact', blender: true, row });
		}
		return markers;
	}

	get span() {
		if (this.dragSpan) return this.dragSpan;
		const ends = this.bars.map((bar) => bar.to).concat(this.markers.map((marker) => marker.time));
		return Math.max(0.5, ...ends) * 1.12;
	}

	get ticks() {
		const step = this.span > 6 ? 2 : this.span > 3 ? 1 : this.span > 1.2 ? 0.5 : 0.2;
		const ticks: number[] = [];
		for (let i = 0; i * step < this.span; i++) ticks.push(Math.round(i * step * 10) / 10);
		return ticks;
	}

	// A label close after the previous marker's goes on the second line.
	crowded(index: number) {
		const marker = this.markers[index];
		if (marker.blender || index % 2 === 0) return false;
		return (marker.time - this.markers[index - 1].time) / this.span < 0.16;
	}

	at(time: number) {
		return (time / this.span) * 100 + '%';
	}

	startDrag() {
		this.dragSpan = this.span;
		window.addEventListener('mousemove', this.drag);
		window.addEventListener('mouseup', this.endDrag);
	}

	drag(event: MouseEvent) {
		const rect = (this.$refs.track as HTMLElement).getBoundingClientRect();
		const time = Math.max(0, ((event.clientX - rect.left) / rect.width) * this.span);
		if (this.action === 'Fire') {
			set(fieldOf('release'), Math.round((time - num('preDelay') < 0 ? 0 : time - num('preDelay')) * 100) / 100);
			return;
		}
		const lead = this.kind === 'reload' ? this.lead : 0;
		const fraction = (time - lead) / this.cycleTime;
		set(fieldOf('transfer'), Math.round(Math.min(1, Math.max(0, fraction)) * 100) / 100);
	}

	endDrag() {
		this.dragSpan = 0;
		window.removeEventListener('mousemove', this.drag);
		window.removeEventListener('mouseup', this.endDrag);
	}

	beforeDestroy() {
		this.endDrag();
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.timeline {
	height: 100%;
	display: flex;
	flex-direction: column;
	padding: 6px 12px;
	box-sizing: border-box;
}
.head {
	display: flex;
	align-items: center;
	height: 24px;
}
.spaced {
	margin-left: 16px;
}
.step {
	height: 20px;
	margin: 0 6px;
	padding: 0 7px;
}
.track {
	position: relative;
	flex: 1 1 auto;
	min-height: 90px;
	margin-top: 4px;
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
	height: 20px;
	padding: 0 6px;
	box-sizing: border-box;
	border-radius: 2px;
	color: #e4e9ef;
	font-size: 12px;
	line-height: 20px;
	overflow: hidden;
	white-space: nowrap;
}
.bar.wait {
	background-color: #5a4a2c;
}
.bar.recover {
	background-color: #34506a;
}
.bar.pump {
	background-color: #3f6687;
}
.bar.clip {
	background-color: #3f4f3a;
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
.marker.blender {
	height: 20px;
	pointer-events: none;
}
.marker.drag::before {
	width: 2px;
	background-color: #f2b354;
}
.marker.blender::before {
	background-color: #8fc96b;
}
.flag {
	position: absolute;
	top: 6px;
	left: 8px;
	color: #f2f6fb;
	font-size: 12px;
	white-space: nowrap;
	pointer-events: none;
}
.flag.second {
	top: 22px;
}
.drag .flag {
	color: #f2b354;
}
.blender .flag {
	top: 3px;
	color: #8fc96b;
}
</style>
