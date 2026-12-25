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
	choices: GameplayRow[];
}

const wrecks = Vue.observable({ of: {} as Record<string, Wrecks> });

export function wrecksOf(row: RecordRef): Wrecks | undefined {
	return wrecks.of[recordKey(row)];
}

export function refreshWrecks(row: GameplayRow) {
	return readAgain<{ from?: RecordRef; choices: RecordRef[] }>('vehicleWrecks', row, async ({ from, choices }) => {
		const vehicles = (await rowsOf(asList(choices))) as GameplayRow[];
		const driven = vehicles.filter(isDriven);
		driven.sort((a, b) => a.name.localeCompare(b.name));
		Vue.set(wrecks.of, recordKey(row), { from, choices: driven });
	});
}

export function setWreck(row: GameplayRow, from: RecordRef | undefined, name: string) {
	return runOp('Edit ' + name, 'setVehicleWreck', { ...vehicleArgs(row), from: from && recordOfRow(from) }).catch(
		() => undefined
	);
}
