import { Euler, Matrix4 } from 'three';
import Vue from 'vue';
import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import { fieldState, gameplay, noRecord, recordKey, runOp, showGameplay, weaponArgs } from '@/script/modules/Gameplay';
import type { EffectUse, RecordRef } from '@/script/modules/Gameplay';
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
import { attachmentId, editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { modifierOf } from './AttachmentChanges';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { fromMatrix } from './WeaponAttachments';
import type { SoundRecipe } from './WeaponSounds';

// The effects of a weapon: which records name them, the loaded effects to choose from, and playing one.

// The page of Sounds and effects that Details shows.
export const soundsAndEffects = Vue.observable({
	page: 'sounds' as 'sounds' | 'effects',
	// The attachment whose sounds and effects are shown, '' for those of the weapon. null shows what the previewed
	// attachments use.
	attachment: null as string | null
});

interface FireSource {
	label: string;
	// The attachment, '' for the weapon.
	value: string;
	owner: Owner;
}

// The records that say what a shot sounds or looks like: the weapon's own, and the modifiers of its attachments.
export function fireSources(document: WeaponDocumentState, type: string, own: Owner | null): FireSource[] {
	const replacing = document.model!.attachments.flatMap((attachment) => {
		const owner = modifierOf(attachment, type);
		return owner ? [{ label: 'With ' + attachment.label, value: attachmentId(attachment), owner }] : [];
	});
	return own ? [{ label: 'Without attachments', value: '', owner: own }, ...replacing] : replacing;
}

export function shownSource(document: WeaponDocumentState, type: string, sources: FireSource[]) {
	const used = document.effective?.modifiers[type]?.owner;
	return (
		sources.find(({ value }) => value === soundsAndEffects.attachment) ||
		sources.find(({ owner }) => owner === used) ||
		sources[0]
	);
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

// Opens the effect at a place of a weapon. An edit there changes this weapon only.
export function openEffect(document: WeaponDocumentState, label: string, effect: RecordRef, place: EffectUse['place']) {
	const { name, path, sharedUnlock } = document.asset.row;
	const { partition, instance } = 'projectile' in place ? place.projectile : place.target;
	const part = 'projectile' in place ? 'hit' + place.surfaces[0] : place.field;
	showGameplay({
		kind: 'effect',
		path: name + ' ' + label.toLowerCase(),
		partition: effect.partition,
		instance: effect.instance,
		placement: [partition, instance, part].join('/'),
		use: { weapon: sharedUnlock!, weaponName: name, path, label, place }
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
export function restoreEffect(document: WeaponDocumentState, owner: Owner, field: string) {
	const state = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	if (state.change?.field === field) return restoreField(owner, field);
	return editWeapon(document, owner, field, state.stock || noRecord);
}

export function addEffect(document: WeaponDocumentState, owner: Owner, field: string, effect: RecordRef) {
	return runOp('Add an effect', 'addWeaponEffect', { ...listTarget(document, owner, field), effect });
}

export function removeEffect(document: WeaponDocumentState, owner: Owner, field: string, index: number) {
	return runOp('Remove an effect', 'removeWeaponEffect', { ...listTarget(document, owner, field), index });
}

function listTarget(document: WeaponDocumentState, owner: Owner, field: string) {
	const { partition, instance } = targetOf(owner, field);
	return { ...weaponArgs(document.asset.row), target: { partition, instance }, field };
}

const RADIANS = Math.PI / 180;

interface Vector {
	x: number;
	y: number;
	z: number;
}

// Where ClientWeapon::updateParticleEffects plays an entry, in the weapon's space.
export function entryTransform(owner: Owner, entry: string): PreviewTransform {
	const offset = currentValue(owner, entry + '.Offset') as Vector;
	const rotation = currentValue(owner, entry + '.Rotation') as Vector;
	const angles = new Euler(rotation.x * RADIANS, rotation.y * RADIANS, rotation.z * RADIANS, 'YXZ');
	const matrix = new Matrix4().makeRotationFromEuler(angles);
	return fromMatrix(matrix.setPosition(offset.x, offset.y, offset.z));
}

// Where an effect plays: on the weapon in its document's preview, or in an EffectView.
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
		notes.push(`This level does not have ${pictures}. These particles look wrong here.`);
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
	document: WeaponDocumentState,
	projectile: Owner,
	surfaces: ImpactSurface[],
	part: 'effect' | 'sound',
	value: RecordRef | null
) {
	const { partition, instance } = targetOf(projectile, '');
	const where = surfaces.length === 1 ? surfaces[0].name : 'every surface';
	return runOp((value ? 'Change' : 'Restore') + ' the hit ' + part + ' on ' + where, 'setImpacts', {
		...weaponArgs(document.asset.row),
		projectile: { partition, instance },
		surfaces: surfaces.map(({ index }) => index),
		part,
		value: value || undefined
	});
}
