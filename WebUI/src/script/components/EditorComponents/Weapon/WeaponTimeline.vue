<template>
	<div class="timeline">
		<div class="head">
			<span>{{ caption }}</span>
			<template v-if="isReload && capacity > 0">
				<span class="muted spaced">Start with</span>
				<div class="button step" @click="start = Math.max(0, start - 1)">-</div>
				<span>{{ start }}</span>
				<div class="button step" @click="start = Math.min(capacity - 1, start + 1)">+</div>
				<span class="muted">of {{ capacity }} loaded</span>
			</template>
			<span v-if="drag" class="spaced dragging">{{ drag.edit.label }}: {{ format(drag.value) }}</span>
		</div>
		<div v-if="message" class="muted">{{ message }}</div>
		<Track v-else ref="track" class="track" :span="span" :bars="shown.bars" :markers="markers" @press="startDrag" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';
import { fieldKey } from '@/script/modules/Gameplay';
import { targetOf } from '@/script/modules/GameplayRecords';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { firingSettings, reloadSettings, shortNumber } from '@/script/modules/GunFields';
import { readField, weaponField, weaponValues } from '@/script/modules/WeaponFields';
import { fireModes, firingSequence, reloadCycles, reloadTypes } from '@/script/modules/WeaponTiming';
import type { FiringSettings, ReloadSettings } from '@/script/modules/WeaponTiming';
import Track from './WeaponTimelineTrack.vue';
import type { TimelineBar, TimelineMarker } from './WeaponTimelineTrack.vue';

// What dragging a marker changes. value turns the marker's time into the field's value.
interface Edit {
	field: string;
	setting: keyof FiringSettings | keyof ReloadSettings;
	label: string;
	value: (time: number) => number;
}

interface Marker extends TimelineMarker {
	edit?: Edit;
}

interface Timeline {
	bars: TimelineBar[];
	markers: Marker[];
}

const longestReload = 8;

function atLeast(least: number, value: number) {
	return Math.max(least, Math.round(value * 100) / 100);
}

function firing(settings: FiringSettings): Timeline {
	const { mode, preDelay, releaseDelay } = settings;
	const { start, shots, bolt, ready, interval } = firingSequence(settings);
	const bars: TimelineBar[] = [];
	const add = (from: number, to: number, label: string, type: TimelineBar['type']) => {
		if (to > from) bars.push({ from, to, label, type });
	};
	const isBurst = mode === fireModes.burst;
	const rate = isBurst ? 'burstRate' : 'rate';
	const rateEdit = (from: number, taken = 0): Edit => ({
		field: rate,
		setting: rate,
		label: isBurst ? 'Rate in a burst' : 'Rate of fire',
		value: (time) => Math.round(60 / Math.max(0.02, time - from + taken))
	});

	add(0, preDelay, 'Delay before firing', 'wait');
	add(preDelay, start, 'Shortest hold', 'wait');
	const markers: Marker[] = [];

	if (mode === fireModes.automatic) {
		add(start, ready, 'Keeps firing while held', 'action');
		shots.forEach((time, i) =>
			markers.push({ time, label: 'Round ' + (i + 1), edit: i === 1 ? rateEdit(shots[0]) : undefined })
		);
		return { bars, markers };
	}

	add(start, shots[0], 'Release delay', 'wait');
	shots.forEach((time, i) => {
		const release: Edit = {
			field: 'releaseDelay',
			setting: 'releaseDelay',
			label: 'Release delay',
			value: (at) => atLeast(0, at - start)
		};
		let edit: Edit | undefined;
		if (i === 0) edit = release;
		else if (i === 1) edit = rateEdit(shots[0], releaseDelay);
		markers.push({ time, label: shots.length > 1 ? 'Round ' + (i + 1) : 'Projectile leaves', edit });
	});

	const last = shots[shots.length - 1];
	if (bolt) {
		add(last, bolt.from, 'Recover', 'recover');
		add(bolt.from, bolt.to, 'Pump or bolt', 'action');
		markers.push({
			time: bolt.to,
			label: 'Can fire again',
			edit: {
				field: 'boltTime',
				setting: 'boltTime',
				label: 'Pump or bolt time',
				value: (time) => atLeast(0, time - bolt.from)
			}
		});
		return { bars, markers };
	}

	add(last, last + interval, 'Recover', 'recover');
	markers.push({
		time: ready,
		label: settings.loaded === shots.length ? 'Can reload' : 'Can fire again',
		edit: shots.length === 1 ? rateEdit(last) : undefined
	});
	return { bars, markers };
}

