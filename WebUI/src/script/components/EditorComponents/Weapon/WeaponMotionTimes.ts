import type { AnimationBranch, AnimationSequence } from '@/script/modules/RimeRequests';
import type { WeaponRun } from '@/script/modules/GameplayAnimationState';
import type { AnimationView } from '@/script/modules/InspectionGraph';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { firingSettings, reloadSettings } from '@/script/modules/GunFields';
import { fieldNumber, weaponValues } from '@/script/modules/WeaponFields';
import { fireModes, firingSequence, reloadCycles, reloadTypes } from '@/script/modules/WeaponTiming';
import type { FiringSequence, FiringSettings } from '@/script/modules/WeaponTiming';
import type { WeaponAction } from './WeaponActions';
import type { TimelineBar, TimelineMarker } from './WeaponTimelineTrack.vue';

// How the game times of an action fall on the motion that plays for it.

// A stretch of a motion that the game plays without a jump. at is the game time it starts at. All in seconds.
export interface PlayedPart {
	at: number;
	from: number;
	to: number;
}

// loaded is the number of rounds in the weapon from this time on.
interface GameMarker extends TimelineMarker {
	loaded?: number;
}

// In a third-person "Fire" this marker sets when the game blends into the next motion.
const fadeMarker = /^release$/i;

const timeMarkers = ['Starts here with rounds left', 'Repeat from here', 'Repeat to here', 'Aim from here'];

// Whether a Blender marker shows what the hands do. The others move a time of the motion or play a sound.
export function isContact(marker: string, action: string, view: AnimationView) {
	if (view === 'thirdPerson' && action === 'fire' && fadeMarker.test(marker.trim())) return false;
	return !timeMarkers.includes(marker) && !/^sound:/i.test(marker);
}

const firingActions = ['fire', 'throwRelease', 'aimedFireStart', 'aimedFire'];

// The action of the weapon itself, whose times the weapon knows. Empty for one of an attachment, which has its own times.
export function timedAction({ attachment, id }: WeaponAction) {
	return attachment ? '' : id.slice(id.indexOf(':') + 1);
}

export function isReload(action: string) {
	return action === 'reload' || action === 'reloadEmpty';
}

export function loadsByRound(document: WeaponDocumentState) {
	return fieldNumber(document, 'reloadType') === reloadTypes.rounds;
}

// What one trigger press does in a view, in seconds from the start of its motion. Other players see nothing of the delay
// before firing, and for them the round leaves in the moment that the motion starts, whatever the release delay is. Only
// "Hold and release" waits for it.
function viewedSequence(settings: FiringSettings, view: AnimationView): FiringSequence {
	const sequence = firingSequence(settings);
	if (view === 'firstPerson') return sequence;
	const { preDelay, mode } = settings;
	const { start, shots, bolt, ready } = sequence;
	const spawned = mode === fireModes.hold ? preDelay : shots[0];
	return {
		...sequence,
		start: start - preDelay,
		shots: shots.map((time) => time - spawned),
		bolt: bolt && { from: bolt.from - preDelay, to: bolt.to - preDelay },
		ready: ready - preDelay
	};
}

// What the game does during an action of the weapon, in seconds from the moment its motion starts. loaded is the number
// of rounds in the weapon when a reload starts.
export function gameMarkers(
	document: WeaponDocumentState,
	action: string,
	loaded: number,
	view: AnimationView
): GameMarker[] {
	if (isReload(action)) {
		const cycles = reloadCycles(reloadSettings(weaponValues(document), loaded));
		const markers: GameMarker[] = cycles.map((cycle) => ({
			time: cycle.transfer,
			label: cycle.loaded + ' loaded',
			loaded: cycle.loaded
		}));
		return cycles.length ? [...markers, { time: cycles[cycles.length - 1].to, label: 'Can fire' }] : [];
	}
	if (action === 'equip') return [{ time: fieldNumber(document, 'deploy'), label: 'Can fire' }];

	const { start, shots, bolt, ready } = viewedSequence(firingSettings(weaponValues(document)), view);
	if (action === 'throwStart') return [{ time: start, label: 'Earliest release' }];
	if (action === 'cycle') return bolt ? [{ time: bolt.to - bolt.from, label: 'Can fire' }] : [];
	if (!firingActions.includes(action)) return [];
	// The motion of a release starts when the player lets go of the trigger.
	const from = action === 'throwRelease' ? start : 0;
	const rounds = shots.map((time, i) => ({
		time: time - from,
		label: shots.length > 1 ? 'Round ' + (i + 1) : 'Projectile leaves'
	}));
	return [...rounds, { time: ready - from, label: 'Can fire again' }];
}

