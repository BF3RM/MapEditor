import {
	ammunitionGroups,
	explosionFields,
	launchVelocity,
	launchWarnings,
	missileFields,
	roundType,
	startFields
} from './Ammunition';
import { fieldState } from './Gameplay';
import { currentValue, referenceAt, sameInstance, targetOf, valueAt } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { firingFields, reloadFields, shortNumber } from './GunFields';
import type { FieldValues, GunField } from './GunFields';
import { fieldSetting } from './VehicleFields';
import type { VehicleSetting } from './VehicleFields';
import type { VehicleModel } from './VehicleModel';
import { fireModes } from './WeaponTiming';

// A gun of a vehicle: its records, its settings and its name.

export interface GunRecords {
	gun: Owner;
	firing: Owner | null;
	primary: Owner | null;
	projectile: Owner | null;
	explosion: Owner | null;
}

type VehicleGunField = Omit<GunField, 'part' | 'owner'> & { owner: keyof GunRecords };

export interface GunSetting {
	id: string;
	setting: VehicleSetting;
	note: string;
}

export interface GunGroup {
	title: string;
	settings: GunSetting[];
}

function recordAt(model: VehicleModel, owner: Owner | null, field: string): Owner | null {
	const reference = owner && referenceAt(owner, field);
	return model.records.find((record) => sameInstance(reference, record.owner))?.owner || null;
}

function readGun(model: VehicleModel, gun: Owner): GunRecords {
	const firing = recordAt(model, gun, 'WeaponFiring');
	const primary = recordAt(model, firing, 'PrimaryFire');
	const blueprint = recordAt(model, primary, 'Shot.Projectile');
	const projectile = blueprint
		? recordAt(model, blueprint, 'Object')
		: recordAt(model, primary, 'Shot.ProjectileData');
	return { gun, firing, primary, projectile, explosion: recordAt(model, projectile, 'Explosion') };
}

const readGuns = new WeakMap<VehicleModel, Map<Owner, GunRecords>>();

// They stay the same until the document reads the vehicle again. An edit can name a new copy that model does not have yet.
export function gunRecords(model: VehicleModel, gun: Owner): GunRecords {
	const guns = readGuns.get(model) || new Map<Owner, GunRecords>();
	readGuns.set(model, guns);
	const records = guns.get(gun) || readGun(model, gun);
	guns.set(gun, records);
	return records;
}

// The list of the gun counts, and the one for a soldier without it.
function spreadFields(primary: Owner): VehicleGunField[] {
	const hasList = valueAt(primary.instance, 'Dispersion[0].MinAngle') !== undefined;
	const path = hasList ? 'Dispersion[0].' : 'WeaponDispersion.StandDispersion.';
	const angle = { owner: 'primary', step: 0.05, min: 0, max: 45 } as const;
	return [
		{
			...angle,
			id: 'spread',
			label: 'Spread',
			field: path + 'MinAngle',
			unit: '°',
			common: true,
			hint: 'How far the first shot can miss the aim.'
		},
		{ ...angle, id: 'mostSpread', label: 'Most spread', field: path + 'MaxAngle', unit: '°' },
		{ ...angle, id: 'spreadGain', label: 'Spread added', field: path + 'IncreasePerShot', unit: '° per shot' },
		{ ...angle, id: 'spreadLoss', label: 'Spread recovery', field: path + 'DecreasePerSecond', unit: '° per s' }
	];
}

const recoil = { owner: 'primary', unit: '°', step: 0.1, min: -45, max: 45 } as const;

const viewFields: VehicleGunField[] = [
	{
		...recoil,
		id: 'shakeUp',
		label: 'View kicks up, at most',
		field: 'FireLogic.Recoil.MaxRecoilAngleX',
		hint: 'Each shot shakes the view of the seat by a random angle. The aim of the gun stays.'
	},
	{ ...recoil, id: 'shakeDown', label: 'View kicks up, at least', field: 'FireLogic.Recoil.MinRecoilAngleX' }
];

const pushField: VehicleGunField = {
	id: 'push',
	label: 'Push on the vehicle',
	owner: 'gun',
	field: 'ImpulseStrength',
	step: 500,
	min: 0,
	max: 1000000,
	hint: 'How hard a shot throws the vehicle back.'
};

const heatFields: VehicleGunField[] = [
	{
		id: 'cooling',
		label: 'Cools per second',
		owner: 'primary',
		field: 'OverHeat.HeatDropPerSecond',
		step: 0.05,
		min: 0,
		max: 100,
		hint: 'The part of its heat that the gun loses each second, when 1 is too hot.'
	},
	{
		id: 'penalty',
		label: 'Waits when too hot',
		owner: 'primary',
		field: 'OverHeat.OverHeatPenaltyTime',
		unit: 's',
		step: 0.1,
		min: 0,
		max: 60,
		hint: 'The gun starts to cool only after this time.'
	},
	{
		id: 'firesAgain',
		label: 'Fires again below',
		owner: 'primary',
		field: 'OverHeat.OverHeatThreshold',
		step: 0.05,
		min: 0,
		max: 1,
		hint: 'The heat, from 0 to 1, that a gun that was too hot must fall below.'
	}
];

