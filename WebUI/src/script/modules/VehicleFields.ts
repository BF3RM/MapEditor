import { fieldKey, fieldState, recordKey } from './Gameplay';
import type { FieldTarget, GameplayRow } from './Gameplay';
import type { ILinearTransform } from '@/script/types/primitives/LinearTransform';
import { currentValue, referenceAt, sameInstance, targetOf, valueAt } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import type { Setting } from './Settings';
import { editVehicle, restoreVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState, VehicleEdit } from './VehicleDocumentState';
import { hasUpgrade, mapIcons, recordsOf } from './VehicleModel';
import type { VehicleModel, VehicleRecord, VehicleSeat } from './VehicleModel';
import { editPlaces, placesOf, setStart } from './VehiclePlaces';
import type { AirStart, VehiclePlace } from './VehiclePlaces';
import { setWreck, wrecksOf } from './VehicleWrecks';
import { asList } from './VEXT';

// The settings that the vehicle document shows by name.

// A setting that is one field of one record.
export interface VehicleField extends Setting {
	owner: Owner;
	field: string;
}

// A setting that can stand for several fields. value and stock are what the row shows.
export interface VehicleSetting extends Setting {
	value: unknown;
	stock: unknown;
	targets: FieldTarget[];
	edits: (value: any) => VehicleEdit[];
	// Goes back to the original by writing these, when another setting still needs some of the targets.
	restoreEdits?: VehicleEdit[];
	// Shown below the value.
	note?: string;
	// Writes the value, for a setting that is not of the vehicle's own records.
	commit?: (value: any) => void;
}

export function stateOf(owner: Owner, field: string) {
	const state = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	return owner.isInherited ? { value: state.value, stock: state.value } : state;
}

function hasField(owner: Owner, field: string) {
	return valueAt(owner.instance, field) !== undefined;
}

export function fieldSetting({ owner, field, ...setting }: VehicleField): VehicleSetting {
	return sameSetting([owner], field, setting);
}

// One value for a field of several records, such as all wheels. The row shows the value of the first one.
export function sameSetting(owners: Owner[], field: string, setting: Setting): VehicleSetting {
	const { value, stock } = stateOf(owners[0], field);
	return {
		...setting,
		value,
		stock,
		targets: owners.map((owner) => targetOf(owner, field)),
		edits: (next) => owners.map((owner) => ({ owner, field, value: next }))
	};
}

// Shows the stored number times factor.
export function scaledSetting(owner: Owner, field: string, factor: number, setting: Setting): VehicleSetting {
	const { value, stock } = stateOf(owner, field);
	return {
		...setting,
		value: Number(value) * factor + 0,
		stock: Number(stock) * factor + 0,
		targets: [targetOf(owner, field)],
		edits: (next) => [{ owner, field, value: next / factor + 0 }]
	};
}

export function transformOf(owner: Owner) {
	return currentValue(owner, 'Transform') as ILinearTransform | undefined;
}

// One axis of the place of a record, relative to the part that holds it.
export function placeSetting(owner: Owner, axis: 'x' | 'y' | 'z', setting: Setting): VehicleSetting {
	const { value, stock } = fieldState(targetOf(owner, 'Transform'), valueAt(owner.instance, 'Transform')) as Record<
		'value' | 'stock',
		ILinearTransform
	>;
	const columns = (['left', 'up', 'forward', 'trans'] as const).map((name) => {
		const { x, y, z } = value[name];
		return [name, { x, y, z }];
	});
	const place = value.trans;
	const moved = (next: number) => [
		{
			owner,
			field: 'Transform',
			value: { ...Object.fromEntries(columns), trans: { x: place.x, y: place.y, z: place.z, [axis]: next } }
		}
	];
	const isOnlyChange = (['x', 'y', 'z'] as const).every(
		(other) => other === axis || place[other] === stock.trans[other]
	);
	return {
		...setting,
		value: place[axis],
		stock: stock.trans[axis],
		targets: [targetOf(owner, 'Transform')],
		restoreEdits: isOnlyChange ? undefined : moved(stock.trans[axis]),
		edits: moved
	};
}

