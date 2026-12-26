import Vue from 'vue';
import type ServerEditCommand from '@/script/commands/ServerEditCommand';
import {
	addToHistory,
	gameplay,
	onGameplayPush,
	recordKey,
	request,
	runOp,
	showError,
	vehicleArgs
} from '@/script/modules/Gameplay';
import type { GameplayRow, OpReply, RecordRef } from '@/script/modules/Gameplay';
import { guidOf } from '@/script/modules/GameplayRecords';
import { errorText } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import { gunName } from '@/script/modules/VehicleGuns';
import type { VehicleModel } from '@/script/modules/VehicleModel';
import type { Vec3 } from '@/script/types/primitives/Vec3';

// The model from Blender that a vehicle has, and which part of the vehicle each of its objects is
// (ext/Server/VehicleReceive.lua).

// A part of the vehicle that an object or a place can be.
interface VehiclePart extends RecordRef {
	// What it is, in the words of Blender, such as Wheel.
	word: string;
	at: number[];
	// It looks as in the game's vehicle under the own model.
	isKept?: boolean;
	// The objects with the purpose Track take the place of this track.
	isOwn?: boolean;
}

export interface ModelItem {
	id: string;
	name: string;
	purpose: string;
	parent?: string;
	// The guids of its parts. Empty when it is not used.
	parts: string[];
	// Where a place for a seat has the soldier, as in SeatPose.
	sit?: Vec3;
	// The author chose the parts here.
	chosen: boolean;
}

export interface OwnModel {
	parts: VehiclePart[];
	// Missing with the model of the game.
	// id is its version, and key is that of the Blender document.
	model?: { name: string; id: string; key: string; items: ModelItem[] };
}

interface Arrival {
	// The key of the vehicle.
	vehicle: string;
	building: boolean;
	// The author chose something on the page and Blender sent nothing.
	isChoice: boolean;
	again: boolean;
	unused: string[];
	errors: string[];
	remarks: string[];
	// Gives the history entry that takes the file back. A function, because Vue would observe the entry itself.
	command: (() => ServerEditCommand<OpReply>) | null;
}

export const vehicleModels = Vue.observable({
	// By the key of the vehicle. Frozen, so Vue does not observe them.
	of: {} as Record<string, OwnModel>,
	errors: {} as Record<string, string>,
	arrival: null as Arrival | null
});

export function ownModel(row: GameplayRow): OwnModel | undefined {
	return vehicleModels.of[recordKey(row)];
}

// The changes that the model of each vehicle was read with.
const readWith: Record<string, typeof gameplay.changes> = {};

// Reads the model again after an edit. Every view of a vehicle asks for it.
export async function refreshModel(row: GameplayRow) {
	const key = recordKey(row);
	const { changes } = gameplay;
	if (readWith[key] === changes) return;
	readWith[key] = changes;
	try {
		const { parts, model } = await request('vehicleModel', vehicleArgs(row));
		if (readWith[key] !== changes) return;
		const items = asList<ModelItem>(model?.items).map((item) => ({ ...item, parts: asList(item.parts) }));
		const read: OwnModel = { parts: asList(parts), model: model && { ...model, items } };
		Vue.set(vehicleModels.of, key, Object.freeze(read));
		Vue.delete(vehicleModels.errors, key);
	} catch (error) {
		if (readWith[key] !== changes) return;
		Vue.set(vehicleModels.errors, key, errorText(error));
		// The next refresh tries again.
		delete readWith[key];
	}
}

function arrived({ vehicle, isChoice }: { vehicle: RecordRef; isChoice?: boolean }): Arrival {
	return {
		vehicle: recordKey(vehicle),
		building: false,
		isChoice: !!isChoice,
		again: false,
		unused: [],
		errors: [],
		remarks: [],
		command: null
	};
}

onGameplayPush('vehicleReceiving', (result) => {
	vehicleModels.arrival = { ...arrived(result), building: true };
});

// The remarks about the model of each vehicle so far. A choice on the page brings the same ones again.
const knownRemarks: Record<string, string[]> = {};