// A note about the numbers of loaded rounds that an action can start with and that have no version of its motion.
// versions has the numbers with one, in order.
export function missingVersions(document: WeaponDocumentState, action: string, versions: number[]) {
	const capacity = fieldNumber(document, 'capacity');
	const first = firingActions.includes(action) ? 1 : 0;
	const last = isReload(action) ? capacity - 1 : capacity;
	const gaps = [...versions, last + 1]
		.map((next, i) => ({ from: i ? versions[i - 1] + 1 : first, to: next - 1 }))
		.filter(({ from, to }) => from <= to);
	if (!gaps.length) return null;
	const numbers = gaps.map(({ from, to }) => (from === to ? String(from) : from + ' to ' + to)).join(', ');
	const [{ from, to }] = gaps;
	const near = gaps.length === 1 ? versions.filter((version) => version === from - 1 || version === to + 1) : [];
	const isNamed = near.length === 1 || (near.length === 2 && from === to);
	const nearest = isNamed ? 'one for ' + near.join(' or ') : 'nearest one';
	const rounds = numbers === '1' ? ' round' : ' rounds';
	return 'No version for ' + numbers + rounds + '. The game uses the ' + nearest + '.';
}

// The round leaves the weapon in the moment that the motion of the shot starts.
export function firesAtStart(document: WeaponDocumentState, action: string) {
	const { mode, releaseDelay } = firingSettings(weaponValues(document));
	return firingActions.includes(action) && (mode === fireModes.automatic || releaseDelay === 0);
}

// The setting with the time for one round of a reload that loads one at a time, and its value.
export function roundTime(document: WeaponDocumentState) {
	const { time, timeWithRounds } = reloadSettings(weaponValues(document), 1);
	return timeWithRounds < 0
		? { id: 'reloadTime', seconds: time }
		: { id: 'reloadTimeWithRounds', seconds: timeWithRounds };
}

// How long the part of a motion is that the game repeats for each round. 0 without one.
export function repeatedSeconds(sequence: AnimationSequence) {
	const jump = sequence.leave.find(({ name, into }) => into !== null && !name.startsWith('StartBranch'));
	return jump ? jump.seconds - jump.into! : 0;
}

// An empty weapon that has its first round only after the motion goes on to the second one: the times of both, and the
// delay that puts the first round in the middle of its time. null when the round is in time, or when no delay helps.
export function lateFirstRound(document: WeaponDocumentState, sequence: AnimationSequence) {
	const { time, threshold, emptyDelay } = reloadSettings(weaponValues(document), 0);
	// The motion can leave its start with a jump to the same place, which is not the next round.
	const next = playedParts(sequence, 0, sequence.end).find(({ from }, i, parts) => i > 0 && from !== parts[i - 1].to);
	if (!next) return null;
	const loaded = emptyDelay + time * threshold;
	// The game counts and moves in steps, so a round just before this moment is late too.
	const latest = next.at - 0.1;
	if (loaded <= latest || time * threshold > latest) return null;
	const delay = Math.max(0, next.at - time * threshold - time / 2);
	return { loaded, next: next.at, delay: Math.round(delay * 20) / 20 };
}

let runs = 0;

// What the game tells the animation of a view during one trigger press. loaded is below 0 when the magazine never empties.
export function fireRun(document: WeaponDocumentState, loaded: number, view: AnimationView): WeaponRun {
	const settings = { ...firingSettings(weaponValues(document)), loaded };
	const { start, shots, bolt, ready } = viewedSequence(settings, view);
	const events: WeaponRun['events'] = [{ time: 0, name: 'fire' }];
	if (settings.mode === fireModes.hold) events.push({ time: start, name: 'release' });
	shots.forEach((time, i) =>
		events.push({ time, name: 'shot', rounds: loaded < 0 ? undefined : Math.max(0, loaded - 1 - i) })
	);
	if (bolt) events.push({ time: bolt.from, name: 'bolt' });
	events.push({ time: ready, name: 'stopFire' });
	return { id: ++runs, reload: false, seconds: ready, events };
}

