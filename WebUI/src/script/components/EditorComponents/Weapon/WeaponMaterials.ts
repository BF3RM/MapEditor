import Vue from 'vue';
import ServerEditCommand from '@/script/commands/ServerEditCommand';
import { closeGuest, session, showGuest } from '@/script/modules/AssetSession';
import type { GuestEdit } from '@/script/modules/AssetSession';
import type { Asset } from '@/script/modules/AssetPreview';
import { gameplay, onGameplayPush, request, showError } from '@/script/modules/Gameplay';
import type { OpReply } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { receivedNotes, unlockGuid } from './WeaponModels';

// Shows the materials of a model that Blender sent for a weapon in the material editor of Blender imports. The server
// side is ext/Server/WeaponMaterials.lua.

interface Saved extends OpReply {
	model: string;
	error?: string;
	// Rime's diagnostic as JSON text.
	details?: string;
	library?: { before: string; after: string };
}

// The model in the material editor. id is the version whose edits it shows, and every version has the same key.
let open: { document: WeaponDocumentState; key: string; id: string } | null = null;
let saving: { resolve: () => void; reject: (error: Error & { details?: unknown }) => void } | null = null;

// The version of the open weapon, or that of another one when this weapon did not get the model itself.
function currentVersion({ document, key }: NonNullable<typeof open>): string {
	const guid = unlockGuid(document);
	const notes = receivedNotes().filter(({ models }) => models[key]);
	const note = notes.find(({ weapon }) => weapon === guid) || notes[0];
	return note?.models[key].id || '';
}

export function editMaterials(document: WeaponDocumentState, id: string, key: string) {
	signals.openPanel.emit('imports');
	open = { document, key, id };
	read();
}

function read() {
	request('weaponMaterials', { model: open!.id }).catch(showOpenError);
}

function showOpenError(error: unknown) {
	showError(error, open?.document.asset.row.path);
}

onGameplayPush('weaponMaterials', ({ model, asset, error }) => {
	if (!open || model !== open.id) return;
	if (error) showOpenError(error);
	else showGuest({ ...JSON.parse(asset), revision: 1, session: '' } as Asset, save);
});

function save({ change, editor, library, savedLibrary }: GuestEdit): Promise<void> {
	const { document, id } = open!;
	const shared = Object.keys(library || {}).filter(
		(key) => JSON.stringify(library![key]) !== JSON.stringify(savedLibrary[key])
	);
	const sent = request('editWeaponMaterials', {
		weapon: document.asset.row.sharedUnlock,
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
	const path = open?.document.asset.row.path;
	window.editor.execute(
		new ServerEditCommand<Saved>(
			'Edit weapon material',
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
