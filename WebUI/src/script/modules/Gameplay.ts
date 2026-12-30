import Vue from 'vue';
import { Guid } from '@/script/types/Guid';
import type Instance from '@/script/types/ebx/Instance';
import type { FBPartition } from '@/script/types/gameData/FBPartition';
import { asList, inEngine, on } from '@/script/modules/VEXT';
import { signals } from '@/script/modules/Signals';
import { errorText } from '@/script/modules/Utils';
import ServerEditCommand, { settleServerEdits } from '@/script/commands/ServerEditCommand';
import type { EditMerge } from '@/script/commands/ServerEditCommand';
import type { ObjectItem } from './AssetCatalog';

export type GameplayKind = 'weapon' | 'ammo' | 'vehicle';

// shared edits the record itself. weapon edits what the opened weapon alone uses, and the server copies shared records
// for it. vehicle does the same for a vehicle. private points a reference at a copy. placement edits a level object. note
// is a value saved with a weapon that no game record holds.
export type GameplayScope = 'shared' | 'weapon' | 'vehicle' | 'private' | 'placement' | 'note';

export interface RecordRef {
	partition: string;
	instance: string;
}

export const noRecord: RecordRef = { partition: Guid.EMPTY, instance: Guid.EMPTY };

export function recordKey({ partition, instance }: RecordRef) {
	return (partition + '/' + instance).toLowerCase();
}

export function recordOf(key: string): RecordRef {
	const [partition, instance] = key.split('/');
	return { partition, instance };
}

// A weapon that the deployment screen shows beside others of the same blueprint, such as M9 and M9 SUPP.
export interface WeaponVariant {
	name: string;
	unlock: RecordRef;
}

export interface GameplayRow {
	kind: GameplayKind;
	// A weapon of the game has the name that players see, in the language of the game. It is no key.
	name: string;
	// The name of the asset, for a weapon of the game.
	assetName?: string;
	// Partition name, such as weapons/ak74m/u_ak74m.
	path: string;
	partition: string;
	instance: string;
	type: string;
	origin?: 'game' | 'project';
	// An installed mod of one weapon or vehicle has it.
	isMod?: boolean;
	category?: string;
	// Weapons only: the unlock that createWeapon, equip and the weapon scope take. Without it nobody can hold the weapon.
	unlock?: RecordRef;
	// The unlock that notes about the weapon itself are saved with. All its variants have the same.
	sharedUnlock?: RecordRef;
	identifier?: number;
	// The deployment screen shows a description of this weapon of the game.
	hasDescription?: boolean;
	// The guid of the unlock when the row is a variant with an attachment.
	variant?: string;
	// All variants of the blueprint, the weapon without an attachment first. Not set when there is only one.
	variants?: WeaponVariant[];
	// A member of FireLogicType, such as fltSingleFire.
	fireMode?: string;
	// What a project record was made from.
	source?: { name: string; path: string; variant?: string; unlock?: RecordRef } & RecordRef;
	// The blueprint's Object, in dataPartition when that is set and in partition otherwise.
	data?: string;
	dataType?: string;
	dataPartition?: string;
	// The object in the game's files, when the level does not have it.
	installed?: ObjectItem;
	// Where an installed one is, such as Caspian Border.
	from?: string;
}

export interface GameplayLink {
	role: string;
	// The guid of the unlock of a weapon's variant with an attachment.
	variant?: string;
	// Set when the record opens in a gameplay document.
	kind?: GameplayKind;
	name: string;
	path: string;
	partition: string;
	instance: string;
	type?: string;
}

export interface GameplayAsset {
	row: GameplayRow;
	links: GameplayLink[];
	// Guid of the level object the document was opened from, or ''.
	placement: string;
}

// The exact owner of one value. field is a dotted path from the instance, such as Shot.InitialSpeed.z or Zones[2].MaxHealth.
export interface FieldTarget {
	partition: string;
	instance: string;
	field: string;
}