const degrees = { unit: '°', step: 5, min: 0, slider: true };
const sideLimit = { ...degrees, max: 180 };
const heightLimit = { ...degrees, max: 90 };

// The limit of a part that turns. Without a limit it turns all the way round.
function turnLimit(owner: Owner, side: 'Min' | 'Max', setting: Setting): VehicleSetting {
	const field = 'AngularConstraint' + side;
	const sign = side === 'Min' ? -1 : 1;
	const isLimited = stateOf(owner, 'UseAngularConstraint');
	const angle = stateOf(owner, field);
	const shown = (limited: unknown, value: unknown) => (limited ? Number(value) * sign + 0 : setting.max!);
	const other = 'AngularConstraint' + (side === 'Min' ? 'Max' : 'Min');
	const free = { owner, field: other, value: -sign * setting.max! };
	const isOtherFree = !isLimited.value || stateOf(owner, other).value === free.value;
	return {
		...setting,
		value: shown(isLimited.value, angle.value),
		stock: shown(isLimited.stock, angle.stock),
		targets: [field, ...(isLimited.stock ? [] : ['UseAngularConstraint', other])].map((name) =>
			targetOf(owner, name)
		),
		restoreEdits: isLimited.stock || isOtherFree ? undefined : [{ owner, field, value: setting.max! * sign }],
		edits: (next) => {
			const edits = [{ owner, field, value: (next as number) * sign + 0 }];
			if (isLimited.value) return edits;
			return [...edits, free, { owner, field: 'UseAngularConstraint', value: true }] as VehicleEdit[];
		}
	};
}

export function childOf(model: VehicleModel, record: VehicleRecord, field: string) {
	return model.records.find((child) => child.parent === record && child.field === field);
}

// Upgrades bring their own cameras, and the death camera of a vehicle is one of them.
function cameraOf(model: VehicleModel, seat: VehicleSeat, type: string) {
	const cameras = seat.cameras.map((record) => ({ record, camera: childOf(model, record, 'Camera') }));
	const fitting = cameras.filter(({ camera }) => camera?.type === type);
	return fitting.find(({ record }) => !hasUpgrade(record) || seat.needsUpgrade) || null;
}

// The view from the seat, and the camera behind the vehicle. A seat of an open vehicle can have neither.
export function eyeOf(model: VehicleModel, seat: VehicleSeat) {
	return cameraOf(model, seat, 'StaticCameraData');
}

export function chaseOf(model: VehicleModel, seat: VehicleSeat) {
	return cameraOf(model, seat, 'ChaseCameraData');
}

// The bodies above a view that turn it to the side and up.
export function turnsOf(model: VehicleModel, eye: VehicleRecord, seat: VehicleSeat) {
	const bodies: Owner[] = [];
	for (let parent = eye.parent; parent; parent = parent.parent) {
		const body = seat.turrets.includes(parent) && childOf(model, parent, 'MovingBody');
		if (body && body.type === 'ChildRotationBodyData') bodies.push(body.owner);
	}
	const around = (axis: number) => bodies.find((body) => Number(valueAt(body.instance, 'RotationAxis')) === axis);
	return { side: around(1), height: around(0) };
}

// The limits of a gun that can look lower ahead than over the back of the vehicle.
export function aheadOf(model: VehicleModel, height: Owner) {
	const reference = referenceAt(height, 'ExtendedConstraints');
	return model.records.find(({ owner }) => sameInstance(reference, owner))?.owner || null;
}

const looks = { left: 'Looks left', right: 'Looks right', up: 'Looks up', down: 'Looks down' };

