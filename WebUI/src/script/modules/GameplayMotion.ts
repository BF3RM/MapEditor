import Vue from 'vue';
import { live, snapshotPlayer } from './LiveInspection';
import type { AnimationReply } from './LiveInspection';
import type { FieldTarget } from './Gameplay';
import { asList } from './VEXT';

// Records the local player's animation controllers from PlayerManager:GetAnimationSnapshot while the user acts in the
// game, and places weapon gameplay timings on the same timeline. Every sample is an engine reply. Nothing is
// interpolated between samples.

export type PersonView = 'firstPerson' | 'thirdPerson';

export interface AssetIdentity {
	typeId: number;
	package?: string;
	key?: string;
	static?: boolean;
	registrationIndex?: number;
	unresolved?: string;
}

export interface ActiveController {
	parent: number;
	activeIndex?: number;
	blendSlave?: boolean;
	blendSlot?: number;
	blendSlotWeight?: number;
	depth: number;
	typeId: number;
	kind: string;
	asset?: AssetIdentity;
	phase: number;
	ticksAbsolute: number;
	ticksRemaining: number;
	ticksPerPhase: number;
	phaseCycles: number;
	looping: boolean;
	hasLooped: boolean;
	clip?: { anim?: AssetIdentity; target?: AssetIdentity; numTicks: number; fpsScale: number };
	currentNode?: AssetIdentity;
	debug: { name: string; text?: string; values?: number[]; integer?: boolean }[];
}

export interface ViewSample {
	view: PersonView;
	active: boolean;
	visible: boolean;
	generation: number;
	status: string;
	controllers: ActiveController[];
}

export interface MotionSample {
	tick: number;
	activeView: PersonView;
	inVehicle: boolean;
	entryId: number | null;
	subjects: { weapon?: string; vehicle?: string };
	views: ViewSample[];
}

// A run of consecutive samples in which one clip or state flow node was active in one view.
export interface TrackBar {
	first: number;
	last: number;
}

export interface Track {
	id: string;
	view: PersonView;
	kind: 'clip' | 'state';
	identity: AssetIdentity;
	bars: TrackBar[];
}

export interface TimingMarker {
	label: string;
	seconds: number;
	target: FieldTarget;
}

export interface ReloadTiming {
	action: string;
	markers: TimingMarker[];
	notes: string[];
}

// The shape of WeaponData.reloadFields.
export interface TimingValue {
	field: string;
	label: string;
	target: FieldTarget;
	value: unknown;
}

const INTERVAL = 100;
const STALE = 1000;
const LIMIT = 1200;

export const recording = Vue.observable({
	active: false,
	// The engine status of the last reply that was not stored, such as jobsNotBlocked.
	status: '',
	tickrate: 0,
	samples: Object.freeze([]) as readonly MotionSample[]
});

let samples: MotionSample[] = [];
let requested = 0;
let timer = 0;

function request() {
	requested = Date.now();
	snapshotPlayer();
}

// One request is in flight at a time. A lost reply is replaced after STALE.
function poll() {
	if (!requested || Date.now() - requested >= STALE) request();
}

export function startRecording() {
	if (recording.active || !live.native) return;
	samples = [];
	recording.samples = Object.freeze([]);
	recording.status = '';
	recording.active = true;
	requested = 0;
	timer = window.setInterval(poll, INTERVAL);
	request();
}

export function stopRecording() {
	if (!recording.active) return;
	recording.active = false;
	window.clearInterval(timer);
	requested = 0;
	recording.samples = Object.freeze(samples.slice());
}

function sampleOf(reply: AnimationReply): MotionSample {
	const snapshot = reply.snapshot;
	return Object.freeze({
		tick: snapshot.tick,
		activeView: snapshot.activeView,
		inVehicle: !!snapshot.inVehicle,
		entryId: snapshot.inVehicle ? snapshot.entryId : null,
		subjects: reply.subjects,
		views: asList(snapshot.views).map((view) => ({
			view: view.view,
			active: view.active,
			visible: view.visible,
			generation: view.generation,
			status: view.status || 'ok',
			controllers: asList(view.controllers).map((controller) => ({
				...controller,
				debug: asList(controller.debug)
			}))
		}))
	});
}

function receive(reply: AnimationReply | null) {
	if (!recording.active || !reply || !reply.local) return;
	if (reply.tickrate) recording.tickrate = reply.tickrate;

	const status = reply.snapshot?.status;
	if (status !== 'ok') {
		recording.status = status || 'noReply';
	} else if (!samples.length || samples[samples.length - 1].tick !== reply.snapshot.tick) {
		recording.status = '';
		samples.push(sampleOf(reply));
		// Gameface re-renders the timeline on each sample, so publish a frozen copy at most every few samples.
		if (samples.length % 5 === 0) recording.samples = Object.freeze(samples.slice());
	}

	requested = 0;
	if (samples.length >= LIMIT) {
		stopRecording();
		recording.status = 'Stopped at ' + LIMIT + ' samples.';
	}
}

