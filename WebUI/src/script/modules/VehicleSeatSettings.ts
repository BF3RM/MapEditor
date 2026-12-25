import { changeFor } from './Gameplay';
import type { GameplayRow, RecordRef } from './Gameplay';
import { currentValue, sameInstance, targetOf, valueAt } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import {
	aheadOf,
	childOf,
	eyeOf,
	fieldSetting,
	placeSetting,
	sameSetting,
	scaledSetting,
	stateOf,
	turnsOf
} from './VehicleFields';
import type { VehicleSetting } from './VehicleFields';
import { recordsOf } from './VehicleModel';
import type { VehicleModel, VehicleRecord, VehicleSeat } from './VehicleModel';
import { changeParts, moveSeat, recordAt, setSeatKind } from './VehicleSeatEdits';
import type { Way } from './VehicleSeatEdits';
import { placeOfSeat } from './VehicleShape';
import { upgradesOf } from './VehicleUpgrades';
import { asList } from './VEXT';

// The settings of a seat that say who sits there, how he sees and where, and how its guns turn.

interface Wire {
	Source: RecordRef;
	Target: RecordRef;
	TargetFieldId: number;
}

// The number of a part that is not in the model.
const noPart = 0xffffffff;

// The input FLIRActive of what the game shows over the view of a tank.
const heatInput = -1110218184;

function wiresOf(blueprint: Owner): Wire[] {
	const field = 'PropertyConnections';
	const change = changeFor(targetOf(blueprint, field));
	if (change) return asList<Wire>(change.value);
	const { length } = valueAt(blueprint.instance, field) as unknown[];
	return Array.from({ length }, (_, i) => ({
		Source: valueAt(blueprint.instance, `${field}[${i}].Source`) as RecordRef,
		Target: valueAt(blueprint.instance, `${field}[${i}].Target`) as RecordRef,
		TargetFieldId: Number(valueAt(blueprint.instance, `${field}[${i}].TargetFieldId`))
	}));
}

// Whether a record has a part in the value of an input, also through gates that join several records.
function isSourceOf(owner: Owner, wires: Wire[], isInput: (wire: Wire) => boolean): boolean {
	return wires
		.filter(isInput)
		.some(
			({ Source }) =>
				sameInstance(Source, owner) ||
				isSourceOf(owner, wires, ({ Target }) => Target.instance === Source.instance)
		);
}

// A setting that an op of the server changes.
function opSetting(setting: Omit<VehicleSetting, 'stock' | 'targets' | 'edits'>): VehicleSetting {
	return { ...setting, stock: setting.value, targets: [], edits: () => [] };
}

export function whoSettings(row: GameplayRow, seat: VehicleSeat): VehicleSetting[] {
	const { owner } = seat.record;
	const settings = [
		// The game always lets bullets hit a player with his own weapon.
		...(seat.isOpen
			? []
			: [fieldSetting({ owner, field: 'IsShielded', label: 'Safe from bullets', kind: 'bool' })]),
		fieldSetting({
			owner,
			field: 'EntryRadius',
			label: 'Gets in from',
			unit: 'm',
			step: 0.5,
			min: 0.5,
			max: 15,
			slider: true,
			hint: 'How near a player must stand.'
		})
	];
	if (seat.index && !seat.guns.length) {
		settings.push(
			opSetting({
				label: 'Uses own weapon',
				kind: 'bool',
				value: seat.isOpen,
				commit: (value) => setSeatKind(row, seat, value)
			})
		);
	}
	return settings;
}

// A copied seat has its turret, but the model shows each part only once.
export function isUnseen(model: VehicleModel, seat: VehicleSeat) {
	const states = recordsOf(model.records, 'HealthStateData').filter((state) => state.seat === seat.index);
	return (
		seat.guns.length > 0 &&
		states.length > 0 &&
		states.every(({ owner }) => currentValue(owner, 'PartIndex') === noPart)
	);
}

// The place in metres from the middle of the vehicle on the ground. The turret, the soldier and the view move together.
export function seatPlaceSettings(model: VehicleModel, row: GameplayRow, seat: VehicleSeat): VehicleSetting[] {
	const place = placeOfSeat(model, seat);
	const setting = (axis: keyof Way, label: string) =>
		opSetting({
			label,
			unit: 'm',
			step: 0.05,
			min: -20,
			max: 20,
			value: Math.round(place[axis] * 1000) / 1000,
			commit: (value) => moveSeat(row, seat, { x: 0, y: 0, z: 0, [axis]: value - place[axis] })
		});
	return [setting('z', 'Seat forward'), setting('y', 'Seat up'), setting('x', 'Seat to the left')];
}

// The upgrade that players need to zoom with this camera.
function upgradeForZoom(row: GameplayRow, camera: RecordRef) {
	const upgrades = upgradesOf(row)?.groups.flatMap((group) => group.upgrades) || [];
	return upgrades.find(
		({ choice, effects }) =>
			choice !== 'always' &&
			effects.some(({ field, target }) => field === 'AlternateViewEnabled' && target.instance === camera.instance)
	);
}