function lookSettings(model: VehicleModel, seat: VehicleSeat): VehicleSetting[] {
	const { owner } = seat.record;
	if (seat.isOpen) {
		return [
			scaledSetting(owner, 'AimingConstraints.MinYaw', -1, { ...sideLimit, label: looks.left }),
			scaledSetting(owner, 'AimingConstraints.MaxYaw', 1, { ...sideLimit, label: looks.right }),
			scaledSetting(owner, 'AimingConstraints.MaxPitch', 1, { ...heightLimit, label: looks.up }),
			scaledSetting(owner, 'AimingConstraints.MinPitch', -1, { ...heightLimit, label: looks.down })
		];
	}
	const eye = eyeOf(model, seat);
	if (!eye) return [];
	const { side, height } = turnsOf(model, eye.record, seat);
	const settings: VehicleSetting[] = [];
	const hint = 'The gun turns with the view. 180 is all the way round.';
	if (side) {
		settings.push(turnLimit(side, 'Min', { ...sideLimit, label: looks.left, hint }));
		settings.push(turnLimit(side, 'Max', { ...sideLimit, label: looks.right, hint }));
	}
	const ahead = height && aheadOf(model, height);
	if (ahead) {
		settings.push(scaledSetting(ahead, 'AngularConstraintMin', -1, { ...heightLimit, label: looks.up }));
		settings.push(scaledSetting(ahead, 'AngularConstraintMax', 1, { ...heightLimit, label: looks.down }));
	} else if (height) {
		settings.push(turnLimit(height, 'Min', { ...heightLimit, label: looks.up }));
		settings.push(turnLimit(height, 'Max', { ...heightLimit, label: looks.down }));
	}
	if (side || height) return settings;
	const camera = eye.camera!.owner;
	return [
		scaledSetting(camera, 'LeftYawAngle', 1, { ...sideLimit, label: looks.left }),
		scaledSetting(camera, 'RightYawAngle', 1, { ...sideLimit, label: looks.right }),
		scaledSetting(camera, 'UpPitchAngle', 1, { ...heightLimit, label: looks.up }),
		scaledSetting(camera, 'DownPitchAngle', 1, { ...heightLimit, label: looks.down })
	];
}

// How far the player of a seat can look, in radians.
export function lookLimits(model: VehicleModel, seat: VehicleSeat) {
	const settings = lookSettings(model, seat);
	const limit = (name: string) => {
		const setting = settings.find(({ label }) => label === name);
		return setting && { label: `${name} ${setting.value}°`, angle: (Number(setting.value) * Math.PI) / 180 };
	};
	return { left: limit(looks.left), right: limit(looks.right), up: limit(looks.up), down: limit(looks.down) };
}

const viewWidth = { label: 'Width of the view', unit: '°', step: 1, min: 20, max: 110, slider: true };

// Some seats zoom by a second view of the same camera, which also slows the gun down.
function zoomSettings(owner: Owner): VehicleSetting[] {
	const slows = [0, 1].map((i) => `InputSuppression.SuppressVehicleInput[${i}].SuppressingValue`);
	const settings = [
		sameSetting([owner], 'FieldOfView', {
			...viewWidth,
			label: 'Width when zoomed',
			min: 1,
			hint: 'A smaller width zooms more.'
		}),
		sameSetting([owner], 'FovTransitionTime', {
			label: 'Time to zoom',
			unit: 's',
			step: 0.05,
			min: 0,
			max: 2,
			slider: true,
			hint: 'In and out.'
		})
	];
	const { value, stock } = hasField(owner, slows[0]) ? stateOf(owner, slows[0]) : { value: 0, stock: 0 };
	// With 0 it is a view to look around, and the mouse does not steer.
	if (stock) {
		settings.push({
			label: 'Aim speed when zoomed',
			unit: 'x normal',
			step: 0.01,
			min: 0,
			max: 1,
			slider: true,
			value,
			stock,
			targets: slows.map((field) => targetOf(owner, field)),
			edits: (next) => slows.map((field) => ({ owner, field, value: next }))
		});
	}
	return settings;
}

