<template>
	<div class="timeline">
		<div class="line head">
			<div class="names">
				<span v-if="drag" class="dragging">{{ drag.label }} {{ format(drag.value) }} s</span>
			</div>
			<div class="track">
				<div v-for="tick in ticks" :key="tick" class="tick" :style="{ left: at(tick) }">{{ tick }} s</div>
			</div>
		</div>
		<div class="rows">
			<div
				v-for="row in rows"
				:key="row.key"
				class="line row"
				:class="{ on: row.key === document.selected }"
				@mousedown="document.selected = row.key"
			>
				<div class="names" :style="{ paddingLeft: 8 + row.depth * 16 + 'px' }" :title="row.label">
					{{ row.label }}
				</div>
				<div ref="tracks" class="track">
					<div v-for="tick in ticks" :key="tick" class="guide" :style="{ left: at(tick) }"></div>
					<div
						class="bar"
						:class="{ light: row.light, sound: !row.emitter, fixed: !movable(row) }"
						:style="{ left: at(row.start), width: width(row) }"
						:title="describe(row)"
						@mousedown.prevent="movable(row) && startDrag($event, row, 'start')"
					>
						{{ barText(row) }}
						<div
							v-if="row.sends && row.length"
							class="end"
							:title="'Drag to change how long it ' + (row.light ? 'shines' : 'sends particles')"
							@mousedown.prevent.stop="startDrag($event, row, 'length')"
						></div>
					</div>
					<div
						v-if="row.tail"
						class="tail"
						:style="{ left: at(row.start + emission(row)), width: (row.tail / span) * 100 + '%' }"
						title="The last particles stay this long"
					>
						<div
							class="end"
							title="Drag to change how long particles live"
							@mousedown.prevent.stop="startDrag($event, row, 'tail')"
						></div>
					</div>
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';
import { editEffect } from '@/script/modules/EffectDocumentState';
import type { EffectDocumentState, EffectEdit } from '@/script/modules/EffectDocumentState';
import { effectRows, processorOf } from '@/script/modules/EffectRows';
import type { EffectRow } from '@/script/modules/EffectRows';
import { shortNumber } from '@/script/modules/GunFields';

type Part = 'start' | 'length' | 'tail';

const partLabels: Record<Part, string> = { start: 'Starts after', length: 'Sends for', tail: 'Particles live' };

// How long an emitter is drawn that plays until the effect stops, and one that stops after some frames.
const endlessSeconds = 2;
const framesPerSecond = 60;

// One row for every timed part of an effect: when it starts, how long it sends particles and how long they stay.
@Component
export default class EffectTimeline extends Vue {
	@Prop({ required: true }) document!: EffectDocumentState;

	drag: { key: string; part: Part; label: string; value: number } | null = null;
	private dragSpan = 0;
	private startValue = 0;
	stopDrag: (() => void) | null = null;

	format = shortNumber;

	get rows() {
		const { drag } = this;
		return effectRows(this.document.effect!).map((row) => {
			if (!drag || row.key.split('.')[0] !== drag.key.split('.')[0]) return row;
			if (drag.part === 'start') return { ...row, start: row.start + drag.value - this.startValue };
			return row.key === drag.key ? { ...row, [drag.part]: drag.value } : row;
		});
	}

	emission(row: EffectRow) {
		if (row.frames) return row.frames / framesPerSecond;
		return row.length || (row.emitter ? endlessSeconds : 0);
	}

	get span() {
		if (this.dragSpan) return this.dragSpan;
		return Math.max(0.2, ...this.rows.map((row) => row.start + this.emission(row) + row.tail)) * 1.1;
	}

	get ticks() {
		const steps = [0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50];
		const step = steps.find((item) => this.span / item <= 10) || steps[steps.length - 1];
		return Array.from({ length: Math.ceil(this.span / step) }, (_, index) => Math.round(index * step * 100) / 100);
	}

	at(time: number) {
		return (time / this.span) * 100 + '%';
	}

	width(row: EffectRow) {
		return (this.emission(row) / this.span) * 100 + '%';
	}

