import { runOp, vehicleArgs } from './Gameplay';
import type { FieldTarget, GameplayRow, OpReply, RecordRef } from './Gameplay';
import { targetOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { sendMove } from './SeatPoses';
import { openVehiclePage, refreshVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState } from './VehicleDocumentState';
import type { VehicleRecord, VehicleSeat } from './VehicleModel';

// The edits that change which seats, guns and exits a vehicle has. Each is one step of the History.

// Metres along the axes of the vehicle.
export interface Way {
	x: number;
	y: number;
	z: number;
}

// How the player uses a gun that is beside another one.
export type GunUse = 'together' | 'choice';

export function recordAt(owner: Owner): RecordRef {
	const { partition, instance } = targetOf(owner, '');
	return { partition, instance };
}

// Resolves to false when it was refused, which the document shows.
export async function changeParts(row: GameplayRow, name: string, op: string, args: Record<string, unknown>) {
	try {
		const all = { ...vehicleArgs(row), scope: 'vehicle', ...args };
		await runOp<OpReply>(name, op, all, row.path, undefined, (send) => sendMove(row, send));
		return true;
	} catch {
		return false;
	}
}

// Changes the seats and opens one of them, or the list for -1.
async function changeSeats(
	document: VehicleDocumentState,
	name: string,
	op: string,
	args: Record<string, unknown>,
	open: () => number
) {
	if (!(await changeParts(document.asset.row, name, op, args))) return;
	await refreshVehicle(document);
	openVehiclePage(document, 'seats', open());
}

function seatArgs(seat: VehicleSeat) {
	return { seat: recordAt(seat.record.owner) };
}

export function duplicateSeat(document: VehicleDocumentState, seat: VehicleSeat) {
	return changeSeats(
		document,
		'Duplicate ' + seat.name,
		'addSeat',
		seatArgs(seat),
		() => document.model!.seats.length - 1
	);
}

export function removeSeat(document: VehicleDocumentState, seat: VehicleSeat) {
	return changeSeats(document, 'Remove ' + seat.name, 'removeSeat', seatArgs(seat), () => -1);
}

// Gives a seat the key of the one before it or after it.
export function shiftSeat(document: VehicleDocumentState, seat: VehicleSeat, by: 1 | -1) {
	const seats = document.model!.seats.filter((item) => item !== seat);
	const index = seat.index + by;
	seats.splice(index, 0, seat);
	const args = { seats: seats.map(({ record }) => recordAt(record.owner)) };
	return changeSeats(document, 'Order of the seats', 'orderSeats', args, () => index);
}

export function nameSeat(row: GameplayRow, seat: VehicleSeat, name: string) {
	return changeParts(row, 'Name of a seat', 'nameSeat', { ...seatArgs(seat), name });
}

// turn is in degrees to the left, for a seat with a gun.
export function moveSeat(row: GameplayRow, seat: VehicleSeat, by: Way, turn = 0) {
	return changeParts(row, (turn ? 'Turn ' : 'Move ') + seat.name, 'moveSeat', { ...seatArgs(seat), by, turn });
}

// Puts a seat with an own pose back to its original place. targets are the places of the seat and its views that changed.
export function restoreSeat(row: GameplayRow, seat: VehicleSeat, targets: FieldTarget[]) {
	return changeParts(row, 'Restore Place', 'restoreSeat', { ...seatArgs(seat), targets });
}

export function setSeatKind(row: GameplayRow, seat: VehicleSeat, ownWeapon: boolean) {
	return changeParts(row, 'Uses own weapon', 'setSeatKind', { ...seatArgs(seat), ownWeapon });
}

export function replaceGun(row: GameplayRow, gun: VehicleRecord, from: VehicleRecord) {
	const args = { gun: recordAt(gun.owner), from: recordAt(from.owner) };
	return changeParts(row, 'Another gun', 'setGun', args);
}

export function addGun(row: GameplayRow, seat: VehicleSeat, from: VehicleRecord, use: GunUse) {
	const [gun] = seat.guns;
	const beside = gun ? { gun: recordAt(gun.owner) } : seatArgs(seat);
	const args = { ...beside, from: recordAt(from.owner), isChoice: use === 'choice' };
	return changeParts(row, 'Add a gun', 'addGun', args);
}

export function removeGun(row: GameplayRow, gun: VehicleRecord) {
	return changeParts(row, 'Remove a gun', 'removeGun', { gun: recordAt(gun.owner) });
}

// At the left side of the vehicle, open for the author to move.
export async function addExit(document: VehicleDocumentState) {
	const transform = {
		left: { x: 1, y: 0, z: 0 },
		up: { x: 0, y: 1, z: 0 },
		forward: { x: 0, y: 0, z: 1 },
		trans: { x: 2.5, y: 0.5, z: 0 }
	};
	const args = { ...vehicleArgs(document.asset.row), scope: 'vehicle', transform };
	try {
		const { exit } = await runOp<OpReply & { exit: RecordRef }>('Add a place to get out', 'addExit', args);
		await refreshVehicle(document);
		document.exit = exit.instance.toLowerCase();
	} catch {
		// The document shows the refusal.
	}
}

export function removeExit(row: GameplayRow, exit: VehicleRecord) {
	return changeParts(row, 'Remove a place to get out', 'removeExit', { exit: recordAt(exit.owner) });
}