export interface GameplayChange extends FieldTarget {
	id: string;
	kind: GameplayKind | 'level';
	path: string;
	stock: unknown;
	value: unknown;
	scope: GameplayScope;
	// It only points the weapon at its own copy of a shared record.
	redirect?: boolean;
	// False when the running game does not have the value. note says why.
	live: boolean;
	note?: string;
	label: string;
	// The loaded level does not have the target.
	missing?: boolean;
	// Why the saved value was not written.
	conflict?: string;
	author?: string;
	type?: string;
}

// The current engine value of a target, from the server.
export interface FieldValue {
	id: string;
	value: unknown;
	stock: unknown;
	type: string;
	live: boolean;
	error?: string;
}

// What me:gameplay carries. An empty path opens the list. partition and instance pick a root that is not the
// partition's blueprint, such as projectile data inside a weapon partition. placement is the guid of the level object it
// was opened from. section is 'details', 'animation' or 'changes'. entry is an authored seat index and action names an action such as
// 'reload', both for the Animation section.
export interface GameplayTarget {
	launcher?: GameplayLink;
	kind: GameplayKind | 'effect';
	path: string;
	// What its tab says while the project does not have it.
	name?: string;
	partition?: string;
	instance?: string;
	// The guid of the unlock of a weapon's variant with an attachment.
	variant?: string;
	placement?: string;
	section?: string;
	entry?: number;
	action?: string;
	// Effects only: the place of a weapon or a vehicle that it was opened from.
	use?: EffectUse;
}

// A place that names an effect: a field of a record, or the hits of a projectile on some surfaces.
export interface EffectUse {
	item: ItemArgs;
	itemName: string;
	label: string;
	place: { target: RecordRef; field: string } | { projectile: RecordRef; surfaces: number[] };
}

// An edit that the server has not answered yet.
export interface WaitingEdit extends FieldTarget {
	// The catalog path of the document that edits.
	path?: string;
	// The new value. Without one the field goes back to its stock value.
	value?: unknown;
	type?: string;
	scope?: GameplayScope;
	// False when the author cancelled the scope prompt.
	confirmed?: Promise<boolean>;
	change?: GameplayChange;
}

export interface ScopePrompt {
	name: string;
	uses: GameplayLink[];
	complete: boolean;
	coverage: string;
	resolve: (confirmed: boolean) => void;
}

export const kindLabels: Record<GameplayKind, string> = {
	weapon: 'Weapons',
	ammo: 'Ammunition',
	vehicle: 'Vehicles'
};

export const unknownLabel = 'Meaning unknown';

export const gameplay = Vue.observable({
	// Frozen, so Vue does not observe the changes.
	changes: [] as readonly GameplayChange[],
	// The source of each copied record, by the copy's guid.
	sources: {} as Record<string, RecordRef>,
	// The guids of the new items whose creation is undone.
	removed: [] as string[],
	waiting: [] as WaitingEdit[],
	// The names of the opened assets, for their tabs.
	names: {} as Record<string, string>,
	busy: 0,
	// The last problem of each document, by its catalog path. One of the key '' belongs to no document.
	errors: {} as Record<string, string>,
	prompt: null as ScopePrompt | null,
	// What the level does not have because the server had no files for it.
	missingFiles: '',
	// How many projects were opened since the start.
	projects: 0
});

// Shows a problem in the document of this path, or in every document without one.
export function showError(error: unknown, path = '') {
	Vue.set(gameplay.errors, path.toLowerCase(), errorText(error));
}

export function clearError(path = '') {
	Vue.delete(gameplay.errors, path.toLowerCase());
	Vue.delete(gameplay.errors, '');
}

export function errorOf(path: string) {
	return gameplay.errors[path.toLowerCase()] || gameplay.errors[''] || '';
}

function receiveChanges(result: any) {
	const changes = Object.freeze(asList<GameplayChange>(result.changes));
	rememberRemoved(changes);
	gameplay.changes = changes;
	gameplay.sources = Array.isArray(result.sources) ? {} : result.sources || {};
	gameplay.removed = asList<string>(result.removed);
	gameplay.missingFiles = result.missingFiles || '';
}

const pushListeners: Record<string, (result: any) => void> = {};

// Receives the server's unrequested updates with this event name.
export function onGameplayPush(event: string, listener: (result: any) => void) {
	pushListeners[event] = listener;
}

