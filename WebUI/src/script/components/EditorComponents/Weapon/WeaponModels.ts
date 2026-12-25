import Vue from 'vue';
import ServerEditCommand from '@/script/commands/ServerEditCommand';
import {
	fieldState,
	gameplay,
	onGameplayPush,
	request,
	runOp,
	showRefusal,
	weaponArgs
} from '@/script/modules/Gameplay';
import type { OpReply, RecordRef } from '@/script/modules/Gameplay';
import { targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { getFilename } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import type { WeaponPart } from '@/script/modules/WeaponData';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import type { SentMotion } from './WeaponMotions';

// The models a weapon can show, and what arrives from Blender (ext/Server/WeaponModels.lua and WeaponReceive.lua).

export type ModelUse = 'held' | 'aiming' | 'otherPlayers' | 'projectile';

// A model that was made from a Blender document.
export interface ImportedModel extends RecordRef {
	id: string;
	// The key of the Blender document. Two models with one key are two versions of it.
	key: string;
	name: string;
	use: 'Held' | 'Projectile' | 'Attachment';
	// The weapon joints that move a part of the model.
	joints: string[];
}

// A held model of a weapon of the level. fields.Mesh3p is set on those that other players can see on any weapon.
export interface GameModel extends RecordRef {
	name: string;
	fields: Record<string, boolean>;
}

// key is the key of the Blender document.
export type ReceivedModel = Omit<ImportedModel, 'joints'>;

// By the keys of the Blender documents and Actions.
interface ReceivedNote {
	models: Record<string, Omit<ReceivedModel, 'key'>>;
	motions: Record<string, SentMotion>;
}

interface Arrival {
	// The guid of the weapon's unlock.
	weapon: string;
	building: boolean;
	again: boolean;
	used: string[];
	unusedModels: string[];
	unusedMotions: string[];
	// Motions that are out of use because the author deleted them in Blender.
	deleted: string[];
	// Unlock guids of attachments that got a model and are not previewed yet.
	attachments: string[];
	// What was not used.
	errors: string[];
	// What Rime says about the motions in use.
	remarks: string[];
	// Gives the history entry that takes the file back. A function, because Vue would observe the entry itself.
	command: (() => ServerEditCommand<OpReply>) | null;
}

const fields: Record<Exclude<ModelUse, 'projectile'>, string> = {
	held: 'WeaponStates[0].Mesh1p',
	aiming: 'WeaponStates[0].MeshZoom1p',
	otherPlayers: 'WeaponStates[0].Mesh3p'
};

export const weaponModels = Vue.observable({
	// null while they are read. Frozen, so Vue does not observe the rows.
	imported: null as readonly ImportedModel[] | null,
	game: [] as readonly GameModel[]
});

export const arrivals = Vue.observable({ latest: null as Arrival | null });

function receiveModels(result: any) {
	weaponModels.imported = Object.freeze(asList<ImportedModel>(result.models));
	weaponModels.game = Object.freeze(asList<GameModel>(result.game));
}

export async function readWeaponModels() {
	receiveModels(await request('weaponModels'));
}

onGameplayPush('weaponModels', receiveModels);

onGameplayPush('weaponReceiving', ({ weapon }) => {
	arrivals.latest = {
		weapon: weapon.instance,
		building: true,
		again: false,
		used: [],
		unusedModels: [],
		unusedMotions: [],
		deleted: [],
		attachments: [],
		errors: [],
		remarks: [],
		command: null
	};
});

// The server has run the op already, so the first execute only keeps its reply for undo.
onGameplayPush('weaponReceived', (result) => {
	const failed = !!result.error;
	let entry: Arrival['command'] = null;
	if (!failed) {
		const command = new ServerEditCommand<OpReply>(
			'Receive from Blender',
			() => Promise.resolve({ ...result, steps: asList(result.steps) }),
			(reply, undo) => request('set', { steps: reply.steps, undo }),
			showRefusal
		);
		window.editor.execute(command);
		entry = () => command;
	}
	arrivals.latest = {
		weapon: result.weapon.instance,
		building: false,
		again: !!result.again,
		used: asList(result.used),
		unusedModels: asList(result.unusedModels),
		unusedMotions: asList(result.unusedMotions),
		deleted: asList(result.deleted),
		attachments: asList(result.attachments),
		errors: failed ? [result.error] : asList(result.errors),
		remarks: asList(result.remarks),
		command: entry
	};
});

export function unlockGuid(document: WeaponDocumentState) {
	return document.asset.row.sharedUnlock?.instance.toLowerCase() || '';
}

export function sameRecord(a: RefValue | RecordRef | null | undefined, b: RefValue | RecordRef | null | undefined) {
	return !!a && !!b && !!a.instance && a.instance.toLowerCase() === b.instance.toLowerCase();
}

function meshState(owner: Owner, field: string) {
	const state = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	return { value: state.value as RefValue | null, original: state.stock as RefValue | null };
}

// The model of a use, and the one it has without the author's choice.
export function modelState(document: WeaponDocumentState, use: ModelUse) {
	const { data, projectile } = document.model!;
	if (use === 'projectile') return projectile && meshState(projectile, 'Mesh');
	return meshState(data, fields[use]);
}

export function isModelChanged(document: WeaponDocumentState, use: ModelUse) {
	const state = modelState(document, use);
	const guid = (mesh: RefValue | null) => mesh?.instance?.toLowerCase() || '';
	return !!state && guid(state.value) !== guid(state.original);
}

export function importedModel(mesh: RefValue | null) {
	return (weaponModels.imported || []).find((model) => sameRecord(model, mesh));
}

// What each weapon got from Blender. weapon is the guid of its unlock.
export function receivedNotes() {
	return gameplay.changes
		.filter(({ field }) => field === '@received')
		.map(({ instance, path, value }) => ({ weapon: instance, path, ...(value as ReceivedNote) }));
}

// A model that a weapon can have. from is the other weapon that has this version of it, or ''.
export type OfferedModel = ImportedModel & { from: string };

// The models for a use. Of a model that Blender sent again it has the version of this weapon. A weapon without one gets the
// versions of the other weapons, or the latest when no weapon has the model any more.
export function modelsFor(document: WeaponDocumentState, use: ImportedModel['use']): OfferedModel[] {
	const guid = unlockGuid(document);
	const received = receivedNotes();
	const models = weaponModels.imported || [];
	return models
		.filter((model) => model.use === use)
		.flatMap((model) => {
			const notes = received.filter((note) => note.models[model.key]);
			const own = notes.filter(({ weapon }) => weapon === guid);
			const note = (own.length ? own : notes).find((item) => item.models[model.key].id === model.id);
			const [latest] = models.filter(({ key }) => key === model.key).slice(-1);
			if (!note && (notes.length || model !== latest)) return [];
			return [{ ...model, from: note && note.weapon !== guid ? getFilename(note.path) : '' }];
		});
}

export function modelName(mesh: RefValue | null) {
	const imported = importedModel(mesh);
	if (imported) return imported.name;
	const game = weaponModels.game.find((model) => sameRecord(model, mesh));
	return game ? shortName(game.name) : '';
}

export function shortName(path: string) {
	return getFilename(path).replace(/_mesh$/i, '');
}

// What Blender sent for this weapon.
export function receivedModels(document: WeaponDocumentState): ReceivedModel[] {
	const guid = unlockGuid(document);
	const note = receivedNotes().find(({ weapon }) => weapon === guid);
	return Object.entries(note?.models || {}).map(([key, model]) => ({ ...model, key }));
}

// The received models that no record of the project uses.
export function unusedModels(document: WeaponDocumentState) {
	const used = JSON.stringify(
		gameplay.changes.filter((change) => !change.field.startsWith('@')).map((change) => change.value)
	).toLowerCase();
	return receivedModels(document).filter((model) => !used.includes(model.instance.toLowerCase()));
}

// model is the id of an imported model or a loaded mesh. Without it the use gets its original model back.
export function chooseModel(document: WeaponDocumentState, use: ModelUse, model?: string | RecordRef) {
	const name = (model ? 'Change ' : 'Restore ') + (use === 'projectile' ? 'projectile model' : 'weapon model');
	return runOp(name, 'chooseWeaponModel', { ...weaponArgs(document.asset.row), use, model }).catch(() => undefined);
}

export function showPart(document: WeaponDocumentState, { object, shown }: WeaponPart) {
	return runOp((shown ? 'Hide' : 'Show') + ' weapon part', 'showWeaponPart', {
		...weaponArgs(document.asset.row),
		object: { partition: object.partition, instance: object.instance.guid.toString() },
		shown: !shown
	}).catch(() => undefined);
}
