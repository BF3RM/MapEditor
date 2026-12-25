import Vue from 'vue';
import { gameplay, onGameplayPush, recordKey, request, runOp, vehicleArgs } from './Gameplay';
import type { FieldTarget, GameplayRow, OpReply } from './Gameplay';
import { formatSetting } from './Settings';
import type { Setting } from './Settings';
import { errorText } from './Utils';
import { changeParts } from './VehicleSeatEdits';
import { asList } from './VEXT';

// What the vehicle reaches, in the units of the player. The server finds the values of the game for it.

// toSpeed of a vehicle that does not get that fast.
const never = -1;

export interface HandlingValue {
	id: string;
	value: number;
	stock: number;
	min?: number;
	max?: number;
	// What the last test drive reached, when it differs from value.
	measured?: number;
	// The speed that toSpeed and brakes are about, in km/h.
	speed?: number;
	// The fields that it writes.
	targets?: FieldTarget[];
}

export interface HandlingLike {
	name: string;
	values: Record<string, number>;
}

// Two wheels beside each other, or one alone.
export interface WheelPair {
	wheels: Pick<FieldTarget, 'partition' | 'instance'>[];
	// Metres in front of the middle of the vehicle.
	forward: number;
	steers: boolean;
	drives: boolean;
	// The model has a picture of them.
	isDrawn: boolean;
}

// A way of moving that the author switches on and off.
export interface HandlingSwitch {
	value: boolean;
	stock: boolean;
	// What it changed.
	targets?: FieldTarget[];
}

export interface Handling {
	settings: HandlingValue[];
	// The numbers belong to this vehicle. After a change of the weight or the wheels only a test drive knows them.
	isExact: boolean;
	// A test drive ran after the last change.
	isMeasured: boolean;
	// What "Make it fit" can do. half and back: the last time did not help, so it takes back half or all of it.
	fit?: 'possible' | 'half' | 'back' | 'closest';
	like: HandlingLike[];
	// Not for one that cannot move.
	hovers?: HandlingSwitch;
	// Only for a vehicle on land.
	swims?: HandlingSwitch;
	// The seconds without damage after the start. Only for a jet, and the same for all jets.
	protection?: { value: number; stock: number; target: FieldTarget };
	// From the front to the rear. Empty without wheels.
	wheels: WheelPair[];
	// The speed in km/h at each second from standstill at full throttle, of this vehicle and of the original.
	points: [number, number][];
	stockPoints: [number, number][];
}

// A number that the vehicle cannot have, and the closest one that it can.
interface MissedWish {
	id: string;
	wish: number;
	value: number;
}

export const handling = Vue.observable({
	// By the key of the vehicle. Frozen, so Vue does not observe them.
	of: {} as Record<string, Handling>,
	errors: {} as Record<string, string>,
	// What the last change of each vehicle could not reach.
	missed: {} as Record<string, MissedWish[]>,
	// The test drive that runs.
	drive: null as { vehicle: string; step: string; share: number } | null,
	driveError: '',
	// The vehicle that "Make it fit" drives.
	fits: '',
	// The vehicle that the error is about.
	failed: ''
});

type HandlingSetting = Setting & { isMain?: boolean };

const slider = { slider: true, step: 1 };

const settings: Record<string, HandlingSetting> = {
	topSpeed: { ...slider, label: 'Top speed', unit: 'km/h', isMain: true },
	boostSpeed: {
		...slider,
		label: 'With boost',
		unit: 'km/h',
		isMain: true,
		hint: 'Top speed while the driver holds Shift.'
	},
	toSpeed: {
		...slider,
		label: 'Time to',
		unit: 's',
		step: 0.1,
		isMain: true,
		special: { value: never, label: 'Never' },
		hint: 'Sets how strong the engine is.'
	},
	brakes: { ...slider, label: 'Brakes from', unit: 'm', step: 0.5, hint: 'Changes the grip of the wheels.' },
	turning: {
		...slider,
		label: 'Turning circle',
		unit: 'm',
		step: 0.5,
		isMain: true,
		hint: 'With full steering, at 30 km/h on land and at full throttle on water.'
	},
	spin: { ...slider, label: 'Turns on the spot', unit: '°/s', isMain: true, hint: 'With A or D, standing still.' },
	climb: { ...slider, label: 'Climbs', unit: 'm/s', isMain: true, hint: 'At full lift.' },
	yawRate: {
		...slider,
		label: 'Turns',
		unit: '°/s',
		isMain: true,
		hint: 'With A or D, in place. 360 is once around in a second.'
	},
	pitchRate: { ...slider, label: 'Pulls up', unit: '°/s', isMain: true, hint: 'At 300 km/h.' },
	ease: {
		...slider,
		label: 'Follows the keys in',
		unit: 's',
		step: 0.1,
		isMain: true,
		hint: 'After this time it has two thirds of its speed, and after the same time without a key it has lost two thirds.'
	},
	lean: { ...slider, label: 'Leans forward', unit: '°', hint: 'At top speed.' },
	sinks: { ...slider, label: 'Sinks without a driver', unit: 'm/s', step: 0.1 }
};

export function handlingSetting({ id, min, max, speed }: HandlingValue): HandlingSetting | null {
	const setting = settings[id];
	if (!setting) return null;
	return { ...setting, min, max, label: speed ? `${setting.label} ${speed} km/h` : setting.label };
}

export function roundHandling(value: number) {
	return Math.round(value * 10) / 10;
}

export function isHandlingChanged({ value, stock }: HandlingValue) {
	return roundHandling(value) !== roundHandling(stock);
}