on('GameplayPush', (text: string) => {
	const result = JSON.parse(text);
	if (result.event === 'changes') receiveChanges(result);
	else if (pushListeners[result.event]) pushListeners[result.event](result);
});

onGameplayPush('projectRestored', () => gameplay.projects++);

onGameplayPush('copyErrors', ({ errors }: { errors: string[] }) =>
	showError(`Not made in this level: ${errors.join('. ')}`)
);

export function request<T = any>(op: string, args: Record<string, unknown> = {}): Promise<T> {
	if (!inEngine) return Promise.reject(new Error('Open VeniceEditor in the game to use this'));
	gameplay.busy++;
	// No time limit: a change can wait for the server to read the weapon records, and it is applied then. Gameplay.lua
	// answers every request that is still open when the level ends.
	return window.vext.request<T>('Gameplay', { ...args, op }, 0).finally(() => gameplay.busy--);
}

export function openGameplay(kind: GameplayKind, path = '', placement = '') {
	showGameplay({ kind, path, placement });
}

export function showGameplay(target: GameplayTarget) {
	signals.openGameplay.emit(target);
}

export async function loadCatalog(kind: GameplayKind) {
	const result = await request<{ rows: GameplayRow[]; coverage?: string }>('catalog', { kind });
	return { rows: asList<GameplayRow>(result.rows), coverage: result.coverage || '' };
}

// The variants of a weapon share the blueprint.
export function rowKey(row: GameplayRow) {
	return recordKey(row) + (row.variant ? '/' + row.variant : '');
}

export function recordOfRow({ partition, instance }: RecordRef): RecordRef {
	return { partition, instance };
}

export function rowTarget({ kind, path, name, partition, instance, variant }: GameplayRow): GameplayTarget {
	return { kind, path, name, partition, instance, variant };
}

function targetKey({ path, instance, variant }: GameplayTarget) {
	return [path, instance, variant]
		.map((part) => part || '')
		.join('/')
		.toLowerCase();
}

export function targetName(target: GameplayTarget) {
	return gameplay.names[targetKey(target)] || target.name || target.path.split('/').pop() || '';
}

const openAssets = new Map<string, Promise<Omit<GameplayAsset, 'placement'>>>();

// A document and its Details window open together and share one request.
function readAsset({ kind, path, partition, instance, variant }: GameplayTarget) {
	const key = [kind, path, partition, instance, variant].join();
	let asset = openAssets.get(key);
	if (!asset) {
		asset = request('asset', { kind, path, partition, instance, variant })
			.then(({ row, links }) => ({ row, links: asList<GameplayLink>(links) }))
			.finally(() => openAssets.delete(key));
		openAssets.set(key, asset);
	}
	return asset;
}

export async function loadAsset(target: GameplayTarget): Promise<GameplayAsset> {
	const { row, links } = await readAsset(target);
	Vue.set(gameplay.names, targetKey(target), row.name);
	return { row, links, placement: target.placement || '' };
}

let changesRead: Promise<void> | null = null;

// The server sends every later state by itself, so one answer is enough.
export function loadChanges() {
	if (!changesRead) {
		changesRead = request('changes').then(receiveChanges);
		changesRead.catch(() => (changesRead = null));
	}
	return changesRead;
}

export function fieldKey(target: FieldTarget) {
	return recordKey(target) + '/' + target.field.toLowerCase();
}

const changesByRecord = new WeakMap<readonly GameplayChange[], Map<string, GameplayChange[]>>();

// The changes of the target's record. A list of changes stays as it is, so it is sorted by record only once.
function recordChanges(changes: readonly GameplayChange[], target: RecordRef): readonly GameplayChange[] {
	let records = changesByRecord.get(changes);
	if (!records) {
		records = new Map();
		for (const change of changes) {
			const key = recordKey(change);
			const others = records.get(key);
			if (others) others.push(change);
			else records.set(key, [change]);
		}
		changesByRecord.set(changes, records);
	}
	return records.get(recordKey(target)) || [];
}

export function changeFor(target: FieldTarget) {
	const key = fieldKey(target);
	return recordChanges(gameplay.changes, target).find((change) => fieldKey(change) === key);
}

