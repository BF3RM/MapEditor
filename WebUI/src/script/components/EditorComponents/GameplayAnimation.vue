<template>
	<div class="gameplay-animation">
		<div class="row">
			<strong class="grow"
				>{{ asset.row.name }} - {{ kind === 'weapon' ? 'weapon' : 'vehicle' }} animation</strong
			>
			<span v-if="seat" class="tag" :title="seat.antEntryEnumeration"
				>Seat {{ seat.index }} - {{ seat.name }}</span
			>
			<span class="tag" :title="liveTitle">{{ liveText }}</span>
		</div>
		<div v-if="message" class="row error">{{ message }}</div>

		<div v-if="kind === 'weapon'" class="section">
			<strong>Weapon clips</strong>
			<div class="row">
				<button
					v-for="(label, view) in viewLabels"
					:key="view"
					:class="{ active: animation.view === view }"
					@click="setView(view)"
				>
					{{ label }}
				</button>
				<button
					v-if="animation.view === 'firstPerson'"
					:class="{ active: animation.eye }"
					title="Look through the soldier's first person camera, as the player sees it"
					@click="animation.eye = !animation.eye"
				>
					Eye view
				</button>
				<button
					:disabled="!!pending"
					:title="'Rime inspect_animation of ' + (asset.row.source || asset.row).path"
					@click="inspect"
				>
					{{ pending ? 'Reading clips...' : 'Read again' }}
				</button>
			</div>
			<template v-if="report">
				<div class="row">
					<InputPlaceholder :value="clipQuery" text="Filter clips">
						<input v-model.trim="clipQuery" class="grow" @keydown.stop />
					</InputPlaceholder>
				</div>
				<div class="row note">{{ viewClips.length }} clips</div>
				<div
					v-for="clip in shownWeaponClips"
					:key="clip.key"
					class="row clip"
					:class="{ selected: isSelected(clip) }"
					:title="clip.title"
					@click="selectWeaponClip(clip)"
				>
					<span class="grow">{{ clip.name }}</span>
					<span v-if="clip.views.length > 1" class="tag">both views</span>
					<span class="tag">{{ clip.seconds.toFixed(2) }} s</span>
				</div>
				<div v-if="filteredWeaponClips.length > shownWeaponClips.length" class="row note">
					{{ filteredWeaponClips.length - shownWeaponClips.length }} more. Filter to narrow the list.
				</div>
			</template>
		</div>

		<div class="section">
			<div class="row">
				<strong class="grow">Actions</strong>
				<span v-if="kind === 'weapon'" class="tag">Gameplay timings from the primary fire</span>
			</div>
			<div class="row wrap">
				<button
					v-for="timing in timings"
					:key="timing.action"
					:class="{ active: timing.action === actionName }"
					@click="actionName = timing.action === actionName ? '' : timing.action"
				>
					{{ timing.action }}
				</button>
				<span v-if="kind === 'weapon' && !timings.length && !timingProblem" class="tag"
					>Reading timings...</span
				>
				<span v-if="timingProblem" class="tag">{{ timingProblem }}</span>
				<span v-if="kind === 'vehicle'" class="tag">
					Vehicle actions show observed occupant controllers. Enter a seat and record.
				</span>
			</div>
			<template v-if="selectedTiming">
				<div v-for="marker in selectedTiming.markers" :key="marker.label" class="row">
					<span class="marker-dot" :class="{ focused: isFocused(marker) }"></span>
					<span class="grow" :title="marker.target.field">
						{{ marker.label }} - {{ marker.seconds.toFixed(3) }} s
					</span>
					<span v-if="markerTick(marker) === null" class="tag">{{ alignHint }}</span>
					<button :title="'Edit ' + marker.target.field + ' in Details'" @click="edit(marker)">Edit</button>
				</div>
				<p v-for="note in selectedTiming.notes" :key="note" class="note">{{ note }}</p>
			</template>
		</div>

		<div class="section">
			<div class="row">
				<button :disabled="!live.native" :title="liveProblem" @click="toggleRecording">
					{{ recording.active ? 'Stop' : 'Record' }}
				</button>
				<span class="grow">
					{{ recording.active ? 'Recording the local player' : 'Recorded' }} -
					{{ recording.samples.length }} samples{{
						recording.tickrate ? ' - ' + recording.tickrate + ' ticks/s' : ''
					}}
				</span>
				<span v-if="recording.status" class="tag">{{ recording.status }}</span>
			</div>
			<p v-if="!live.native" class="note">{{ liveProblem }}</p>
			<p v-else-if="!samples.length" class="note">
				Press Record, perform the action in game, then Stop. Each sample is one engine snapshot of the animation
				controllers. Clips that start and end between samples are missed.
			</p>
			<template v-if="samples.length">
				<div class="row">
					<button :disabled="!recording.tickrate" @click="togglePlay">
						{{ playing ? 'Pause' : 'Play' }}
					</button>
					<button @click="step(-1)">Previous</button>
					<button @click="step(1)">Next</button>
					<button :class="{ active: loop }" @click="loop = !loop">Loop</button>
					<button
						v-for="value in speeds"
						:key="value"
						:class="{ active: speed === value }"
						@click="speed = value"
					>
						{{ value }}x
					</button>
					<span class="grow"></span>
					<span class="tag">Tick {{ current.tick }} - {{ timeText(current.tick) }}</span>
				</div>
				<div class="timeline">
					<div class="track ruler">
						<span class="track-label">{{ recording.tickrate ? 'Seconds' : 'Ticks' }}</span>
						<div ref="lane" class="lane" @mousedown="seek">
							<span
								v-for="mark in ruler"
								:key="mark.tick"
								class="ruler-mark"
								:style="{ left: position(mark.tick) + '%' }"
								>{{ mark.text }}</span
							>
						</div>
					</div>
					<div class="track">
						<span class="track-label">Active view</span>
						<div class="lane" @mousedown="seek">
							<span
								v-for="(bar, i) in viewBars"
								:key="i"
								class="bar view"
								:class="bar.value"
								:style="barStyle(bar)"
								:title="viewLabels[bar.value]"
							></span>
						</div>
					</div>
					<div v-if="kind === 'vehicle'" class="track">
						<span class="track-label">Vehicle entry</span>
						<div class="lane" @mousedown="seek">
							<span
								v-for="(bar, i) in entryBars"
								:key="i"
								class="bar entry"
								:style="barStyle(bar)"
								:title="bar.value === null ? 'Not in a vehicle' : 'Entry ' + bar.value"
								>{{ bar.value === null ? '' : 'Entry ' + bar.value }}</span
							>
						</div>
					</div>
					<div
						v-for="track in tracks"
						:key="track.id"
						class="track"
						:class="{ selected: track.id === trackId }"
					>
						<span class="track-label" :title="identityText(track.identity)" @click="trackId = track.id"
							>{{ track.view === 'firstPerson' ? '1P' : '3P' }} {{ track.kind }} -
							{{ identityLabel(track.identity) }}</span
						>
						<div class="lane" @mousedown="seek">
							<span
								v-for="(bar, i) in track.bars"
								:key="i"
								class="bar"
								:class="track.kind"
								:style="barStyle(bar)"
								:title="'Align action start to tick ' + samples[bar.first].tick"
								@mousedown.stop="align(track, bar)"
							></span>
						</div>
					</div>
					<div class="overlay">
						<span class="playhead" :style="{ left: position(current.tick) + '%' }"></span>
						<span
							v-if="alignTick !== null && inRange(alignTick)"
							class="marker start"
							:style="{ left: position(alignTick) + '%' }"
							title="Action start"
						></span>
						<template v-if="selectedTiming">
							<span
								v-for="marker in shownMarkers"
								:key="marker.label"
								class="marker"
								:class="{ focused: isFocused(marker) }"
								:style="{ left: position(markerTick(marker)) + '%' }"
								:title="marker.label + ' - ' + marker.target.field"
							></span>
						</template>
					</div>
				</div>
			</template>
		</div>

		<div class="columns">
			<div v-if="samples.length" class="section column">
				<div class="row">
					<strong class="grow">Sample {{ index + 1 }} of {{ samples.length }}</strong>
					<span class="tag">{{ viewLabels[current.activeView] }}</span>
					<span v-if="current.inVehicle" class="tag">Entry {{ current.entryId }}</span>
				</div>
				<div v-for="(name, role) in current.subjects" :key="role" class="row">
					<span class="tag">{{ role }}</span
					><span class="grow" :title="name">{{ name }}</span>
				</div>
				<div v-for="view in current.views" :key="view.view">
					<div class="row">
						<strong class="grow">{{ viewLabels[view.view] }}</strong>
						<span class="tag">{{ viewState(view) }}</span>
					</div>
					<div
						v-for="(controller, i) in view.controllers"
						:key="i"
						class="row controller"
						:class="{ selected: controllerTrack(view.view, controller) === trackId }"
						:style="{ paddingLeft: 8 + 10 * controller.depth + 'px' }"
						:title="controllerTitle(controller)"
					>
						<span class="grow">{{ controller.kind }} - {{ controllerLabel(controller) }}</span>
						<span v-if="controller.blendSlot !== undefined" class="tag"
							>weight {{ controller.blendSlotWeight.toFixed(2) }}</span
						>
						<span class="tag">phase {{ controller.phase.toFixed(2) }}</span>
					</div>
				</div>
			</div>

			<div v-if="kind !== 'weapon'" class="section column">
				<div class="row">
					<strong class="grow">Clip candidates</strong>
					<button
						:disabled="!!pending"
						:title="'Rime inspect_animation of ' + (asset.row.source || asset.row).path"
						@click="inspect"
					>
						{{ pending ? 'Inspecting...' : report ? 'Inspect again' : 'Inspect with Rime' }}
					</button>
				</div>
				<p class="note">
					Clips the asset references in the loaded level. Static data lists candidates, not the clips an
					action plays. Observed clips are marked.
				</p>
				<template v-if="report">
					<div class="row">
						<InputPlaceholder :value="query" text="Filter clips">
							<input v-model.trim="query" class="grow" @keydown.stop />
						</InputPlaceholder>
						<label class="tag"><input v-model="observedOnly" type="checkbox" /> Observed only</label>
					</div>
					<div class="row note">{{ clipCount }} clips in {{ report.packages.length }} packages</div>
					<div
						v-for="item in shownClips"
						:key="item.id"
						class="row clip"
						:class="{ selected: item.tracks.includes(trackId) }"
						:title="item.node.package + ' - ' + item.node.key"
						@click="selectClip(item)"
					>
						<span class="grow">{{ item.title }}</span>
						<span v-if="item.tracks.length" class="tag observed">observed</span>
						<span class="tag">{{ clipText(item.node.clip) }}</span>
					</div>
					<div v-if="filteredClips.length > shownClips.length" class="row note">
						{{ filteredClips.length - shownClips.length }} more. Filter to narrow the list.
					</div>
				</template>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { connect, close, inspect } from '@/script/modules/AssetSession';
