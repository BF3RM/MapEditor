import {
	effectiveValue,
	effectiveZoomValue,
	sourceOf
} from '@/script/components/EditorComponents/Weapon/WeaponAttachments';
import type { EffectiveValue } from '@/script/components/EditorComponents/Weapon/WeaponAttachments';
import { hasVersions } from '@/script/components/EditorComponents/Weapon/WeaponMotions';
import { ammunitionFields } from './Ammunition';
import { fieldKey, fieldState } from './Gameplay';
import { changesIn, currentValue, fieldAt, guidOf, sameInstance, targetOf, valueAt } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { firingFields, reloadFields } from './GunFields';
import type { FieldValues, GunField } from './GunFields';
import { matcher } from './Utils';
import type { Attachment, WeaponModel, WeaponOwner } from './WeaponData';
import type { WeaponDocumentState, WeaponPartId } from './WeaponDocumentState';
import { reloadTypes } from './WeaponTiming';

// The settings the weapon document shows by name. Every other field is in WEAPON_SECTIONS of WeaponData.ts.

// hip and aimed are the first two zoom levels.
export type FieldOwner = WeaponOwner | 'hip' | 'aimed' | 'explosion';

export interface WeaponField extends Omit<GunField, 'part' | 'owner' | 'note'> {
	part: WeaponPartId;
	owner: FieldOwner;
	note?: (owner: Owner, document: WeaponDocumentState) => string;
}

function reloadNote(primary: Owner, document: WeaponDocumentState) {
	return Number(currentValue(primary, 'FireLogic.ReloadType')) === reloadTypes.rounds && !hasVersions(document)
		? 'The model in the hands looks the same with every number of rounds. Motions from Blender can have versions for them.'
		: '';
}

const canAim = (values: FieldValues) => values('zoomLevels') > 1;

export const weaponFields: WeaponField[] = [
	...firingFields,
	...ammunitionFields,
	...reloadFields.map((field) => (field.id === 'reloadType' ? { ...field, note: reloadNote } : field)),
	{
		id: 'aimedView',
		part: 'aiming',
		label: 'Aimed view, world',
		owner: 'aimed',
		field: 'FieldOfView',
		unit: 'deg',
		step: 1,
		min: 1,
		max: 120,
		common: true,
		used: canAim,
		unused: 'Used when the weapon can aim.',
		hint: 'How much of the world shows. A smaller angle zooms in more.'
	},
	{
		id: 'aimedWeaponView',
		part: 'aiming',
		label: 'Aimed view, weapon',
		owner: 'data',
		field: 'ZoomRenderFov',
		unit: 'deg',
		step: 1,
		min: 1,
		max: 120,
		used: canAim,
		unused: 'Used when the weapon can aim.',
		hint: 'How large the weapon itself looks. A smaller angle shows it larger. The world stays the same.'
	},
	{
		id: 'hipWeaponView',
		part: 'aiming',
		label: 'Hip view, weapon',
		owner: 'data',
		field: 'RenderFov',
		unit: 'deg',
		step: 1,
		min: 1,
		max: 120
	},
	{
		id: 'aimedLookSpeed',
		part: 'aiming',
		label: 'Look speed, aiming',
		owner: 'aimed',
		field: 'LookSpeedMultiplier',
		unit: 'x',
		step: 0.05,
		min: 0,
		max: 10,
		used: canAim,
		unused: 'Used when the weapon can aim.'
	},
	{
		id: 'aimedMoveSpeed',
		part: 'aiming',
		label: 'Move speed, aiming',
		owner: 'aimed',
		field: 'MoveSpeedMultiplier',
		unit: 'x',
		step: 0.05,
		min: 0,
		max: 10,
		used: canAim,
		unused: 'Used when the weapon can aim.'
	},
	{
		id: 'aimAfterReload',
		part: 'aiming',
		label: 'Aim after a reload',
		owner: 'aiming',
		field: 'ReturnToZoomAfterReload',
		kind: 'bool',
		used: canAim,
		unused: 'Used when the weapon can aim.'
	},
	{
		id: 'recoil',
		part: 'handling',
		label: 'Recoil',
		owner: 'sway',
		field: 'Stand.NoZoom.Recoil.RecoilAmplitudeIncPerShot',
		unit: 'deg per shot',
		step: 0.05,
		min: 0,
		max: 45,
		common: true,
		hint: 'How far a shot kicks up, standing and not aiming.'
	},
	{
		id: 'spread',
		part: 'handling',
		label: 'Spread',
		owner: 'sway',
		field: 'Stand.NoZoom.BaseValue.MinAngle',
		unit: 'deg',
		step: 0.1,
		min: 0,
		max: 45,
		common: true,
		hint: 'How far shots miss the aim when the player stands still and does not aim.'
	},
	{
		id: 'deploy',
		part: 'handling',
		label: 'Equip time',
		owner: 'firing',
		field: 'DeployTime',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 10
	}
];