export function seatSettings(model: VehicleModel, seat: VehicleSeat): VehicleSetting[] {
	const settings = lookSettings(model, seat);
	const eye = eyeOf(model, seat);
	const chase = chaseOf(model, seat);
	const zoom = eye && childOf(model, eye.record, 'AlternateView');
	if (eye) settings.push(sameSetting([eye.record.owner], 'RegularView.FieldOfView', viewWidth));
	if (zoom) settings.push(...zoomSettings(zoom.owner));
	if (chase) {
		settings.push(
			sameSetting([chase.camera!.owner], 'WantedDistance', {
				label: 'Camera behind by',
				unit: 'm',
				step: 0.5,
				min: 1,
				max: 40,
				slider: true
			}),
			sameSetting([chase.record.owner], 'RegularView.FieldOfView', {
				...viewWidth,
				label: 'Its width of the view'
			})
		);
	}
	return settings;
}

// The game stores who may not.
export function entrySetting({ record }: VehicleSeat): VehicleSetting {
	const { owner } = record;
	const field = 'ForbiddenForHuman';
	const { value, stock } = stateOf(owner, field);
	return {
		label: 'Players can sit here',
		kind: 'bool',
		value: !value,
		stock: !stock,
		targets: [targetOf(owner, field)],
		edits: (next) => [{ owner, field, value: !next }]
	};
}

// Where the view of a seat is.
export function eyeSettings(model: VehicleModel, seat: VehicleSeat): VehicleSetting[] {
	const eye = eyeOf(model, seat);
	if (!eye) return [];
	const metres = { unit: 'm', step: 0.05, min: -10, max: 10 };
	return [
		placeSetting(eye.record.owner, 'y', { ...metres, label: 'View up' }),
		placeSetting(eye.record.owner, 'x', { ...metres, label: 'View to the left' }),
		placeSetting(eye.record.owner, 'z', { ...metres, label: 'View forward' })
	];
}

export function handlingSettings(model: VehicleModel): VehicleSetting[] {
	const [config] = recordsOf(model.records, 'VehicleConfigData');
	const wheels = recordsOf(model.records, 'WheelConfigData').map(({ owner }) => owner);
	if (!config || model.kind === 'fixed') return [];
	const settings = [
		sameSetting([config.owner], 'BodyMass', {
			label: 'Weight',
			unit: 'kg',
			step: 50,
			min: 50,
			max: 60000,
			hint: 'The weight that the game uses. It is lower than that of the real vehicle.'
		})
	];
	// The rest decides how it hovers, and the settings of the page write it.
	if (model.kind === 'hover') return settings;
	settings.push(
		sameSetting([config.owner], 'GravityModifier', {
			label: 'Falls',
			unit: 'x normal',
			step: 0.05,
			min: 0,
			max: 5
		}),
		sameSetting([config.owner], 'CenterOfMass.y', {
			label: 'Centre of weight',
			unit: 'm up',
			step: 0.05,
			min: -3,
			max: 3,
			hint: 'Lower rolls over less.'
		})
	);
	if (wheels.length && hasField(wheels[0], 'Spring.Stiffness')) {
		settings.push(
			sameSetting(wheels, 'Spring.Stiffness', { label: 'Stiff springs', step: 0.05, min: 0.05, max: 3 })
		);
	}
	settings.push(...startSettings(model, config.owner));
	return settings;
}

const isWaterJet = ({ owner }: VehicleRecord) => !!valueAt(owner.instance, 'IsWaterJetEngine');