import type { InspectionError } from '@/script/modules/AssetSession';
import { live } from '@/script/modules/LiveInspection';
import { animationTitle } from '@/script/modules/InspectionGraph';
import type { AnimationView } from '@/script/modules/InspectionGraph';
import type { AnimationClipLayer, AnimationInspection, AnimationNode } from '@/script/modules/RimeRequests';
import { fieldKey } from '@/script/modules/Gameplay';
import type { GameplayAsset } from '@/script/modules/Gameplay';
import {
	buildTracks,
	identityKey,
	recording,
	startRecording,
	stopRecording,
	weaponTimings
} from '@/script/modules/GameplayMotion';
import type {
	ActiveController,
	AssetIdentity,
	MotionSample,
	PersonView,
	ReloadTiming,
	TimingMarker,
	Track,
	TrackBar,
	ViewSample
} from '@/script/modules/GameplayMotion';
import { reloadFields } from '@/script/modules/WeaponData';
import { readVehicleSeats } from '@/script/modules/VehicleData';
import type { VehicleSeatLabel } from '@/script/modules/VehicleData';
import { assetAnimation, clipLayers, playClip, weaponCharacter } from '@/script/modules/GameplayAnimationState';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import { viewLabels } from './Weapon/WeaponMotions';

const CLIP_LIMIT = 200;

