import Vue from 'vue';
import { close, connect, inspect } from '@/script/modules/AssetSession';
import { gameplay, onGameplayPush, request, requestBuild, runOp, settle, weaponArgs } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { currentValue } from '@/script/modules/GameplayRecords';
import type { RefValue } from '@/script/modules/GameplayRecords';
import { assetAnimation, clipLayers, playClip, weaponCharacter } from '@/script/modules/GameplayAnimationState';
import type { AnimationView } from '@/script/modules/InspectionGraph';
import type { AnimationBranch, AnimationInspection, AnimationSequence } from '@/script/modules/RimeRequests';
import { signals } from '@/script/modules/Signals';
import { asList } from '@/script/modules/VEXT';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { weaponActions } from './WeaponActions';
import type { WeaponAction, WeaponMotion } from './WeaponActions';
import { receivedNotes, unlockGuid } from './WeaponModels';

// The motions of a weapon: those the game has (Rime's report), and those from Blender that take their place
// (ext/Server/WeaponMotions.lua).

export interface ReceivedMotion {
	id: string;
	// The key of the Blender Action. Two motions with one key are two versions of it.
	key: string;
	name: string;
	view: AnimationView;
	// What it is for in Blender: an action of any weapon, or one motion of a weapon by its controller.
	action?: string;
	source?: string;
	seconds: number;
	// The number of loaded rounds that it is for. Without one it is for every number.
	rounds?: number;
	// Lua writes an empty list as {}.
	markers: { name: string; time: number }[] | Record<string, never>;
}

export type SentMotion = Pick<ReceivedMotion, 'id' | 'name' | 'view'>;

interface GameMotions {
	report: AnimationInspection;
	actions: WeaponAction[];
}

// A received motion in the place of a game motion. Several with one controller are its versions by loaded rounds.
interface UsedMotion {
	controller: string;
	motion: string;
	// The sequences of the game motion with the times that this weapon plays. Older projects do not have them. Lua leaves
	// out an into of null and writes an empty list as {}.
	sequences?: Record<string, AnimationSequence>;
	// The marks of the motion that play a sound.
	sounds?: Record<string, MotionMark>;
}

// Marks with one event are the same mark, in one motion or in several.
interface MotionMark {
	name: string;
	event: number;
}

export const viewLabels: Record<AnimationView, string> = { firstPerson: 'First person', thirdPerson: 'Third person' };

export const stanceLabels: Record<string, string> = {
	stand: 'Standing',
	crouch: 'Crouching',
	prone: 'Prone',
	crawl: 'Crawling'
};

export const motions = Vue.observable({
	// Every motion from Blender, oldest first. null while they are read. Frozen, so Vue does not observe the rows.
	received: null as readonly ReceivedMotion[] | null,
	// The path of the game weapon a weapon is made from, by the guid of its unlock.
	paths: {} as Record<string, string>,
	// By the path of the game weapon.
	game: {} as Record<string, Readonly<GameMotions>>,
	// These are by the guid of the weapon's unlock. The warnings are about the motions of the last change.
	building: {} as Record<string, boolean>,
	errors: {} as Record<string, string>,
	warnings: {} as Record<string, string[]>,
	// The open action, the controller of the played motion and the loaded rounds that it plays with, by the guid of the
	// weapon's unlock.
	selected: {} as Record<string, { action: string; controller: string; rounds?: number }>
});

function receiveMotions(result: any) {
	motions.received = Object.freeze(asList<ReceivedMotion>(result.motions));
}

onGameplayPush('weaponMotions', receiveMotions);

export async function readReceivedMotions() {
	if (!motions.received) receiveMotions(await request('weaponMotions'));
}

// Another level can load the animation packages in other slots.
signals.levelLoaded.connect(() => {
	motions.game = {};
});