export interface FieldState {
	value: unknown;
	// What Restore inherited gives.
	stock: unknown;
	changed: boolean;
	change?: GameplayChange;
}

export function keysOf(path: string): string[] {
	return path.match(/[^.[\]]+/g) || [];
}

// The part of a list or vector change that a field below it names, such as [2].UnlockAsset or .z.
function valueBelow(value: unknown, path: string) {
	return keysOf(path).reduce((item: any, key) => (item ? item[key] : undefined), value);
}

function withPart(value: any, [key, ...below]: string[], part: unknown): any {
	if (key === undefined) return part;
	if (!value || typeof value !== 'object') return value;
	const copy = Array.isArray(value) ? [...value] : { ...value };
	copy[key] = withPart(value[key], below, part);
	return copy;
}

export function isPart(key: string, whole: string) {
	return key.startsWith(whole) && '.['.includes(key[whole.length]);
}

// The change that holds a field: its own, or that of the list or vector it is part of.
function holding(changes: readonly GameplayChange[], target: FieldTarget) {
	const key = fieldKey(target);
	return recordChanges(changes, target).find((change) => {
		const other = fieldKey(change);
		return key === other || isPart(key, other);
	});
}

// A list or vector with the changes that only its parts have.
function withParts(value: unknown, target: FieldTarget, changes: readonly GameplayChange[], side: 'value' | 'stock') {
	const key = fieldKey(target);
	const parts = recordChanges(changes, target).filter((change) => isPart(fieldKey(change), key));
	const below = (part: GameplayChange) => keysOf(part.field.slice(target.field.length));
	return parts.reduce((whole, part) => withPart(whole, below(part), part[side]), value);
}

// Changes that were undone or reset. A partition that was read during such a change still has the changed value.
let removedChanges: readonly GameplayChange[] = [];

function rememberRemoved(changes: readonly GameplayChange[]) {
	const keys = new Set(changes.map(fieldKey));
	const removed = gameplay.changes.filter((change) => !keys.has(fieldKey(change)));
	removed.forEach((change) => keys.add(fieldKey(change)));
	removedChanges = removed.concat(removedChanges.filter((change) => !keys.has(fieldKey(change))));
}

function unchangedValue(target: FieldTarget, loaded: unknown) {
	const removed = holding(removedChanges, target);
	return removed
		? valueBelow(removed.stock, target.field.slice(removed.field.length))
		: withParts(loaded, target, removedChanges, 'stock');
}

// The state without the edits that wait for their answer.
export function storedState(target: FieldTarget, loaded: unknown): FieldState {
	const change = holding(gameplay.changes, target);
	if (change) {
		const below = target.field.slice(change.field.length);
		const value = valueBelow(change.value, below);
		const stock = valueBelow(change.stock, below);
		return { value, stock, changed: JSON.stringify(value) !== JSON.stringify(stock), change };
	}

	const source = gameplay.sources[target.instance.toLowerCase()];
	const unchanged = unchangedValue(target, loaded);
	const inherited: unknown = source ? storedState({ ...source, field: target.field }, unchanged).value : unchanged;
	const value = withParts(inherited, target, gameplay.changes, 'value');
	const stock = withParts(inherited, target, gameplay.changes, 'stock');
	return { value, stock, changed: value !== stock && JSON.stringify(value) !== JSON.stringify(stock), change };
}

// A record, then the record that it is a copy of, then the one that this is a copy of, and so on.
export function withSources(record: RecordRef): RecordRef[] {
	const source = gameplay.sources[record.instance.toLowerCase()];
	return source ? [record, ...withSources(source)] : [record];
}

// The records whose waiting edits a field shows. An edit for one item can name the record that its copy comes from.
function editedKeys(target: FieldTarget) {
	return withSources(target).map((record) => fieldKey({ ...record, field: target.field }));
}

