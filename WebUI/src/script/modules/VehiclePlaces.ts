import { Vector3 } from 'three';
import Vue from 'vue';
import {
	changeFor,
	gameplay,
	loadCatalog,
	recordKey,
	recordOfRow,
	request,
	rowTarget,
	runOp,
	showGameplay,
	vehicleArgs
} from './Gameplay';
import type { GameplayRow, OpReply, RecordRef } from './Gameplay';
import { Guid } from '@/script/types/Guid';
import { readRecord } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { signals } from './Signals';
import { asList } from './VEXT';
import { errorText } from './Utils';

// Where the loaded level spawns vehicles.

export interface AirStart {
	height: number;
	speed: number;
}

export interface VehiclePlace extends RecordRef {
	// Where it is in the level. A prefab that the level has twice brings one place with two spots.
	at: number[][];
	team: number;
	// The records of the points that it spawns at, which have the team too.
	points?: RecordRef[];
	// Seconds until a new one comes after the wreck of the last one is gone.
	delay: number;
	// In metres and metres per second, when the vehicle starts in the air.
	start?: AirStart;
	vehicle: RecordRef;
	// The name of the vehicle that comes here now.
	name: string;
	stock: RecordRef;
	stockName: string;
	// The author made it.
	isAdded: boolean;
	// What the page calls it, such as Growler ITV 2, US.
	label: string;
	// The record of the spawner, or null when the level has it nowhere to read.
	owner: Owner | null;
}

type PlaceReply = Omit<VehiclePlace, 'at'> & { at: number[] };

export const vehiclePlaces = Vue.observable({
	// null before the first answer. Frozen, so Vue does not observe them.
	places: null as readonly VehiclePlace[] | null,
	error: ''
});

const teams = ['', 'US', 'RU'];

type ReadPlace = Omit<VehiclePlace, 'label'>;

function named(places: ReadPlace[]): VehiclePlace[] {
	const sorted = places
		.slice()
		.sort((a, b) => +a.isAdded - +b.isAdded || a.stockName.localeCompare(b.stockName) || a.team - b.team);
	const nameOf = ({ stockName, team, isAdded }: ReadPlace) =>
		[isAdded ? 'New place' : stockName, teams[team]].filter(Boolean).join(', ');
	return sorted.map((place) => {
		const same = sorted.filter((other) => nameOf(other) === nameOf(place));
		return { ...place, label: nameOf(place) + (same.length > 1 ? ' ' + (same.indexOf(place) + 1) : '') };
	});
}

// By the key of the vehicle. Their names are the ones that players know, the server answers with the names of records.
const rows = new Map<string, GameplayRow>();

export async function rowsOf(vehicles: RecordRef[]) {
	if (vehicles.some((vehicle) => !rows.has(recordKey(vehicle)))) {
		(await loadCatalog('vehicle')).rows.forEach((row) => rows.set(recordKey(row), row));
	}
	return vehicles.map((vehicle) => rows.get(recordKey(vehicle)));
}

async function withNames(places: PlaceReply[]) {
	const vehicles = await rowsOf(places.map(({ vehicle }) => vehicle));
	const stock = await rowsOf(places.map(({ stock }) => stock));
	return places.map((place, i) => ({
		...place,
		name: vehicles[i]?.name || place.name,
		stockName: stock[i]?.name || place.stockName
	}));
}

function joinSpots(places: PlaceReply[]) {
	const joined = new Map<string, ReadPlace>();
	for (const place of places) {
		const known = joined.get(recordKey(place));
		if (known) known.at.push(place.at);
		else joined.set(recordKey(place), { ...place, at: [place.at] });
	}
	return Array.from(joined.values());
}

// The changes that the places were read with.
let readWith: typeof gameplay.changes | null = null;

// Reads the places again after an edit. Every view of a vehicle asks for it.
export async function refreshPlaces() {
	const { changes } = gameplay;
	if (changes === readWith) return;
	readWith = changes;
	try {
		const reply = await request<{ places: PlaceReply[] }>('vehiclePlaces', { kind: 'vehicle' });
		const read = joinSpots(await withNames(asList(reply.places))).map(async (place) => ({
			...place,
			owner: await readRecord(place, null)
		}));
		const places = named(await Promise.all(read));
		if (changes !== readWith) return;
		vehiclePlaces.places = Object.freeze(places);
		vehiclePlaces.error = '';
	} catch (error) {
		if (changes !== readWith) return;
		vehiclePlaces.error = errorText(error);
		// The next refresh tries again.
		readWith = null;
	}
}