// Needs an open AssetSession.
export async function readMotions(document: WeaponDocumentState) {
	const guid = unlockGuid(document);
	Vue.delete(motions.errors, guid);
	try {
		const reply = await request('weaponMotions', { weapon: document.asset.row.sharedUnlock });
		receiveMotions(reply);
		const path: string = reply.path;
		Vue.set(motions.paths, guid, path);
		if (motions.game[path]) return;
		const report = (await inspect({
			kind: 'animation',
			subject: path,
			character: weaponCharacter
		})) as AnimationInspection;
		const actions = report.weapons.length ? weaponActions(report, report.weapons[0]) : [];
		Vue.set(motions.game, path, Object.freeze({ report, actions }));
	} catch (error) {
		Vue.set(motions.errors, guid, 'Could not read the motions: ' + (error as Error).message);
	}
}

export function gameMotions(document: WeaponDocumentState): Readonly<GameMotions> | undefined {
	return motions.game[motions.paths[unlockGuid(document)]];
}

export function motionsOf(action: WeaponAction, view: AnimationView) {
	return view === 'firstPerson' ? action.firstPerson : action.thirdPerson;
}

// What the weapon plays in place of the game's motions. A copy of a weapon uses the build of the weapon it was made
// from, so the notes of all weapons count.
export function usedMotions(document: WeaponDocumentState): UsedMotion[] {
	if (!document.model) return [];
	const data = currentValue(document.model.data, 'AnimationData') as RefValue | null;
	const partition = data?.partition?.toLowerCase();
	const note = gameplay.changes.find(
		(change) =>
			change.field === '@motions' &&
			(change.value as { package: RecordRef } | null)?.package.partition.toLowerCase() === partition
	);
	return note ? (note.value as { motions: UsedMotion[] }).motions : [];
}

// The received motions in the place of game motions that the weapon never plays, with the controllers of those. An older
// project can have them.
export function unplayedMotions(document: WeaponDocumentState) {
	const actions = gameMotions(document)?.actions;
	if (!actions) return [];
	const played = new Set(
		actions
			.flatMap(({ firstPerson, thirdPerson }) => [...firstPerson, ...thirdPerson])
			.map((item) => item.controller)
	);
	const unplayed = usedMotions(document).filter(({ controller }) => !played.has(controller));
	return (motions.received || [])
		.map((motion) => ({
			motion,
			controllers: unplayed.filter((entry) => entry.motion === motion.id).map(({ controller }) => controller)
		}))
		.filter(({ controllers }) => controllers.length);
}

export function receivedMotion(id: string | undefined) {
	return (motions.received || []).find((motion) => motion.id === id);
}

// Whether an action has several motions, for different numbers of loaded rounds.
export function hasVersions(document: WeaponDocumentState) {
	const controllers = usedMotions(document).map(({ controller }) => controller);
	return new Set(controllers).size < controllers.length;
}

// The received motions that play in place of a game motion: one, or the versions by loaded rounds in order.
export function replacements(document: WeaponDocumentState, controller: string) {
	return usedMotions(document)
		.filter((entry) => entry.controller === controller)
		.map(({ motion }) => receivedMotion(motion)!)
		.sort((a, b) => a.rounds! - b.rounds!);
}

// The controllers that follow another one, by "Same as". A controller has false when the author chose something else for it.
type MotionLinks = Record<string, string | false>;

// An older project has no note, so there "Fire while aiming" follows "Fire" when both have the same motions
// (WeaponMotions:Links on the server).
export function motionLinks(document: WeaponDocumentState): MotionLinks {
	const guid = unlockGuid(document);
	const note = gameplay.changes.find((change) => change.field === '@motionLinks' && change.instance === guid);
	const links = { ...(note?.value as MotionLinks | undefined) };
	const actions = gameMotions(document)?.actions || [];
	const fire = actions.find(({ id }) => id === ':fire')?.firstPerson[0];
	const aimed = actions.find(({ id }) => id === ':aimedFire')?.firstPerson || [];
	const ids = (motion: WeaponMotion) =>
		replacements(document, motion.controller)
			.map(({ id }) => id)
			.join();
	for (const motion of aimed) {
		if (fire && links[motion.controller] === undefined && ids(fire) && ids(motion) === ids(fire))
			links[motion.controller] = fire.controller;
	}
	return links;
}

