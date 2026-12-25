import type { Owner } from './GameplayRecords';
import type { Setting, SettingOption } from './Settings';
import { fireModes, firingSequence, reloadTypes } from './WeaponTiming';
import type { FiringSettings, ReloadSettings } from './WeaponTiming';

// The settings that a weapon of a soldier and a gun of a vehicle have in common.

export interface GunField extends Setting {
	id: string;
	part: 'firing' | 'ammunition' | 'reload';
	owner: 'firing' | 'primary' | 'projectile' | 'explosion';
	field: string;
	// Below the value, about the record that has the field.
	note?: (owner: Owner) => string;
	// One of the few that an author changes first.
	common?: boolean;
	// Without it the field always counts. An unused field is listed under the other settings, with the reason.
	used?: (values: FieldValues) => boolean;
	unused?: string;
}

// The number in a field by its id. NaN when the gun does not have it.
export type FieldValues = (id: string) => number;

export const modeOptions: SettingOption[] = [
	{ value: fireModes.single, label: 'Single' },
	{ value: fireModes.bolt, label: 'Pump or bolt action' },
	{ value: fireModes.automatic, label: 'Automatic' },
	{ value: fireModes.burst, label: 'Burst' },
	{ value: fireModes.hold, label: 'Hold and release' },
	{ value: fireModes.detonated, label: 'Placed and detonated' }
];

const reloadOptions: SettingOption[] = [
	{ value: reloadTypes.rounds, label: 'One round at a time' },
	{ value: reloadTypes.magazine, label: 'Whole magazine' },
	{ value: reloadTypes.magazineOrShorter, label: 'Faster if not empty' }
];

const unlimited = { value: -1, label: 'Unlimited' };

function inMode(...modes: number[]) {
	return (values: FieldValues) => modes.includes(values('mode'));
}