// Whether the view can zoom, and what the zoomed view shows.
export function zoomSwitches(model: VehicleModel, row: GameplayRow, seat: VehicleSeat): VehicleSetting[] {
	const eye = eyeOf(model, seat);
	if (!eye || seat.isOpen) return [];
	const { owner } = eye.record;
	const camera = recordAt(owner);
	const zooms = !!childOf(model, eye.record, 'AlternateView') && !!currentValue(owner, 'AlternateViewEnabled');
	const upgrade = zooms && upgradeForZoom(row, camera);
	const canZoom = opSetting({
		label: upgrade ? 'Everyone can zoom' : 'Can zoom',
		hint: upgrade ? `Now only players who chose the upgrade ${upgrade.name} can zoom.` : undefined,
		kind: 'bool',
		value: zooms && !upgrade,
		commit: (isOn) => changeParts(row, 'Can zoom', 'setZoom', { camera, isOn })
	});
	if (!zooms) return [canZoom];
	const wires = wiresOf(model.blueprint);
	const isThermal = isSourceOf(owner, wires, ({ TargetFieldId }) => TargetFieldId === heatInput);
	return [
		canZoom,
		opSetting({
			label: 'Sees heat when zoomed',
			kind: 'bool',
			value: isThermal,
			commit: (isOn) => changeParts(row, 'Sees heat when zoomed', 'setThermal', { camera, isOn })
		})
	];
}

const share = { unit: '%', step: 5, min: 5, max: 400, slider: true };

// How the turret of a seat turns with the view.
export function turretSettings(model: VehicleModel, row: GameplayRow, seat: VehicleSeat): VehicleSetting[] {
	const eye = eyeOf(model, seat);
	if (!eye) return [];
	const { side, height } = turnsOf(model, eye.record, seat);
	const bodies = [side, height].filter(Boolean) as Owner[];
	if (!bodies.length) return [];
	const force = (owner: Owner) => Number(stateOf(owner, 'ForceModifier').stock);
	const [first] = bodies;
	const settings: VehicleSetting[] = [
		{
			...scaledSetting(first, 'ForceModifier', 100 / force(first), { ...share, label: 'Turn speed' }),
			targets: bodies.map((owner) => targetOf(owner, 'ForceModifier')),
			edits: (next) =>
				bodies.map((owner) => ({ owner, field: 'ForceModifier', value: (next / 100) * force(owner) }))
		},
		{
			...sameSetting(bodies, 'WorldSpaceLockEfficiency', {
				label: 'Keeps its aim when the vehicle turns',
				kind: 'bool'
			}),
			value: Number(stateOf(first, 'WorldSpaceLockEfficiency').value) > 0.5,
			stock: Number(stateOf(first, 'WorldSpaceLockEfficiency').stock) > 0.5,
			edits: (next) => bodies.map((owner) => ({ owner, field: 'WorldSpaceLockEfficiency', value: next ? 1 : 0 }))
		}
	];
	if (!side || !height) return settings;
	const ahead = aheadOf(model, height);
	const body = recordAt(height);
	settings.push(
		opSetting({
			label: 'Lifts over the back of the vehicle',
			kind: 'bool',
			value: !!ahead,
			hint: 'The gun does not look down there, so that it does not hit its own vehicle.',
			commit: (isOn) => changeParts(row, 'Lifts over the back', 'setClear', { body, isOn })
		})
	);
	if (ahead) {
		const down = { label: 'Looks down over the back', unit: '°', step: 1, min: 0, max: 90, slider: true };
		settings.push(sameSetting([height], 'AngularConstraintMax', down));
	}
	return settings;
}

export function exitSettings({ owner }: VehicleRecord): VehicleSetting[] {
	const metres = { unit: 'm', step: 0.1, min: -30, max: 30 };
	return [
		placeSetting(owner, 'z', { ...metres, label: 'Forward' }),
		placeSetting(owner, 'y', { ...metres, label: 'Up' }),
		placeSetting(owner, 'x', { ...metres, label: 'To the left' })
	];
}

// The part above a gun that lets it fire only after the player changed to it.
export function choiceOf(gun: VehicleRecord) {
	return gun.parent?.type === 'StanceFilterComponentData' ? gun.parent : null;
}

// The number key that the player presses for a gun, or 0 when he has it all the time.
export function keyOfGun(gun: VehicleRecord) {
	const choice = choiceOf(gun);
	return choice ? Number(currentValue(choice.owner, 'ValidStances[0]')) + 1 : 0;
}

export function mountSettings(model: VehicleModel, row: GameplayRow, gun: VehicleRecord): VehicleSetting[] {
	const barrels = recordsOf(model.records, 'ChildBarrelComponentData').filter(({ parent }) => parent === gun);
	const args = { gun: recordAt(gun.owner) };
	const settings = [
		opSetting({
			label: 'Barrels',
			kind: 'int',
			min: 1,
			max: 8,
			value: Math.max(barrels.length, 1),
			hint: 'They fire in turn.',
			commit: (count) => changeParts(row, 'Barrels', 'setBarrels', { ...args, count })
		})
	];
	const choice = choiceOf(gun);
	if (choice) {
		const ready = { label: 'Ready after a change', unit: 's', step: 0.1, min: 0, max: 5, slider: true };
		settings.push(sameSetting([choice.owner], 'StanceChangeTime', ready));
	}
	return settings;
}
