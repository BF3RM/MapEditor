import { asList } from './VEXT';
import { changeFor, gameplay, request, vehicleArgs } from './Gameplay';
import type { GameplayAsset, GameplayRow, RecordRef } from './Gameplay';
import {
	currentValue,
	guidOf,
	listLength,
	readRecord,
	referenceAt,
	sameInstance,
	targetOf,
	valueAt
} from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import type { VehiclePageId } from './VehicleDocumentState';

// The records of a vehicle, as the document and its Details read them.

export interface VehicleRecord {
	owner: Owner;
	type: string;
	parent: VehicleRecord | null;
	// Where the parent holds it, such as Components[3].
	field: string;
	// Other vehicles use the record too.
	isShared: boolean;
	// What it is a copy of.
	source?: RecordRef;
	// The index of the seat that it belongs to, or -1.
	seat: number;
}

export interface VehicleSeat {
	// The position in the order of the keys F1, F2 and so on, from 0.
	index: number;
	name: string;
	record: VehicleRecord;
	// Soldiers use their own weapon here.
	isOpen: boolean;
	// Only there with an upgrade that the player chose.
	needsUpgrade: boolean;
	// Guns without an upgrade first.
	guns: VehicleRecord[];
	cameras: VehicleRecord[];
	// The parts that turn with the view of this seat, the outer one first.
	turrets: VehicleRecord[];
}

export type VehicleKind = 'wheels' | 'tracks' | 'rotor' | 'jet' | 'boat' | 'hover' | 'fixed';

export interface VehicleModel {
	blueprint: Owner;
	data: Owner;
	records: VehicleRecord[];
	seats: VehicleSeat[];
	kind: VehicleKind;
	// The parts that the game counts, and how many it allows.
	count: number;
	limit: number;
}

export const kindNames: Record<VehicleKind, string> = {
	wheels: 'Drives on wheels',
	tracks: 'Drives on tracks',
	rotor: 'Flies with a rotor',
	jet: 'Flies with wings',
	boat: 'Goes on water',
	hover: 'Hovers',
	fixed: 'Stands still'
};

// The classes of vehicles that a player drives or sits in, by their icon on the map. A drone, a robot, a mortar and a
// radio beacon are vehicles for the game too, but a soldier brings them.
const classes: Record<string, { value: number; label: string }> = {
	Car: { value: 51, label: 'Car' },
	Jeep: { value: 52, label: 'Jeep' },
	ATV: { value: 156, label: 'Quad bike' },
	DirtBike: { value: 169, label: 'Motorbike' },
	Tank: { value: 55, label: 'Tank' },
	TankIFV: { value: 56, label: 'Infantry fighting vehicle' },
	TankAA: { value: 58, label: 'Anti-air vehicle' },
	TankLC: { value: 134, label: 'Landing vehicle' },
	TankArty: { value: 57, label: 'Rocket artillery' },
	TankDestroyer: { value: 154, label: 'Tank destroyer' },
	HeliAttack: { value: 53, label: 'Attack helicopter' },
	HeliScout: { value: 54, label: 'Scout helicopter' },
	HeliTrans: { value: 135, label: 'Transport helicopter' },
	Jet: { value: 60, label: 'Jet' },
	JetBomber: { value: 61, label: 'Attack jet' },
	Gunship: { value: 155, label: 'Gunship' },
	Boat: { value: 50, label: 'Boat' },
	StaticAA: { value: 137, label: 'Fixed anti-air gun' },
	StaticAT: { value: 136, label: 'Fixed anti-tank launcher' }
};

// The icons as values of UIHudIcon.
export const mapIcons = Object.values(classes);

export function className(row: Pick<GameplayRow, 'category'>) {
	return classes[row.category || '']?.label || '';
}

// Not something that a soldier brings.
export function isDriven(row: Pick<GameplayRow, 'category'>) {
	return !!className(row);
}