export function reloadRun(document: WeaponDocumentState, loaded: number): WeaponRun {
	const cycles = reloadCycles(reloadSettings(weaponValues(document), loaded));
	const seconds = cycles[cycles.length - 1].to;
	return {
		id: ++runs,
		reload: true,
		seconds,
		events: [
			{ time: 0, name: 'reload' },
			...cycles.map((cycle) => ({ time: cycle.transfer, rounds: cycle.loaded })),
			{ time: seconds, name: 'reloadEnd' }
		]
	};
}

// Which parts of a motion the game plays, by the named times of the sequence it is in. repeatFor is how long a reload
// that loads one round at a time takes, and 0 for every other motion. A weapon with rounds left starts such a reload at
// ExtraBranch. An empty one starts at the beginning, and only from there it leaves at StartBranch.
export function playedParts(sequence: AnimationSequence, loaded: number, repeatFor: number): PlayedPart[] {
	const named = (branches: AnimationBranch[], name: string) =>
		branches.find((branch) => branch.name.startsWith(name) && branch.seconds > 0)?.seconds;
	const parts: PlayedPart[] = [];
	let at = 0;
	let from = (repeatFor > 0 && loaded > 0 && named(sequence.enter, 'ExtraBranch')) || sequence.start;

	for (;;) {
		const start = from;
		const jump = sequence.leave.find(
			({ name, seconds, into }) =>
				into !== null &&
				seconds > start &&
				at + seconds - start < repeatFor &&
				(start === sequence.start || !name.startsWith('StartBranch'))
		);
		if (!jump) break;
		parts.push({ at, from, to: jump.seconds });
		at += jump.seconds - from;
		from = jump.into!;
	}
	return [...parts, { at, from, to: named(sequence.leave, 'End') ?? sequence.end }];
}

// The game times on the motion's own ruler. Rounds that follow each other at one place of a repeating part share a marker.
export function markersOnMotion(markers: GameMarker[], parts: PlayedPart[]): TimelineMarker[] {
	const placed: (GameMarker & { first?: number; latest: number })[] = [];
	for (const marker of markers) {
		const part = [...parts].reverse().find(({ at }) => at <= marker.time)!;
		const time = part.from + marker.time - part.at;
		const last = placed[placed.length - 1];
		if (last?.loaded && marker.loaded && Math.abs(last.latest - time) < 0.1) {
			last.latest = time;
			last.loaded = marker.loaded;
			last.label = last.first + ' to ' + marker.loaded + ' loaded, one per repeat';
		} else placed.push({ ...marker, time, latest: time, first: marker.loaded });
	}
	return placed.sort((a, b) => a.time - b.time);
}

// Bars for the whole motion: what plays once, what repeats, and what the game leaves out.
export function motionBars(parts: PlayedPart[], seconds: number): TimelineBar[] {
	const end = Math.max(seconds, ...parts.map(({ to }) => to));
	const times = [0, seconds, end, ...parts.flatMap(({ from, to }) => [from, to])].sort((a, b) => a - b);
	const bars: TimelineBar[] = [];
	const add = (bar: TimelineBar) => {
		const last = bars[bars.length - 1];
		if (last?.type === bar.type) last.to = bar.to;
		else bars.push(bar);
	};
	for (let i = 1; i < times.length; i++) {
		const from = times[i - 1];
		const to = times[i];
		if (to - from < 0.001) continue;
		const plays = parts.filter((part) => part.from <= from && part.to >= to).length;
		if (from >= seconds) add({ from, to, label: 'Last frame', title: 'Holds the last frame', type: 'wait' });
		else if (!plays) add({ from, to, label: 'Not played', type: 'unused' });
		else if (plays === 1) add({ from, to, label: 'Plays', type: 'action' });
		else add({ from, to, label: 'Repeats', title: 'Repeats for each round', type: 'repeat' });
	}
	return bars;
}