// Zoom times are listed for each pair of levels. The general time counts for a pair that is not in the list.
function zoomTimeField(model: WeaponModel, from: number, to: number) {
	const times = model.aiming && fieldAt(model.aiming.instance, 'ZoomTransitionTimeArray');
	const count = times && Array.isArray(times.value) ? times.value.length : 0;
	for (let i = 0; i < count; i++) {
		const path = `ZoomTransitionTimeArray[${i}]`;
		if (
			currentValue(model.aiming!, path + '.FromZoomLevel') === from &&
			currentValue(model.aiming!, path + '.ToZoomLevel') === to
		)
			return path + '.ZoomTransitionTime';
	}
	return 'ZoomTransitionTime';
}

function zoomTimes(model: WeaponModel): WeaponField[] {
	const time = { part: 'aiming', owner: 'aiming', unit: 's', step: 0.01, min: 0, max: 5 } as const;
	const rule = { used: canAim, unused: 'Used when the weapon can aim.' };
	const start = zoomTimeField(model, 0, 1);
	const stop = zoomTimeField(model, 1, 0);
	const fields: WeaponField[] = [{ id: 'aimTime', label: 'Time to aim', field: start, ...time, ...rule }];
	if (stop !== start) fields.push({ id: 'aimEndTime', label: 'Time to stop aiming', field: stop, ...time, ...rule });
	return fields;
}

export type Stance = 'Stand' | 'Crouch' | 'Prone';

// Recoil and spread of one stance.
export function stanceFields(stance: Stance, aimed: boolean): WeaponField[] {
	const base = stance + (aimed ? '.Zoom.' : '.NoZoom.');
	const angle = { part: 'handling', owner: 'sway', step: 0.05, min: 0, max: 90 } as const;
	const field = (path: string, label: string, unit: string, hint = ''): WeaponField => ({
		...angle,
		id: base + path,
		label,
		field: base + path,
		unit,
		hint
	});
	return [
		field('Recoil.RecoilAmplitudeIncPerShot', 'Recoil up', 'deg per shot'),
		field('Recoil.RecoilAmplitudeMax', 'Most recoil up', 'deg'),
		{
			...field(
				'Recoil.HorizontalRecoilAmplitudeIncPerShotMin',
				'Recoil left',
				'deg per shot',
				'Each shot kicks sideways by a random angle between left and right.'
			),
			min: -90
		},
		{ ...field('Recoil.HorizontalRecoilAmplitudeIncPerShotMax', 'Recoil right', 'deg per shot'), min: -90 },
		field('Recoil.RecoilAmplitudeDecreaseFactor', 'Recoil recovery', '', 'A larger number recovers faster.'),
		field('BaseValue.MinAngle', 'Spread, still', 'deg'),
		field('Moving.MinAngle', 'Spread, moving', 'deg'),
		field('BaseValue.MaxAngle', 'Most spread', 'deg'),
		field('BaseValue.IncreasePerShot', 'Spread added', 'deg per shot'),
		field('BaseValue.DecreasePerSecond', 'Spread recovery', 'deg per s')
	];
}