interface RecordReply extends RecordRef {
	type: string;
	// Counted from 1.
	parent?: number;
	field: string;
	isShared: boolean;
	isExcluded: boolean;
	// What it is a copy of.
	source?: RecordRef;
}

interface VehicleReply {
	kind: VehicleKind;
	count: number;
	limit: number;
	records: RecordReply[];
}

// The inputs of EntryInputActionEnum that turn a steering wheel and a gun: yaw, pitch and roll.
const steers = [4, 5, 6];

const seatTypes = ['PlayerEntryComponentData', 'SoldierEntryComponentData'];

// Whether a record is only there with an upgrade that the player chose. Some are only there without one.
export function hasUpgrade(record: VehicleRecord) {
	for (let parent = record.parent; parent; parent = parent.parent) {
		const isInverted = () => !!valueAt(parent!.owner.instance, 'InvertUnlockTest');
		if (parent.type === 'UnlockComponentData' && !isInverted()) return true;
	}
	return false;
}

function componentsOf(records: VehicleRecord[], parent: VehicleRecord) {
	return records.filter((record) => record.parent === parent && /^Components\[/i.test(record.field));
}

// Between the vehicle and a part that a player opens with a key. Guns and steering wheels can have the
// same parts.
function isHinge(records: VehicleRecord[], record: VehicleRecord) {
	if (record.type !== 'ChildComponentData' || listLength(record.owner, 'HealthStates')) return false;
	// A part that jumps back has its picture in a part below it.
	if (changeFor(targetOf(record.owner, 'HealthStates'))) return false;
	const parts = componentsOf(records, record);
	const body = records.find(({ parent, type }) => parent === record && type === 'ChildRotationBodyData');
	const opens = body && !steers.includes(Number(currentValue(body.owner, 'RotationInput')));
	return !!opens && parts.length === 1 && parts[0].type === 'PartComponentData';
}

// Whether the author added it to the vehicle, alone or in a part that holds it.
export function isAdded({ parent, field, owner, source }: VehicleRecord): boolean {
	if (!parent) return false;
	const list = /^Components\[/i.test(field) && changeFor(targetOf(parent.owner, 'Components'));
	if (list) {
		const holds = (parts: unknown, id?: string) =>
			asList<RecordRef>(parts).some(({ instance }) => instance.toLowerCase() === id?.toLowerCase());
		// A copy in the place of a shared part is not new.
		const isExchanged = holds(list.stock, source?.instance) && !holds(list.value, source?.instance);
		if (!holds(list.stock, guidOf(owner)) && !isExchanged) return true;
	}
	return isAdded(parent);
}

function orderOf(record: VehicleRecord) {
	return Number(currentValue(record.owner, 'EntryOrderNumber')) || 0;
}

// A seat has the parts beside it and all below them, until another seat below takes over.
function readSeats(records: VehicleRecord[], top: VehicleRecord, kind: VehicleKind): VehicleSeat[] {
	const seats: VehicleSeat[] = [];

	function walk(parent: VehicleRecord, seat: VehicleSeat | null) {
		const children = componentsOf(records, parent);
		for (const record of children.filter((child) => seatTypes.includes(child.type))) {
			seat = {
				index: 0,
				name: '',
				record,
				isOpen: record.type === 'SoldierEntryComponentData',
				needsUpgrade: hasUpgrade(record),
				guns: [],
				cameras: [],
				turrets: []
			};
			seats.push(seat);
		}
		for (const child of children) {
			if (child.type === 'WeaponComponentData') seat?.guns.push(child);
			else if (child.type === 'CameraComponentData') seat?.cameras.push(child);
			else if (child.type === 'ChildComponentData' && !isHinge(records, child)) seat?.turrets.push(child);
			walk(child, seat);
		}
	}

	walk(top, null);
	const upgrades = (record: VehicleRecord) => (hasUpgrade(record) ? 1 : 0);
	seats.sort((a, b) => orderOf(a.record) - orderOf(b.record));
	seats.forEach((seat, index) => {
		seat.index = index;
		seat.guns.sort((a, b) => upgrades(a) - upgrades(b));
	});
	nameSeats(seats, kind);
	for (const seat of seats)
		for (const part of [seat.record, ...seat.guns, ...seat.cameras, ...seat.turrets]) part.seat = seat.index;
	// The list has each record after the one that holds it.
	for (const record of records) if (record.seat < 0 && record.parent) record.seat = record.parent.seat;
	return seats;
}

const drives =
	/^(Wheel|TrackWheel|CombustionEngine|JetEngine|PropellerEngine|Rotor|Gearbox|Vehicle|AeroDynamic|Wing|Flap|BoatFloat|MotionDamping|Motorbike|Stabilizer|AntiRollBar|LandingGear)/;

// The page whose More settings have the values of a record, or none.
export function pageOf({ type, seat }: VehicleRecord): VehiclePageId | null {
	if (seat >= 0) return 'seats';
	if (type === 'VehicleEntityData') return 'damage';
	return drives.test(type) && /(Config|Physics|Damping|Logic|Bar|Parameters|Bike|Stabilizer)(Data)?$/.test(type)
		? 'handling'
		: null;
}

export function canFly(kind: VehicleKind) {
	return kind === 'rotor' || kind === 'jet' || kind === 'hover';
}

function nameSeats(seats: VehicleSeat[], kind: VehicleKind) {
	const names = seats.map((seat, i) => {
		if (i === 0) return kind === 'fixed' ? 'Gunner' : canFly(kind) ? 'Pilot' : 'Driver';
		return seat.guns.length ? 'Gunner' : 'Passenger';
	});
	seats.forEach((seat, i) => {
		const before = names.slice(0, i).filter((name) => name === names[i]).length;
		const note = changeFor(targetOf(seat.record.owner, '@seatName'))?.value as { name: string } | undefined;
		seat.name = note?.name || (before ? names[i] + ' ' + (before + 1) : names[i]);
	});
}

export function recordsOf(records: VehicleRecord[], ...types: string[]) {
	return records.filter((record) => types.includes(record.type));
}

export function recordOfModel({ records }: VehicleModel, instance: string) {
	const guid = instance.toLowerCase();
	return records.find(({ owner }) => guidOf(owner) === guid);
}

// The record that a field of another one names.
export function recordAt(model: VehicleModel, owner: Owner | null, field: string): Owner | null {
	const reference = owner && referenceAt(owner, field);
	return model.records.find((record) => sameInstance(reference, record.owner))?.owner || null;
}

export async function readVehicle(asset: GameplayAsset): Promise<VehicleModel> {
	const reply = await request<VehicleReply>('vehicle', vehicleArgs(asset.row));
	const read = await Promise.all(
		asList<RecordReply>(reply.records).map(async (record) => ({ record, owner: await readRecord(record, null) }))
	);
	const isCopy = !!gameplay.sources[asset.row.instance.toLowerCase()];
	const made: (VehicleRecord | null)[] = [];
	for (const { record, owner } of read) {
		const parent = record.parent ? made[record.parent - 1] : null;
		const { type, field, isShared, isExcluded, source } = record;
		const isLeftOut = !owner || isExcluded || (!!record.parent && !parent);
		if (owner) owner.isInherited = isCopy && isShared;
		made.push(isLeftOut ? null : { owner: owner!, type, parent, field, isShared, source, seat: -1 });
	}
	const records = made.filter(Boolean) as VehicleRecord[];
	const blueprint = records.find(({ type }) => type === 'VehicleBlueprint');
	const data = records.find(({ type }) => type === 'VehicleEntityData');
	if (!blueprint || !data) throw new Error("The server didn't send the vehicle.");
	const { kind } = reply;
	return {
		blueprint: blueprint.owner,
		data: data.owner,
		records,
		seats: readSeats(records, data, kind),
		kind,
		count: reply.count,
		limit: reply.limit
	};
}
