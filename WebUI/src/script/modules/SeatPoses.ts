import Vue from 'vue';
import type { LinearTransform } from '@/script/types/primitives/LinearTransform';
import type { Vec3 } from '@/script/types/primitives/Vec3';
import { addToHistory, itemArgs, onGameplayPush, readAgain, recordKey, request, runOp, vehicleArgs } from './Gameplay';
import type { GameplayRow, RecordRef } from './Gameplay';
import { asList } from './VEXT';

// How the soldiers sit in a vehicle.

export interface SeatPose {
	seat: RecordRef;
	// What carries the soldier: the vehicle or his turret.
	above: LinearTransform;
	// The place of his hips there.
	sit: Vec3;
	// His own pose from Blender (ext/Server/SeatPoses.lua).
	pose?: { third: { name: string; frames: number } };
	// Why he sits in the pose of the game all the same.
	problem?: string;
}

export const seatPoses = Vue.observable({
	// By the key of the seat.
	of: {} as Record<string, SeatPose>,
	// Why the last pose for a seat was not used.
	errors: {} as Record<string, string>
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

onGameplayPush('seatPose', (result) => {
	const key = recordKey(result.seat);
	if (result.error) {
		Vue.set(seatPoses.errors, key, result.error);
		return;
	}
	Vue.delete(seatPoses.errors, key);
	addToHistory('Change the pose in a seat', result);
});
