import { Euler, Matrix4, Vector3 } from 'three';
import Vue from 'vue';
import type { PreviewAttachment, PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import type { EditMerge } from '@/script/commands/ServerEditCommand';
import { runOp, weaponArgs } from '@/script/modules/Gameplay';
import type { OpReply } from '@/script/modules/Gameplay';
import {
	currentValue,
	follow,
	guidOf,
	isEmptyReference,
	referenceTo,
	sameInstance
} from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { firesBlueprint } from '@/script/modules/WeaponData';
import type { Attachment, WeaponModel, WeaponOwner } from '@/script/modules/WeaponData';
import { previewedAttachments } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';

// What the attachments of a weapon change and where they sit. The records and modifiers in use are picked as the
// engine's WeaponHelper::setupUnlockedWeapon does.

export interface EffectiveValue {
	base: unknown;
	value: unknown;
	// The attachments that supply value. Empty when it is the weapon's own.
	attachments: Attachment[];
}

interface Supplied {
	owner: Owner | null;
	// null for the weapon's own record.
	attachment: Attachment | null;
}

interface Modifier {
	owner: Owner;
	attachment: Attachment;
}

export interface EffectiveWeapon {
	model: WeaponModel;
	records: Record<WeaponOwner, Supplied>;
	zoomLevels: Owner[];
	// The modifier in effect by type. Every WeaponMiscModifier counts, so those are in misc.
	modifiers: Record<string, Modifier>;
	misc: Modifier[];
	sway: Modifier[];
}

interface Replacement {
	owner: WeaponOwner;
	// The weapon's field, or a prefix of it that ends in a dot or a bracket.
	field: string;
	from: string;
	// The modifier's value that leaves the weapon's value alone.
	keeps?: (value: any) => boolean;
}

const REPLACEMENTS: Record<string, Replacement[]> = {
	WeaponMagazineModifier: [
		{ owner: 'primary', field: 'Ammo.MagazineCapacity', from: 'MagazineCapacity' },
		{ owner: 'primary', field: 'Ammo.NumberOfMagazines', from: 'NumberOfMagazines' }
	],
	WeaponShotModifier: [
		{ owner: 'primary', field: 'Shot.InitialSpeed.', from: 'InitialSpeed.' },
		{
			owner: 'primary',
			field: 'Shot.NumberOfBulletsPerShell',
			from: 'NumberOfBulletsPerShell',
			keeps: (value) => value < 0
		}
	],
	WeaponDeployTimeModifier: [
		{ owner: 'firing', field: 'DeployTime', from: 'DeployTime', keeps: (value) => value < 0 },
		{ owner: 'firing', field: 'AltDeployTime', from: 'AltDeployTime', keeps: (value) => value < 0 },
		{ owner: 'firing', field: 'AltDeployId', from: 'AltDeployId', keeps: (value) => value === -2 }
	],
	WeaponSoundModifier: [{ owner: 'primary', field: 'Sound', from: 'Sound', keeps: isEmptyReference }],
	WeaponFiringEffectsModifier: [
		{ owner: 'primary', field: 'FireEffects1p[', from: 'FireEffects1p[' },
		{ owner: 'primary', field: 'FireEffects3p[', from: 'FireEffects3p[' }
	],
	WeaponZoomModifier: [{ owner: 'data', field: 'ZoomRenderFov', from: 'ZoomRenderFov' }],
	WeaponClassModifier: [{ owner: 'data', field: 'WeaponClass', from: 'WeaponClass' }]
};

// The engine applies a flag of a modifier only when it is not the default of the type, so a modifier can only give it the
// value in sets.
const FLAGS: Record<string, { owner: WeaponOwner; from: string; sets: boolean }> = {
	IsSilenced: { owner: 'data', from: 'IsSilenced', sets: true },
	EnableBreathControl: { owner: 'data', from: 'EnableBreathControl', sets: true },
	CanBeInSupportedShooting: { owner: 'data', from: 'CanBeInSupportedShooting', sets: true },
	'FireLogic.BoltAction.UnZoomOnBoltAction': { owner: 'primary', from: 'UnZoomOnBoltAction', sets: false },
	'FireLogic.BoltAction.HoldBoltActionUntilZoomRelease': {
		owner: 'primary',
		from: 'HoldBoltActionUntilZoomRelease',
		sets: false
	}
};

// The factor of a GunSwayModifierData stance that scales each sway value of the stance.
const SPREAD_FACTORS: Record<string, string> = {
	MinAngle: 'DispersionMod.MinAngleModifier',
	MaxAngle: 'DispersionMod.MaxAngleModifier',
	IncreasePerShot: 'DispersionMod.IncreasePerShotModifier',
	DecreasePerSecond: 'DispersionMod.DecreasePerSecondModifier'
};
const SWAY_FACTORS: Record<string, Record<string, string>> = {
	BaseValue: SPREAD_FACTORS,
	Moving: SPREAD_FACTORS,
	Recoil: {
		RecoilAmplitudeIncPerShot: 'RecoilMagnitudeMod',
		HorizontalRecoilAmplitudeIncPerShotMin: 'RecoilAngleMod',
		HorizontalRecoilAmplitudeIncPerShotMax: 'RecoilAngleMod'
	},
	GunSwayLag: { RotateYawModifier: 'LagYawMod', RotatePitchModifier: 'LagPitchMod' }
};

async function followList(owner: Owner, field: string) {
	const items = currentValue(owner, field);
	const count = Array.isArray(items) ? items.length : 0;
	const owners = await Promise.all(Array.from({ length: count }, (_, i) => follow(owner, `${field}[${i}]`)));
	return owners.filter(Boolean) as Owner[];
}

// used holds the attachments the soldier carries. The records of a firing replacement (870 slugs) are the
// replacement's own, so its shot, projectile, reload and sway come together.
export async function resolveEffective(model: WeaponModel, used: Attachment[]): Promise<EffectiveWeapon> {
	const entries = used
		.flatMap((attachment) => attachment.modifiers.map((entry) => ({ ...entry, attachment })))
		.sort((a, b) => a.index - b.index);
	const modifiers: EffectiveWeapon['modifiers'] = {};
	const misc: Modifier[] = [];

	for (const { owners, attachment } of entries) {
		for (const owner of owners) {
			if (owner.instance.typeName === 'WeaponMiscModifier') misc.push({ owner, attachment });
			else modifiers[owner.instance.typeName] = { owner, attachment };
		}
	}

	const replaced = async (own: Owner | null, type: string, field: string): Promise<Supplied> => {
		const modifier = modifiers[type];
		const owner = modifier && (await follow(modifier.owner, field));
		return owner ? { owner, attachment: modifier.attachment } : { owner: own, attachment: null };
	};
	const below = async (parent: Supplied, own: Owner | null, field: string): Promise<Supplied> =>
		parent.attachment
			? { owner: await follow(parent.owner!, field), attachment: parent.attachment }
			: { owner: own, attachment: null };

	const firing = await replaced(model.firing, 'WeaponFiringDataModifier', 'WeaponFiring');
	const primary = await below(firing, model.primary, 'PrimaryFire');
	const shot = await below(primary, model.projectile, 'Shot.ProjectileData');
	const projectile =
		primary.owner && firesBlueprint(primary.owner)
			? shot
			: await replaced(shot.owner, 'WeaponProjectileModifier', 'ProjectileData');
	const sway = await below(firing, model.sway, 'WeaponSway');
	const aiming = await replaced(model.aiming, 'WeaponAimingSimulationModifier', 'AimingController');

	const swayModifiers: Modifier[] = [];
	for (const owner of sway.owner ? await followList(sway.owner, 'Modifiers') : []) {
		const attachment = used.find((item) => sameInstance(currentValue(owner, 'UnlockAsset'), item.unlock));
		// These two apply only on a deployed bipod and with the light on.
		if (currentValue(owner, 'OnlyInSupportedShooting') || currentValue(owner, 'OnlyOnWeaponLightEnabled')) continue;
		if (attachment) swayModifiers.push({ owner, attachment });
	}

	return {
		model,
		records: {
			data: { owner: model.data, attachment: null },
			firing,
			primary,
			projectile: projectile.attachment ? projectile : shot,
			sway,
			aiming
		},
		zoomLevels: aiming.attachment && aiming.owner ? await followList(aiming.owner, 'ZoomLevels') : model.zoomLevels,
		modifiers,
		misc,
		sway: swayModifiers
	};
}

function replacementOf(effective: EffectiveWeapon, owner: WeaponOwner, field: string) {
	for (const [type, replacements] of Object.entries(REPLACEMENTS)) {
		const modifier = effective.modifiers[type];
		if (!modifier) continue;
		for (const { owner: replacedOwner, field: replacedField, from, keeps } of replacements) {
			const isPrefix = /[.[]$/.test(replacedField);
			const matches = isPrefix ? field.startsWith(replacedField) : field === replacedField;
			if (replacedOwner !== owner || !matches) continue;
			const source = from + field.slice(replacedField.length);
			const value = currentValue(modifier.owner, source);
			if (value === undefined || (keeps && keeps(value))) continue;
			return { value, attachment: modifier.attachment, owner: modifier.owner, field: source };
		}
	}
	return null;
}

// The modifier that gives a flag its value.
function flagModifier(effective: EffectiveWeapon, owner: WeaponOwner, field: string) {
	const flag = FLAGS[field];
	if (!flag || flag.owner !== owner) return undefined;
	return effective.misc.filter((modifier) => currentValue(modifier.owner, flag.from) === flag.sets).pop();
}

// The record and field that give a weapon a value. An attachment can bring a value or a record of its own. null for a flag
// that an attachment sets.
export function sourceOf(
	effective: EffectiveWeapon,
	owner: WeaponOwner,
	field: string
): { owner: Owner; field: string } | null {
	if (flagModifier(effective, owner, field)) return null;
	const replacement = replacementOf(effective, owner, field);
	if (replacement) return replacement;
	const record = effective.records[owner].owner;
	return record && { owner: record, field };
}

function swayFactors(effective: EffectiveWeapon, field: string) {
	const match = /^(Stand|Crouch|Prone)\.(NoZoom|Zoom)\.(\w+)\.(\w+)$/.exec(field);
	const factor = match && SWAY_FACTORS[match[3]]?.[match[4]];
	if (!factor) return [];
	return effective.sway
		.map(({ owner, attachment }) => ({
			attachment,
			factor: currentValue(owner, `${match![1]}${match![2]}Modifier.${factor}`) as number
		}))
		.filter((item) => typeof item.factor === 'number' && item.factor !== 1);
}

// The value of a field with the attachments of effective, and which of them supply it. It follows edits, so read it
// in a computed property.
export function effectiveValue(effective: EffectiveWeapon, owner: WeaponOwner, field: string): EffectiveValue {
	const own = effective.model[owner];
	const base = own ? currentValue(own, field) : undefined;

	const flag = FLAGS[field];
	if (flag && flag.owner === owner) {
		// The engine reads the bolt flags from the weapon's own firing function, also when it is replaced.
		const supplier = flagModifier(effective, owner, field);
		return { base, value: supplier ? flag.sets : base, attachments: supplier ? [supplier.attachment] : [] };
	}

	const replacement = replacementOf(effective, owner, field);
	if (replacement) return { base, value: replacement.value, attachments: [replacement.attachment] };

	const record = effective.records[owner];
	let value = record.owner ? currentValue(record.owner, field) : undefined;
	const attachments = record.attachment ? [record.attachment] : [];
	if (owner === 'sway' && typeof value === 'number') {
		for (const item of swayFactors(effective, field)) {
			value = (value as number) * item.factor;
			if (!attachments.includes(item.attachment)) attachments.push(item.attachment);
		}
	}
	return { base, value, attachments };
}

// As effectiveValue, for a field of the zoom level at index.
export function effectiveZoomValue(effective: EffectiveWeapon, index: number, field: string): EffectiveValue {
	const own = effective.model.zoomLevels[index];
	const used = effective.zoomLevels[index];
	const { attachment } = effective.records.aiming;
	return {
		base: own ? currentValue(own, field) : undefined,
		value: used ? currentValue(used, field) : undefined,
		attachments: attachment ? [attachment] : []
	};
}

// Runs an op on one attachment. The document shows a refusal.
export function runAttachmentOp(
	document: WeaponDocumentState,
	attachment: Attachment,
	name: string,
	op: string,
	args: Record<string, unknown>,
	merge?: EditMerge
) {
	const opArgs = { ...weaponArgs(document.asset.row), unlock: referenceTo(attachment.unlock), ...args };
	return runOp<OpReply>(name + ' of ' + attachment.label, op, opArgs, undefined, merge);
}

// Transforms of socket objects by guid while the author drags an attachment. The records change on release.
export const dragged = Vue.observable({ transforms: {} as Record<string, PreviewTransform> });

// The handle in the viewport for the attachment that is open in a document's Details.
export const placing = Vue.observable({
	document: null as WeaponDocumentState | null,
	handle: null as MoveHandle | null
});

// Without a handle it takes away the one that the document has.
export function placeHandle(document: WeaponDocumentState, handle: MoveHandle | null) {
	if (handle) {
		placing.document = document;
		placing.handle = handle;
	} else if (placing.document === document) {
		placing.document = placing.handle = null;
	}
}

const IDENTITY: PreviewTransform = {
	left: { x: 1, y: 0, z: 0 },
	up: { x: 0, y: 1, z: 0 },
	forward: { x: 0, y: 0, z: 1 },
	trans: { x: 0, y: 0, z: 0 }
};

function transformOf(object: Owner) {
	return (dragged.transforms[guidOf(object)] || currentValue(object, 'Transform')) as PreviewTransform | undefined;
}

// The socket objects that the weapon shows with the previewed attachments.
export function attachmentObjects(document: WeaponDocumentState): PreviewAttachment[] {
	if (!document.model) return [];
	const shown = previewedAttachments(document).flatMap((attachment) => attachment.objects);
	const objects = new Map(document.model.objects.concat(shown).map((object) => [guidOf(object), object]));

	return [...objects].map(([instance, object]) => {
		const { left, up, forward, trans } = transformOf(object) || IDENTITY;
		const plain = ({ x, y, z }: { x: number; y: number; z: number }) => ({ x, y, z });
		return {
			partition: object.partition,
			instance,
			transform: { left: plain(left), up: plain(up), forward: plain(forward), trans: plain(trans) }
		};
	});
}

// The rigid objects of an attachment, which move together. The server copies those that other attachments show too.
export function movableObjects(attachment: Attachment) {
	return attachment.objects.filter((object) => transformOf(object));
}

function toMatrix({ left, up, forward, trans }: PreviewTransform) {
	const matrix = new Matrix4().makeBasis(
		new Vector3(left.x, left.y, left.z),
		new Vector3(up.x, up.y, up.z),
		new Vector3(forward.x, forward.y, forward.z)
	);
	return matrix.setPosition(trans.x, trans.y, trans.z);
}

export function fromMatrix(matrix: Matrix4): PreviewTransform {
	const column = (index: number) => {
		const { x, y, z } = new Vector3().setFromMatrixColumn(matrix, index);
		return { x, y, z };
	};
	return { left: column(0), up: column(1), forward: column(2), trans: column(3) };
}

const DEGREES = 180 / Math.PI;

export function toPlacement(transform: PreviewTransform): Placement {
	const matrix = toMatrix(transform);
	const angles = new Euler().setFromRotationMatrix(matrix, 'YXZ');
	const position = new Vector3().setFromMatrixPosition(matrix);
	return {
		forward: position.z * 100,
		up: position.y * 100,
		right: -position.x * 100,
		turn: angles.y * DEGREES,
		tilt: angles.x * DEGREES,
		roll: angles.z * DEGREES
	};
}

export function matrixOf({ forward, up, right, turn, tilt, roll }: Placement) {
	return new Matrix4()
		.makeRotationFromEuler(new Euler(tilt / DEGREES, turn / DEGREES, roll / DEGREES, 'YXZ'))
		.setPosition(-right / 100, up / 100, forward / 100);
}

// The attachment sits where its first object does.
export function placementOf(objects: Owner[]) {
	return toPlacement(transformOf(objects[0])!);
}

// The placement without the drag. Past a tilt of 90 degrees the dragged model reads as three other angles.
export function storedPlacementOf(objects: Owner[]) {
	return toPlacement(currentValue(objects[0], 'Transform') as PreviewTransform);
}

// The transforms that move all objects together so that the first one is at placement.
export function moveObjects(objects: Owner[], placement: Placement) {
	const moved = matrixOf(placement).multiply(toMatrix(transformOf(objects[0])!).invert());

	return objects.map((object) => ({
		object: referenceTo(object),
		transform: fromMatrix(moved.clone().multiply(toMatrix(transformOf(object)!)))
	}));
}