const placeFields: VehicleGunField[] = [
	{
		id: 'startsInView',
		label: 'Starts in the middle of the view',
		owner: 'primary',
		field: 'Shot.ForceSpawnToCamera',
		kind: 'bool',
		hint: 'Off, the round starts at the gun and flies where the gun points.'
	},
	...startFields.map((field) => ({ ...field, used: (value: FieldValues) => !value('startsInView') }))
];

// A soldier does these with the hands, or they need the model that he holds. He can also stop a reload.
const ignored = ['boltLeavesZoom', 'boltWaitsForZoom', 'wholeMagazines', 'threshold'];

function fieldsOf(records: GunRecords, fields: VehicleGunField[]) {
	return fields.filter(({ id, owner, field }) => {
		const record = records[owner];
		return !ignored.includes(id) && !!record && valueAt(record.instance, field) !== undefined;
	});
}

function allFields({ primary }: GunRecords): VehicleGunField[] {
	return [
		...firingFields,
		...ammunitionGroups.flatMap(({ fields }) => fields),
		...explosionFields,
		...placeFields,
		...missileFields,
		...reloadFields,
		...heatFields,
		...(primary ? spreadFields(primary) : []),
		...viewFields,
		pushField
	];
}

export function gunValues(records: GunRecords): FieldValues {
	const fields = allFields(records);
	return (id) => {
		const field = fields.find((item) => item.id === id)!;
		const owner = records[field.owner];
		return owner ? Number(currentValue(owner, field.field)) : NaN;
	};
}

function rowOf(records: GunRecords, { id, note, owner: name, ...rest }: VehicleGunField): GunSetting {
	const owner = records[name]!;
	return { id, setting: fieldSetting({ ...rest, owner }), note: note ? note(owner) : '' };
}

function rowsOf(records: GunRecords, fields: VehicleGunField[]) {
	const values = gunValues(records);
	return fieldsOf(records, fields)
		.filter(({ used }) => !used || used(values))
		.map((field) => rowOf(records, field));
}

export function gunSetting(records: GunRecords, id: string) {
	return rowOf(records, allFields(records).find((field) => field.id === id)!).setting;
}

// How long the gun fires without a break, and how long it then waits.
function heatNote(primary: Owner) {
	const value = (field: string) => Number(currentValue(primary, field));
	if (value('FireLogic.FireLogicType') === fireModes.burst) return '';
	const heat = value('OverHeat.HeatPerBullet');
	const drop = value('OverHeat.HeatDropPerSecond');
	const between = 60 / value('FireLogic.RateOfFire');
	const cooled = drop * between;
	if (!heat) return '';
	if (cooled >= heat) return 'At this rate it never gets too hot.';
	const shots = Math.ceil((1 - cooled) / (heat - cooled));
	const wait = value('OverHeat.OverHeatPenaltyTime') + (1 - value('OverHeat.OverHeatThreshold')) / drop;
	const time = shortNumber((shots - 1) * between);
	return `Fires ${shots} shots in ${time} s, then waits ${drop ? shortNumber(wait) + ' s' : 'for ever'}.`;
}

// The heat of a shot as the number of shots that make the gun too hot.
function heatSetting({ primary }: GunRecords): GunSetting[] {
	const field = 'OverHeat.HeatPerBullet';
	if (!primary || valueAt(primary.instance, field) === undefined) return [];
	const shots = (heat: unknown) => (Number(heat) > 0 ? Math.round(1 / Number(heat)) : 0);
	const setting = fieldSetting({
		label: 'Shots until too hot',
		owner: primary,
		field,
		kind: 'int',
		step: 1,
		min: 1,
		max: 1000,
		special: { value: 0, label: 'Never' },
		hint: 'In a row. The gun cools between shots, so it takes more shots at a slow rate.'
	});
	return [
		{
			id: 'hotShots',
			note: heatNote(primary),
			setting: {
				...setting,
				value: shots(setting.value),
				stock: shots(setting.stock),
				edits: (count: number) => [{ owner: primary, field, value: count ? 1 / count : 0 }]
			}
		}
	];
}

export function doesHarm({ projectile, explosion }: GunRecords) {
	return !!explosion || (!!projectile && Number(currentValue(projectile, 'StartDamage')) > 0);
}