// The key for more power, the start and the speed on water.
function startSettings(model: VehicleModel, config: Owner): VehicleSetting[] {
	const jets = recordsOf(model.records, 'JetEngineConfigData');
	const engines = recordsOf(model.records, 'CombustionEngineConfigData');
	// On wheels the boost only moves the losses to higher speeds, and a jeep has none.
	const hasLosses = recordsOf(model.records, 'WheelConfigData').some(
		({ owner }) => asList(valueAt(owner.instance, 'TransmissionLoss')).length > 1
	);
	const boosted = model.kind === 'wheels' && !hasLosses ? [] : engines.length ? engines : jets;
	const settings = [
		sameSetting([config], 'VehicleModeChangeStartingTime', {
			label: 'Starts in',
			unit: 's',
			step: 0.1,
			min: 0,
			max: 20,
			hint: 'From the moment when the driver gets in.'
		})
	];
	if (boosted.length) {
		const owners = boosted.map(({ owner }) => owner);
		settings.push(
			sameSetting(owners, 'Boost.DissipationTime', {
				label: 'Boost lasts',
				unit: 's',
				step: 0.5,
				min: 0,
				max: 9999,
				special: { value: 9999, label: 'Always' }
			}),
			sameSetting(owners, 'Boost.RecoveryTime', {
				label: 'Boost is back after',
				unit: 's',
				step: 0.5,
				min: 0,
				max: 600
			})
		);
	}
	const waterJets = engines.length ? jets.filter(isWaterJet) : [];
	if (waterJets.length) {
		const owners = waterJets.map(({ owner }) => owner);
		settings.push(sameSetting(owners, 'MaxVelocity', { label: 'Speed on water', unit: 'km/h', min: 0, max: 200 }));
	}
	return settings;
}

const seconds = { unit: 's', step: 5, min: 0, max: 600, slider: true };

const placeFields: Record<string, Setting> = {
	SpawnDelay: { ...seconds, label: 'Comes back after', hint: 'After the wreck of the last one is gone.' },
	WreckDuration: { ...seconds, label: 'Its wreck stays', special: { value: 0, label: 'As usual' } },
	InitialSpawnDelay: { ...seconds, label: 'The first one after', hint: 'After the start of the round.' },
	MaxCountSimultaneously: { label: 'At the same time', kind: 'int', min: 1, max: 16 },
	MaxCount: { label: 'In one round', kind: 'int', min: 0, max: 100, special: { value: 0, label: 'Unlimited' } },
	TimeUntilAbandoned: {
		...seconds,
		label: 'Empty it breaks after',
		hint: 'When nobody sits in it and nobody is near it.'
	}
};

const sides = [
	{ value: 0, label: 'Both sides' },
	{ value: 1, label: 'US' },
	{ value: 2, label: 'RU' }
];
const mixedSides = { value: -1, label: 'Not the same everywhere' };

// The vehicle takes the side of the place only with SetTeamOnSpawn.
function sideSetting(row: GameplayRow, places: VehiclePlace[]): VehicleSetting {
	const label = 'Who can take it';
	const sideOf = (state: 'value' | 'stock') => {
		const all = places.map(({ owner }) =>
			stateOf(owner!, 'SetTeamOnSpawn')[state] ? Number(stateOf(owner!, 'Team')[state]) : 0
		);
		return all.every((side) => side === all[0]) ? all[0] : mixedSides.value;
	};
	const value = sideOf('value');
	return {
		label,
		hint: 'While nobody has used it.',
		options: value === mixedSides.value ? [mixedSides, ...sides] : sides,
		special: mixedSides,
		value,
		stock: sideOf('stock'),
		targets: places.flatMap(({ owner, points }) => [
			targetOf(owner!, 'SetTeamOnSpawn'),
			targetOf(owner!, 'Team'),
			...(points || []).map((point) => ({ ...point, field: 'Team' }))
		]),
		edits: () => [],
		commit: (side: number) =>
			editPlaces(row, places, side ? { SetTeamOnSpawn: true, Team: side } : { SetTeamOnSpawn: false }, label)
	};
}

// How the places of a vehicle bring it. A change goes to all of them.
export function placeSettings(row: GameplayRow): VehicleSetting[] {
	const places = placesOf(row).filter(({ owner }) => owner);
	if (!places.length) return [];
	const settings = Object.entries(placeFields).map(
		([field, setting]): VehicleSetting => ({
			...sameSetting(
				places.map(({ owner }) => owner!),
				field,
				setting
			),
			commit: (value) => editPlaces(row, places, { [field]: value }, setting.label)
		})
	);
	const lasts = wrecksOf(row)?.lasts;
	const [back, stays] = settings;
	if (lasts) {
		stays.special = { value: 0, label: `As usual, ${lasts} s` };
		const wreck = Number(stays.value) || lasts;
		back.note = `About ${wreck + Number(back.value)} s after it was destroyed, because its wreck stays ${wreck} s.`;
	}
	return [sideSetting(row, places), ...settings];
}

