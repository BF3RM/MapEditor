import Vue from 'vue';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import type { PreviewMarker } from '@/script/components/EditorComponents/EnginePreview';
import { Vector3 } from 'three';
import { guidOf } from './GameplayRecords';
import { editVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState } from './VehicleDocumentState';
import { recordsOf } from './VehicleModel';
import type { VehicleModel } from './VehicleModel';
import { markersOfOpenings } from './VehicleOpenings';
import { moveSeat } from './VehicleSeatEdits';
import { markersOf, movedTransform, placeOfPart, placeOfSeat } from './VehicleShape';

// What the author drags in the picture of a vehicle: the open seat, or the open place where people get out.

const drag: { placement: Placement | null } = Vue.observable({ placement: null });

export function exitsOf(model: VehicleModel) {
	const names: string[] = [];
	return recordsOf(model.records, 'VehicleExitPointComponentData').map((record) => {
		const { x, z } = placeOfPart(record);
		const side = Math.abs(x) > Math.abs(z) ? (x > 0 ? 'Left side' : 'Right side') : z > 0 ? 'In front' : 'Behind';
		names.push(side);
		const count = names.filter((name) => name === side).length;
		return { record, name: count > 1 ? `${side} ${count}` : side };
	});
}

function openExit({ model, page, seat, exit }: VehicleDocumentState) {
	if (!model || page !== 'seats' || seat >= 0) return undefined;
	return exitsOf(model).find(({ record }) => guidOf(record.owner) === exit)?.record;
}

function placementAt({ x, y, z }: Vector3): Placement {
	return { forward: z * 100, up: y * 100, right: -x * 100, turn: 0, tilt: 0, roll: 0 };
}

function placeAt({ forward, up, right }: Placement) {
	return new Vector3(-right / 100, up / 100, forward / 100);
}

export function vehicleHandle(document: VehicleDocumentState): MoveHandle | null {
	const { model, page } = document;
	const seat = page === 'seats' && model?.seats[document.seat];
	const exit = openExit(document);
	if (!model || (!seat && !exit)) return null;
	const place = seat ? placeOfSeat(model, seat) : placeOfPart(exit!);

	async function drop(placement: Placement) {
		const to = placeAt(placement);
		if (seat) {
			const { x, y, z } = to.sub(place);
			await moveSeat(document.asset.row, seat, { x, y, z }, placement.turn);
		} else {
			const value = movedTransform(exit!, to);
			await editVehicle(document, [{ owner: exit!.owner, field: 'Transform', value }], 'Move an exit');
		}
		drag.placement = null;
	}

	return {
		placement: drag.placement || placementAt(place),
		marker: seat ? 'seat ' + seat.index : 'exit ' + guidOf(exit!.owner),
		// The soldier of a seat without a gun looks ahead.
		turns: seat && seat.guns.length ? ['turn'] : [],
		drag: (placement) => (drag.placement = placement),
		drop,
		cancel: () => (drag.placement = null)
	};
}

// The markers of the seats, and on the list of the seats those of the exits.
export function vehicleMarkers(document: VehicleDocumentState): PreviewMarker[] {
	const { model, page, seat, exit } = document;
	if (!model) return [];
	const exits = page === 'seats' && seat < 0 ? exitsOf(model) : [];
	const markers = [
		...(page === 'model' ? markersOfOpenings(document) : []),
		...markersOf(model, seat),
		...exits.map(({ record }): PreviewMarker => {
			const id = guidOf(record.owner);
			return {
				id: 'exit ' + id,
				label: 'Gets out here',
				text: 'x',
				at: placeOfPart(record),
				isOpen: id === exit
			};
		})
	];
	const { placement } = drag;
	return placement
		? markers.map((marker) => (marker.isOpen ? { ...marker, at: placeAt(placement) } : marker))
		: markers;
}