function withWaiting(state: FieldState, target: FieldTarget): FieldState {
	const [own, ...sources] = editedKeys(target);
	let value = state.value;
	for (const edit of gameplay.waiting) {
		const edited = fieldKey(edit);
		const isStock = !('value' in edit);
		for (const key of edit.scope === 'weapon' || edit.scope === 'vehicle' ? [own, ...sources] : [own]) {
			if (key === edited || isPart(key, edited)) {
				value = isStock ? state.stock : valueBelow(edit.value, target.field.slice(edit.field.length));
			} else if (isPart(edited, key)) {
				const below = edit.field.slice(target.field.length);
				value = withPart(value, keysOf(below), isStock ? valueBelow(state.stock, below) : edit.value);
			}
		}
	}
	return { ...state, value, changed: JSON.stringify(value) !== JSON.stringify(state.stock) };
}

// loaded is the value read from the partition. After a live edit the partition can already hold the new value, so the
// change record keeps the stock value. A copied record without a change of its own has the value of its source. An edit
// that waits for its answer shows at once, so the next one starts from it.
export function fieldState(target: FieldTarget, loaded: unknown): FieldState {
	const state = storedState(target, loaded);
	return gameplay.waiting.length ? withWaiting(state, target) : state;
}

// Shows the values that run writes until it ends.
export async function showWaiting<T>(edits: WaitingEdit[], run: () => Promise<T>) {
	gameplay.waiting = gameplay.waiting.concat(edits);
	try {
		return await run();
	} finally {
		gameplay.waiting = gameplay.waiting.filter((edit) => !edits.includes(edit));
	}
}

// The fields of a record that have a change, had one or wait for one, also those of a record that it is a copy of.
export function editedFields(record: RecordRef) {
	const lists = [gameplay.changes, removedChanges];
	const found = withSources(record).flatMap((each) => lists.flatMap((list) => recordChanges(list, each)));
	const waiting = gameplay.waiting.filter((edit) => recordKey(edit) === recordKey(record));
	const types = new Map([...waiting, ...found].map(({ field, type }) => [field, type] as const));
	return Array.from(types, ([field, type]) => ({ field, type }));
}

export function changesFor(asset: GameplayAsset) {
	const path = asset.row.path.toLowerCase();
	return gameplay.changes.filter((change) => change.kind === asset.row.kind && change.path.toLowerCase() === path);
}

// The confirmed uses of each shared target, so the prompt only repeats when they change.
const confirmed = new Map<string, string>();

function usesKey(uses: GameplayLink[]) {
	return uses
		.map((use) => [use.partition, use.instance, use.variant].join('/'))
		.sort()
		.join(',');
}

// The indexed records that reference an instance. complete is false when the index covers only part of the game.
export async function usesOf(partition: string, instance: string) {
	const result = await request<{ uses: GameplayLink[]; complete: boolean; coverage?: string }>('uses', {
		partition,
		instance
	});
	return {
		uses: asList<GameplayLink>(result.uses),
		complete: !!result.complete,
		coverage: result.coverage || ''
	};
}

async function askShared(target: FieldTarget, name: string) {
	const { uses, complete, coverage } = await usesOf(target.partition, target.instance);
	const key = fieldKey(target);
	// The index never claims to be complete, so only known sharing asks. The page of a weapon names its variants.
	if (new Set(uses.map(recordKey)).size <= 1) return true;
	if (confirmed.get(key) === usesKey(uses)) return true;
	const accepted = await new Promise<boolean>((resolve) => {
		gameplay.prompt = { name, uses, complete, coverage, resolve };
	});
	gameplay.prompt = null;
	if (accepted) confirmed.set(key, usesKey(uses));
	return accepted;
}

const questions = new Map<string, Promise<boolean>>();
let lastQuestion: Promise<unknown> = Promise.resolve();

// The edits of one field share its question. The questions of other fields come after it.
function confirmShared(target: FieldTarget, name: string) {
	const key = fieldKey(target);
	const open = questions.get(key);
	if (open) return open;
	const question = lastQuestion.then(() => askShared(target, name)).finally(() => questions.delete(key));
	questions.set(key, question);
	lastQuestion = question.catch(() => undefined);
	return question;
}

// The server's reply to an op. steps holds the states of the fields and copies it changed, before and after it.
export interface OpReply {
	change?: GameplayChange;
	instance?: string;
	// The edit made copies, so the references of the open weapon changed.
	copied?: boolean;
	steps: OpStep[];
}