export function isAt(place: VehiclePlace, vehicle: RecordRef) {
	return recordKey(place.vehicle) === recordKey(vehicle);
}

export function placesOf(row: RecordRef) {
	return (vehiclePlaces.places || []).filter((place) => isAt(place, row));
}

// The vehicle comes at these places from now on.
export function placeVehicle(row: GameplayRow, vehicle: RecordRef, list: RecordRef[], name: string) {
	const where = list.length === 1 ? 'a place' : list.length + ' places';
	return runOp(`${name} spawns at ${where}`, 'placeVehicle', {
		...vehicleArgs(row),
		vehicle: recordOfRow(vehicle),
		places: list.map(recordOfRow)
	}).catch(() => undefined);
}

// The ground in the middle of the level view, turned as the camera looks. A vehicle falls the last metre.
function atCamera() {
	const { x, y, z } = window.editor.editorCore.getRaycastTransform().trans;
	const right = new Vector3().setFromMatrixColumn(window.editor.threeManager.camera.matrixWorld, 0);
	right.setY(0).normalize();
	return {
		left: { x: -right.x, y: 0, z: -right.z },
		up: { x: 0, y: 1, z: 0 },
		forward: { x: right.z, y: 0, z: -right.x },
		trans: { x, y: y + 1, z }
	};
}

export function addPlace(row: GameplayRow) {
	return runOp(`Add a place of ${row.name}`, 'addPlace', { ...vehicleArgs(row), transform: atCamera() }).catch(
		() => undefined
	);
}

export function movePlace(row: GameplayRow, place: VehiclePlace) {
	return editPlaces(row, [place], { BlueprintTransform: atCamera() }, place.label);
}

export function removePlace({ kind, path }: GameplayRow, place: VehiclePlace) {
	return runOp('Remove ' + place.label, 'removePlace', { kind, path, place: recordOfRow(place) }).catch(
		() => undefined
	);
}

// What the game shows for a new vehicle.
export interface GameText {
	// When it is not the name in the editor.
	name?: string;
	// The vehicle whose picture it shows.
	picture?: RecordRef;
	// The author's file, or its name to take it in.
	image?: { name: string; handle: string } | string;
}

export function gameTextOf({ partition, instance }: GameplayRow): GameText {
	return (changeFor({ partition, instance, field: '@menu' })?.value as GameText | undefined) || {};
}

export function setGameText(row: GameplayRow, text: GameText, name: string) {
	return runOp('Edit ' + name, 'vehicleMenu', { ...vehicleArgs(row), ...gameTextOf(row), ...text }).catch(
		// The document shows the refusal.
		() => undefined
	);
}

// Changes values of the spawners at these places.
export function editPlaces(row: GameplayRow, list: RecordRef[], values: Record<string, unknown>, name: string) {
	const { kind, path } = row;
	return runOp('Edit ' + name, 'placeVehicle', { kind, path, places: list.map(recordOfRow), values }).catch(
		() => undefined
	);
}

// Without start they start on the ground.
export function setStart(row: GameplayRow, list: RecordRef[], start: AirStart | undefined, name: string) {
	const { kind, path } = row;
	return runOp('Edit ' + name, 'setPlaceStart', { kind, path, places: list.map(recordOfRow), start }).catch(
		() => undefined
	);
}

// Moves the changes of a stock vehicle to a copy that spawns only at these places, and opens the copy.
export async function narrowVehicle(row: GameplayRow, name: string, list?: RecordRef[]) {
	const reply = await runOp<OpReply & { row: GameplayRow }>('Make ' + name, 'narrowVehicle', {
		...vehicleArgs(row),
		name,
		places: list?.map(recordOfRow)
	});
	showGameplay(rowTarget(reply.row));
}

const viewRadius = 8;

// Looks at the place in the level and selects the vehicle that stands there.
export async function showPlace({ at: [at] }: VehiclePlace) {
	const [x, y, z] = at;
	signals.openPanel.emit('level');
	await window.editor.threeManager.frameFree(new Vector3(x, y + 1.5, z), viewRadius);
	const { guid } = await window.vext
		.request<{ guid: string }>('VehicleAt', { point: { x, y, z } })
		.catch(() => ({ guid: '' }));
	window.editor.Select(guid ? new Guid(guid) : Guid.createEmpty(), false, !!guid);
}
