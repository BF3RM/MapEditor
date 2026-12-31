import Vue from 'vue';
import {
	gameplay,
	itemArgs,
	onGameplayPush,
	request,
	requestAnswer,
	requestBuild,
	runOp,
	settle,
	weaponArgs
} from '@/script/modules/Gameplay';
import type { FieldTarget, GameplayRow, OpReply, RecordRef } from '@/script/modules/Gameplay';
import { takeGroundPicture } from '@/script/modules/LayerTextures';
import { asList } from '@/script/modules/VEXT';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import type { UploadedFile } from './AuthorFiles';
import { giveOwnMotions, receivedMotion, usedMotions } from './WeaponMotions';

// What the sound of a weapon or a vehicle plays, as the server reports it (SoundGraph.lua).

export interface SoundWave {
	name: string;
	partition: string;
	seconds: number;
}

export interface SoundLayer {
	id: string;
	events: string[];
	whenStopped: boolean;
	// In meters. No far means no limit.
	near: number;
	far?: number;
	firstPerson?: boolean;
	parameter?: string;
	value?: number;
	channels: number;
	// What picks one of several recordings: 'random', or conditions such as the surroundings.
	picks: string[];
	waves: SoundWave[];
}

// A file of the author. recording is its copy in the project, which a file that was just chosen does not have yet.
export interface SoundFile {
	name: string;
	// The file on the server that the recording is made from, when the author just opened it from their computer.
	source?: UploadedFile;
	recording?: string;
}

// A layer that plays something else: files, a recording of the game, or nothing. With several files the game plays
// another one each time.
export interface LayerChange {
	layer: string;
	name: string;
	files?: SoundFile[];
	wave?: string;
}

export interface SoundChoice {
	// The sound's own name.
	name: string;
	weapon: { name: string };
	// The guid of the weapon's sharedUnlock.
	unlock?: string;
	// The name of the attachment that brings the sound.
	attachment?: string;
	// The weapon is silenced, by itself or by the attachment.
	silenced?: boolean;
	sound: RecordRef;
}

// The sound of the engine or of a gun of a vehicle.
export interface VehicleSoundChoice {
	name: string;
	vehicle: { name: string };
	sound: RecordRef;
}

// A sound of the opened weapon or vehicle and what it is a changed copy of.
export interface WeaponSound {
	base: RecordRef;
	changes: LayerChange[];
	// The ids of the layers that the player who holds the weapon does not hear.
	heardByOthers: string[];
	layers: readonly SoundLayer[];
}

export const sounds = Vue.observable({
	// The sounds of the loaded weapons and rounds. null while they are read.
	weapons: null as readonly SoundChoice[] | null,
	rounds: null as readonly SoundChoice[] | null,
	// Those of the loaded vehicles.
	engines: null as readonly VehicleSoundChoice[] | null,
	guns: null as readonly VehicleSoundChoice[] | null,
	// The paths of the weapons and vehicles that a sound is made for.
	building: [] as string[]
});

export async function readSoundChoices() {
	const reply = await request('soundChoices');
	sounds.weapons = Object.freeze(asList<SoundChoice>(reply.weapons));
	sounds.rounds = Object.freeze(asList<SoundChoice>(reply.rounds));
	sounds.engines = Object.freeze(asList<VehicleSoundChoice>(reply.engines));
	sounds.guns = Object.freeze(asList<VehicleSoundChoice>(reply.guns));
}

onGameplayPush('soundReport', (result) => settle(result.sound, result));
onGameplayPush('soundBuilt', (result) => settle(result.id, result));

function layersOf(report: any): readonly SoundLayer[] {
	return Object.freeze(
		asList(report.layers).map((layer) => ({
			...layer,
			events: asList<string>(layer.events),
			picks: asList<string>(layer.picks)
		}))
	);
}

export async function inspectSound(sound: RecordRef): Promise<WeaponSound> {
	const reply = await requestAnswer(sound.partition, 'inspectSound', { sound });
	return {
		base: reply.base,
		changes: asList<LayerChange>(reply.layers),
		heardByOthers: asList<string>(reply.heardByOthers),
		layers: layersOf(reply.report)
	};
}