interface OpStep {
	// The field that changed. None for a copy.
	id?: string;
	before?: GameplayChange;
	after?: GameplayChange;
}

// The server takes each field once in the steps of an entry.
export function joinSteps<T extends OpReply>(earlier: T, later: T): T {
	const steps = asList(earlier.steps).slice();
	for (const step of asList(later.steps)) {
		const index = step.id ? steps.findIndex(({ id }) => id === step.id) : -1;
		const [first] = index < 0 ? [step] : steps.splice(index, 1);
		steps.push({ ...step, before: first.before });
	}
	return { ...later, steps };
}

const refusals: string[] = [];

export function showRefusal(error: unknown, path?: string) {
	refusals.push(errorText(error));
	showError(error, path);
}

/**
 * Waits until the server answered every open request and the edits that follow from them, so a save or build includes
 * them. Rejects when an edit was refused.
 */
export async function settleGameplayEdits() {
	const before = refusals.length;
	await settleServerEdits();
	while (gameplay.busy) {
		await new Promise((resolve) => window.setTimeout(resolve, 50));
		await settleServerEdits();
	}
	if (refusals.length > before) throw new Error("A change wasn't saved: " + refusals.pop());
}

// The values that an undo or a redo of an op writes.
function stepEdits(steps: OpStep[], undo: boolean): WaitingEdit[] {
	const ordered = asList(steps).slice();
	if (undo) ordered.reverse();
	return ordered.flatMap(({ before, after }) => {
		const target = before || after;
		if (!target) return [];
		const { partition, instance, field } = target;
		const state = undo ? before : after;
		return [state ? { partition, instance, field, value: state.value } : { partition, instance, field }];
	});
}

// Runs an op as one History entry called name. Undo and redo send its steps back with the 'set' op. A refusal is shown
// in the document of args.path. A function for args is called when the earlier edits are answered. Ops with the
// same merge key are one entry, see ServerEditCommand. finish sends the op, and can add to its reply before the next edit
// goes to the server.
export function runOp<T extends OpReply = OpReply>(
	name: string,
	op: string,
	args: { path?: string; [key: string]: unknown } | (() => Record<string, unknown>),
	path = typeof args === 'function' ? '' : args.path,
	merge?: EditMerge,
	finish: (send: () => Promise<T>) => Promise<T> = (send) => send()
) {
	clearError(path);
	const command = new ServerEditCommand<T>(
		name,
		() => finish(async () => request<T>(op, typeof args === 'function' ? args() : args)),
		({ steps }, undo) => showWaiting(stepEdits(steps, undo), () => request('set', { steps, undo })),
		(error) => showRefusal(error, path),
		merge && { ...merge, join: joinSteps }
	);
	window.editor.execute(command);
	return command.reply;
}

// The args that name the weapon of an op that changes the weapon itself.
export function weaponArgs({ kind, path, sharedUnlock }: GameplayRow) {
	return { kind, path, weapon: sharedUnlock };
}

// The args that name the vehicle of an op.
export function vehicleArgs(row: GameplayRow) {
	return { kind: row.kind, path: row.path, vehicle: recordOfRow(row) };
}

// The changes that each answer about a vehicle was read with.
const readWith: Record<string, { changes: typeof gameplay.changes; done: Promise<void> }> = {};

// Asks about a vehicle, and asks again after an edit. Resolves when the answer is there.
export function readAgain<T>(
	op: string,
	row: GameplayRow,
	receive: (reply: T) => void,
	fail: (error: unknown) => void = console.error
): Promise<void> {
	const key = op + ' ' + recordKey(row);
	const { changes } = gameplay;
	if (readWith[key]?.changes === changes) return readWith[key].done;

	const read = { changes, done: Promise.resolve() };
	readWith[key] = read;
	read.done = request<T>(op, vehicleArgs(row))
		.then((reply) => {
			if (readWith[key] === read) receive(reply);
		})
		.catch((error) => {
			if (readWith[key] !== read) return;
			fail(error);
			// The next call tries again.
			delete readWith[key];
		});
	return read.done;
}