// The one of them that the preview shows. As in the game it is the version for the nearest number of rounds.
export function shownReplacement(document: WeaponDocumentState, controller: string): ReceivedMotion | undefined {
	const versions = replacements(document, controller);
	const loaded = motions.selected[unlockGuid(document)]?.rounds;
	if (loaded === undefined) return versions[versions.length - 1];
	const distance = ({ rounds }: ReceivedMotion) => Math.abs(rounds! - loaded);
	return versions.reduce((best, motion) => (distance(motion) < distance(best) ? motion : best), versions[0]);
}

// The motions that Blender sent for any weapon, without those that the author deleted there. When several weapons got one,
// it has the version of this weapon.
export function sentMotions(document: WeaponDocumentState) {
	const guid = unlockGuid(document);
	const notes = receivedNotes();
	const own = notes.find(({ weapon }) => weapon === guid)?.motions || {};
	const ids = notes.flatMap((note) => Object.entries(note.motions).map(([key, { id }]) => (own[key] || { id }).id));
	return motions.received!.filter(({ id }) => ids.includes(id));
}

// The name of the Blender Action, with its length when another motion has the same name.
export function motionName({ id, name, view }: SentMotion) {
	const same = receivedNotes()
		.flatMap((note) => Object.values(note.motions))
		.filter((motion) => motion.name === name && motion.view === view);
	const isAlone = same.every((motion) => motion.id === id);
	const motion = receivedMotion(id);
	return isAlone || !motion ? name : name + ', ' + motion.seconds.toFixed(2) + '\u00a0s';
}

// The motions that Blender sent for this weapon and that it does not play.
export function unusedMotions(document: WeaponDocumentState) {
	const guid = unlockGuid(document);
	const used = usedMotions(document).map(({ motion }) => motion);
	const note = receivedNotes().find(({ weapon }) => weapon === guid);
	return Object.values(note?.motions || {}).filter(({ id }) => !used.includes(id));
}

interface BuildResult {
	package: RecordRef;
	warnings: unknown;
}

onGameplayPush('weaponMotionsBuilt', (result) => settle(result.id, result));

function build(weapon: RecordRef, used: UsedMotion[]): Promise<BuildResult> {
	return requestBuild('buildWeaponMotions', {
		weapon,
		motions: used.map(({ controller, motion }) => ({ controller, motion }))
	});
}

// Gives the weapon a new build with these motions. Returns its warnings.
async function useMotions(document: WeaponDocumentState, used: UsedMotion[], name: string, links?: MotionLinks) {
	const { row } = document.asset;
	const built = used.length ? await build(row.sharedUnlock!, used) : undefined;
	await runOp(name, 'assignWeaponMotions', { ...weaponArgs(row), package: built?.package, links });
	return asList<string>(built?.warnings);
}

// A copy of a weapon plays the motions of its source, with the marks of that weapon, until it has a build of its own.
export async function giveOwnMotions(document: WeaponDocumentState) {
	const guid = unlockGuid(document);
	if (gameplay.changes.some((change) => change.field === '@motions' && change.instance === guid)) return;
	await useMotions(document, usedMotions(document), 'Own motions');
}

// Builds the motions of every weapon again that another version of Rime built, so they get what Rime makes better now.
// Each weapon is one step of the history.
export async function renewMotions(onWeapon: (name: string) => void) {
	if (!gameplay.changes.some(({ field }) => field === '@motions')) return;
	connect();
	try {
		const { motionBuilder } = (await inspect({ kind: 'catalog', limit: 0 })) as { motionBuilder: number };
		const { weapons } = await request('oldWeaponMotions', { motionBuilder });
		for (const { weapon, path, name, motions: used } of asList<any>(weapons)) {
			onWeapon(name);
			const built = await build(weapon, asList<UsedMotion>(used)).catch((error) => {
				throw new Error('The motions of ' + name + ' could not be built again. ' + error.message);
			});
			const args = { kind: 'weapon', path, weapon, package: built.package };
			await runOp('Build motions again: ' + name, 'assignWeaponMotions', args);
		}
	} finally {
		close();
	}
}