export const firingFields: GunField[] = [
	{
		id: 'mode',
		part: 'firing',
		label: 'Fire mode',
		owner: 'primary',
		field: 'FireLogic.FireLogicType',
		options: modeOptions,
		common: true
	},
	{
		id: 'rate',
		part: 'firing',
		label: 'Rate of fire',
		owner: 'primary',
		field: 'FireLogic.RateOfFire',
		unit: 'rounds/min',
		step: 10,
		min: 1,
		max: 3000,
		common: true,
		used: (values) => values('mode') !== fireModes.burst,
		unused: 'Burst has a rate of its own.'
	},
	{
		id: 'burstRate',
		part: 'firing',
		label: 'Rate in a burst',
		owner: 'primary',
		field: 'FireLogic.RateOfFireForBurst',
		unit: 'rounds/min',
		step: 10,
		min: 1,
		max: 3000,
		common: true,
		used: inMode(fireModes.burst),
		unused: 'Used by Burst.'
	},
	{
		id: 'burst',
		part: 'firing',
		label: 'Rounds per burst',
		owner: 'primary',
		field: 'Shot.NumberOfBulletsPerBurst',
		kind: 'int',
		step: 1,
		min: 1,
		max: 50,
		used: inMode(fireModes.burst),
		unused: 'Used by Burst.'
	},
	{
		id: 'shotsPerPress',
		part: 'firing',
		label: 'Shots per press',
		owner: 'primary',
		field: 'Shot.NumberOfBulletsPerShot',
		kind: 'int',
		step: 1,
		min: 1,
		max: 50,
		used: inMode(fireModes.single, fireModes.automatic),
		unused: 'Used by Single and Automatic.',
		hint: 'Each shot spends a round.'
	},
	{
		id: 'boltTime',
		part: 'firing',
		label: 'Pump or bolt time',
		owner: 'primary',
		field: 'FireLogic.BoltAction.BoltActionTime',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 10,
		used: inMode(fireModes.bolt),
		unused: 'Used by Pump or bolt action.'
	},
	{
		id: 'boltDelay',
		part: 'firing',
		label: 'Wait before the pump',
		owner: 'primary',
		field: 'FireLogic.BoltAction.BoltActionDelay',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 10,
		used: inMode(fireModes.bolt),
		unused: 'Used by Pump or bolt action.'
	},
	{
		id: 'boltLeavesZoom',
		part: 'firing',
		label: 'Leave zoom while cycling bolt',
		owner: 'primary',
		field: 'FireLogic.BoltAction.UnZoomOnBoltAction',
		kind: 'bool',
		used: inMode(fireModes.bolt),
		unused: 'Used by Pump or bolt action.'
	},
	{
		id: 'boltWaitsForZoom',
		part: 'firing',
		label: 'Wait for zoom release to cycle bolt',
		owner: 'primary',
		field: 'FireLogic.BoltAction.HoldBoltActionUntilZoomRelease',
		kind: 'bool',
		used: inMode(fireModes.bolt),
		unused: 'Used by Pump or bolt action.'
	},
	{
		id: 'minHold',
		part: 'firing',
		label: 'Shortest hold',
		owner: 'primary',
		field: 'FireLogic.HoldAndRelease.Delay',
		unit: 's',
		step: 0.05,
		min: 0,
		max: 10,
		used: inMode(fireModes.hold),
		unused: 'Used by Hold and release.'
	},
	{
		id: 'maxHold',
		part: 'firing',
		label: 'Fires by itself after',
		owner: 'primary',
		field: 'FireLogic.HoldAndRelease.MaxHoldTime',
		unit: 's',
		step: 0.5,
		min: 0,
		max: 9999,
		used: inMode(fireModes.hold),
		unused: 'Used by Hold and release.'
	},
	{
		id: 'minPower',
		part: 'firing',
		label: 'Power at first',
		owner: 'primary',
		field: 'FireLogic.HoldAndRelease.MinPowerModifier',
		unit: 'x',
		step: 0.05,
		min: 0,
		max: 10,
		used: inMode(fireModes.hold),
		unused: 'Used by Hold and release.',
		hint: 'Multiplies the launch speed when the trigger is released at once.'
	},
	{
		id: 'maxPower',
		part: 'firing',
		label: 'Most power',
		owner: 'primary',
		field: 'FireLogic.HoldAndRelease.MaxPowerModifier',
		unit: 'x',
		step: 0.05,
		min: 0,
		max: 10,
		used: inMode(fireModes.hold),
		unused: 'Used by Hold and release.',
		hint: 'Multiplies the launch speed at most by this, however long the trigger is held.'
	},
	{
		id: 'powerGain',
		part: 'firing',
		label: 'Power gain',
		owner: 'primary',
		field: 'FireLogic.HoldAndRelease.PowerIncreasePerSecond',
		unit: 'x per s',
		step: 0.05,
		min: 0,
		max: 100,
		used: inMode(fireModes.hold),
		unused: 'Used by Hold and release.'
	},
	{
		id: 'releaseDelay',
		part: 'firing',
		label: 'Release delay',
		owner: 'primary',
		field: 'Shot.SpawnDelay',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 5,
		used: (values) => values('mode') !== fireModes.automatic,
		unused: 'Automatic fire has no release delay.',
		hint: 'Time from firing until the projectile leaves the weapon. Match it to the fire motion.'
	},
	{
		id: 'preDelay',
		part: 'firing',
		label: 'Delay before firing',
		owner: 'primary',
		field: 'FireLogic.PreFireDelay',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 5,
		hint: 'Letting go of the trigger during this delay cancels the shot.'
	}
];

