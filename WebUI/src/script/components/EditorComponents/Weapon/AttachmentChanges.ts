import type { Attachment, WeaponModel } from '@/script/modules/WeaponData';
import { hitDamage } from '@/script/modules/Ammunition';
import { currentValue, isEmptyReference } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';

// The changes an attachment can make to its weapon, by the modifier types of the game.

type Values = Record<string, unknown>;

export interface AttachmentChange {
	id: string;
	label: string;
	// The modifier type and its field. A GunSwayModifierData field is a factor of every stance.
	modifier: string;
	field: string;
	kind?: 'int' | 'bool' | 'factor';
	unit?: string;
	step?: number;
	min?: number;
	max?: number;
	special?: { value: number; label: string };
	// The weapon's own value.
	base: (model: WeaponModel) => number | boolean;
	// The fields of a new modifier. Some replace more than one value of the weapon, so they start with the weapon's.
	start: (model: WeaponModel) => Values;
	// The modifier's value with which it leaves the weapon's value alone.
	unchanged?: number;
	// The modifier also has settings that are not in this list, so Restore keeps it.
	keepsModifier?: boolean;
}

const SWAY = 'GunSwayModifierData';
export const STANCES = ['StandZoom', 'StandNoZoom', 'CrouchZoom', 'CrouchNoZoom', 'ProneZoom', 'ProneNoZoom'];

const primary = (model: WeaponModel, field: string) =>
	(model.primary ? currentValue(model.primary, field) : 0) as number;
const magazines = (model: WeaponModel) => ({
	MagazineCapacity: primary(model, 'Ammo.MagazineCapacity'),
	NumberOfMagazines: primary(model, 'Ammo.NumberOfMagazines')
});
const launch = (model: WeaponModel) => ({
	x: primary(model, 'Shot.InitialSpeed.x'),
	y: primary(model, 'Shot.InitialSpeed.y'),
	z: primary(model, 'Shot.InitialSpeed.z')
});

const factor = (id: string, label: string, field: string): AttachmentChange => ({
	id,
	label,
	modifier: SWAY,
	field,
	kind: 'factor',
	unit: '%',
	step: 1,
	min: 0,
	max: 1000,
	base: () => 1,
	start: () => ({ [field]: 1 }),
	unchanged: 1
});

const flag = (id: string, label: string, field: string): AttachmentChange => ({
	id,
	label,
	modifier: 'WeaponMiscModifier',
	field,
	kind: 'bool',
	base: (model) => !!currentValue(model.data, field),
	start: () => ({ [field]: true }),
	unchanged: 0
});

const unlimited = { value: -1, label: 'Unlimited' };

