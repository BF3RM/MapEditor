import { guidOf, referenceAt, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunName, gunRecords, gunValues } from '@/script/modules/VehicleGuns';
import { handlingOf } from '@/script/modules/VehicleHandling';
import { recordsOf } from '@/script/modules/VehicleModel';
import type { VehicleModel } from '@/script/modules/VehicleModel';
import { fireModes } from '@/script/modules/WeaponTiming';
import { plainName, shotAction, weaponLayers } from '../Weapon/WeaponSounds';
import type { LayerNames, NamedAction, SoundLayer } from '../Weapon/WeaponSounds';

// The sounds of a vehicle: its engine and its guns, one of which is the horn.

export interface VehicleSoundPlace {
	id: string;
	label: string;
	// The record and its field that name the sound.
	owner: Owner;
	field: string;
	use: 'engine' | 'horn' | 'gun';
	gun: Owner | null;
	// Who sits beside it.
	listener: string;
}

// A vehicle can have more engines than sounds, such as one that only turns it.
function soundingEngines(model: VehicleModel) {
	const engines = recordsOf(model.records, 'EngineComponentData');
	const sounding = engines.filter(({ owner }) => referenceAt(owner, 'SoundEffect'));
	return sounding.length ? sounding : engines.slice(0, 1);
}

export function soundPlaces(model: VehicleModel): VehicleSoundPlace[] {
	const places: VehicleSoundPlace[] = soundingEngines(model).map(({ owner }, i, engines) => ({
		id: guidOf(owner),
		label: engines.length > 1 ? `Engine ${i + 1}` : 'Engine',
		owner,
		field: 'SoundEffect',
		use: 'engine',
		gun: null,
		listener: 'The ' + model.seats[0].name.toLowerCase()
	}));
	for (const seat of model.seats) {
		for (const { owner: gun } of seat.guns) {
			const { primary } = gunRecords(model, gun);
			// Several guns can fire with the same record.
			if (!primary || places.some(({ id }) => id === guidOf(primary))) continue;
			const name = gunName(model, gun);
			const isHorn = name === 'Horn';
			places.push({
				id: guidOf(primary),
				label: isHorn ? name : `${name} of the ${seat.name.toLowerCase()}`,
				owner: primary,
				field: 'Sound',
				use: isHorn ? 'horn' : 'gun',
				gun,
				listener: 'The ' + seat.name.toLowerCase()
			});
		}
	}
	return places;
}

// The game has only file names for its recordings. The first one that fits counts.
const layerTexts: [RegExp, string, string][] = [
	[/off_throttle_wheel|roll_backwards/, 'Ground and body', 'Wheels without throttle'],
	[/off_throttle/, 'Running', 'Lets go of the throttle'],
	[/start_?idle|idle/, 'Running', 'Idle'],
	[/superturbine/, 'Running', 'Turbine under load'],
	[/full_throttle/, 'Inside', 'Full throttle'],
	[/throttleaction|throttle_start/, 'Running', 'Steps on the throttle'],
	[/int_startup/, 'Inside', 'Start'],
	[/wheel_strain/, 'Ground and body', 'Wheels strain'],
	[/strain/, 'Ground and body', 'Creaks'],
	[/interior|cockpit/, 'Inside', 'Engine'],
	[/forced_breathing/, 'Inside', 'Breathes hard'],
	[/breathing/, 'Inside', 'Breathes'],
	[/enter/, 'Inside', 'Gets in and out'],
	[/loaded|start_drive_stop|drive/, 'Running', 'Under load'],
	[/pass_?by|fly_?by/, 'Passing by', 'Passes a player'],
	[/front_turbine/, 'Running', 'From the front'],
	[/rear_exhaust/, 'Running', 'From behind'],
	[/engine_close|fly_(close|near)/, 'Running', 'Nearby'],
	[/engine_(distant|far)|fly_(distant|far)/, 'Running', 'Far away'],
	[/rotor_close/, 'Running', 'Rotor nearby'],
	[/rotor_(distant|far)/, 'Running', 'Rotor far away'],
	[/turbine/, 'Running', 'Turbine'],
	[/presence/, 'Running', 'Rumble nearby'],
	[/start/, 'Running', 'Start'],
	[/exterior/, 'Running', 'Outside'],
	[/treads/, 'Ground and body', 'Tracks'],
	[/tracks_slip/, 'Ground and body', 'Tracks slip'],
	[/wheels_roll/, 'Ground and body', 'Wheels'],
	[/slip|slide/, 'Ground and body', 'Wheels slip'],
	[/suspension/, 'Ground and body', 'Suspension'],
	[/bullet_impact/, 'Ground and body', 'Hit by a bullet'],
	[/impact/, 'Ground and body', 'Hits something'],
	[/bow_wash/, 'Ground and body', 'Water'],
	[/wind/, 'Ground and body', 'Wind'],
	[/damage_warning/, 'Warnings', 'Damaged'],
	[/disabled_warning/, 'Warnings', 'About to explode']
];

