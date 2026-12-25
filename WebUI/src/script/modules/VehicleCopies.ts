import { Vector3 } from 'three';
import Vue from 'vue';
import { LogError } from '@/script/modules/Logger';
import type { GameObject } from '@/script/types/GameObject';
import type { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { Guid } from '@/script/types/Guid';
import type { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { gameplay, loadCatalog, runOp, vehicleArgs } from './Gameplay';
import type { OpReply, RecordRef } from './Gameplay';
import { signals } from './Signals';
import { editPlaces, refreshPlaces, removePlace, vehiclePlaces } from './VehiclePlaces';
import type { VehiclePlace } from './VehiclePlaces';
import { errorText } from './Utils';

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

// The places whose next vehicle gets selected.
const awaited = new Set<string>();
const longestWait = 10000;

function selectNext({ instance }: RecordRef) {
	awaited.add(instance);
	window.setTimeout(() => awaited.delete(instance), longestWait);
}

function selectAwaited(gameObject: GameObject) {
	const instance = Array.from(awaited).find((place) => isSame(gameObject.originalRef?.instanceGuid, place));
	if (!instance || gameObject.selected) return;
	awaited.delete(instance);
	window.editor.editorCore.setPendingSelection(gameObject.guid);
}

/** What a copy of this vehicle needs. Undefined for all other objects. */
export function vehicleToCopy(gameObject: GameObject) {
	if (!isSpawned(gameObject)) return undefined;
	const toLocal = gameObject.matrixWorld.clone().invert();
	const size = window.editor.threeManager.getBounds([gameObject], toLocal).getSize(new Vector3());
	return { place: String(gameObject.originalRef?.instanceGuid || ''), width: size.x };
}

export type VehicleToCopy = NonNullable<ReturnType<typeof vehicleToCopy>>;

function plain({ x, y, z }: Vector3) {
	return { x, y, z };
}

function axesOf({ left, up, forward }: LinearTransform) {
	return { left: plain(left), up: plain(up), forward: plain(forward) };
}

// On the right of the vehicles that stand there already. The new one falls the last bit.
function freeSpot(transform: LinearTransform, width: number, taken: Vector3[]) {
	const { left, trans } = transform;
	const at = new Vector3(trans.x, trans.y, trans.z);
	const step = new Vector3(left.x, left.y, left.z).normalize().multiplyScalar(-width - 1);
	while (width > 0 && taken.some((other) => other.distanceTo(at) < width)) at.add(step);
	taken.push(at.clone());
	return { ...axesOf(transform), trans: { x: at.x, y: at.y + 0.5, z: at.z } };
}

/** Makes a new place for each copied vehicle, and selects the vehicles that come there. */
export async function pasteVehicles(copies: GameObjectTransferData[]) {
	const taken = spawnedVehicles().map(({ transform: { trans } }) => new Vector3(trans.x, trans.y, trans.z));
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
			places.forEach(selectNext);
			// One can stand there already.
			spawnedVehicles().forEach(selectAwaited);
			window.editor.editorCore.selectPendingSelections();
		} catch (error) {
			LogError(errorText(error));
		}
	}
}

/** Moves the place of a vehicle that stands at an own place. False when it has none, then only the object moves. */
export function moveVehicle(gameObject: GameObject, transform: LinearTransform) {
	const place = addedPlaceOf(gameObject);
	if (!place) return false;
	rowOf(gameObject.blueprintCtrRef.instanceGuid)
		.then((row) => {
			selectNext(place);
			const to = { ...axesOf(transform), trans: plain(transform.trans) };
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