// Whether the last test drive reached something else.
export function isMissed({ value, measured }: HandlingValue) {
	return measured !== undefined && roundHandling(measured) !== roundHandling(value);
}

// The wish that the shown value is the closest one to.
export function missedOf(row: GameplayRow, { id, value }: HandlingValue) {
	return handling.missed[recordKey(row)]?.find(
		(missed) => missed.id === id && roundHandling(missed.value) === roundHandling(value)
	);
}

// A value of a setting with its unit.
export function handlingText(item: HandlingValue, value: number) {
	const setting = handlingSetting(item)!;
	const text = formatSetting(setting, roundHandling(value));
	return value === setting.special?.value ? text : text + ' ' + setting.unit;
}

export function handlingOf(row: GameplayRow): Handling | undefined {
	return handling.of[recordKey(row)];
}

// The changes that the numbers of each vehicle were read with.
const readWith: Record<string, typeof gameplay.changes> = {};
const rows: Record<string, GameplayRow> = {};

// Reads the numbers again after an edit. Every view of a vehicle asks for it.
export async function refreshHandling(row: GameplayRow) {
	const key = recordKey(row);
	const { changes } = gameplay;
	if (readWith[key] === changes) return;
	readWith[key] = changes;
	rows[key] = row;
	try {
		const reply = await request<Handling>('handling', vehicleArgs(row));
		if (readWith[key] !== changes) return;
		const read: Handling = {
			isExact: reply.isExact,
			isMeasured: reply.isMeasured,
			fit: reply.fit,
			like: asList(reply.like),
			hovers: reply.hovers,
			swims: reply.swims,
			protection: reply.protection,
			wheels: asList<WheelPair>(reply.wheels).map((pair) => ({ ...pair, wheels: asList(pair.wheels) })),
			settings: asList<HandlingValue>(reply.settings).map((item) => ({ ...item, value: item.value ?? never })),
			points: asList(reply.points),
			stockPoints: asList(reply.stockPoints)
		};
		Vue.set(handling.of, key, Object.freeze(read));
		Vue.delete(handling.errors, key);
	} catch (error) {
		if (readWith[key] !== changes) return;
		Vue.set(handling.errors, key, errorText(error));
		// The next refresh tries again.
		delete readWith[key];
	}
}

// One step of the History. Resolves to false when it is refused, which the document shows.
function handle(row: GameplayRow, args: Record<string, unknown>, name: string) {
	return runOp<OpReply & { missed?: MissedWish[] }>('Edit ' + name, 'handle', { ...vehicleArgs(row), ...args }).then(
		({ missed }) => {
			Vue.set(handling.missed, recordKey(row), asList(missed));
			return true;
		},
		() => false
	);
}

// Sets one or more numbers. false goes back to the original.
export function setHandling(row: GameplayRow, values: Record<string, number | false>, name: string) {
	return handle(row, { values }, name);
}

// Takes the wheels, rotor or wings away and lets the vehicle hover, or gives them back.
export function setHovering(row: GameplayRow, isOn: boolean) {
	return changeParts(row, 'Edit hovering', 'hover', { isOn });
}

export function setSwimming(row: GameplayRow, isOn: boolean) {
	return changeParts(row, 'Edit swimming', 'swim', { isOn });
}

// All jets use this record, so it changes for each of them.
export function setProtection({ kind, path }: GameplayRow, target: FieldTarget, value: number) {
	return runOp('Edit the protection of jets', 'edit', { kind, path, ...target, value }).catch(() => undefined);
}

// Puts two more wheels behind the last ones.
export function addWheels(row: GameplayRow) {
	return changeParts(row, 'Add a pair of wheels', 'addWheels', {});
}

export function removeWheels(row: GameplayRow, { wheels }: WheelPair) {
	return changeParts(row, 'Remove a pair of wheels', 'removeWheels', { wheels });
}

export function setWheels(
	row: GameplayRow,
	{ wheels }: WheelPair,
	change: Partial<Pick<WheelPair, 'forward' | 'steers' | 'drives'>>
) {
	return changeParts(row, 'Edit a pair of wheels', 'setWheels', { wheels, ...change });
}

// Changes the engine and the wheels so that a test drive reaches the numbers of the author, and drives again.
export async function correctHandling(row: GameplayRow) {
	// It has been driven like this before.
	const isBack = handlingOf(row)?.fit === 'back';
	if (!(await handle(row, { correct: true }, 'handling to fit the test drive')) || isBack) return;
	await startTestDrive(row);
	handling.fits = recordKey(row);
}

export async function startTestDrive(row: GameplayRow) {
	handling.driveError = '';
	handling.fits = '';
	handling.drive = { vehicle: recordKey(row), step: '', share: 0 };
	try {
		await request('testDrive', vehicleArgs(row));
	} catch (error) {
		handling.drive = null;
		handling.driveError = errorText(error);
		handling.failed = recordKey(row);
	}
}

export function stopTestDrive() {
	return request('stopTestDrive', { kind: 'vehicle' });
}

onGameplayPush('testDrive', async ({ vehicle, step, share, done, error }) => {
	const key = recordKey(vehicle);
	handling.drive = done ? null : { vehicle: key, step, share };
	handling.driveError = error || '';
	handling.failed = error ? key : '';
	if (!done || !rows[key]) return;
	delete readWith[key];
	await refreshHandling(rows[key]);
	if (handling.fits !== key) return;
	handling.fits = '';
	if (['half', 'back'].includes(handling.of[key]?.fit ?? '')) correctHandling(rows[key]);
});