export function ownerOf(model: WeaponModel, owner: FieldOwner): Owner | null {
	if (owner === 'hip') return model.zoomLevels[0] || null;
	if (owner === 'aimed') return model.zoomLevels[1] || null;
	return model[owner];
}

export interface FieldReading {
	// The value with the previewed attachments and the one that the weapon always has.
	value: unknown;
	// The value of the weapon, which an edit changes. An attachment that it always has can hold it.
	own: unknown;
	owner: Owner;
	field: string;
	inherited: unknown;
	changed: boolean;
	// The attachment that replaces the weapon's own value.
	supplier: Attachment | null;
	// The attachment that the weapon always has when it scales the value, such as the recoil of the M9 SUPP.
	scaler: Attachment | null;
}

// Where a weapon has a value of its own.
function ownSource({ model, own }: WeaponDocumentState, { owner, field }: Pick<WeaponField, 'owner' | 'field'>) {
	const isRecord = owner === 'hip' || owner === 'aimed' || owner === 'explosion';
	const source = own && !isRecord ? sourceOf(own, owner, field) : null;
	const record = ownerOf(model!, owner);
	return source || (record && { owner: record, field });
}

// null when the weapon has no such field.
export function readField(document: WeaponDocumentState, field: WeaponField): FieldReading | null {
	const source = ownSource(document, field);
	const loaded = source ? valueAt(source.owner.instance, source.field) : undefined;
	if (!source || loaded === undefined) return null;

	const { value: own, stock: inherited, changed } = fieldState(targetOf(source.owner, source.field), loaded);
	const { effective } = document;
	let used: EffectiveValue = { base: own, value: own, attachments: [] };
	if (effective && field.owner === 'aimed') used = effectiveZoomValue(effective, 1, field.field);
	else if (effective && field.owner === 'hip') used = effectiveZoomValue(effective, 0, field.field);
	else if (effective && field.owner !== 'explosion')
		used = effectiveValue(effective, field.owner as WeaponOwner, field.field);

	const suppliers = used.value === own ? [] : used.attachments;
	// An attachment sets a flag, and scales a number.
	const isScaled = typeof own === 'number' && suppliers.length > 0 && suppliers.every((item) => item.isAlwaysOn);
	return {
		...source,
		value: used.value,
		own,
		inherited,
		changed,
		supplier: isScaled ? null : suppliers.find((item) => !item.isAlwaysOn) || suppliers[0] || null,
		scaler: isScaled ? suppliers[0] : null
	};
}

export function zoomLevelCount(document: WeaponDocumentState) {
	const { model, effective } = document;
	if (effective?.records.aiming.attachment) return effective.zoomLevels.length;
	const levels = model!.aiming && currentValue(model!.aiming, 'ZoomLevels');
	return Array.isArray(levels) ? levels.length : 0;
}

export function weaponField(id: string) {
	return weaponFields.find((field) => field.id === id)!;
}

// The value a field has with the previewed attachments, as a number. NaN when the weapon does not have it.
export function fieldNumber(document: WeaponDocumentState, id: string): number {
	if (id === 'zoomLevels') return zoomLevelCount(document);
	const reading = readField(document, weaponField(id));
	return reading ? Number(reading.value) : NaN;
}

export function weaponValues(document: WeaponDocumentState): FieldValues {
	return (id) => fieldNumber(document, id);
}

function present(document: WeaponDocumentState) {
	return weaponFields.concat(zoomTimes(document.model!)).filter((field) => readField(document, field));
}

export function isUsed(document: WeaponDocumentState, field: WeaponField) {
	return !field.used || field.used(weaponValues(document));
}

export function fieldsOf(document: WeaponDocumentState, part: WeaponPartId) {
	const fields = present(document);
	return part === 'weapon' ? fields.filter((field) => field.common) : fields.filter((field) => field.part === part);
}