// The settings that an author changes first.
export function gunSettings(records: GunRecords): GunSetting[] {
	const isCommon = ({ common }: VehicleGunField) => !!common;
	return [...rowsOf(records, allFields(records).filter(isCommon)), ...heatSetting(records)];
}

export function gunGroups(records: GunRecords): GunGroup[] {
	const { primary, projectile, explosion } = records;
	const isHot = !!primary && Number(currentValue(primary, 'OverHeat.HeatPerBullet')) > 0;
	const canExplode = !!projectile && (!!explosion || roundType(projectile) !== 'bullet');
	const named = (title: string, fields: VehicleGunField[]) => ({
		title,
		settings: rowsOf(
			records,
			fields.filter(({ common }) => !common)
		)
	});
	return [
		named('Firing', [...firingFields, pushField]),
		...ammunitionGroups.map(({ title, fields }) =>
			named(title, title === 'Flight' ? [...fields, ...missileFields] : fields)
		),
		named('Start of the round', placeFields),
		named('Explosion', explosionFields),
		named('Reload', reloadFields),
		named('Heat', isHot ? heatFields : []),
		named('Spread', primary ? spreadFields(primary) : []),
		named('View', viewFields)
	].filter(({ title, settings }) => settings.length || (canExplode && title === 'Explosion'));
}

export function gunWarnings(records: GunRecords) {
	const { primary, projectile } = records;
	if (!primary || !projectile) return [];
	const values = gunValues(records);
	const warnings = launchWarnings(
		projectile,
		launchVelocity((field) => currentValue(primary, field))
	);
	if (values('mode') === fireModes.burst && values('capacity') < 0) {
		warnings.push('It does not fire. A burst needs a number for Rounds loaded.');
	}
	return warnings;
}

// For the search and the list of changes.
export function everyGunSetting(model: VehicleModel, gun: Owner) {
	const records = gunRecords(model, gun);
	return [...gunSettings(records), ...gunGroups(records).flatMap(({ settings }) => settings)].map(
		({ setting }) => setting
	);
}

// What the game calls a gun is a note of its makers, such as "BMP2 Coax LMG", or missing.
const names: [RegExp, string][] = [
	[/extinguisher/i, 'Fire extinguisher'],
	[/ecm/i, 'Jammer'],
	[/flare/i, 'Flares'],
	[/smoke|proximity/i, 'Smoke'],
	[/designator/i, 'Laser designator'],
	[/canister/i, 'Canister shell'],
	[/staff/i, 'Guided shell'],
	[/tv-guided/i, 'TV missile'],
	[/guided rocket/i, 'Guided rockets'],
	[/heatseek|sidewinder/i, 'Heat seeking missile'],
	[/hellfire|laser ?guided/i, 'Laser guided missile'],
	[/\btow\b|kornet/i, 'Anti-tank missile'],
	[/rocket/i, 'Rockets'],
	[/coax/i, 'Coaxial machine gun'],
	[/\blmg|hmg|\bmg\b|minigun|portgun/i, 'Machine gun'],
	[/\bgl\b|gmg/i, 'Grenade launcher'],
	[/auto ?cannon/i, 'Autocannon'],
	[/cannon|bofors/i, 'Cannon']
];

function namedBy(records: GunRecords) {
	const { gun, primary, projectile, explosion } = records;
	const giver = String(valueAt(gun.instance, 'DamageGiverName') || '');
	const calibre = /(\d+) ?mm/i.exec(giver);
	if (calibre) return `${calibre[1]} mm cannon`;
	const found = names.find(([pattern]) => pattern.test(giver));
	if (found) return found[1];
	if (!projectile || !primary) return giver || 'Gun';
	if (roundType(projectile) === 'missile') return 'Missiles';
	if (!explosion && !Number(valueAt(projectile.instance, 'StartDamage'))) return giver || 'Horn';
	// Another fire mode does not give the gun another name.
	const mode = 'FireLogic.FireLogicType';
	const { stock } = fieldState(targetOf(primary, mode), valueAt(primary.instance, mode));
	return stock === fireModes.automatic ? 'Machine gun' : giver || 'Cannon';
}

export function gunName(model: VehicleModel, gun: Owner) {
	return namedBy(gunRecords(model, gun));
}

// Such as "450/min, 300 rounds".
export function gunSummary(model: VehicleModel, gun: Owner) {
	const records = gunRecords(model, gun);
	if (!records.primary) return '';
	const values = gunValues(records);
	const loaded = values('capacity');
	const isBurst = values('mode') === fireModes.burst;
	const isOneShot = loaded === 1;
	const pace = isOneShot
		? `one shot every ${shortNumber(values('reloadTime'))} s`
		: `${shortNumber(values(isBurst ? 'burstRate' : 'rate'))}/min`;
	return isOneShot || loaded < 0 ? pace : `${pace}, ${loaded} rounds`;
}