// target is the field of the weapon or vehicle that names the sound.
export function assignSound(row: GameplayRow, target: FieldTarget, sound: RecordRef, name: string) {
	const { field, ...owner } = target;
	return runOp<OpReply>(name, 'assignSound', { ...itemArgs(row), owner, field, sound });
}

async function buildSound({ base, changes, heardByOthers }: Omit<WeaponSound, 'layers'>): Promise<RecordRef> {
	const others = heardByOthers.length ? heardByOthers : undefined;
	return (await requestBuild('buildSound', { base, layers: changes, heardByOthers: others })).sound;
}

export async function whileBuilding({ path }: GameplayRow, work: () => Promise<unknown>) {
	sounds.building.push(path);
	try {
		await work();
	} finally {
		sounds.building = sounds.building.filter((other) => other !== path);
	}
}

// Gives the weapon or vehicle a copy of a sound with these changes.
export function changeSound(row: GameplayRow, target: FieldTarget, sound: Omit<WeaponSound, 'layers'>, name: string) {
	if (!sound.changes.length && !sound.heardByOthers.length) return assignSound(row, target, sound.base, name);
	return whileBuilding(row, async () => assignSound(row, target, await buildSound(sound), name));
}

// A sound of the game that plays one recording for one event and nothing else. The author's recordings go into a copy.
interface RecordingBase {
	base: RecordRef;
	layer: string;
	event: string;
}

// The M67's. The soldier sends Fire for a mark (MotionSounds.lua).
export const markBase: RecordingBase = {
	base: { partition: 'da6b1b2f-9eca-11de-85d7-f11d4a1f68cc', instance: '9f8d7869-ac55-b949-247f-4c529f534412' },
	layer: 'd1085766-2c6f-4308-937b-46d282c7a642',
	event: 'Fire'
};

// The one of a knife on metal. The game sends Start for a hit.
export const hitBase: RecordingBase = {
	base: { partition: '43266c99-7221-4d77-877e-f956c57b6a68', instance: '1e5d4ce7-f0e6-497f-82e3-799c8d2f6501' },
	layer: 'a7cb2aaa-2ba5-403c-93bd-a2b13a250d7e',
	event: 'Start'
};

// A sound with the author's recordings, as the server keeps it.
export interface SoundRecipe {
	sound: RecordRef;
	layers: LayerChange[];
}

// Without files the sound is silent.
export function buildRecordings({ base, layer }: RecordingBase, files: SoundFile[]) {
	const name = files.map((file) => file.name).join(', ');
	const change = { layer, name, files: files.length ? files : undefined };
	return buildSound({ base, changes: [change], heardByOthers: [] });
}

let taking: Promise<void> | null = null;

async function takeFiles() {
	const changed = await request<{ sounds: any[]; image?: boolean; ground: any[] }>('changedFiles');
	for (const { name, file } of asList(changed.ground)) await takeGroundPicture(name, file);
	const news: { old: string; sound: RecordRef }[] = [];
	for (const { sound, base, layers, heardByOthers } of asList(changed.sounds)) {
		const recipe = { base, changes: asList<LayerChange>(layers), heardByOthers: asList<string>(heardByOthers) };
		news.push({ old: sound.partition, sound: await buildSound(recipe) });
	}
	if (news.length || changed.image) await runOp('Take the changed files', 'takeChangedFiles', { sounds: news });
}

// The project has copies of the author's files. This takes the files again that the author has changed since, for every
// weapon as one step of the history, and for each texture of the ground as its own step.
export function takeChangedFiles() {
	taking = taking || takeFiles().finally(() => (taking = null));
	return taking;
}

// The marks in the motions of a weapon.

export interface WeaponMark {
	event: number;
	name: string;
	// The names of the motions that it is in.
	motions: string[];
	files: SoundFile[];
	sound: RecordRef | null;
}