export const attachmentChanges: AttachmentChange[] = [
	{
		id: 'capacity',
		label: 'Rounds loaded',
		modifier: 'WeaponMagazineModifier',
		field: 'MagazineCapacity',
		kind: 'int',
		unit: 'rounds',
		min: 1,
		max: 1000,
		special: unlimited,
		base: (model) => magazines(model).MagazineCapacity,
		start: magazines
	},
	{
		id: 'magazines',
		label: 'Magazines',
		modifier: 'WeaponMagazineModifier',
		field: 'NumberOfMagazines',
		kind: 'int',
		min: 1,
		max: 100,
		special: unlimited,
		base: (model) => magazines(model).NumberOfMagazines,
		start: magazines
	},
	{
		id: 'speed',
		label: 'Launch speed',
		modifier: 'WeaponShotModifier',
		field: 'InitialSpeed.z',
		unit: 'm/s',
		step: 5,
		min: 0,
		max: 3000,
		base: (model) => launch(model).z,
		start: (model) => ({ InitialSpeed: launch(model), NumberOfBulletsPerShell: -1 })
	},
	{
		id: 'pellets',
		label: 'Projectiles per shot',
		modifier: 'WeaponShotModifier',
		field: 'NumberOfBulletsPerShell',
		kind: 'int',
		min: 1,
		max: 100,
		base: (model) => primary(model, 'Shot.NumberOfBulletsPerShell'),
		start: (model) => ({
			InitialSpeed: launch(model),
			NumberOfBulletsPerShell: primary(model, 'Shot.NumberOfBulletsPerShell')
		}),
		unchanged: -1
	},
	{
		id: 'deploy',
		label: 'Equip time',
		modifier: 'WeaponDeployTimeModifier',
		field: 'DeployTime',
		unit: 's',
		step: 0.05,
		min: 0,
		max: 20,
		base: (model) => (model.firing ? currentValue(model.firing, 'DeployTime') : 0) as number,
		start: (model) => ({
			DeployTime: model.firing ? currentValue(model.firing, 'DeployTime') : 0,
			AltDeployTime: -1,
			AltDeployId: -2
		})
	},
	factor('recoilUp', 'Recoil up', 'RecoilMagnitudeMod'),
	factor('recoilSide', 'Recoil sideways', 'RecoilAngleMod'),
	factor('spreadMin', 'Smallest spread', 'DispersionMod.MinAngleModifier'),
	factor('spreadMax', 'Largest spread', 'DispersionMod.MaxAngleModifier'),
	factor('spreadShot', 'Spread per shot', 'DispersionMod.IncreasePerShotModifier'),
	factor('spreadRecovery', 'Spread recovery', 'DispersionMod.DecreasePerSecondModifier'),
	{
		id: 'weaponView',
		label: 'Aimed view, weapon',
		modifier: 'WeaponZoomModifier',
		field: 'ZoomRenderFov',
		unit: 'deg',
		step: 1,
		min: 1,
		max: 120,
		base: (model) => currentValue(model.data, 'ZoomRenderFov') as number,
		start: (model) => ({ ZoomRenderFov: currentValue(model.data, 'ZoomRenderFov') })
	},
	{
		id: 'kick',
		label: 'Visible kick, aimed',
		modifier: 'WeaponAnimationConfigurationModifier',
		field: 'AnimationConfiguration.ShootModuleData.ZoomedKickbackFactor',
		kind: 'factor',
		unit: '%',
		step: 5,
		min: 0,
		max: 1000,
		base: () => 1,
		start: () => ({}),
		unchanged: 1,
		keepsModifier: true
	},
	flag('silenced', 'Silenced', 'IsSilenced'),
	flag('breath', 'Hold breath while aiming', 'EnableBreathControl'),
	flag('supported', 'Supported shooting', 'CanBeInSupportedShooting')
];

const launchSpeed = attachmentChanges.find((change) => change.id === 'speed')!;

export function modifierOf(attachment: Attachment, type: string): Owner | undefined {
	if (type === SWAY) return attachment.sway[0];
	return attachment.modifiers
		.flatMap((entry) => entry.owners)
		.filter((owner) => owner.instance.typeName === type)
		.pop();
}

export interface ChangeReading {
	value: number | boolean;
	// The stances have different factors.
	mixed: boolean;
}

// What the attachment sets, or null when it leaves the weapon's value alone.
export function readChange(attachment: Attachment, change: AttachmentChange): ChangeReading | null {
	const modifier = modifierOf(attachment, change.modifier);
	if (!modifier) return null;

	const fields =
		change.modifier === SWAY ? STANCES.map((stance) => `${stance}Modifier.${change.field}`) : [change.field];
	const values = fields.map((field) => currentValue(modifier, field) as number | boolean);
	if (values.every((value) => value === undefined || Number(value) === change.unchanged)) return null;
	return { value: values[0], mixed: values.some((value) => value !== values[0]) };
}

export function formatChange(change: AttachmentChange, value: number | boolean) {
	if (change.kind === 'bool') return value ? 'Yes' : 'No';
	if (change.special && value === change.special.value) return change.special.label;
	const shown = change.kind === 'factor' ? Number(value) * 100 : Number(value);
	return Math.round(shown * 100) / 100 + (change.unit ? (change.unit === '%' ? '' : ' ') + change.unit : '');
}

