import Vue from 'vue';
import { readAgain, recordKey, recordOfRow, runOp, vehicleArgs } from './Gameplay';
import type { GameplayRow, RecordRef } from './Gameplay';
import { isDriven } from './VehicleModel';
import { rowsOf } from './VehiclePlaces';
import { asList } from './VEXT';

// Whose wreck a vehicle leaves.

interface Wrecks {
	// The vehicle whose wreck it has. Without one it has its own.
	from?: RecordRef;
	// Seconds that it stays.
	lasts: number;
	choices: GameplayRow[];
}

type Reply = Omit<Wrecks, 'choices'> & { choices: RecordRef[] };

const wrecks = Vue.observable({ of: {} as Record<string, Wrecks> });

export function wrecksOf(row: RecordRef): Wrecks | undefined {
	return wrecks.of[recordKey(row)];
}

export function refreshWrecks(row: GameplayRow) {
	return readAgain<Reply>('vehicleWrecks', row, async ({ from, lasts, choices }) => {
		const vehicles = (await rowsOf(asList(choices))) as GameplayRow[];
		const driven = vehicles.filter(isDriven);
		driven.sort((a, b) => a.name.localeCompare(b.name));
		Vue.set(wrecks.of, recordKey(row), { from, lasts, choices: driven });
	});
}

export function setWreck(row: GameplayRow, from: RecordRef | undefined, name: string) {
	return runOp('Edit ' + name, 'setVehicleWreck', { ...vehicleArgs(row), from: from && recordOfRow(from) }).catch(
		() => undefined
	);
}