onGameplayPush('vehicleReceived', (result) => {
	if (result.error) {
		vehicleModels.arrival = { ...arrived(result), errors: [result.error] };
		return;
	}
	const key = recordKey(result.vehicle);
	const known = (result.isChoice && knownRemarks[key]) || [];
	const remarks = asList<string>(result.remarks);
	knownRemarks[key] = remarks;
	vehicleModels.arrival = {
		...arrived(result),
		again: !!result.again,
		unused: asList(result.unused),
		remarks: remarks.filter((remark) => !known.includes(remark)),
		command: addToHistory(result.isChoice ? 'Choose parts of the model' : 'Build the vehicle from Blender', result)
	};
});

// Uses an object as these parts. Without parts the editor chooses. The vehicle is built again, which the push
// vehicleReceived ends.
export function chooseParts(row: GameplayRow, item: ModelItem, parts?: string[]) {
	return request('chooseVehiclePart', { ...vehicleArgs(row), item: item.id, parts }).catch((error) =>
		showError(error, row.path)
	);
}

// Shows these parts as in the game's vehicle, and no others. The push vehicleReceived ends it too.
export function keepParts(row: GameplayRow, parts: string[]) {
	return request('keepVehicleParts', { ...vehicleArgs(row), parts }).catch((error) => showError(error, row.path));
}

export function removeModel(row: GameplayRow) {
	return runOp('Use the original model', 'removeVehicleModel', vehicleArgs(row)).catch(() => undefined);
}

export interface NamedPart {
	key: string;
	word: string;
	label: string;
}

const isBeside = 0.15;

// Names each part by what it is, whose seat it belongs to or where it is: Wheel, front left.
export function namedParts({ parts }: OwnModel, model: VehicleModel): NamedPart[] {
	const named = parts.map((part) => {
		const same = parts.filter(({ word }) => word === part.word);
		const key = part.instance.toLowerCase();
		const record = model.records.find(({ owner }) => guidOf(owner) === key);
		const seat = model.seats[record?.seat ?? -1];
		let where = '';
		if (part.word === 'Seat') where = seat?.name || '';
		else if (part.word === 'Muzzle' && seat) where = `${seat.name}, ${gunName(model, record!.owner)}`;
		else if (['Camera', 'Turret', 'Barrel', 'Exit'].includes(part.word) && seat) where = seat.name;
		else if (same.length > 1) {
			const [x, , z] = part.at;
			const lengths = same.map(({ at }) => at[2]);
			const [back, front] = [Math.min(...lengths), Math.max(...lengths)];
			const share = (z - back) / (front - back);
			const place = share > 0.7 ? 'front' : share < 0.3 ? 'back' : 'middle';
			const along = front - back > isBeside ? place : '';
			const side = Math.abs(x) < isBeside ? '' : x > 0 ? 'left' : 'right';
			where = [along, side].filter(Boolean).join(' ');
		}
		return { key, word: part.word, name: [part.word, where].filter(Boolean).join(', ') };
	});
	return named.map(({ key, word, name }, i) => {
		const same = named.filter((other) => other.name === name);
		return { key, word, label: same.length > 1 ? `${name} ${same.indexOf(named[i]) + 1}` : name };
	});
}

// Whether the author can choose what an object is. The rest is the body, or moves with the object that it hangs on.
export function hasUse({ purpose, parts }: ModelItem) {
	return parts.length > 0 || !['Body', 'Track', 'Inside View', 'Wreck', ''].includes(purpose);
}

// The words of the parts that have a picture.
export const drawnWords = ['Track', 'Wheel', 'Rotor', 'Turret', 'Barrel', 'Moving Part'];

// The parts of the game that no object takes the place of: those that are seen, or those that nobody sees.
export function partsOfGame({ parts, model }: OwnModel, isKept: boolean) {
	const used = asList(model?.items).flatMap((item) => item.parts);
	return parts
		.filter(({ word, isOwn }) => drawnWords.includes(word) && !isOwn)
		.filter((part) => !!part.isKept === isKept && !used.includes(part.instance))
		.map(({ instance }) => instance.toLowerCase());
}

export function isUnused(item: ModelItem) {
	return hasUse(item) && !item.parts.length;
}