function layerText(layer: SoundLayer) {
	const name = layer.waves[0].name.split('/').pop()!.toLowerCase();
	return layerTexts.find(([pattern]) => pattern.test(name)) || [null, 'Ground and body', plainName(name)];
}

function engineDetail({ waves, near, far }: SoundLayer) {
	const parts = [plainName(waves[0].name)];
	if (waves.length > 1) parts.push(`one of ${waves.length}`);
	if (near > 0) parts.push(`heard from ${Math.round(near)} to ${Math.round(far || 0)} m`);
	else if (far) parts.push(`heard up to ${Math.round(far)} m`);
	return parts.join(', ');
}

export const engineLayers: LayerNames = {
	groups: ['Running', 'Inside', 'Passing by', 'Ground and body', 'Warnings'],
	groupOf: (layer) => layerText(layer)[1],
	labelOf: (layer) => layerText(layer)[2],
	detailOf: engineDetail,
	isPart: (layer) => ['Ground and body', 'Warnings'].includes(layerText(layer)[1]),
	partsText: (count) => `${count} more sounds`
};

export const hornLayers: LayerNames = { ...weaponLayers, partsText: () => 'the recording of the game' };

// What Listen sends to the sound of an engine, as the game does for a running one.
export function engineActions({ model, asset }: VehicleDocumentState): NamedAction[] {
	const valueOf = (type: string, field: string) => {
		const record = recordsOf(model!.records, type)[0];
		return Number(record && valueAt(record.owner.instance, field)) || 0;
	};
	const speed = handlingOf(asset.row)?.settings.find(({ id }) => id === 'topSpeed')?.value || 0;
	const always = { Contact: 1, Gear: 1, Health: 1, DisabledDamageThreshold: 0.2 };
	const idle = { ...always, RPM: valueOf('CombustionEngineConfigData', 'RpmMin') };
	const full = {
		...always,
		Gear: lastGear(model!),
		RPM: valueOf('CombustionEngineConfigData', 'RpmMax'),
		Load: 1,
		Throttle: 1,
		Velocity: speed / 3.6
	};
	const run = (parameters: Record<string, number>) => ({
		events: [
			{ name: 'Start', time: 0 },
			{ name: 'Stop', time: 6, parameters: { Throttle: 0, Load: 0 } }
		],
		parameters
	});
	return [
		{ label: 'Idle', action: run(idle) },
		{ label: 'Full speed', action: run(full) }
	];
}

function lastGear(model: VehicleModel) {
	const gearbox = recordsOf(model.records, 'GearboxConfigData')[0];
	const ratios = gearbox && valueAt(gearbox.owner.instance, 'ForwardGearRatios');
	return Array.isArray(ratios) && ratios.length ? ratios.length : 1;
}

export function gunAction(model: VehicleModel, gun: Owner) {
	const values = gunValues(gunRecords(model, gun));
	return shotAction(values('mode') === fireModes.automatic ? 60 / values('rate') : 0);
}