// The next readAgain asks also without an edit.
export function forgetAnswer(op: string, vehicle: RecordRef) {
	delete readWith[op + ' ' + recordKey(vehicle)];
}

// The answers about the vehicles, and why the last one did not come, by the key of the vehicle.
interface VehicleAnswers<T> {
	of: Record<string, T>;
	errors: Record<string, string>;
}

// readAgain for an answer that is kept in a store, with the error when it does not come.
export function refreshAnswer<R, T>(
	{ of, errors }: VehicleAnswers<T>,
	op: string,
	row: GameplayRow,
	convert: (reply: R) => T
) {
	const key = recordKey(row);
	return readAgain<R>(
		op,
		row,
		(reply) => {
			Vue.set(of, key, Object.freeze(convert(reply)));
			Vue.delete(errors, key);
		},
		(error) => Vue.set(errors, key, errorText(error))
	);
}

// The args of an op that changes only this weapon or this vehicle.
export function itemArgs(row: GameplayRow) {
	return row.kind === 'vehicle' ? { ...vehicleArgs(row), scope: 'vehicle' } : weaponArgs(row);
}

export type ItemArgs = ReturnType<typeof itemArgs>;

// Puts an op that the server has run already into the History. The first execute only keeps its reply for undo. Gives the
// entry with a function, because Vue would observe the entry itself.
export function addToHistory(name: string, result: OpReply) {
	const command = new ServerEditCommand<OpReply>(
		name,
		() => Promise.resolve({ ...result, steps: asList(result.steps) }),
		({ steps }, undo) => request('set', { steps, undo }),
		showRefusal
	);
	window.editor.execute(command);
	return () => command;
}

const answerTimeout = 180000;

// What waits for a push of the server, by the key of the request.
const waiters: Record<string, ((result: any) => void)[]> = {};

// Sends a request that is answered by its reply, when that has a report, or by a later push that settle gets with this
// key. The push can come in one batch with the reply, before the code that waits for the reply runs, so its waiter must
// exist first.
export async function requestAnswer(key: string, op: string, args: Record<string, unknown>) {
	let receive!: (result: any) => void;
	const pushed = new Promise<any>((resolve) => (receive = resolve));
	waiters[key] = (waiters[key] || []).concat(receive);
	try {
		const reply = await request(op, args);
		if (reply.report) return reply;
		const noAnswer = new Promise<never>((_, reject) => {
			setTimeout(() => reject(new Error("The server didn't answer. Try again.")), answerTimeout);
		});
		const result = await Promise.race([pushed, noAnswer]);
		if (result.error) throw new Error(result.error);
		return { ...reply, ...result };
	} finally {
		waiters[key] = waiters[key].filter((waiter) => waiter !== receive);
		if (!waiters[key].length) delete waiters[key];
	}
}

let builds = 0;

// The push that brings the result of a build has the key in id.
export function requestBuild(op: string, args: Record<string, unknown>) {
	const build = 'build' + ++builds;
	return requestAnswer(build, op, { ...args, build });
}

export function settle(key: string, result: any) {
	(waiters[key] || []).forEach((receive) => receive(result));
}

// Resolves to null when the user cancels the scope prompt. Rejects with the server's reason when the edit is refused.
// The History shows name. reread reads the records again when the server made copies for the edit.
export async function editField(
	asset: GameplayAsset,
	target: FieldTarget,
	value: unknown,
	scope: GameplayScope = 'shared',
	name: string = target.field,
	reread?: () => Promise<unknown>
): Promise<GameplayChange | null> {
	const { path } = asset.row;
	clearError(path);
	// A stock weapon has no copies of its own. An edit of a record that other weapons use asks like any shared edit.
	const isStock = scope === 'weapon' && asset.row.origin !== 'project';
	if (isStock) scope = 'shared';
	const isConfirmed = scope !== 'shared' || !!changeFor(target);
	const edit: WaitingEdit = { ...target, path, value, scope };
	edit.confirmed = isConfirmed ? Promise.resolve(true) : confirmShared(target, name);
	return showWaiting([edit], async () => {
		try {
			if (!(await edit.confirmed)) return null;
		} catch (error) {
			showRefusal(error, path);
			throw error;
		}
		const result = await runOp('Edit ' + name, 'edit', {
			kind: asset.row.kind,
			path,
			partition: target.partition,
			instance: target.instance,
			field: target.field,
			value,
			scope,
			weapon: scope === 'weapon' ? asset.row.sharedUnlock : undefined
		});
		edit.change = result.change;
		if (result.copied && reread) await reread();
		return result.change || null;
	});
}

