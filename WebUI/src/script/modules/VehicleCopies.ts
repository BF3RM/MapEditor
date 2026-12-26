import { Vector3 } from 'three';
import Vue from 'vue';
import { LogError } from '@/script/modules/Logger';
import type { GameObject } from '@/script/types/GameObject';
import type { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { Guid } from '@/script/types/Guid';
import { gameplay, loadCatalog, request, runOp, vehicleArgs } from './Gameplay';
import type { GameplayRow, OpReply, RecordRef } from './Gameplay';
import { signals } from './Signals';
import { atCamera, editPlaces, refreshPlaces, removePlace, vehiclePlaces } from './VehiclePlaces';
import type { VehiclePlace } from './VehiclePlaces';
import { errorText } from './Utils';
import { asList } from './VEXT';

// The vehicles in the level that a place spawned. To copy, move or delete one of them is to copy, move or delete its
// place, because the vehicle itself comes back where its place is.

function isSpawned({ isMadeInPlay, blueprintCtrRef }: GameObject) {
	return isMadeInPlay && blueprintCtrRef.typeName === 'VehicleBlueprint';
}

function isSame(guid: Guid | undefined, instance: string) {
	return !!guid?.equals(new Guid(instance));
}

function spawnedVehicles() {
	return window.editor.gameObjects.values().filter(isSpawned);
}

function placeOf(gameObject: GameObject) {
	if (!isSpawned(gameObject)) return undefined;
	return vehiclePlaces.places?.find(({ instance }) => isSame(gameObject.originalRef?.instanceGuid, instance));
}

function addedPlaceOf(gameObject: GameObject) {
	const place = placeOf(gameObject);
	return place?.isAdded ? place : undefined;
}

async function rowOf(vehicle: Guid) {
	const { rows } = await loadCatalog('vehicle');
	const row = rows.find(({ instance }) => isSame(vehicle, instance));
	if (!row) throw new Error('This vehicle is not in the Gameplay list.');
	return row;
}

// The places whose next vehicle gets selected in place of the copied one, and where it comes.
const awaited = new Map<string, { at: Vector3; copied?: Guid }>();
const longestWait = 10000;
// In metres, of a vehicle whose size the editor does not know yet.
const usualWidth = 5;

function selectAwaited(gameObject: GameObject) {
	const instance = Array.from(awaited.keys()).find((place) => isSame(gameObject.originalRef?.instanceGuid, place));
	if (!instance || gameObject.selected) return;
	const { copied } = awaited.get(instance)!;
	awaited.delete(instance);
	const { editorCore, threeManager } = window.editor;
	// In the same frame as the selection, so that a Ctrl+D always finds one of the two.
	if (copied) threeManager.nextFrame(() => editorCore.deselect(copied));
	editorCore.setPendingSelection(gameObject.guid);
}

function selectNext(places: RecordRef[], spots: Spot[], copied: Guid[] = []) {
	places.forEach(({ instance }, index) => {
		awaited.set(instance, { at: pointOf(spots[index]), copied: copied[index] });
		window.setTimeout(() => awaited.delete(instance), longestWait);
	});
	// One can stand there already.
	spawnedVehicles().forEach(selectAwaited);
	window.editor.editorCore.selectPendingSelections();
}

/** What a copy of this vehicle needs. Undefined for all other objects. */
export function vehicleToCopy(gameObject: GameObject) {
	if (!isSpawned(gameObject)) return undefined;
	const toLocal = gameObject.matrixWorld.clone().invert();
	const size = window.editor.threeManager.getBounds([gameObject], toLocal).getSize(new Vector3());
	return {
		guid: gameObject.guid,
		place: String(gameObject.originalRef?.instanceGuid || ''),
		width: size.x || usualWidth
	};
}

export type VehicleToCopy = NonNullable<ReturnType<typeof vehicleToCopy>>;

interface Point {
	x: number;
	y: number;
	z: number;
}

type Spot = Record<'left' | 'up' | 'forward' | 'trans', Point>;

function plain({ x, y, z }: Point) {
	return { x, y, z };
}

function axesOf({ left, up, forward }: Spot) {
	return { left: plain(left), up: plain(up), forward: plain(forward) };
}

function pointOf({ trans: { x, y, z } }: Spot) {
	return new Vector3(x, y, z);
}

// The vehicles in the level and the places where one comes later. The server does not list a new place at once.
async function takenSpots() {
	const { places } = await request<{ places: { at: [number, number, number] }[] }>('vehiclePlaces', {
		kind: 'vehicle'
	});
	const vehicles = spawnedVehicles().map(({ transform }) => pointOf(transform));
	return [
		...vehicles,
		...asList(places).map(({ at }) => new Vector3(...at)),
		...Array.from(awaited.values(), ({ at }) => at)
	];
}

// On the right of the taken spots. The new vehicle falls the last bit.
function freeSpot(transform: Spot, width: number, taken: Vector3[]) {
	const { left } = transform;
	const at = pointOf(transform);
	const step = new Vector3(left.x, left.y, left.z).normalize().multiplyScalar(-width - 1);
	while (taken.some((other) => other.distanceTo(at) < width)) at.add(step);
	taken.push(at.clone());
	return { ...axesOf(transform), trans: { x: at.x, y: at.y + 0.5, z: at.z } };
}

let lastCopy: Promise<unknown> = Promise.resolve();

// One copy after the other, because the next one stands beside the last one.
function inTurn(copy: () => Promise<void>) {
	const turn = lastCopy.then(copy);
	lastCopy = turn.catch(() => undefined);
	return turn;
}

/** Makes a new place there, beside the vehicles that stand there already, and selects the one that comes. */
function addPlaceAt(row: GameplayRow, transform: Spot) {
	return inTurn(async () => {
		const spot = freeSpot(transform, usualWidth, await takenSpots());
		const { place } = await runOp<OpReply & { place: RecordRef }>(`Add a place of ${row.name}`, 'addPlace', {
			...vehicleArgs(row),
			transform: spot
		});
		selectNext([place], [spot]);
	});
}

export function addPlace(row: GameplayRow) {
	return addPlaceAt(row, atCamera()).catch(() => undefined);
}

/** Makes a new place for each copied vehicle, and selects the vehicles that come there. */
export function pasteVehicles(copies: GameObjectTransferData[]) {
	return inTurn(() => paste(copies));
}

async function paste(copies: GameObjectTransferData[]) {
	const taken = await takenSpots();
	const byVehicle = new Map<string, GameObjectTransferData[]>();
	for (const copy of copies) {
		const vehicle = String(copy.blueprintCtrRef.instanceGuid);
		byVehicle.set(vehicle, [...(byVehicle.get(vehicle) || []), copy]);
	}

	for (const [instance, group] of byVehicle) {
		try {
			const row = await rowOf(new Guid(instance));
			const list = group.map(({ transform, vehicle }) => ({
				transform: freeSpot(transform, vehicle!.width, taken),
				from: { instance: vehicle!.place }
			}));
			const name =
				group.length === 1 ? `Add a place of ${row.name}` : `Add ${group.length} places of ${row.name}`;
			const { places } = await runOp<OpReply & { places: RecordRef[] }>(name, 'addPlaces', {
				...vehicleArgs(row),
				list
			});
			selectNext(
				places,
				list.map(({ transform }) => transform),
				group.map(({ vehicle }) => vehicle!.guid)
			);
		} catch (error) {
			LogError(errorText(error));
		}
	}
}

/** Moves the place of a vehicle that stands at an own place. False when it has none, then only the object moves. */
export function moveVehicle(gameObject: GameObject, transform: Spot) {
	const place = addedPlaceOf(gameObject);
	if (!place) return false;
	rowOf(gameObject.blueprintCtrRef.instanceGuid)
		.then((row) => {
			const to = { ...axesOf(transform), trans: plain(transform.trans) };
			selectNext([place], [to]);
			return editPlaces(row, [place], { BlueprintTransform: to }, place.label);
		})
		.catch((error) => LogError(errorText(error)));
	return true;
}

/** Removes the own place of a vehicle. False when it has none. */
export function deleteVehicle(gameObject: GameObject) {
	const place = addedPlaceOf(gameObject);
	if (!place) return false;
	rowOf(gameObject.blueprintCtrRef.instanceGuid)
		.then((row) => removePlace(row, place))
		.catch((error) => LogError(errorText(error)));
	return true;
}

// The Outliner calls a vehicle what the vehicle page calls its place.
function shownName(gameObject: GameObject, place: VehiclePlace) {
	const { at, label, name } = place;
	const spots = at.map(([x, y, z]) => gameObject.transform.trans.distanceTo(new Vector3(x, y, z)));
	const spot = at.length > 1 ? ', spot ' + (spots.indexOf(Math.min(...spots)) + 1) : '';
	return (label.startsWith(name) ? label : `${name} at ${label}`) + spot;
}

function nameVehicles() {
	for (const gameObject of spawnedVehicles()) {
		const place = placeOf(gameObject);
		const name = place ? shownName(gameObject, place) : '';
		if (name === gameObject.shownName) continue;
		gameObject.shownName = name;
		signals.objectChanged.emit(gameObject, 'name', name);
	}
}

new Vue().$watch(() => gameplay.changes, refreshPlaces);
new Vue().$watch(() => vehiclePlaces.places, nameVehicles);

let naming = 0;
signals.spawnedGameObject.connect(({ gameObjectTransferData: { guid } }) => {
	const gameObject = window.editor.getGameObjectByGuid(guid);
	if (!gameObject || !isSpawned(gameObject)) return;
	selectAwaited(gameObject);
	window.clearTimeout(naming);
	naming = window.setTimeout(() => refreshPlaces().then(nameVehicles), 100);
});
