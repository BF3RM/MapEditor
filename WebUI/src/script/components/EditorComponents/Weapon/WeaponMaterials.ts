import Vue from 'vue';
import ServerEditCommand from '@/script/commands/ServerEditCommand';
import { closeGuest, session, showGuest } from '@/script/modules/AssetSession';
import type { GuestEdit } from '@/script/modules/AssetSession';
import type { Asset } from '@/script/modules/AssetPreview';
import { gameplay, onGameplayPush, request, showError, vehicleArgs } from '@/script/modules/Gameplay';
import type { GameplayRow, OpReply } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { receivedNotes, unlockGuid } from './WeaponModels';

// Shows the materials of a model that Blender sent for a weapon or a vehicle in the material editor of Blender imports.
// The server side is ext/Server/WeaponMaterials.lua.

// The weapon or vehicle whose model it is.
interface MaterialOwner {
	noun: 'weapon' | 'vehicle';
	// The guid of the record that has the note about the model.
	guid: string;
	path: string;
	// What names it to the server.
	args: object;
}

interface Saved extends OpReply {
	model: string;
	error?: string;
	// Rime's diagnostic as JSON text.
	details?: string;
	library?: { before: string; after: string };
}

// The model in the material editor. id is the version whose edits it shows, and every version has the same key.
let open: { owner: MaterialOwner; key: string; id: string } | null = null;
let saving: { resolve: () => void; reject: (error: Error & { details?: unknown }) => void } | null = null;

// The ids of the models of a vehicle. That of what a gun shoots is under its key.
interface VehicleNote {
	key: string;
	models: { Vehicle: string; [use: string]: string };
}

// The version of the open weapon or vehicle, or that of another one when this one did not get the model itself.
function currentVersion({ owner, key }: NonNullable<typeof open>): string {
	const weapons = receivedNotes().map(({ weapon, models }) => ({ guid: weapon, id: models[key]?.id }));
	const vehicles = gameplay.changes
		.filter(({ field }) => field === '@model')
		.map(({ instance, value }) => {
			const note = value as VehicleNote;
			return { guid: instance, id: note.models[note.key === key ? 'Vehicle' : key] };
		});
	const versions = [...weapons, ...vehicles].filter(({ id }) => id);
	return (versions.find(({ guid }) => guid === owner.guid) || versions[0])?.id || '';
}

function openMaterials(owner: MaterialOwner, id: string, key: string) {
	signals.openPanel.emit('imports');
	open = { owner, key, id };
	read();
}

export function editMaterials(document: WeaponDocumentState, id: string, key: string) {
	const { path, sharedUnlock } = document.asset.row;
	openMaterials({ noun: 'weapon', guid: unlockGuid(document), path, args: { weapon: sharedUnlock } }, id, key);
}

export function editVehicleMaterials(row: GameplayRow, { id, key }: { id: string; key: string }) {
	const { path, instance } = row;
	openMaterials({ noun: 'vehicle', guid: instance.toLowerCase(), path, args: vehicleArgs(row) }, id, key);
}

function read() {
	request('weaponMaterials', { model: open!.id }).catch(showOpenError);
}

function showOpenError(error: unknown) {
	showError(error, open?.owner.path);
}

onGameplayPush('weaponMaterials', ({ model, asset, error, isVehicle }) => {
	if (!open || model !== open.id) return;
	if (error) showOpenError(error);
	else showGuest({ ...JSON.parse(asset), revision: 1, session: '', isVehicle } as Asset, save);
});

function save({ change, editor, library, savedLibrary }: GuestEdit): Promise<void> {
	const { owner, id } = open!;
	const shared = Object.keys(library || {}).filter(
		(key) => JSON.stringify(library![key]) !== JSON.stringify(savedLibrary[key])
	);
	const sent = request('editWeaponMaterials', {
		...owner.args,
		model: id,
		editor: JSON.stringify(editor),
		layout: change === 'layout' || undefined,
		library: library && JSON.stringify(library),
		shared
	});
	if (change === 'layout') return sent.then(() => undefined);
	return new Promise((resolve, reject) => {
		saving = { resolve, reject };
		sent.catch((error) => {
			saving = null;
			reject(error);
		});
	});
}

onGameplayPush('weaponMaterialsSaved', (result: Saved) => {
	const done = saving;
	saving = null;
	if (result.error) {
		const details = result.details ? JSON.parse(result.details) : undefined;
		done?.reject(Object.assign(new Error(result.error), { details }));
		return;
	}
	const { noun, path } = open?.owner || { noun: 'weapon', path: undefined };
	window.editor.execute(
		new ServerEditCommand<Saved>(
			`Edit ${noun} material`,
			() => Promise.resolve(result),
			async (reply, undo) => {
				await request('set', { steps: reply.steps, undo });
				if (reply.library) {
					await request('setMaterialLibrary', { library: undo ? reply.library.before : reply.library.after });
				}
			},
			(error) => showError(error, path)
		)
	);
	if (open) open.id = currentVersion(open) || open.id;
	done?.resolve();
});

// Undo, a new file from Blender and other authors change the version that the weapon has.
new Vue().$watch(
	() => gameplay.changes,
	() => {
		if (!open || !session.guest || saving) return;
		const id = currentVersion(open);
		if (!id) {
			open = null;
			closeGuest();
		} else if (id !== open.id) {
			open.id = id;
			read();
		}
	}
);