function runChangeOp(name: string, op: string, path: string | undefined, change: () => GameplayChange | undefined) {
	const args = () => {
		const { id } = change() || {};
		// The edit that waited was refused, or it left no change.
		if (!id) throw new Error(errorOf(path || '') || 'This value has no change to restore.');
		return { change: id };
	};
	return runOp(name, op, args, path).then(
		() => undefined,
		() => undefined
	);
}

export async function resetField(target: FieldTarget, name: string = target.field) {
	const key = fieldKey(target);
	const edit = [...gameplay.waiting].reverse().find((item) => fieldKey(item) === key && 'value' in item);
	const change = changeFor(target);
	if (!edit && !change) return;
	await showWaiting([{ ...target, scope: edit?.scope }], async () => {
		if (edit && !(await edit.confirmed)) return;
		await runChangeOp('Restore ' + name, 'reset', edit ? edit.path : change!.path, () =>
			edit?.change?.field === target.field ? edit.change : changeFor(target)
		);
	});
}

export function resetChange(change: GameplayChange, name: string = change.field) {
	return runChangeOp('Restore ' + name, 'reset', change.path, () => change);
}

// The current engine values of the targets.
export async function readValues(targets: FieldTarget[]) {
	const result = await request<{ values: FieldValue[] }>('read', { targets });
	return asList<FieldValue>(result.values);
}

// The window that makes a new item shows a refusal of the server under this name.
export const newItem = 'new item';

// Makes a new weapon from another one, which stays as it is.
export async function createWeapon(source: GameplayRow, name: string): Promise<GameplayTarget> {
	const reply = await runOp<OpReply & { row: GameplayRow }>(
		'Create ' + name,
		'createWeapon',
		{ ...source.unlock, name },
		newItem
	);
	return rowTarget(reply.row);
}

// Loads the blueprint of an object that the level does not have.
async function getInstalled(item: ObjectItem): Promise<RecordRef> {
	clearError(newItem);
	try {
		const { blueprint } = await window.vext.request('GetObject', { item, place: true }, 0);
		if (!blueprint) throw new Error("This level can't have this vehicle.");
		return { partition: blueprint.partitionGuid, instance: blueprint.instanceGuid };
	} catch (error) {
		showError(error, newItem);
		throw error;
	}
}

// Makes a new vehicle from another one, which stays as it is.
export async function createVehicle(source: GameplayRow, name: string): Promise<GameplayTarget> {
	const vehicle = source.installed ? await getInstalled(source.installed) : recordOfRow(source);
	const reply = await runOp<OpReply & { row: GameplayRow }>(
		'Create ' + name,
		'createVehicle',
		{ kind: 'vehicle', vehicle, name },
		newItem
	);
	return rowTarget(reply.row);
}

async function instanceIn(fbPartition: FBPartition, instance: string) {
	try {
		await fbPartition.data;
	} catch {
		return null;
	}
	return fbPartition.getInstance(new Guid(instance)) || null;
}

// Reads one instance through the existing partition lookup. In the game the server's PartitionSerializer serves it.
// An imported reference can name the wrong partition, so a miss falls back to the server's lookup by instance guid,
// as ReferenceProperty does.
export async function readInstance(partition: string, instance: string, name = ''): Promise<Instance | null> {
	const fbdMan = window.editor.fbdMan;
	const partitionGuid = new Guid(partition);
	const fbPartition =
		fbdMan.getPartition(partitionGuid) || fbdMan.registerPartition(name || partition, partitionGuid, instance);
	const found = await instanceIn(fbPartition, instance);
	if (found) return found;
	return instanceIn(fbdMan.registerPartition(instance, new Guid(instance), instance), instance);
}