// A clip of one weapon in the current view. layers are those that play it in that view, of every chooser branch that
// reaches it.
interface WeaponClipItem {
	key: string;
	weapon: number;
	controller: string;
	assetId: number;
	name: string;
	title: string;
	seconds: number;
	views: string[];
	layers: AnimationClipLayer[];
}

interface ValueBar<T> extends TrackBar {
	value: T;
}

interface ClipItem {
	id: string;
	node: AnimationNode;
	title: string;
	tracks: string[];
}

// Runs of consecutive samples with the same value.
function valueBars<T>(samples: readonly MotionSample[], read: (sample: MotionSample) => T): ValueBar<T>[] {
	const bars: ValueBar<T>[] = [];
	samples.forEach((sample, index) => {
		const value = read(sample);
		const bar = bars[bars.length - 1];
		if (bar && bar.value === value) bar.last = index;
		else bars.push({ first: index, last: index, value });
	});
	return bars;
}

@Component({ components: { InputPlaceholder } })
export default class GameplayAnimation extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: '' }) focus!: string;
	// The authored seat index of VehicleData.readVehicleSeats, or -1.
	@Prop({ default: -1 }) entry!: number;
	@Prop({ default: '' }) action!: string;

	live = live;
	recording = recording;
	viewLabels = viewLabels;
	speeds = [0.25, 0.5, 1, 2];

	message = '';
	timings: ReloadTiming[] = [];
	timingProblem = '';
	actionName = '';
	seat: VehicleSeatLabel | null = null;

	index = 0;
	trackId = '';
	alignTick: number | null = null;
	playing = false;
	playTick = 0;
	playTimer = 0;
	playClock = 0;
	loop = true;
	speed = 1;

	pending = false;
	report: AnimationInspection | null = null;
	query = '';
	observedOnly = false;

	// Shared with the document, which plays the selected clip under its preview.
	animation = assetAnimation(this.asset);
	clipQuery = '';

	mounted() {
		connect();
		this.load();
	}

	beforeDestroy() {
		this.pause();
		close();
	}

	@Watch('asset')
	@Watch('entry')
	load() {
		this.report = null;
		this.timings = [];
		this.actionName = '';
		this.timingProblem = '';
		this.seat = null;
		this.message = '';
		this.animation = assetAnimation(this.asset);
		if (this.kind === 'weapon') {
			this.loadTimings();
			this.inspect();
		}
		if (this.kind === 'vehicle' && this.entry >= 0) this.loadSeat();
	}

	@Watch('visible')
	hidden(visible: boolean) {
		if (!visible) this.pause();
	}

	@Watch('samples')
	recorded() {
		if (this.index >= this.samples.length) this.index = Math.max(0, this.samples.length - 1);
		if (!this.samples.length) this.alignTick = null;
	}

	get kind() {
		return this.asset.row.kind === 'vehicle' ? 'vehicle' : 'weapon';
	}

	async loadTimings() {
		const asset = this.asset;
		try {
			const timings = weaponTimings(await reloadFields(asset));
			if (asset !== this.asset) return;
			this.timings = timings;
			if (!timings.length) this.timingProblem = 'This weapon has no reload or deploy timings.';
			const requested = this.action.toLowerCase();
			const match = requested && timings.find((timing) => timing.action.toLowerCase().includes(requested));
			if (match) this.actionName = match.action;
		} catch (error) {
			if (asset === this.asset) this.timingProblem = (error as Error).message;
		}
	}

	async loadSeat() {
		const asset = this.asset;
		try {
			const seats = await readVehicleSeats(asset.row.path);
			if (asset === this.asset) this.seat = seats.find((seat) => seat.index === this.entry) || null;
		} catch (error) {
			if (asset === this.asset) this.message = (error as Error).message;
		}
	}

	// Live state

	get liveProblem() {
		return this.live.native ? '' : 'Recording needs VeniceEditor in game.';
	}

	get liveSubject() {
		const reply = this.live.snapshot;
		if (!reply || !reply.local) return '';
		return (this.kind === 'weapon' ? reply.subjects.weapon : reply.subjects.vehicle) || '';
	}

	get liveText() {
		if (!this.liveSubject) return this.kind === 'weapon' ? 'No weapon reported' : 'Not in a vehicle';
		const same = this.liveSubject.toLowerCase() === this.asset.row.path.toLowerCase();
		return same ? 'In use by you' : 'You use another ' + this.kind;
	}

	get liveTitle() {
		return this.liveSubject ? 'Last snapshot: ' + this.liveSubject : 'From the last snapshot of the local player.';
	}

	toggleRecording() {
		if (recording.active) {
			stopRecording();
		} else {
			this.pause();
			this.index = 0;
			this.trackId = '';
			this.alignTick = null;
			startRecording();
		}
	}

	// Timeline

	get samples() {
		return this.recording.samples;
	}

	get current(): MotionSample {
		return this.samples[this.index];
	}

	get firstTick() {
		return this.samples.length ? this.samples[0].tick : 0;
	}

	get span() {
		return this.samples.length ? Math.max(1, this.samples[this.samples.length - 1].tick - this.firstTick) : 1;
	}

	get tracks(): Track[] {
		return buildTracks(this.samples);
	}

	get viewBars() {
		return valueBars(this.samples, (sample) => sample.activeView);
	}

	get entryBars() {
		return valueBars(this.samples, (sample) => sample.entryId);
	}

	get ruler() {
		const rate = this.recording.tickrate;
		const unit = rate || 1;
		const steps = rate ? [0.1, 0.25, 0.5, 1, 2, 5, 10, 30, 60] : [1, 5, 10, 30, 60, 300, 600, 1800];
		const step = steps.find((value) => this.span / unit / value <= 10) || steps[steps.length - 1];
		const marks = [];
		for (let value = 0; value * unit <= this.span; value += step) {
			marks.push({
				tick: this.firstTick + value * unit,
				text: rate ? value.toFixed(step < 1 ? 2 : 0) : String(value)
			});
		}
		return marks;
	}

	position(tick: number | null) {
		return (((tick || 0) - this.firstTick) / this.span) * 100;
	}

	inRange(tick: number) {
		return tick >= this.firstTick && tick <= this.firstTick + this.span;
	}

	barStyle(bar: TrackBar) {
		const start = this.position(this.samples[bar.first].tick);
		const end = this.position(this.samples[bar.last].tick);
		return { left: start + '%', width: end - start + '%' };
	}

	timeText(tick: number) {
		const rate = this.recording.tickrate;
		return rate ? ((tick - this.firstTick) / rate).toFixed(3) + ' s' : 'tick rate unknown';
	}

	seek(event: MouseEvent) {
		const lane = event.currentTarget as HTMLElement;
		const rect = lane.getBoundingClientRect();
		const tick = this.firstTick + ((event.clientX - rect.left) / rect.width) * this.span;
		this.index = this.sampleAt(tick);
		this.playTick = this.current.tick;
	}

	// The last sample at or before tick.
	sampleAt(tick: number) {
		let found = 0;
		this.samples.forEach((sample, i) => {
			if (sample.tick <= tick) found = i;
		});
		return found;
	}

	step(delta: number) {
		this.pause();
		this.index = Math.min(this.samples.length - 1, Math.max(0, this.index + delta));
	}

	togglePlay() {
		if (this.playing) {
			this.pause();
			return;
		}
		if (this.index >= this.samples.length - 1) this.index = 0;
		this.playTick = this.current.tick;
		this.playClock = Date.now();
		this.playing = true;
		this.playTimer = window.setInterval(this.advance, 33);
	}

	pause() {
		this.playing = false;
		window.clearInterval(this.playTimer);
	}

	// Replays the recorded samples at their engine ticks.
	advance() {
		const now = Date.now();
		this.playTick += ((now - this.playClock) / 1000) * this.recording.tickrate * this.speed;
		this.playClock = now;
		const end = this.firstTick + this.span;
		if (this.playTick > end) {
			if (!this.loop) {
				this.index = this.samples.length - 1;
				this.pause();
				return;
			}
			this.playTick = this.firstTick;
		}
		this.index = this.sampleAt(this.playTick);
	}

	align(track: Track, bar: TrackBar) {
		this.trackId = track.id;
		this.alignTick = this.samples[bar.first].tick;
		this.index = bar.first;
	}

	// Markers

	get selectedTiming() {
		return this.timings.find((timing) => timing.action === this.actionName) || null;
	}

	get alignHint() {
		if (!this.samples.length) return 'record the action to place it';
		if (!this.recording.tickrate) return 'tick rate unknown';
		if (this.alignTick === null) return 'click a clip bar to set the action start';
		return 'outside the recording';
	}

	markerTick(marker: TimingMarker) {
		if (this.alignTick === null || !this.recording.tickrate) return null;
		const tick = this.alignTick + marker.seconds * this.recording.tickrate;
		return this.inRange(tick) ? tick : null;
	}

	get shownMarkers() {
		return this.selectedTiming
			? this.selectedTiming.markers.filter((marker) => this.markerTick(marker) !== null)
			: [];
	}

	isFocused(marker: TimingMarker) {
		return !!this.focus && fieldKey(marker.target) === this.focus;
	}

	edit(marker: TimingMarker) {
		this.$emit('focus', fieldKey(marker.target));
	}

	// Rime report

	async inspect() {
		if (this.pending) return;
		this.pending = true;
		this.message = '';
		const asset = this.asset;
		try {
			const request = { kind: 'animation' as const, subject: (asset.row.source || asset.row).path };
			const report = (await inspect(
				this.kind === 'weapon' ? { ...request, character: weaponCharacter } : request
			)) as AnimationInspection;
			if (asset === this.asset) this.report = Object.freeze(report);
		} catch (error) {
			const failure = error as InspectionError;
			if (asset === this.asset)
				this.message = failure.message + (failure.status ? ' (' + failure.status + ')' : '');
		} finally {
			this.pending = false;
		}
	}

	// Weapon clips

	get viewClips(): WeaponClipItem[] {
		const report = this.report;
		if (!report) return [];
		const view = this.animation.view;
		const byKey = new Map<string, WeaponClipItem>();
		for (const weapon of report.weapons) {
			if (weapon.assetId === null) continue;
			for (const clip of weapon.clips) {
				if (clip.assetId === null || !clip.views.includes(view)) continue;
				const layers = clip.layers.filter((layer) => layer.view === view);
				const key = weapon.assetId + '|' + clip.controller;
				const item = byKey.get(key);
				if (item) {
					for (const layer of layers) {
						if (!item.layers.some((known) => known.layers === layer.layers && known.index === layer.index))
							item.layers.push(layer);
					}
					for (const other of clip.views) if (!item.views.includes(other)) item.views.push(other);
					continue;
				}
				const node = report.nodes[clip.controller];
				const chooser = report.nodes[clip.chooser];
				byKey.set(key, {
					key,
					weapon: weapon.assetId,
					controller: clip.controller,
					assetId: clip.addedIn ?? clip.assetId,
					name: node?.name || clip.controller,
					title: (chooser?.name || clip.chooser) + ' - ' + (node ? node.package + ' - ' + node.key : ''),
					seconds: clip.seconds,
					views: [...clip.views],
					layers
				});
			}
		}
		const items = [...byKey.values()];
		for (const item of items) {
			item.title += item.layers
				.map(
					(layer) =>
						'\nPlays in ' +
						(report.nodes[layer.layers]?.name || layer.layers) +
						' layer ' +
						layer.index +
						' (' +
						(report.nodes[layer.node]?.name || layer.node) +
						')'
				)
				.join('');
		}
		return items.sort((a, b) => a.name.localeCompare(b.name));
	}

	get filteredWeaponClips() {
		const query = this.clipQuery.toLowerCase();
		return query ? this.viewClips.filter((clip) => clip.name.toLowerCase().includes(query)) : this.viewClips;
	}

	get shownWeaponClips() {
		return this.filteredWeaponClips.slice(0, CLIP_LIMIT);
	}

	selectWeaponClip(clip: WeaponClipItem) {
		const actor = this.report?.actors?.find((item) => item.view === this.animation.view);
		if (!actor) {
			this.message =
				'Rime found no soldier animatable for the ' +
				this.viewLabels[this.animation.view].toLowerCase() +
				' view.';
			return;
		}
		playClip(this.animation, {
			controller: clip.controller,
			weapon: clip.weapon,
			actor: actor.instance,
			assetId: clip.assetId,
			seconds: clip.seconds,
			layers: clipLayers(clip.layers)
		});
	}

	isSelected(clip: WeaponClipItem) {
		const selected = this.animation.clip;
		return !!selected && selected.weapon === clip.weapon && selected.controller === clip.controller;
	}

	// Plays the selected clip in the other view when it has one there.
	setView(view: AnimationView) {
		this.animation.view = view;
		const clip = this.viewClips.find((item) => this.isSelected(item));
		if (clip) this.selectWeaponClip(clip);
		else playClip(this.animation, null);
	}

	get nodeIndex() {
		const index: Record<string, string> = {};
		if (!this.report) return index;
		for (const [id, node] of Object.entries(this.report.nodes))
			index[node.package.toLowerCase() + '|' + node.key] = id;
		return index;
	}

	get observedTracks() {
		const byKey: Record<string, string[]> = {};
		for (const track of this.tracks) {
			const key = identityKey(track.identity);
			(byKey[key] = byKey[key] || []).push(track.id);
		}
		return byKey;
	}

	get clips(): ClipItem[] {
		if (!this.report) return [];
		return Object.entries(this.report.nodes)
			.filter(([, node]) => node.clip)
			.map(([id, node]) => ({
				id,
				node,
				title: animationTitle(node),
				tracks: this.observedTracks[node.package.toLowerCase() + '|' + node.key] || []
			}));
	}

	get clipCount() {
		return this.clips.length;
	}

	get filteredClips() {
		const query = this.query.toLowerCase();
		return this.clips.filter(
			(item) =>
				(!this.observedOnly || item.tracks.length) &&
				(!query || item.title.toLowerCase().includes(query) || item.node.package.toLowerCase().includes(query))
		);
	}

	get shownClips() {
		return this.filteredClips.slice(0, CLIP_LIMIT);
	}

	selectClip(item: ClipItem) {
		if (!item.tracks.length) return;
		const track = this.tracks.find((t) => t.id === item.tracks[0])!;
		this.trackId = track.id;
		this.index = track.bars[0].first;
	}

	clipText(clip: Record<string, any> | null) {
		if (!clip) return '';
		const parts = [clip.codec, 'end frame ' + clip.endFrame];
		if (clip.trimOffset) parts.push('trim ' + clip.trimOffset);
		if (clip.cycle) parts.push('cycle');
		if (clip.additive) parts.push('additive');
		if (clip.payload !== 'decoded') parts.push(clip.payload);
		return parts.join(' - ');
	}

	// Labels

	identityLabel(identity?: AssetIdentity) {
		if (!identity) return 'no asset';
		if (identity.unresolved) return 'unresolved - ' + identity.unresolved;
		const id = this.nodeIndex[identityKey(identity)];
		if (id) return animationTitle(this.report!.nodes[id]);
		return (identity.package || '').split('/').pop() + ' - ' + (identity.key || '').slice(0, 8);
	}

	identityText(identity?: AssetIdentity) {
		if (!identity || identity.unresolved) return '';
		const known = this.nodeIndex[identityKey(identity)] ? '' : ' - not in the Rime report';
		return identity.package + ' - ' + identity.key + known;
	}

	controllerLabel(controller: ActiveController) {
		if (controller.kind === 'clip' && controller.clip?.anim) return this.identityLabel(controller.clip.anim);
		if (controller.currentNode) return this.identityLabel(controller.currentNode);
		return this.identityLabel(controller.asset);
	}

	controllerTitle(controller: ActiveController) {
		const parts = [
			'ticks ' + controller.ticksAbsolute + ' of ' + controller.ticksPerPhase + ' per phase',
			controller.ticksRemaining + ' remaining'
		];
		if (controller.clip)
			parts.push('clip ticks ' + controller.clip.numTicks + ', fps scale ' + controller.clip.fpsScale);
		if (controller.looping) parts.push(controller.hasLooped ? 'looping, has looped' : 'looping');
		for (const value of controller.debug) {
			parts.push(value.name + ' ' + (value.text !== undefined ? value.text : (value.values || []).join(', ')));
		}
		return parts.join('\n');
	}

	controllerTrack(view: PersonView, controller: ActiveController) {
		const identity = controller.kind === 'clip' ? controller.clip?.anim : controller.currentNode;
		const key = identityKey(identity);
		return key ? view + '|' + (controller.kind === 'clip' ? 'clip' : 'state') + '|' + key : '';
	}

	viewState(view: ViewSample) {
		const state = [view.status, view.active ? 'active' : '', view.visible ? 'visible' : 'hidden'];
		return state.filter(Boolean).join(' - ');
	}
}
</script>
<style lang="scss" scoped>
.gameplay-animation {
	color: #d4d8dd;
	font-size: 13px;
	line-height: 18px;
}
strong {
	font-weight: 700;
	color: #f2f6fb;
}
.row {
	display: flex;
	align-items: center;
	min-height: 24px;
	padding: 2px 0;
}
.wrap {
	flex-wrap: wrap;
}
.grow {
	display: block;
	flex: 1;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.tag {
	color: #abb3bd;
	margin-left: 8px;
	white-space: nowrap;
}
.note {
	color: #abb3bd;
	margin: 2px 0;
	white-space: normal;
}
.error {
	color: #f08a7e;
}
.section {
	padding: 6px 0;
	border-bottom: 1px solid #15181b;
}
button {
	font-size: 13px;
	color: #d4d8dd;
	cursor: pointer;
	background-color: #33383f;
	padding: 3px 8px;
	margin: 0 4px 2px 0;
	line-height: 16px;
	border: 1px solid #15181b;
	border-radius: 3px;
}
button.active {
	border-color: #65b5ed;
	color: #fff;
}
button:disabled {
	color: #6b737c;
	cursor: default;
}
input {
	color: #d4d8dd;
	background-color: #1e2125;
	border: 1px solid #15181b;
	padding: 2px 6px;
}
.columns {
	display: flex;
	flex-wrap: wrap;
}
.column {
	flex: 1 1 360px;
	min-width: 0;
	margin-right: 12px;
}
.timeline {
	position: relative;
	margin-top: 4px;
}
.track {
	display: flex;
	align-items: center;
	height: 20px;
	border-bottom: 1px solid #1b1e22;
}
.track.selected {
	background-color: #262b31;
}
.track-label {
	display: block;
	flex: 0 0 220px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
	color: #abb3bd;
	cursor: pointer;
	padding-right: 8px;
}
.lane {
	position: relative;
	flex: 1;
	height: 100%;
	cursor: col-resize;
}
.ruler .lane {
	border-bottom: 1px solid #3a4048;
}
.ruler-mark {
	position: absolute;
	top: 1px;
	font-size: 11px;
	color: #8a929b;
	border-left: 1px solid #3a4048;
	padding-left: 2px;
}
.bar {
	position: absolute;
	top: 4px;
	height: 12px;
	min-width: 3px;
	background-color: #4d7fa8;
	border-radius: 2px;
	overflow: hidden;
	font-size: 10px;
	line-height: 12px;
	color: #fff;
	cursor: pointer;
}
.bar.state {
	background-color: #7a6aa8;
}
.bar.view.firstPerson {
	background-color: #5c8f62;
}
.bar.view.thirdPerson {
	background-color: #8f7a4c;
}
.bar.entry {
	background-color: #6d757e;
	padding-left: 3px;
}
.overlay {
	position: absolute;
	top: 0;
	bottom: 0;
	left: 220px;
	right: 0;
	pointer-events: none;
}
.playhead,
.marker {
	position: absolute;
	top: 0;
	bottom: 0;
	width: 1px;
	background-color: #fff;
}
.marker {
	background-color: #e8b04a;
}
.marker.start {
	background-color: #65b5ed;
}
.marker.focused {
	width: 3px;
}
.marker-dot {
	display: inline-block;
	width: 8px;
	height: 8px;
	margin-right: 6px;
	border-radius: 4px;
	background-color: #e8b04a;
}
.marker-dot.focused {
	box-shadow: 0 0 0 2px #fff;
}
.controller.selected,
.clip.selected {
	background-color: #262b31;
}
.clip {
	cursor: pointer;
}
.observed {
	color: #9fd39f;
}
</style>
