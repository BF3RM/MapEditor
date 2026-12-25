import Vue from 'vue';
import type { LinearTransform } from '@/script/types/primitives/LinearTransform';
import type { Vec3 } from '@/script/types/primitives/Vec3';
import {
	addToHistory,
	gameplay,
	itemArgs,
	joinSteps,
	onGameplayPush,
	readAgain,
	recordKey,
	request,
	runOp,
	showRefusal,
	vehicleArgs
} from './Gameplay';
import type { GameplayRow, OpReply, RecordRef } from './Gameplay';
import { errorText } from './Utils';
import { asList } from './VEXT';

// How the soldiers sit in a vehicle.

export interface SeatPose {
	seat: RecordRef;
	// What carries the soldier: the vehicle or his turret.
	above: LinearTransform;
	// The place of his hips there.
	sit: Vec3;
	// His own pose from Blender, or one that another seat of the game has (ext/Server/SeatPoses.lua).
	pose?: { third: { name: string; frames: number; isGame?: boolean } };
	// Where he is without his pose, and what plays there.
	stand: LinearTransform;
	clip?: { asset: number; time: number; moves: boolean; build: string };
	// He holds his own weapon.
	isOpen: boolean;
	// He turns with a turret.
	isCarried: boolean;
	// Other players see him.
	isSeen: boolean;
	// Why he sits in the pose of the game all the same.
	problem?: string;
}

// For closed and for open seats.
interface ByKind<T> {
	closed: T;
	open: T;
}

interface GameSeat {
	vehicle: { name: string };
	seat: string;
}

export const seatPoses = Vue.observable({
	// By the key of the seat.
	of: {} as Record<string, SeatPose>,
	// Why the last pose for a seat was not used.
	errors: {} as Record<string, string>,
	// The pose of the game that the server makes for a seat now.
	making: {} as Record<string, string>,
	// The names of the game's poses in the level.
	game: { closed: [], open: [] } as ByKind<string[]>,
	// A seat of the game that has the pose, by the name of the pose.
	gameSeats: { closed: {}, open: {} } as ByKind<Record<string, GameSeat>>
});

export function seatPoseOf(seat: RecordRef): SeatPose | undefined {
	return seatPoses.of[recordKey(seat)];
}

function receive({ seats }: { seats: SeatPose[] }) {
	asList<SeatPose>(seats).forEach((pose) => Vue.set(seatPoses.of, recordKey(pose.seat), Object.freeze(pose)));
}

// The vehicles that were read. Several can be open.
const known = new Map<string, GameplayRow>();

export function refreshSeatPoses(row: GameplayRow) {
	known.set(recordKey(row), row);
	return readAgain('seatPoses', row, receive);
}

// A pose is in use only after the server gave it a number, which is no edit.
onGameplayPush('seatPoses', () => {
	known.forEach((row, key) =>
		request('seatPoses', vehicleArgs(row)).then(receive, () => {
			// The project does not have it any more.
			known.delete(key);
		})
	);
});

export function removeSeatPose(row: GameplayRow, seat: RecordRef) {
	Vue.delete(seatPoses.errors, recordKey(seat));
	return runOp('Use the pose of the game', 'setSeatPose', { ...itemArgs(row), seat }).catch(() => undefined);
}

export function readGamePoses() {
	request<ByKind<Record<string, GameSeat>>>('gamePoses')
		.then((seats) => (seatPoses.gameSeats = seats))
		.catch(() => undefined);
}

onGameplayPush('gamePoses', ({ closed, open }) => {
	seatPoses.game = { closed: asList<string>(closed), open: asList<string>(open) };
});

export function useGamePose(row: GameplayRow, seat: RecordRef, name: string) {
	const key = recordKey(seat);
	Vue.delete(seatPoses.errors, key);
	Vue.set(seatPoses.making, key, name);
	request('useGamePose', { ...vehicleArgs(row), seat, name }).catch((error) => {
		Vue.delete(seatPoses.making, key);
		Vue.set(seatPoses.errors, key, errorText(error));
	});
}

interface MoveReply extends OpReply {
	// A push brings more steps.
	isBuilding?: boolean;
}

// Takes the push that ends the running move of a seat.
let endMove: ((result: OpReply & { error?: string }) => void) | null = null;

// Sends an edit that can move a seat. When its soldier has an own pose, the server builds it again for the new place, and
// the steps of that come with a push. Edits go one at a time, so the push belongs to the last one.
export async function sendMove(row: GameplayRow, send: () => Promise<MoveReply>): Promise<MoveReply> {
	const pushed = new Promise<OpReply & { error?: string }>((resolve) => (endMove = resolve));
	const reply = await send();
	if (!reply.isBuilding) return reply;

	gameplay.busy++;
	const result = await pushed.finally(() => gameplay.busy--);
	if (!result.error) return { ...reply, steps: joinSteps(reply, result).steps };
	if (!asList(reply.steps).length) throw new Error(result.error);
	showRefusal(result.error, row.path);
	return reply;
}

onGameplayPush('seatPose', (result) => {
	if (result.isMove) {
		endMove?.(result);
		return;
	}
	const key = recordKey(result.seat);
	Vue.delete(seatPoses.making, key);
	if (result.error) {
		Vue.set(seatPoses.errors, key, result.error);
		return;
	}
	Vue.delete(seatPoses.errors, key);
	addToHistory('Change the pose in a seat', result);
});