// Plays received motions in place of the game's motions of these controllers. Without one the game's play again. With rounds
// only the version for that number changes, and a motion that is for a number keeps the versions for other numbers.
export function chooseMotion(
	document: WeaponDocumentState,
	controllers: string[],
	chosen: string | undefined,
	label: string,
	rounds = receivedMotion(chosen)?.rounds
) {
	const stays = (entry: UsedMotion) => {
		const other = receivedMotion(entry.motion)?.rounds;
		return rounds !== undefined && other !== undefined && other !== rounds;
	};
	const used = usedMotions(document).filter((entry) => !controllers.includes(entry.controller) || stays(entry));
	if (chosen) used.push(...controllers.map((controller) => ({ controller, motion: chosen })));
	const links = motionLinks(document);
	for (const controller of controllers) links[controller] = false;
	return changeMotions(document, used, links, (chosen ? 'Change motion: ' : 'Restore motion: ') + label);
}

// These controllers play what another one plays, also after a later change of that one.
export function followMotion(document: WeaponDocumentState, controllers: string[], followed: string, label: string) {
	const links = motionLinks(document);
	const source = links[followed] || followed;
	for (const [controller, link] of Object.entries(links)) {
		if (link && controllers.includes(link)) links[controller] = source;
	}
	for (const controller of controllers) links[controller] = source;
	return changeMotions(document, usedMotions(document), links, 'Change motion: ' + label);
}

async function changeMotions(document: WeaponDocumentState, chosen: UsedMotion[], links: MotionLinks, name: string) {
	const guid = unlockGuid(document);
	const used = chosen.filter(({ controller }) => !links[controller]);
	for (const [controller, followed] of Object.entries(links)) {
		if (followed)
			used.push(
				...used.filter((entry) => entry.controller === followed).map((entry) => ({ ...entry, controller }))
			);
	}
	Vue.set(motions.building, guid, true);
	Vue.delete(motions.errors, guid);
	Vue.delete(motions.warnings, guid);
	try {
		Vue.set(motions.warnings, guid, await useMotions(document, used, name, links));
	} catch (error) {
		Vue.set(motions.errors, guid, 'The motion was not changed. ' + (error as Error).message);
	} finally {
		Vue.delete(motions.building, guid);
	}
}

export function selectedMotion(document: WeaponDocumentState) {
	const selected = motions.selected[unlockGuid(document)];
	const action = gameMotions(document)?.actions.find(({ id }) => id === selected?.action);
	if (!action) return null;
	const { view } = assetAnimation(document.asset);
	const motion = motionsOf(action, view).find(({ controller }) => controller === selected.controller);
	return { action, motion, rounds: selected.rounds };
}

export function selectRounds(document: WeaponDocumentState, rounds: number) {
	motions.selected[unlockGuid(document)].rounds = rounds;
}

// Plays the motion that the weapon has for an action in a view: the one of a controller, or else the first in the same
// stance as the last one. Without rounds they stay the same as for the last one.
export function playMotion(
	document: WeaponDocumentState,
	action: WeaponAction,
	view: AnimationView,
	controller?: string,
	rounds = motions.selected[unlockGuid(document)]?.rounds
) {
	const last = selectedMotion(document)?.motion;
	const animation = assetAnimation(document.asset);
	const available = motionsOf(action, view);
	const motion =
		available.find((item) => item.controller === controller) ||
		available.find((item) => item.stance === last?.stance) ||
		available[0];
	if (!motions.selected[unlockGuid(document)]) animation.eye = true;
	Vue.set(motions.selected, unlockGuid(document), {
		action: action.id,
		controller: motion?.controller || '',
		rounds
	});
	animation.view = view;
	animation.inputs = null;
	playClip(animation, motion ? clipOf(document, motion, view) : null);
}

