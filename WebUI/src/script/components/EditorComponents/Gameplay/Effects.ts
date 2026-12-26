import { Euler, Matrix4 } from 'three';
import Vue from 'vue';
import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import type { MoveHandle } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import { fieldState, gameplay, itemArgs, noRecord, recordKey, runOp, showGameplay } from '@/script/modules/Gameplay';
import type { EffectUse, GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import {
	currentValue,
	isEmptyReference,
	referenceAt,
	restoreField,
	targetOf,
	valueAt
} from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { errorText } from '@/script/modules/Utils';
import { asList, on } from '@/script/modules/VEXT';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { fromMatrix } from '../Weapon/WeaponAttachments';
import type { SoundRecipe } from '../Weapon/WeaponSounds';

// The effects of what an author edits: which records name them, the loaded effects to choose from, and playing one.

// What has the effects, from its document.
export interface EffectHolder {
	row: GameplayRow;
	edit: (owner: Owner, field: string, value: unknown) => Promise<boolean>;
	// Shows a handle in the preview, or takes it away.
	showHandle: (handle: MoveHandle | null) => void;
	// Where a shot leaves the previewed model, when that is not its root. The positions of its effects start there.
	muzzle?: Matrix4;
}

// fx/weapons/shells/fx_shellejection_m shows as Shellejection m.
export function effectName(path: string) {
	const words = path.split('/').pop()!.replace(/^fx_/i, '').replace(/_/g, ' ');
	return words.charAt(0).toUpperCase() + words.slice(1);
}

function folderOf(path: string) {
	return path.split('/').slice(1, -1).join('/').toLowerCase();
}

export interface LoadedEffect extends RecordRef {
	name: string;
}

// The effects of the level, and those that an author gave a name.
export function loadedEffects(): LoadedEffect[] {
	const shipped = window.editor.blueprintManager
		.byType('EffectBlueprint')
		.map(({ name, partitionGuid, instanceGuid }) => ({
			name,
			partition: partitionGuid.toString().toLowerCase(),
			instance: instanceGuid.toString().toLowerCase()
		}));
	const named = gameplay.changes
		.filter(({ field }) => field === '@effectName')
		.map(({ value, partition, instance }) => ({ name: 'project/' + value, partition, instance }));
	return [...named, ...shipped];
}

// The name of an effect, or '' when the level does not have it. A copy that has no name yet has that of its source.
export function nameOf(effects: readonly LoadedEffect[], effect: RecordRef): string {
	const found = effects.find(({ instance }) => instance === effect.instance.toLowerCase());
	if (found) return found.name;
	const source = gameplay.sources[effect.instance.toLowerCase()];
	return source ? nameOf(effects, source) : '';
}

// A stock weapon has no records of its own. A stock vehicle gets them with the first change.
export function canEditEffects({ kind, origin }: GameplayRow) {
	return kind === 'vehicle' || origin === 'project';
}

// Opens the effect at a place of what has it. An edit there changes only that.
export function openEffect({ row }: EffectHolder, label: string, effect: RecordRef, place: EffectUse['place']) {
	const { partition, instance } = 'projectile' in place ? place.projectile : place.target;
	const part = 'projectile' in place ? 'hit' + place.surfaces[0] : place.field;
	showGameplay({
		kind: 'effect',
		path: row.name + ' ' + label.toLowerCase(),
		partition: effect.partition,
		instance: effect.instance,
		placement: [partition, instance, part].join('/'),
		use: { item: itemArgs(row), itemName: row.name, label, place }
	});
}

// The effects from the folder of near come first.
export function effectOptions(effects: LoadedEffect[], near: string): PickerOption[] {
	const folder = folderOf(near);
	const isFar = (effect: LoadedEffect) => (folder && folderOf(effect.name) === folder ? 0 : 1);
	return [...effects]
		.sort((a, b) => isFar(a) - isFar(b) || (a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1))
		.map((effect) => ({
			key: recordKey(effect),
			label: effectName(effect.name),
			title: effect.name
		}));
}

export type FireView = 'first' | 'third';

export const fireLists: Record<FireView, string> = { first: 'FireEffects1p', third: 'FireEffects3p' };

export function listLength(owner: Owner, field: string) {
	const items = currentValue(owner, field);
	return Array.isArray(items) ? items.length : 0;
}

// What an effect of a fire effect list is for, by its name in the game.
export function fireLabel(name: string) {
	if (/muzz.*fillout/i.test(name)) return 'Muzzle smoke';
	if (/muzz/i.test(name)) return 'Muzzle flash';
	if (/shellejection/i.test(name)) return 'Shell';
	if (/beltlink/i.test(name)) return 'Belt link';
	return 'Effect';
}

// The fields that name the effects of a shot.
export function fireFields(owner: Owner) {
	return Object.values(fireLists).flatMap((list) =>
		Array.from({ length: listLength(owner, list) }, (_, index) => `${list}[${index}].Effect`)
	);
}

export function isFlash(owner: Owner, field: string, effects: readonly LoadedEffect[]) {
	const effect = referenceAt(owner, field);
	return !!effect && fireLabel(nameOf(effects, effect)) === 'Muzzle flash';
}

// The effect that a field had before the author changed it.
export function stockEffect(owner: Owner, field: string): RefValue | null {
	const { stock } = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	return isEmptyReference(stock as RefValue | null) ? null : (stock as RefValue);
}

// A field inside a list that has a change is part of that change, so only its own value goes back.
export function restoreEffect({ edit }: EffectHolder, owner: Owner, field: string) {
	const state = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	if (state.change?.field === field) return restoreField(owner, field);
	return edit(owner, field, state.stock || noRecord);
}

export function addEffect(holder: EffectHolder, owner: Owner, field: string, effect: RecordRef) {
	return runOp('Add an effect', 'addWeaponEffect', { ...listTarget(holder, owner, field), effect });
}

export function removeEffect(holder: EffectHolder, owner: Owner, field: string, index: number) {
	return runOp('Remove an effect', 'removeWeaponEffect', { ...listTarget(holder, owner, field), index });
}

function listTarget({ row }: EffectHolder, owner: Owner, field: string) {
	const { partition, instance } = targetOf(owner, field);
	return { ...itemArgs(row), target: { partition, instance }, field };
}

const RADIANS = Math.PI / 180;

interface Vector {
	x: number;
	y: number;
	z: number;
}

// Where the game plays an entry, in the space of the previewed model.
export function entryTransform({ muzzle }: EffectHolder, owner: Owner, entry: string): PreviewTransform {
	const offset = currentValue(owner, entry + '.Offset') as Vector;
	const rotation = currentValue(owner, entry + '.Rotation') as Vector;
	const angles = new Euler(rotation.x * RADIANS, rotation.y * RADIANS, rotation.z * RADIANS, 'YXZ');
	const matrix = new Matrix4().makeRotationFromEuler(angles);
	matrix.setPosition(offset.x, offset.y, offset.z);
	return fromMatrix(muzzle ? matrix.premultiply(muzzle) : matrix);
}

// Where an effect plays: on the model in its document's preview, or in an EffectView.
export interface Playback {
	effect: RecordRef;
	where: 'weapon' | 'room';
	asset?: RecordRef;
	// The id of the EffectView.
	view?: string;
	transform?: PreviewTransform;
	moving?: boolean;
}

export const playing = Vue.observable({
	// The entry that plays, as named by the caller, or ''.
	key: '',
	// The entry that played last, and what the author should know about it.
	last: '',
	message: '',
	missing: [] as string[]
});

let plays = 0;

on('EffectPreviewEnded', ({ play }: { play: number }) => {
	if (play === plays) playing.key = '';
});

export async function playEffect(key: string, playback: Playback) {
	const play = ++plays;
	playing.key = playing.last = key;
	playing.message = '';
	playing.missing = [];
	try {
		const reply = await window.vext.request('EffectPreview', { ...playback, play });
		if (play === plays) playing.missing = asList<string>(reply.missing);
	} catch (error) {
		if (play !== plays) return;
		playing.key = '';
		playing.message = errorText(error);
	}
}

// What the author should know about the last play of an entry.
export function playNotes(key: string): string[] {
	if (playing.last !== key) return [];
	const { message, missing } = playing;
	const notes = message ? [message] : [];
	if (missing.length) {
		const pictures = (missing.length === 1 ? 'the picture ' : 'the pictures ') + missing.join(', ');
		notes.push(`This level doesn't have ${pictures}. These particles don't look right here.`);
	}
	return notes;
}

export function stopEffect() {
	playing.key = '';
	window.vext.request('EffectPreview', { stop: true }).catch(() => undefined);
}

export interface ImpactSurface {
	index: number;
	name: string;
	effects: LoadedEffect[];
	// Whether the author chose the effects.
	changed?: boolean;
	// The author's sound. Without one the game's sound plays.
	sound?: SoundRecipe;
}

// Without a value the surfaces get the game's effect or sound again.
export function setImpacts(
	{ row }: EffectHolder,
	projectile: Owner,
	surfaces: ImpactSurface[],
	part: 'effect' | 'sound',
	value: RecordRef | null
) {
	const { partition, instance } = targetOf(projectile, '');
	const where = surfaces.length === 1 ? surfaces[0].name : 'every surface';
	return runOp((value ? 'Change' : 'Restore') + ' the hit ' + part + ' on ' + where, 'setImpacts', {
		...itemArgs(row),
		projectile: { partition, instance },
		surfaces: surfaces.map(({ index }) => index),
		part,
		value: value || undefined
	});
}