// The other variants of the weapon that get an edit of a field, such as M9 TACT. for the damage of the M9. The M9 SUPP. has
// ammunition of its own.
export function alsoChangedBy(document: WeaponDocumentState, setting: Pick<WeaponField, 'owner' | 'field'>) {
	const { owner, field } = setting;
	const source = ownSource(document, setting);
	if (!source) return [];
	const isSource = (record: Owner | null) => !!record && guidOf(record) === guidOf(source.owner);
	return document.others
		.filter(({ effective }) => {
			if (owner === 'hip' || owner === 'aimed') return effective.zoomLevels.some(isSource);
			if (owner !== 'explosion') {
				const other = sourceOf(effective, owner, field);
				return !!other && isSource(other.owner) && other.field === source.field;
			}
			const projectile = effective.records.projectile.owner;
			return !!projectile && sameInstance(currentValue(projectile, 'Explosion'), source.owner);
		})
		.map(({ name }) => name);
}

const shotFields: Pick<WeaponField, 'owner' | 'field'>[] = ['Sound', 'FireEffects1p[0].Effect'].map((field) => ({
	owner: 'primary',
	field
}));

// The other variants that get most edits of a part. The rows of its settings name the exceptions. Parts without named
// settings change what all variants share.
export function alsoChangedIn(document: WeaponDocumentState, part: WeaponPartId) {
	const fields = part === 'sounds' ? shotFields : fieldsOf(document, part);
	const names = fields.flatMap((field) => alsoChangedBy(document, field));
	return document.others
		.map(({ name }) => name)
		.filter((name) => names.filter((other) => other === name).length * 2 >= fields.length);
}

export function searchFields(document: WeaponDocumentState, query: string) {
	const matches = matcher(query);
	return present(document).filter((field) => matches(field.label + ' ' + field.field));
}

// The part that shows a field of one of the weapon's records.
export function partOf(model: WeaponModel, instance: string, field: string): WeaponPartId {
	const holds = (owner: Owner | null) => !!owner && guidOf(owner) === instance.toLowerCase();
	if (holds(model.projectile) || holds(model.explosion)) return 'ammunition';
	if (holds(model.sway)) return /^Modifiers/.test(field) ? 'attachments' : 'handling';
	if (holds(model.aiming) || model.zoomLevels.some(holds)) return 'aiming';
	if (holds(model.firing)) return /^(ReloadWholeMags|DisableReload|AbortReload)/.test(field) ? 'reload' : 'handling';
	if (holds(model.primary)) {
		if (/^(Ammo\.|FireLogic\.(\w*Reload|AlwaysAutoReload)|AmmoCrate)/.test(field)) return 'reload';
		if (/^Shot\.(SpawnDelay|NumberOfBulletsPer(Shot|Burst))/.test(field)) return 'firing';
		if (/^Shot\./.test(field)) return 'ammunition';
		if (/^(Sound|FireEffects)/.test(field)) return 'sounds';
		if (/^WeaponDispersion/.test(field)) return 'handling';
		return 'firing';
	}
	if (holds(model.data)) {
		if (/^(RenderFov|ZoomRenderFov|EnableBreathControl)/.test(field)) return 'aiming';
		if (/^(WeaponModifierData|Customization|Sockets)|RigidMeshSocketObjectTransforms/.test(field))
			return 'attachments';
		if (/Mesh/.test(field)) return 'model';
		return 'weapon';
	}
	return 'attachments';
}

// The project has edits of this weapon in a part.
export function partChanged(document: WeaponDocumentState, part: WeaponPartId) {
	const model = document.model!;
	const { data, firing, primary, projectile, sway, aiming, zoomLevels } = model;
	const changes = changesIn(data, firing, primary, projectile, sway, aiming, ...zoomLevels);
	return changes.some((change) => partOf(model, change.instance, change.field) === part);
}

// The keys of the settings shown by name, so the full list of records can leave them out.
export function namedKeys(document: WeaponDocumentState) {
	return present(document).map((field) => fieldKey(targetOf(ownerOf(document.model!, field.owner)!, field.field)));
}