export const reloadFields: GunField[] = [
	{
		id: 'capacity',
		part: 'reload',
		label: 'Rounds loaded',
		owner: 'primary',
		field: 'Ammo.MagazineCapacity',
		kind: 'int',
		step: 1,
		min: 1,
		max: 1000,
		special: unlimited,
		common: true
	},
	{
		id: 'magazines',
		part: 'reload',
		label: 'Magazines',
		owner: 'primary',
		field: 'Ammo.NumberOfMagazines',
		kind: 'int',
		step: 1,
		min: 1,
		max: 100,
		special: unlimited,
		common: true,
		hint: 'How many magazines the player has, with the loaded one.'
	},
	{
		id: 'reloadType',
		part: 'reload',
		label: 'Reload',
		owner: 'primary',
		field: 'FireLogic.ReloadType',
		options: reloadOptions
	},
	{
		id: 'reloadTime',
		part: 'reload',
		label: 'Reload time',
		owner: 'primary',
		field: 'FireLogic.ReloadTime',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 60,
		common: true
	},
	{
		id: 'reloadTimeWithRounds',
		part: 'reload',
		label: 'Time with rounds left',
		owner: 'primary',
		field: 'FireLogic.ReloadTimeBulletsLeft',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 60,
		special: { value: -1, label: 'Same as reload time' },
		used: (values) => values('reloadType') !== reloadTypes.magazine,
		unused: 'Whole magazine always takes the reload time.'
	},
	{
		id: 'threshold',
		part: 'reload',
		label: 'Rounds count at',
		owner: 'primary',
		field: 'FireLogic.ReloadThreshold',
		unit: 'of the time',
		step: 0.01,
		min: 0,
		max: 1,
		hint: 'When the new rounds count: 0 is the start of the reload, 1 is its end. A reload that stops earlier adds nothing.'
	},
	{
		id: 'emptyDelay',
		part: 'reload',
		label: 'Delay when empty',
		owner: 'primary',
		field: 'FireLogic.ReloadDelay',
		unit: 's',
		step: 0.05,
		min: 0,
		max: 60
	},
	{
		id: 'autoReload',
		part: 'reload',
		label: 'Reload when empty',
		owner: 'primary',
		field: 'FireLogic.AlwaysAutoReload',
		kind: 'bool'
	},
	{
		id: 'wholeMagazines',
		part: 'reload',
		label: 'Costs whole magazine',
		owner: 'firing',
		field: 'ReloadWholeMags',
		kind: 'bool',
		hint: 'A reload takes a full magazine from the reserve, also when rounds were left.'
	},
	{
		id: 'reloadLogic',
		part: 'reload',
		label: 'Switching weapons',
		owner: 'primary',
		field: 'FireLogic.ReloadLogic',
		options: [
			{ value: 0, label: 'Stops the reload' },
			{ value: 1, label: 'Goes on with the reload' }
		]
	}
];

export function firingSettings(values: FieldValues): FiringSettings {
	const value = (id: string) => values(id) || 0;
	return {
		mode: value('mode'),
		rate: value('rate'),
		burstRate: value('burstRate'),
		preDelay: value('preDelay'),
		releaseDelay: value('releaseDelay'),
		shotsPerPress: value('shotsPerPress'),
		burst: value('burst'),
		boltDelay: value('boltDelay'),
		boltTime: value('boltTime'),
		minHold: value('minHold'),
		loaded: value('capacity')
	};
}

export function reloadSettings(values: FieldValues, loaded: number): ReloadSettings {
	const value = (id: string) => values(id) || 0;
	const capacity = value('capacity');
	const magazines = value('magazines');
	return {
		type: value('reloadType'),
		time: value('reloadTime'),
		timeWithRounds: value('reloadTimeWithRounds'),
		threshold: value('threshold'),
		emptyDelay: value('emptyDelay'),
		capacity,
		reserve: magazines < 0 ? -1 : capacity * (magazines - 1),
		wholeMagazines: !!value('wholeMagazines'),
		loaded
	};
}

export function shortNumber(value: number) {
	return String(Math.round(value * 100) / 100);
}

// One or two sentences on what a trigger press does.
export function describePress(values: FieldValues) {
	const settings = firingSettings(values);
	const { mode, releaseDelay } = settings;
	const pellets = values('pellets');
	const shot = pellets === 1 ? 'one projectile' : pellets + ' projectiles at once';
	const { shots, ready, interval } = firingSequence(settings);
	const gap = shots.length > 1 ? shots[1] - shots[0] : 0;
	const hold = shortNumber(settings.minHold);
	const again = ' You can fire again after ' + shortNumber(ready) + ' s.';
	const leaves = releaseDelay ? ', ' + shortNumber(releaseDelay) + ' s later' : '';
	const emptied = settings.loaded === shots.length ? ' Then it has to reload.' : '';

	switch (mode) {
		case fireModes.automatic:
			return `Fires ${shot} and spends a round every ${shortNumber(interval)} s while you hold the trigger.`;
		case fireModes.burst:
			return (
				`One press fires ${shots.length} rounds, ${shortNumber(gap)} s apart` +
				(pellets === 1 ? '.' : `, each with ${shot}.`) +
				(emptied || again)
			);
		case fireModes.hold:
			return `Hold for at least ${hold} s, then let go to launch ${shot}${leaves}.${emptied}`;
		case fireModes.detonated:
			return `One press launches ${shot}. The detonator sets it off.`;
		case fireModes.bolt:
			return (
				`One press fires ${shot}${leaves} and spends one round.` +
				(emptied || ` Then the pump or bolt takes ${shortNumber(settings.boltTime)} s.` + again)
			);
		default:
			return (
				(shots.length > 1
					? `One press fires ${shots.length} shots of ${shot}.`
					: `One press fires ${shot}${leaves} and spends one round.`) + (emptied || again)
			);
	}
}