export function marksOf(document: WeaponDocumentState): WeaponMark[] {
	const notes = gameplay.changes.filter((change) => change.field === '@marks');
	const recipes = Object.assign({}, ...notes.map(({ value }) => value)) as Record<string, SoundRecipe>;
	const marks = new Map<number, WeaponMark>();
	for (const { motion, sounds: list } of usedMotions(document)) {
		const used = receivedMotion(motion);
		for (const { event, name } of Object.values(list || {})) {
			const recipe = recipes[event];
			const files = recipe?.layers[0].files || [];
			const mark = marks.get(event) || { event, name, motions: [], files, sound: recipe?.sound || null };
			if (used && !mark.motions.includes(used.name)) mark.motions.push(used.name);
			marks.set(event, mark);
		}
	}
	return [...marks.values()].sort((a, b) => a.name.localeCompare(b.name));
}

export function changeMark(document: WeaponDocumentState, { name }: WeaponMark, files: SoundFile[]) {
	const { row } = document.asset;
	return whileBuilding(row, async () => {
		await giveOwnMotions(document);
		const mark = marksOf(document).find((item) => item.name.toLowerCase() === name.toLowerCase())!;
		const sound = files.length ? await buildRecordings(markBase, files) : undefined;
		await runOp((files.length ? 'Sound of ' : 'Silence ') + name, 'assignMarkSound', {
			...weaponArgs(row),
			event: mark.event,
			sound
		});
	});
}

// Texts. The names of the game's recordings say what they are for.

const shotLabels: [RegExp, string][] = [
	[/noise_close/, 'Blast nearby'],
	[/corebass_?dist/, 'Distant bass'],
	[/corebass/, 'Close bass'],
	[/hifi/, 'Close shot'],
	[/casing/, 'Falling casings'],
	[/reflection.*(far|distant)/, 'Distant echo'],
	[/reflection/, 'Echo nearby'],
	[/lfe/, 'Low rumble'],
	[/_far/, 'Far shot'],
	[/distant/, 'Distant shot']
];

// By ActionType.
const actionLabels = ['Draw', 'Aim', 'Empty click', 'Bipod out', 'Bipod in', 'Light switch', 'Fire mode'];
const emptyClick = 2;

export function plainName(name: string) {
	return name
		.split('/')
		.pop()!
		.replace(/_wave$/i, '')
		.replace(/_/g, ' ');
}

export function isShot(layer: SoundLayer) {
	return layer.events.some((event) => ['Fire', 'ShotFired', 'FireStopped'].includes(event));
}

export type SoundGroup = 'Firing' | 'Reload' | 'Handling';

export function groupOf(layer: SoundLayer): SoundGroup {
	if (isShot(layer) || layer.events.includes('Bolt') || layer.events.includes('LockOn')) return 'Firing';
	if (layer.events.includes('Reload')) return 'Reload';
	return layer.parameter === 'ActionType' && layer.value === emptyClick ? 'Firing' : 'Handling';
}

function shotLabelOf(layer: SoundLayer) {
	const wave = layer.waves[0].name.toLowerCase();
	return shotLabels.find(([pattern]) => pattern.test(wave))?.[1];
}

export function layerLabel(layer: SoundLayer) {
	const wave = layer.waves[0].name;
	if (isShot(layer)) return shotLabelOf(layer) || plainName(wave);
	if (layer.parameter === 'ActionType') return actionLabels[layer.value!] || plainName(wave);
	if (layer.events.includes('Bolt')) return 'Pump or bolt';
	if (layer.parameter === 'IsShortReload') return layer.value ? 'Rounds left' : 'Empty';
	if (layer.events.includes('Reload')) return 'Reload';
	if (layer.events.includes('LockOn')) return 'Lock on';
	return plainName(wave);
}

export function layerDetail(layer: SoundLayer) {
	const parts = [plainName(layer.waves[0].name)];
	if (layer.waves.length > 1)
		parts.push(layer.picks.includes('random') ? `one of ${layer.waves.length}` : 'by surroundings');
	if (layer.whenStopped) parts.push('after the last shot');
	if (layer.firstPerson) parts.push('only the shooter hears it');
	else if (layer.near > 0) parts.push(`heard from ${Math.round(layer.near)} to ${Math.round(layer.far || 0)} m`);
	else if (layer.far) parts.push(`heard up to ${Math.round(layer.far)} m`);
	return parts.join(', ');
}

