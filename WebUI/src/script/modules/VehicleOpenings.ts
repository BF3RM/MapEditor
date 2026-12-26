import type { PreviewMarker } from '@/script/components/EditorComponents/EnginePreview';
import { namedParts, ownModel } from '@/script/components/EditorComponents/Vehicle/VehicleModels';
import { changeFor, runOp, vehicleArgs } from './Gameplay';
import type { GameplayRow, OpReply, RecordRef } from './Gameplay';
import { currentValue, guidOf, targetOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { refreshVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState, VehicleEdit } from './VehicleDocumentState';
import { childOf, sameSetting, stateOf } from './VehicleFields';
import type { VehicleSetting } from './VehicleFields';
import { isHinge } from './VehicleModel';
import type { VehicleModel, VehicleRecord, VehicleSeat } from './VehicleModel';
import { changeParts, recordAt } from './VehicleSeatEdits';
import { placeOfPart } from './VehicleShape';

// The parts of a vehicle that a player opens with a key, such as a door or a ramp (ext/Server/VehicleOpenings.lua).

export interface VehiclePart {
	id: string;
	name: string;
	record: VehicleRecord;
	// Nobody sees a part of the game that the own model has no object for.
	isSeen: boolean;
}

export interface Opening extends VehiclePart {
	hinge: VehicleRecord;
	// What turns the hinge.
	body: Owner;
}

// Every door, plate and so on, by the name of its object from Blender or by where it is.
function movingParts(row: GameplayRow, model: VehicleModel): VehiclePart[] {
	const own = ownModel(row);
	if (!own) return [];
	return namedParts(own, model)
		.filter(({ word }) => word === 'Moving Part')
		.flatMap(({ key, label }) => {
			const record = model.records.find(({ owner }) => guidOf(owner) === key);
			const item = own.model?.items.find(({ parts }) => parts.includes(key));
			const name = item?.name || label.replace('Moving Part, ', 'Part, ');
			const isKept = own.parts.some((part) => part.isKept && part.instance.toLowerCase() === key);
			return record ? [{ id: key, name, record, isSeen: !own.model || !!item || isKept }] : [];
		});
}

export function openingsOf(row: GameplayRow, model: VehicleModel): Opening[] {
	return movingParts(row, model).flatMap((part) => {
		const hinge = part.record.parent;
		const body = hinge && isHinge(model.records, hinge) && childOf(model, hinge, 'MovingBody');
		return hinge && body ? [{ ...part, hinge, body: body.owner }] : [];
	});
}

export function fixedParts(row: GameplayRow, model: VehicleModel) {
	return movingParts(row, model).filter(
		({ record, isSeen }) =>
			isSeen && record.type === 'PartComponentData' && !(record.parent && isHinge(model.records, record.parent))
	);
}

// The seat whose player turns what is on this part, or the first one.
function seatAbove(model: VehicleModel, part: VehicleRecord | null | undefined) {
	for (let above = part; above; above = above.parent) {
		const seat = model.seats.find(({ record }) => record.parent === above);
		if (seat) return seat;
	}
	return model.seats[0];
}

// The seat whose player has the part when no other one is chosen.
function usualSeat(model: VehicleModel, { hinge }: Opening) {
	const before = changeFor(targetOf(hinge.owner, '@opening'))?.value as RecordRef | undefined;
	const carrier = model.records.find(({ owner }) => guidOf(owner) === before?.instance.toLowerCase());
	return seatAbove(model, carrier);
}

export function markersOfOpenings({ asset, model, opening }: VehicleDocumentState): PreviewMarker[] {
	const { row } = asset;
	const isChoosing = opening === choosing;
	const parts: VehiclePart[] = isChoosing ? fixedParts(row, model!) : openingsOf(row, model!);
	return parts.map(({ id, name, record }) => ({
		id: 'part ' + id,
		label: name,
		text: isChoosing ? '+' : 'x',
		at: placeOfPart(record),
		isOpen: id === opening
	}));
}

// The value of VehicleDocumentState.opening while the author chooses a part that shall open.
export const choosing = 'choose';

// A click on a part in the picture or in the list.
export async function pickPart(document: VehicleDocumentState, id: string) {
	const part = document.opening === choosing && document.model!.records.find(({ owner }) => guidOf(owner) === id);
	document.opening = part || document.opening !== id ? id : '';
	if (!part) return;
	const { row } = document.asset;
	const name = movingParts(row, document.model!).find((other) => other.id === id)?.name || '';
	const axis = /door/i.test(name) ? likeADoor : likeARamp;
	const args = { ...vehicleArgs(row), scope: 'vehicle', part: recordAt(part.owner), axis };
	try {
		const { part: own } = await runOp<OpReply & { part: RecordRef }>('Let a part open', 'addOpening', args);
		await refreshVehicle(document);
		document.opening = own.instance.toLowerCase();
	} catch {
		// The document shows the refusal.
	}
}

function hingeArgs({ hinge }: Opening) {
	return { hinge: recordAt(hinge.owner) };
}

export function fixPart(row: GameplayRow, opening: Opening) {
	return changeParts(row, 'Fix a part', 'removeOpening', hingeArgs(opening));
}

// Another player opens it, with the same key when he has it.
function giveOpening(row: GameplayRow, model: VehicleModel, opening: Opening, seat: VehicleSeat) {
	const now = Number(currentValue(opening.body, 'RotationInput'));
	const [first, ...others] = keysOf(seat);
	const { value: key } = others.find(({ value }) => value === now) || first;
	const other = seat === usualSeat(model, opening) ? {} : { seat: recordAt(seat.record.owner) };
	const args = { ...hingeArgs(opening), ...other, key };
	return changeParts(row, 'Who opens ' + opening.name, 'moveOpening', args);
}

const likeARamp = 0;
const likeADoor = 1;
const axes = [
	{ value: likeARamp, label: 'Like a ramp' },
	{ value: likeADoor, label: 'Like a door' },
	{ value: 2, label: 'Like a side flap' }
];

// The inputs of EntryInputActionEnum that a seat has free.
const forwardAndBack = 0;
const keys = [
	{ value: 15, label: 'R' },
	{ value: 3, label: 'F' },
	{ value: 33, label: 'Ctrl' }
];
const twoKeys = { value: forwardAndBack, label: 'W and S' };

function keysOf(seat: VehicleSeat) {
	return seat.index ? [...keys, twoKeys] : keys;
}

// The inertia of a hinge, and how strong it is for each 1 of its greatest momentum: it has its speed after 0.2 s.
const inertia = 100;
const strength = 500;

// How far a part opens and how fast. A negative angle opens it to the other side.
function limits(owner: Owner, angle: number, seconds: number, closes: boolean): VehicleEdit[] {
	const momentum = (((Math.abs(angle) * Math.PI) / 180) * inertia) / seconds;
	const values = {
		AngularConstraintMin: Math.min(-angle, 0),
		AngularConstraintMax: Math.max(-angle, 0),
		AngularMomentumThreshold: momentum,
		ForceModifier: Math.sign(angle) * momentum * strength,
		ResetForceModifier: closes ? -momentum * strength : 0
	};
	return Object.entries(values).map(([field, value]) => ({ owner, field, value: value + 0 }));
}

function angleOf(owner: Owner, kind: 'value' | 'stock') {
	const limit = (side: string) => Number(stateOf(owner, 'AngularConstraint' + side)[kind]);
	return -(limit('Min') + limit('Max')) + 0;
}

function secondsOf(owner: Owner, kind: 'value' | 'stock') {
	const speed = Number(stateOf(owner, 'AngularMomentumThreshold')[kind]) / inertia;
	return Math.round(((Math.abs(angleOf(owner, kind)) * Math.PI) / 180 / speed) * 10) / 10;
}

export function howItOpens({ body }: Opening) {
	return Number(currentValue(body, 'ResetForceModifier'))
		? 'It is open while the player holds the key, and closes after.'
		: 'It stays where it is when the player lets go of the key.';
}

export function openingSettings(row: GameplayRow, model: VehicleModel, opening: Opening): VehicleSetting[] {
	const { body } = opening;
	const seat = seatAbove(model, opening.hinge.parent);
	// A soldier with his own weapon has no keys for the vehicle.
	const usual = usualSeat(model, opening);
	const seats = model.seats.filter((item) => item === usual || (!item.guns.length && !item.isOpen));
	const angle = angleOf(body, 'value');
	const seconds = secondsOf(body, 'value');
	const closes = (kind: 'value' | 'stock') => Number(stateOf(body, 'ResetForceModifier')[kind]) !== 0;
	const isTwoWay = Number(stateOf(body, 'RotationInput').value) === forwardAndBack;
	const moves = {
		targets: [
			'AngularConstraintMin',
			'AngularConstraintMax',
			'AngularMomentumThreshold',
			'ForceModifier',
			'ResetForceModifier'
		].map((field) => targetOf(body, field))
	};
	return [
		{
			label: 'Who opens it',
			options: seats.map(({ index, name }) => ({ value: index, label: name })),
			value: seat.index,
			stock: seat.index,
			targets: [],
			edits: () => [],
			commit: (index: number) => giveOpening(row, model, opening, model.seats[index])
		},
		{
			...sameSetting([body], 'RotationInput', { label: 'Key', options: keysOf(seat) }),
			edits: (key: number) => [
				{ owner: body, field: 'RotationInput', value: key },
				...limits(body, angle, seconds, key !== forwardAndBack)
			]
		},
		...(isTwoWay
			? [
					{
						...sameSetting([body], 'ResetForceModifier', {
							label: 'Closes when the key is let go',
							kind: 'bool' as const
						}),
						value: closes('value'),
						stock: closes('stock'),
						edits: (next: boolean) => limits(body, angle, seconds, next)
					}
			  ]
			: []),
		sameSetting([body], 'RotationAxis', { label: 'Opens', options: axes }),
		{
			...{ label: 'Opens by', unit: '°', step: 5, min: -175, max: 175, slider: true, ...moves },
			hint: 'Below 0 it opens to the other side.',
			value: angle,
			stock: angleOf(body, 'stock'),
			edits: (next: number) => limits(body, next || 1, seconds, closes('value'))
		},
		{
			...{ label: 'Opens in', unit: 's', step: 0.1, min: 0.1, max: 20, ...moves },
			value: seconds,
			stock: secondsOf(body, 'stock'),
			edits: (next: number) => limits(body, angle, next, closes('value'))
		}
	];
}
