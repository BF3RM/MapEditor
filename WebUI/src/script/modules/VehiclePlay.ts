import Vue from 'vue';
import { recordOfRow } from './Gameplay';
import { errorText } from './Utils';
import { on } from './VEXT';
import type { VehicleDocumentState } from './VehicleDocumentState';
import type { WeaponPlayState } from './WeaponPlay';

// The author drives the vehicle of a document in the level (ext/Client/VehiclePlay.lua).

export interface VehiclePlayInfo {
	seat: number;
	// 0 while the vehicle is destroyed.
	seats: number;
	// The author sits in the original beside it.
	original: boolean;
	// The time scale.
	slow: number;
	health: number;
	hit?: { before: number; after: number; state: 'ok' | 'burns' | 'wreck' };
}

export const vehiclePlay = Vue.observable({
	state: 'off' as WeaponPlayState,
	document: null as VehicleDocumentState | null,
	info: null as VehiclePlayInfo | null,
	busy: false,
	// Why a key did nothing, for a moment.
	refusal: '',
	error: '',
	// The document that the error is about.
	failed: null as VehicleDocumentState | null
});

on('VehiclePlayState', (state: WeaponPlayState) => {
	vehiclePlay.state = state;
	if (state === 'off') vehiclePlay.info = null;
});
on('VehiclePlayInfo', (info: VehiclePlayInfo) => (vehiclePlay.info = info));

const refusalTime = 4000;
let refusalTimer = 0;

on('VehiclePlayRefusal', (refusal: string) => {
	vehiclePlay.refusal = refusal;
	window.clearTimeout(refusalTimer);
	refusalTimer = window.setTimeout(() => (vehiclePlay.refusal = ''), refusalTime);
});

export function isDriving(document: VehicleDocumentState) {
	return vehiclePlay.state !== 'off' && vehiclePlay.document === document;
}

export async function sendVehiclePlay(op: string, args: Record<string, unknown> = {}) {
	vehiclePlay.busy = true;
	vehiclePlay.error = '';
	try {
		await window.vext.request('VehiclePlay', { op, ...args });
	} catch (error) {
		vehiclePlay.error = errorText(error);
		vehiclePlay.failed = vehiclePlay.document;
	} finally {
		vehiclePlay.busy = false;
	}
}

// Starts Play with this vehicle, or returns to the game.
export async function playVehicle(document: VehicleDocumentState) {
	if (vehiclePlay.busy || vehiclePlay.state === 'starting') return;
	if (isDriving(document)) return sendVehiclePlay('resume');
	if (vehiclePlay.state !== 'off') await stopVehiclePlay();
	vehiclePlay.document = document;
	await sendVehiclePlay('start', { vehicle: recordOfRow(document.asset.row), upgrades: document.upgrades });
}

export function stopVehiclePlay() {
	return sendVehiclePlay('stop');
}