	// The emitters of particles and the light start with their emitter.
	movable(row: EffectRow) {
		return !row.key.includes('.');
	}

	barText(row: EffectRow) {
		if (row.repeats) return 'repeats';
		return row.emitter && !row.length && !row.frames ? 'no end' : '';
	}

	describe(row: EffectRow) {
		if (!this.movable(row)) return row.sends ? 'Its particles start it' : 'Shines with its emitter';
		if (!row.length && row.emitter && !row.frames)
			return 'Plays until the effect stops. Drag to change when it starts';
		return 'Drag to change when it starts';
	}

	startDrag(event: MouseEvent, row: EffectRow, part: Part) {
		if (event.button !== 0) return;
		this.document.selected = row.key;
		this.dragSpan = this.span;
		const { width } = (this.$refs.tracks as HTMLElement[])[0].getBoundingClientRect();
		this.startValue = part === 'start' ? row.component.values.StartDelay || 0 : row[part];
		const label = part === 'length' && row.light ? 'Shines for' : partLabels[part];
		this.drag = { key: row.key, part, label, value: this.startValue };
		this.stopDrag = trackDrag(
			event,
			(dx) => this.move((dx / width) * this.dragSpan),
			(released) => released && this.endDrag()
		);
	}

	move(moved: number) {
		const least = this.drag!.part === 'start' ? 0 : 0.01;
		this.drag!.value = Math.max(least, Math.round((this.startValue + moved) * 100) / 100);
	}

	async endDrag() {
		const { key, part, value } = this.drag!;
		if (value !== this.startValue) {
			const row = effectRows(this.document.effect!).find((item) => item.key === key)!;
			await editEffect(this.document, partLabels[part].toLowerCase(), [this.edit(row, part, value)]);
		}
		this.drag = null;
		this.dragSpan = 0;
	}

	edit({ component, emitter }: EffectRow, part: Part, value: number): EffectEdit {
		if (part === 'start') return { record: component, field: 'StartDelay', value };
		const speed = emitter!.template.values.TimeScale || 1;
		const record = part === 'length' ? emitter!.template : processorOf(emitter!, 'UpdateAgeData')!;
		return { record, field: 'Lifetime', value: value * speed };
	}

	beforeDestroy() {
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
.timeline {
	display: flex;
	flex-direction: column;
	background-color: #24282d;
	color: #d4d8dd;
	font-size: 12px;
}
.line {
	display: flex;
	flex: 0 0 auto;
	height: 26px;
}
.head {
	border-bottom: 1px solid #15181b;
	color: #8d96a0;
}
.names {
	flex: 0 0 200px;
	box-sizing: border-box;
	padding: 0 8px;
	line-height: 26px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.dragging {
	color: #f2b354;
}
.rows {
	flex: 1 1 auto;
	min-height: 0;
	overflow-y: auto;
}
.track {
	position: relative;
	flex: 1 1 auto;
	margin-right: 12px;
}
.tick {
	position: absolute;
	line-height: 26px;
	white-space: nowrap;
}
.guide {
	position: absolute;
	top: 0;
	width: 1px;
	height: 100%;
	background-color: #30353b;
}
.row {
	border-bottom: 1px solid #1e2125;
}
.row:hover {
	background-color: #2d3238;
}
.row.on {
	background-color: #34424f;
}
.bar,
.tail {
	position: absolute;
	top: 4px;
	height: 18px;
	box-sizing: border-box;
	line-height: 18px;
}
.bar {
	min-width: 6px;
	padding-left: 6px;
	background-color: #3d7fb5;
	color: #fff;
	cursor: ew-resize;
	overflow: hidden;
}
.bar.light {
	background-color: #b38a3a;
}
.bar.sound {
	background-color: #5b8a5b;
}
.bar.fixed {
	opacity: 0.75;
	cursor: default;
}
.tail {
	background-color: rgba(61, 127, 181, 0.35);
}
.end {
	position: absolute;
	right: 0;
	top: 0;
	width: 5px;
	height: 100%;
	background-color: #f2b354;
	cursor: ew-resize;
}
</style>