// How the soldier can hold a weapon with an attachment, by WeaponAnimType. The game has one set of motions for each. motions
// is its name in Rime's report.
export const holds: Record<number, { label: string; motions: string }> = {
	1: { label: 'Bipod', motions: 'bipod' },
	2: { label: 'Foregrip', motions: 'foregrip' },
	3: { label: 'Grenade launcher', motions: 'm320' },
	4: { label: 'Grenade launcher in use', motions: 'm320' },
	5: { label: 'Underslung shotgun', motions: 'm26' },
	6: { label: 'Underslung shotgun in use', motions: 'm26' },
	7: { label: 'Straight pull bolt', motions: '' }
};

// The WeaponAnimType that the attachment gives the weapon, 0 when it leaves the hold alone.
export function holdOf(attachment: Attachment) {
	const modifier = modifierOf(attachment, 'WeaponAnimTypeModifier');
	return modifier ? (currentValue(modifier, 'WeaponAnimType') as number) : 0;
}

function describeOwn(attachment: Attachment) {
	const hold = holds[holdOf(attachment)];
	return [
		isAmmunition(attachment) ? 'Its own firing settings and ammunition' : '',
		modifierOf(attachment, 'WeaponSoundModifier') ? 'Firing sound' : '',
		modifierOf(attachment, 'WeaponFiringEffectsModifier') ? 'Muzzle flash' : '',
		hold ? 'Held as with ' + hold.label.toLowerCase() : ''
	];
}

function ownDamage(attachment: Attachment) {
	const damage = attachment.projectile ? hitDamage(attachment.projectile, 0) : NaN;
	return isNaN(damage) ? '' : 'damage ' + Math.round(damage * 100) / 100;
}

// It is a kind of ammunition that players choose, with firing settings of its own.
export function isAmmunition(attachment: Attachment) {
	return !!modifierOf(attachment, 'WeaponFiringDataModifier');
}

// What it fires in place of the weapon's ammunition and launch speed, such as "damage 25". '' when it replaces neither.
export function ownAmmunition(attachment: Attachment) {
	const speed = readChange(attachment, launchSpeed);
	const values = [ownDamage(attachment), speed ? 'launch speed ' + formatChange(launchSpeed, speed.value) : ''];
	return values.filter(Boolean).join(', ') || (attachment.projectile ? 'another projectile' : '');
}

export function describeAttachment(attachment: Attachment) {
	const settings = attachmentChanges.flatMap((change) => {
		const reading = readChange(attachment, change);
		if (!reading) return [];
		if (change.kind === 'bool') return [change.label];
		if (reading.mixed) return [change.label + ' by stance'];
		if (change.kind !== 'factor') return [change.label + ' ' + formatChange(change, reading.value)];
		const difference = Math.round((Number(reading.value) - 1) * 100);
		return [`${change.label} ${difference < 0 ? '' : '+'}${difference}%`];
	});
	if (attachment.zoomLevel) {
		const degrees = currentValue(attachment.zoomLevel, 'FieldOfView') as number;
		settings.unshift(`Aimed view, world ${Math.round(degrees * 100) / 100} deg`);
	}
	if (attachment.projectile) {
		const named = isAmmunition(attachment) ? '' : 'Own ammunition';
		settings.unshift([named, ownDamage(attachment)].filter(Boolean).join(', '));
	}
	const text = describeOwn(attachment).concat(settings).filter(Boolean).join(', ');
	if (text) return text;
	if (attachment.objects.length) return 'Model only';
	return attachment.slot === 'Ammunition' ? "The weapon's own ammunition" : '';
}

// The meshes an attachment shows. Two attachments with the same key look the same.
export function modelKey(attachment: Attachment) {
	return attachment.objects
		.map((object) => (currentValue(object, 'Asset3p') || currentValue(object, 'Asset1p')) as RefValue | null)
		.map((mesh) => (isEmptyReference(mesh) ? '' : mesh.instance))
		.filter(Boolean)
		.sort()
		.join();
}