new Vue().$watch(() => live.snapshot, receive);

export function identityKey(identity?: AssetIdentity) {
	if (!identity?.package || !identity.key) return '';
	return identity.package.toLowerCase() + '|' + identity.key;
}

// Tracks in the order they first appear, first person before third person.
export function buildTracks(recorded: readonly MotionSample[]): Track[] {
	const tracks = new Map<string, Track>();

	const mark = (index: number, view: PersonView, kind: Track['kind'], identity?: AssetIdentity) => {
		const key = identityKey(identity);
		if (!key) return;
		const id = view + '|' + kind + '|' + key;
		let track = tracks.get(id);
		if (!track) {
			track = { id, view, kind, identity: identity!, bars: [] };
			tracks.set(id, track);
		}
		const bar = track.bars[track.bars.length - 1];
		if (bar && bar.last === index) return;
		if (bar && bar.last === index - 1) bar.last = index;
		else track.bars.push({ first: index, last: index });
	};

	recorded.forEach((sample, index) => {
		for (const view of sample.views) {
			for (const controller of view.controllers) {
				if (controller.kind === 'clip') mark(index, view.view, 'clip', controller.clip?.anim);
				mark(index, view.view, 'state', controller.currentNode);
			}
		}
	});

	const order: PersonView[] = ['firstPerson', 'thirdPerson'];
	return Array.from(tracks.values()).sort((a, b) => order.indexOf(a.view) - order.indexOf(b.view));
}

function numberOf(values: TimingValue[], field: string): number | null {
	const value = values.find((v) => v.field === field)?.value;
	return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

function targetOf(values: TimingValue[], field: string): FieldTarget {
	return values.find((v) => v.field === field)!.target;
}

function reloadTypeOf(values: TimingValue[]): number | null {
	const value = values.find((v) => v.field === 'FireLogic.ReloadType')?.value;
	if (typeof value === 'number') return value;
	const names = ['rtSingleBullet', 'rtMagazine', 'rtMagazineWithPossibleShorterReload'];
	const index = names.indexOf(String(value));
	return index < 0 ? null : index;
}

// The reload and deploy timings of the engine's WeaponFiring, in seconds from the start of the action. Weapon modifiers can
// scale reload time and replace deploy time, and they are not applied here.
export function weaponTimings(values: TimingValue[]): ReloadTiming[] {
	const timings: ReloadTiming[] = [];
	const modifierNote = 'Weapon modifiers are not applied.';

	const reloadTime = numberOf(values, 'FireLogic.ReloadTime');
	const threshold = numberOf(values, 'FireLogic.ReloadThreshold');
	if (reloadTime !== null && threshold !== null) {
		const reloadType = reloadTypeOf(values);
		const bulletsLeft = numberOf(values, 'FireLogic.ReloadTimeBulletsLeft');
		const delay = numberOf(values, 'FireLogic.ReloadDelay') || 0;
		const shortReload = reloadType === 0 || reloadType === 2;
		const usesBulletsLeft = shortReload && bulletsLeft !== null && bulletsLeft >= 0;
		const partialTime = usesBulletsLeft ? bulletsLeft! : reloadTime;
		const partialField = usesBulletsLeft ? 'FireLogic.ReloadTimeBulletsLeft' : 'FireLogic.ReloadTime';
		const notes = [modifierNote];
		if (reloadType === 0) notes.push('Single bullet reload repeats this cycle per round. One cycle is shown.');
		if (reloadType === null) notes.push('Reload type is unknown, so the short reload rule is not applied.');

		timings.push({
			action: 'Reload with rounds left',
			markers: [
				{
					label: 'Ammo loaded',
					seconds: partialTime * threshold,
					target: targetOf(values, 'FireLogic.ReloadThreshold')
				},
				{ label: 'Reload ends', seconds: partialTime, target: targetOf(values, partialField) }
			],
			notes
		});

		const emptyMarkers: TimingMarker[] = [
			{
				label: 'Ammo loaded',
				seconds: delay + reloadTime * threshold,
				target: targetOf(values, 'FireLogic.ReloadThreshold')
			},
			{ label: 'Reload ends', seconds: delay + reloadTime, target: targetOf(values, 'FireLogic.ReloadTime') }
		];
		if (delay > 0) {
			emptyMarkers.unshift({
				label: 'Delay ends',
				seconds: delay,
				target: targetOf(values, 'FireLogic.ReloadDelay')
			});
		}
		timings.push({ action: 'Empty reload', markers: emptyMarkers, notes: [modifierNote] });
	}

	const deployTime = numberOf(values, 'DeployTime');
	if (deployTime !== null) {
		timings.push({
			action: 'Deploy',
			markers: [{ label: 'Deploy ends', seconds: deployTime, target: targetOf(values, 'DeployTime') }],
			notes: ['A deploy modifier can replace this time.']
		});
	}
	return timings;
}