function reload(settings: ReloadSettings): Timeline {
	const byRound = settings.type === reloadTypes.rounds;
	const cycles = reloadCycles(settings).slice(0, longestReload);
	const bars: TimelineBar[] = [];
	const markers: Marker[] = [];

	if (settings.loaded === 0 && settings.emptyDelay > 0) {
		bars.push({ from: 0, to: settings.emptyDelay, label: 'Empty delay', type: 'wait' });
		markers.push({
			time: settings.emptyDelay,
			label: '',
			edit: {
				field: 'emptyDelay',
				setting: 'emptyDelay',
				label: 'Delay when empty',
				value: (time) => atLeast(0, time)
			}
		});
	}

	cycles.forEach((cycle, i) => {
		const length = cycle.to - cycle.from;
		bars.push({
			from: cycle.from,
			to: cycle.to,
			label: byRound ? 'Round ' + cycle.loaded : 'Magazine',
			type: i % 2 ? 'recover' : 'action'
		});
		markers.push({
			time: cycle.transfer,
			label: cycle.loaded + ' loaded',
			edit:
				i === 0
					? {
							field: 'threshold',
							setting: 'threshold',
							label: 'Rounds count at',
							value: (time) => Math.min(1, atLeast(0, (time - cycle.from) / (length || 1)))
					  }
					: undefined
		});
		// With the ammunition counted at the end of a cycle, that marker has the end.
		if (i > 0 || (byRound && cycle.transfer === cycle.to)) return;
		const field = cycle.short ? 'reloadTimeWithRounds' : 'reloadTime';
		markers.push({
			time: cycle.to,
			label: byRound ? '' : 'Can fire',
			edit: {
				field,
				setting: cycle.short ? 'timeWithRounds' : 'time',
				label: cycle.short ? 'Time with rounds left' : 'Reload time',
				value: (time) => atLeast(0.01, time - cycle.from)
			}
		});
	});
	return { bars, markers };
}

// What happens after a trigger press, or during a reload. Dragging a yellow marker changes its setting.
@Component({ components: { Track } })
export default class WeaponTimeline extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	start = 0;
	// The setting a drag changes, before the edit is sent.
	drag: { edit: Edit; value: number } | null = null;
	private dragSpan = 0;
	stopDrag: (() => void) | null = null;

	get isReload() {
		return this.document.part === 'reload';
	}

	get message() {
		if (!this.document.model!.primary) return 'This weapon has no firing data.';
		if (this.isReload) return this.capacity > 0 ? '' : 'This weapon never reloads.';
		return firingSettings(weaponValues(this.document)).mode === fireModes.detonated
			? 'The detonator fires this weapon, so there is no timeline.'
			: '';
	}

	get capacity() {
		return firingSettings(weaponValues(this.document)).loaded;
	}

	get caption() {
		if (this.isReload) return 'Reload';
		const { mode } = firingSettings(weaponValues(this.document));
		if (mode === fireModes.automatic) return 'Holding the trigger';
		return mode === fireModes.hold ? 'Hold, then let go' : 'One press';
	}

	timeline(changed: Record<string, number>): Timeline {
		if (!this.isReload) return firing({ ...firingSettings(weaponValues(this.document)), ...changed });
		const loaded = Math.min(this.start, this.capacity - 1);
		return reload({ ...reloadSettings(weaponValues(this.document), loaded), ...changed });
	}

	get shown() {
		return this.timeline(this.drag ? { [this.drag.edit.setting]: this.drag.value } : {});
	}

	// An attachment that sets a value moves its marker, so the author cannot drag it.
	get markers(): Marker[] {
		return this.shown.markers.map((marker) => {
			const supplier = marker.edit && this.readingOf(marker.edit.field)?.supplier;
			return supplier ? { ...marker, edit: undefined, title: 'Set by ' + supplier.label } : marker;
		});
	}

	get span() {
		if (this.dragSpan) return this.dragSpan;
		const ends = this.shown.bars.map((bar) => bar.to).concat(this.shown.markers.map((marker) => marker.time));
		return Math.max(0.2, ...ends) * 1.15;
	}

	format = shortNumber;

	readingOf(id: string) {
		return readField(this.document, weaponField(id));
	}

	startDrag(event: MouseEvent, marker: Marker) {
		const { edit } = marker;
		if (event.button !== 0 || !edit) return;
		this.dragSpan = this.span;
		const field = weaponField(edit.field);
		const reading = readField(this.document, field)!;
		this.document.focus = fieldKey(targetOf(reading.owner, reading.field));
		this.stopDrag = trackDrag(
			event,
			(dx) => this.move(edit, event.clientX + dx),
			(released) => released && this.endDrag()
		);
	}

	move(edit: Edit, x: number) {
		const rect = (this.$refs.track as Track).$el.getBoundingClientRect();
		const time = Math.max(0, ((x - rect.left) / rect.width) * this.dragSpan);
		this.drag = { edit, value: edit.value(time) };
	}

	async endDrag() {
		const { drag } = this;
		if (drag) {
			const field = weaponField(drag.edit.field);
			const reading = readField(this.document, field)!;
			if (reading.value !== drag.value)
				await editWeapon(this.document, reading.owner, reading.field, drag.value, field.label);
		}
		this.drag = null;
		this.dragSpan = 0;
	}

	beforeDestroy() {
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.timeline {
	height: 100%;
	display: flex;
	flex-direction: column;
	padding: 6px 12px;
	box-sizing: border-box;
}
.head {
	flex: 0 0 24px;
	display: flex;
	align-items: center;
}
.spaced {
	margin-left: 16px;
}
.dragging {
	color: #f2b354;
}
.step {
	height: 20px;
	margin: 0 6px;
	padding: 0 7px;
}
.track {
	flex: 1 1 auto;
	margin-top: 4px;
}
</style>