// What the preview needs to play a motion. null when the game cannot play it by itself.
function clipOf(document: WeaponDocumentState, motion: WeaponMotion, view: AnimationView) {
	const { report } = gameMotions(document)!;
	const weapon = report.weapons[0];
	const actor = report.actors.find((item) => item.view === view);
	if (motion.assetId === null || weapon.assetId === null || !actor) return null;
	const clips = weapon.clips.filter((clip) => clip.controller === motion.controller);
	const layers = clips.flatMap((clip) => clip.layers.filter((layer) => layer.view === view));
	const shown = shownReplacement(document, motion.controller);
	// The sequence of a motion from Blender picks the version for the loaded rounds and hides parts. Its clip does not. The
	// layers that add a motion to the pose of the weapon play its sequence.
	const { id } = sequenceOf(document, motion, view);
	const sequence = shown && clips.flatMap((clip) => clip.sequences).find((item) => item.id === id);
	return {
		controller: motion.controller,
		weapon: weapon.assetId,
		actor: actor.instance,
		assetId: clips[0].addedIn ?? sequence?.assetId ?? motion.assetId,
		seconds:
			Math.max(0, ...replacements(document, motion.controller).map((item) => item.seconds)) || motion.seconds,
		layers: clipLayers(layers),
		rounds: shown?.rounds
	};
}

// The names of the other actions that play a motion.
export function otherUses(document: WeaponDocumentState, motion: WeaponMotion, action: WeaponAction) {
	return gameMotions(document)!
		.actions.filter((item) => item !== action)
		.filter((item) =>
			[...item.firstPerson, ...item.thirdPerson].some(({ controller }) => controller === motion.controller)
		)
		.map(actionName);
}

export function actionName(action: WeaponAction) {
	return action.attachment ? action.attachment + ': ' + action.label : action.label;
}

// The sequence that the game plays a motion in, with the times that it has for the motion in use.
export function sequenceOf(
	document: WeaponDocumentState,
	motion: WeaponMotion,
	view: AnimationView
): AnimationSequence {
	const { clips } = gameMotions(document)!.report.weapons[0];
	const used = usedMotions(document).find(({ controller }) => controller === motion.controller);
	const seconds = shownReplacement(document, motion.controller)?.seconds || motion.seconds;
	const built = Object.values(used?.sequences || {});
	const sequences = built.length
		? built
		: clips.find(({ controller }) => controller === motion.controller)!.sequences;
	// A third-person motion can also be in the sequence that an attachment plays.
	const isForAttachment = ({ enter, leave }: AnimationSequence) =>
		[...Object.values(enter), ...Object.values(leave)].some(({ name }) => name.includes('Attachment'));
	const sequence = sequences.find((item) => !isForAttachment(item)) || sequences[0];
	if (!sequence) return { id: '', start: 0, end: seconds, enter: [], leave: [], aimFrom: null, assetId: null };

	// Without times from the build, the third-person times follow the length of a new motion and the first-person times
	// stay those of the game.
	const scale = built.length || view === 'firstPerson' ? 1 : seconds / motion.seconds;
	const branches = (list: AnimationBranch[]) =>
		Object.values(list).map((branch) => ({
			...branch,
			seconds: branch.seconds * scale,
			into: branch.into == null ? null : branch.into * scale
		}));
	return {
		...sequence,
		start: sequence.start * scale,
		end: sequence.end * scale,
		enter: branches(sequence.enter),
		leave: branches(sequence.leave)
	};
}

// Opens the controller of a motion in the animation graph: the sequence that plays it when Rime listed that one.
export function openGraph(document: WeaponDocumentState, motion: WeaponMotion, view: AnimationView) {
	const { report } = gameMotions(document)!;
	const { id } = sequenceOf(document, motion, view);
	signals.openAnimationRecord.emit(report, report.nodes[id] ? id : motion.controller);
}