// How a page lists the layers of a sound.
export interface LayerNames {
	// The titles of the groups in their order.
	groups: string[];
	groupOf(layer: SoundLayer): string;
	labelOf(layer: SoundLayer): string;
	detailOf(layer: SoundLayer): string;
	// Shown only when the author wants to see all of them.
	isPart(layer: SoundLayer): boolean;
	// The link that shows them.
	partsText(count: number): string;
}

export const weaponLayers: LayerNames = {
	groups: ['Firing', 'Reload', 'Handling'],
	groupOf,
	labelOf: layerLabel,
	detailOf: layerDetail,
	isPart: isShot,
	partsText: (count) => `the ${count} parts of the shot`
};

// A recording of the whole shot plays in the main and the blast layer, one alone is too quiet. It covers the rest.
export function shotLayers(layers: readonly SoundLayer[]) {
	const all = layers.filter(isShot);
	const shots = all.filter((layer) => !layer.whenStopped);
	const labelled = (...labels: string[]) => shots.filter((layer) => labels.includes(layerLabel(layer)));
	const near = shots.filter((layer) => !layer.near && !layer.firstPerson);
	const main = labelled('Close shot')[0] || near.find((layer) => !shotLabelOf(layer)) || near[0] || shots[0];
	const blast = labelled('Blast nearby').filter((layer) => layer !== main);
	const covered = labelled('Close shot', 'Close bass', 'Low rumble').filter((layer) => layer !== main);
	return { all, main, blast, covered };
}

export function withChanges(changes: LayerChange[], ...news: LayerChange[]) {
	return changes.filter((item) => !news.some((change) => change.layer === item.layer)).concat(news);
}

export function without(changes: LayerChange[], layers: SoundLayer[]) {
	return changes.filter((item) => !layers.some((layer) => layer.id === item.layer));
}

export function silence(layer: SoundLayer): LayerChange {
	return { layer: layer.id, name: '' };
}

export function isSilent(change: LayerChange) {
	return !change.files && !change.wave;
}

export function changeText(change: LayerChange) {
	return isSilent(change) ? 'Silent' : change.name;
}

// The layer of another sound that does the same.
export function sameLayer({ groupOf, labelOf }: LayerNames, layer: SoundLayer, others: readonly SoundLayer[]) {
	return others.find((other) => groupOf(other) === groupOf(layer) && labelOf(other) === labelOf(layer));
}

// Plays a sound for the author alone (ext/Client/WeaponListen.lua).

export interface ListenAction {
	// Parameters of an event count from its time on.
	events: { name: string; time: number; parameters?: Record<string, number> }[];
	parameters: Record<string, number>;
}

export interface NamedAction {
	label: string;
	action: ListenAction;
}

// interval is the time between automatic shots in seconds, 0 for a single shot.
export function shotAction(interval: number): ListenAction {
	const count = interval ? 5 : 1;
	const shots = Array.from({ length: count }, (_, i) => ({ name: 'ShotFired', time: i * interval }));
	const end = { name: 'FireStopped', time: Math.max(count * interval, 0.1) };
	return { events: [{ name: 'Fire', time: 0 }, ...shots, end], parameters: {} };
}

export function layerAction(layer: SoundLayer): ListenAction {
	const parameters = layer.parameter ? { [layer.parameter]: layer.value! } : {};
	return { events: [{ name: layer.events[0], time: 0 }], parameters };
}

export function listen(sound: RecordRef, action: ListenAction, distance: number) {
	const near = distance ? 0 : 1;
	return window.vext.request('WeaponListen', {
		sound,
		distance,
		events: action.events,
		parameters: {
			...action.parameters,
			IsFirstPerson: near,
			IsLocalShooter: near,
			InDriverPos: near,
			LocalPlayerInVehicle: near,
			InteriorCam: near
		}
	});
}
