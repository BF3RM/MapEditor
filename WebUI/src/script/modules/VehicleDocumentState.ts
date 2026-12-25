import Vue from 'vue';
import type { MoveHandle } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import { changeFor, onGameplayPush, rowKey, runOp, showWaiting, vehicleArgs } from './Gameplay';
import type { FieldTarget, GameplayAsset, OpReply, WaitingEdit } from './Gameplay';
import { referenceEdits, targetOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { errorText } from './Utils';
import { readVehicle } from './VehicleModel';
import type { VehicleModel } from './VehicleModel';

// The state a vehicle document shares with its Details window: the records, the open page and the open seat.

export type VehiclePageId = 'vehicle' | 'model' | 'handling' | 'seats' | 'damage' | 'sounds' | 'upgrades' | 'spawning';

export interface VehicleDocumentState {
	asset: GameplayAsset;
	// null while the records are read, and when they cannot be.
	model: VehicleModel | null;
	error: string;
	page: VehiclePageId;
	// The open seat of the Seats page, or -1 for the list.
	seat: number;
	// The open gun of the open seat.
	gun: number;
	// The guid of the open place where people get out, or ''.
	exit: string;
	// The guid of the open part that opens with a key, or choosing of VehicleOpenings while the author picks one, or ''.
	opening: string;
	// Counts the clicks on a page, each of which shows it from its start.
	visits: number;
	// The text typed in the search of Details.
	search: string;
	// What Details scrolls to and marks: the label of a setting, or the key of a field.
	focus: string;
	// Shows every record and change instead of the pages.
	records: boolean;
	// The view of the open seat that the picture shows, or '' for the outside.
	look: string;
	// The identifiers of the upgrades that Play gives the author.
	upgrades: number[];
	// What the author can drag in the picture.
	handle: MoveHandle | null;
}

export interface VehicleEdit {
	owner: Owner;
	field: string;
	value: unknown;
}

// What the server waits for before the vehicles come back.
export const vehicleWaits = Vue.observable({ text: '' });

onGameplayPush('vehicles', ({ waits }) => (vehicleWaits.text = waits || ''));

const states: Record<string, VehicleDocumentState> = Vue.observable({});
// The reference edits each document's records were read with.
const readWith = new Map<VehicleDocumentState, string>();
const reads = new Map<VehicleDocumentState, Promise<void>>();

// Every view of a vehicle shares one state.
export function vehicleDocument(asset: GameplayAsset): VehicleDocumentState {
	const key = rowKey(asset.row);
	if (!states[key]) {
		Vue.set(states, key, {
			asset,
			model: null,
			error: '',
			page: 'vehicle',
			seat: -1,
			gun: 0,
			exit: '',
			opening: '',
			visits: 0,
			search: '',
			focus: '',
			records: false,
			look: '',
			upgrades: [],
			handle: null
		});
	}
	states[key].asset = asset;
	return states[key];
}

// Shows a page, or one seat of the Seats page with one of its guns. focus is the setting to mark.
export function openVehiclePage(document: VehicleDocumentState, page: VehiclePageId, seat = -1, focus = '', gun = 0) {
	document.page = page;
	document.seat = seat;
	document.gun = gun;
	document.exit = '';
	document.opening = '';
	document.visits++;
	document.search = '';
	document.focus = focus;
	document.records = false;
	if (page !== 'seats') document.look = '';
}

async function reloadVehicle(document: VehicleDocumentState) {
	const edits = referenceEdits();
	readWith.set(document, edits);
	try {
		const model = await readVehicle(document.asset);
		if (readWith.get(document) !== edits) return;
		document.model = Object.freeze(model);
		document.error = '';
	} catch (error) {
		if (readWith.get(document) !== edits) return;
		document.error = errorText(error);
		// The next refresh tries again.
		readWith.delete(document);
	}
}

// Reads the records again when an edit changed which ones the vehicle uses. Resolves when they are read.
export async function refreshVehicle(document: VehicleDocumentState) {
	if (readWith.get(document) !== referenceEdits()) reads.set(document, reloadVehicle(document));
	const read = reads.get(document);
	await read;
	// A newer edit started another read.
	if (reads.get(document) !== read) await refreshVehicle(document);
}

// Changes values for this vehicle only, as one step of the History, which shows name. The document shows a refusal.
// Resolves to false when nothing was changed.
export async function editVehicle(document: VehicleDocumentState, edits: VehicleEdit[], name: string) {
	const { row } = document.asset;
	const changes = edits.map(({ owner, field, value }) => ({ ...targetOf(owner, field), value }));
	const waiting: WaitingEdit[] = changes.map((change) => ({ ...change, path: row.path, scope: 'vehicle' }));
	return showWaiting(waiting, async () => {
		try {
			const reply = await runOp<OpReply>('Edit ' + name, 'edit', {
				...vehicleArgs(row),
				scope: 'vehicle',
				edits: changes
			});
			if (reply.copied) await refreshVehicle(document);
			return true;
		} catch {
			return false;
		}
	});
}

// Goes back to the inherited values, as one step of the History.
export function restoreVehicle(document: VehicleDocumentState, targets: FieldTarget[], name: string) {
	const { path } = document.asset.row;
	const args = () => {
		const changes = [...new Set(targets.map((target) => changeFor(target)?.id).filter(Boolean))];
		if (!changes.length) throw new Error('This value has no change to restore.');
		return { changes };
	};
	const waiting = targets.map((target): WaitingEdit => ({ ...target, path, scope: 'vehicle' }));
	return showWaiting(waiting, () => runOp('Restore ' + name, 'reset', args, path)).catch(() => undefined);
}
