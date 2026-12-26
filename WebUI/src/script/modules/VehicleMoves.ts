import Vue from 'vue';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import type { PreviewMarker } from '@/script/components/EditorComponents/EnginePreview';
import { Vector3 } from 'three';
import { guidOf } from './GameplayRecords';
import { refreshSeatPoses } from './SeatPoses';
import { editVehicle, refreshVehicle } from './VehicleDocumentState';
import type { VehicleDocumentState } from './VehicleDocumentState';
import { recordsOf } from './VehicleModel';
import type { VehicleModel } from './VehicleModel';
import { markersOfOpenings } from './VehicleOpenings';
import { moveSeat } from './VehicleSeatEdits';
import { markersOf, movedTransform, placeOfPart, placeOfSeat } from './VehicleShape';

// What the author drags in the picture of a vehicle: the open seat, or the open place where people get out.

// Where the author put a marker, until the vehicle has it there.
interface Drag {
	document: VehicleDocumentState | null;
	marker: string;
	placement: Placement | null;
}

const nothing: Drag = { document: null, marker: '', placement: null };

const drag = Vue.observable({ ...nothing });

// The last dropped marker, while the vehicle does not have it there yet.
let moving = nothing;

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
	const { row } = document.asset;
	const marker = seat ? 'seat ' + seat.index : 'exit ' + guidOf(exit!.owner);
	const before = drag.document === document && drag.marker === marker ? drag.placement : null;
	const start = before || placementAt(seat ? placeOfSeat(model, seat) : placeOfPart(exit!));

	async function drop(placement: Placement) {
		const move = { document, marker, placement };
		moving = move;
		const to = placeAt(placement);
		if (seat) {
			const { x, y, z } = to.sub(placeAt(start));
			await moveSeat(row, seat, { x, y, z }, placement.turn - start.turn);
			await Promise.all([refreshVehicle(document), refreshSeatPoses(row)]);
		} else {
			const value = movedTransform(exit!, to);
			await editVehicle(document, [{ owner: exit!.owner, field: 'Transform', value }], 'a place to get out');
		}
		// The author can have dragged it again meanwhile.
		if (moving === move) moving = nothing;
		if (drag.placement === placement) drag.placement = null;
	}

	return {
		placement: start,
		marker,
		// The soldier of a seat without a gun looks ahead.
		turns: seat && seat.guns.length ? ['turn'] : [],
		drag: (placement) => Object.assign(drag, { document, marker, placement }),
		drop,
		cancel: () => Object.assign(drag, moving)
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
				isOpen: id === exit,
				opensOnPress: true
			};
		})
	];
	const { placement } = drag;
	return placement && drag.document === document
		? markers.map((marker) => (marker.id === drag.marker ? { ...marker, at: placeAt(placement) } : marker))
		: markers;
}