// The start in the air, the same for all its places.
export function airSettings(model: VehicleModel, row: GameplayRow): VehicleSetting[] {
	const places = placesOf(row);
	if (!places.length || model.kind === 'fixed' || model.kind === 'boat') return [];
	const [{ start }] = places;
	const label = 'Starts in the air';
	const targets = places.map(({ partition, instance }) => ({ partition, instance, field: '@start' }));
	const set = (next: AirStart | undefined, name: string) => setStart(row, places, next, name);
	const settings: VehicleSetting[] = [
		{
			label,
			kind: 'bool',
			hint: 'When the driver gets in. A vehicle without wings, rotor or parachute falls.',
			value: !!start,
			stock: false,
			targets,
			edits: () => [],
			commit: (value) => set(value ? firstStart(model) : undefined, label)
		}
	];
	if (!start) return settings;
	const height = { label: 'Height', unit: 'm', step: 10, min: 5, max: 1000, slider: true };
	const speed = { label: 'Speed', unit: 'km/h', step: 10, min: 0, max: 600, slider: true };
	const shownSpeed = Math.round(start.speed * 3.6);
	return [
		...settings,
		{
			...height,
			value: start.height,
			stock: start.height,
			targets,
			edits: () => [],
			commit: (value) => set({ ...start, height: value }, height.label)
		},
		{
			...speed,
			value: shownSpeed,
			stock: shownSpeed,
			targets,
			edits: () => [],
			commit: (value) => set({ ...start, speed: value / 3.6 }, speed.label)
		}
	];
}

function firstStart({ kind }: VehicleModel): AirStart {
	return { height: 150, speed: kind === 'jet' ? 80 : 0 };
}

function wreckSettings(model: VehicleModel, row: GameplayRow): VehicleSetting[] {
	const wrecks = wrecksOf(row);
	if (!wrecks?.choices.length) return [];
	const { from, choices } = wrecks;
	const label = 'Its wreck';
	return [
		{
			label,
			options: ['Its own', ...choices.map(({ name }) => name)].map((name, value) => ({ value, label: name })),
			value: from ? choices.findIndex((choice) => recordKey(choice) === recordKey(from)) + 1 : 0,
			stock: 0,
			targets: recordsOf(model.records, 'HealthStateData').flatMap(({ owner }) => [
				targetOf(owner, 'SpawnedBangerBlueprint'),
				targetOf(owner, 'CopyDamageToBanger')
			]),
			edits: () => [],
			commit: (value) => setWreck(row, choices[value - 1], label)
		}
	];
}

export function gameSettings(model: VehicleModel, row: GameplayRow): VehicleSetting[] {
	return [
		sameSetting([model.data], 'UseAsTeamSpawner', {
			label: 'The team can spawn on it',
			kind: 'bool',
			hint: 'While one of the team sits in it and a seat is free.'
		}),
		...wreckSettings(model, row),
		sameSetting([model.data], 'HudData.MinimapIcon', { label: 'Icon on the map', options: mapIcons })
	];
}

// Whether the vehicle has another value than what it was made from.
export function isChanged({ value, stock }: VehicleSetting) {
	return value !== stock;
}

export function restoreSetting(document: VehicleDocumentState, { restoreEdits, targets, label }: VehicleSetting) {
	return restoreEdits ? editVehicle(document, restoreEdits, label) : restoreVehicle(document, targets, label);
}

// The keys of the fields that a setting writes.
export function keysOfSetting({ targets }: VehicleSetting) {
	return targets.map(fieldKey);
}
