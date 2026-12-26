/**
 * Edits of level connection arrays and the objects added to the level, owned by a LevelData or SubWorldData partition's
 * primary instance.
 *
 * The server keeps one record per owner with the edits compacted against the original arrays
 * (ext/Server/LevelConnections.lua). Each edit is a History entry: undo and redo set the owner's edits back to the
 * ones the server replied with, and the server refuses that when another author changed them since.
 * Accepted edits reach the game only through a project build. In the standalone browser edits stay in the page.
 */
import Vue from 'vue';
import { onGameplayPush, request } from '@/script/modules/Gameplay';
import { IEbxElement, newElementKey } from '@/script/modules/StructuralOverrides';
import { errorText } from '@/script/modules/Utils';
import { asList, inEngine, ReplyError } from '@/script/modules/VEXT';
import ServerEditCommand, { settleServerEdits } from '@/script/commands/ServerEditCommand';
import {
	BlueprintConnection,
	ConnectionEndRef,
	ConnectionKind,
	connectionKey,
	hashName
} from '@/script/modules/BlueprintConnections';

/** An end without a partition is an object that the author placed: instanceGuid is its id in the editor. */
export type WireEnd = ConnectionEndRef;

export interface LevelWire {
	source: WireEnd;
	target: WireEnd;
	/** Events only. */
	targetType?: number;
}

/**
 * index is the original 1-based slot of that kind, 0 for an addition, or -n for the n-th current addition across
 * kinds. Deletion omits after, addition omits before.
 */
export interface LevelEdit {
	kind: ConnectionKind;
	index: number;
	before?: LevelWire;
	after?: LevelWire;
}

export interface LevelOwnerRef {
	partitionGuid: string;
	instanceGuid: string;
}

/** All edits of one owner. objects are the entities that the author added to its `objects` array. */
interface OwnerEdits {
	edits: LevelEdit[];
	objects: IEbxElement[];
}

/** A request to the server. insertAt places an addition among the current additions, 1-based. */
interface LevelRequest extends LevelEdit {
	insertAt?: number;
}

interface LevelOwnerState extends LevelOwnerRef, OwnerEdits {
	/** As stored by the server. In the standalone browser, the requests in the order they were made. */
	edits: LevelRequest[];
	buildRequired: boolean;
	/** Own requests not confirmed yet, in the order they were made. Each is relative to the state before it. */
	pending: LevelRequest[];
	/** Standalone browser: the edits exist only in this page. */
	local: boolean;
	error: string;
}

export interface LevelConnection extends BlueprintConnection {
	/** The index a request for this connection uses: the original slot, or -n for the n-th addition. */
	editIndex: number;
	/** Changed by an own request that the server has not confirmed yet. */
	pending: boolean;
	/** An original slot that an edit replaced. */
	changed: boolean;
}

interface OwnerRecord extends LevelOwnerRef, OwnerEdits {
	buildRequired: boolean;
}

// The server's generation changes when its records are replaced, by a project load or a map change.
interface Reply {
	generation?: number;
}

// before is the owner's edits before the request, record holds them after it.
interface EditReply extends Reply {
	record: OwnerRecord;
	before: OwnerEdits;
}

export const levelConnections = Vue.observable({
	owners: {} as Record<string, LevelOwnerState>,
	error: '',
	online: inEngine,
	// The server's records are loaded and current. Edits wait for this.
	synced: false,
	// The types that can be added to a level, each with its default values.
	objectTypes: {} as Record<string, EBX.JSON.Instance>,
	// A Test Build runs: the level arrays already hold the built edits, so the server sends no records.
	testing: false
});

let loading: Promise<void> | null = null;
let serverGeneration: number | undefined;
// Counts refused requests, so a save can tell whether one it waited for was refused.
let refusals = 0;

export function ownerKey(owner: LevelOwnerRef) {
	return (owner.partitionGuid + '/' + owner.instanceGuid).toUpperCase();
}

function stateOf(owner: LevelOwnerRef): LevelOwnerState {
	const key = ownerKey(owner);
	if (!levelConnections.owners[key]) {
		Vue.set(levelConnections.owners, key, {
			partitionGuid: owner.partitionGuid.toUpperCase(),
			instanceGuid: owner.instanceGuid.toUpperCase(),
			edits: [],
			objects: [],
			buildRequired: true,
			pending: [],
			local: !levelConnections.online,
			error: ''
		});
	}
	return levelConnections.owners[key];
}

// The server answers in the order it was asked, so the latest record is the current one.
function receiveRecord(record: OwnerRecord) {
	const state = stateOf(record);
	state.edits = asList<LevelEdit>(record.edits);
	state.objects = asList<IEbxElement>(record.objects);
	state.buildRequired = record.buildRequired !== false;
}

function receiveReset(records: OwnerRecord[], generation: number | undefined, testing = false) {
	serverGeneration = generation;
	levelConnections.synced = true;
	levelConnections.testing = testing;

	for (const state of Object.values(levelConnections.owners)) {
		state.edits = [];
		state.objects = [];
		state.error = '';
	}
	records.forEach((record) => receiveRecord(record));
}

function reload() {
	loading = loadRecords();
	// The failure stays in levelConnections.error.
	loading.catch(() => undefined);
}

// The edits are unknown until a new snapshot arrives, so nothing can be edited meanwhile.
function resync() {
	levelConnections.synced = false;
	reload();
}

// False for a reply or push from other server records than the loaded ones, after starting a resync.
function isCurrent(result: Reply) {
	if (result.generation === serverGeneration) {
		return true;
	}
	resync();
	return false;
}

onGameplayPush('levelConnection', (result: EditReply) => {
	if (levelConnections.synced && isCurrent(result) && result.record) {
		receiveRecord(result.record);
	}
});

onGameplayPush('levelConnections', (result) => receiveReset(asList<OwnerRecord>(result.records), result.generation));

const loadFailure = 'Could not load the level connection edits: ';

async function loadRecords() {
	try {
		const result = await request<{
			records: OwnerRecord[];
			objectTypes: Record<string, EBX.JSON.Instance>;
			generation?: number;
			testing?: boolean;
		}>('levelConnections');
		const records = asList<OwnerRecord>(result.records);
		levelConnections.objectTypes = result.objectTypes;
		const testing = result.testing === true;

		if (levelConnections.error.startsWith(loadFailure)) {
			levelConnections.error = '';
		}

		if (
			levelConnections.synced &&
			result.generation === serverGeneration &&
			!testing &&
			!levelConnections.testing
		) {
			records.forEach((record) => receiveRecord(record));
		} else {
			receiveReset(records, result.generation, testing);
		}
	} catch (error) {
		levelConnections.error = loadFailure + errorText(error);
		loading = null;
		throw error;
	}
}

/** Loads the server's records once. Pushes keep them current after that. Rejects when they could not be loaded. */
export async function loadLevelConnections() {
	if (levelConnections.online) await (loading = loading || loadRecords());
}

export async function watchOwner(owner: LevelOwnerRef): Promise<LevelOwnerState> {
	await loadLevelConnections();
	return stateOf(owner);
}

export function wireOf(
	connection: Pick<BlueprintConnection, 'kind' | 'targetType'> & Pick<LevelWire, 'source' | 'target'>
): LevelWire {
	const end = (ref: ConnectionEndRef): WireEnd => ({
		partitionGuid: ref.partitionGuid.toUpperCase(),
		instanceGuid: ref.instanceGuid.toUpperCase(),
		id: ref.id | 0
	});

	const wire: LevelWire = { source: end(connection.source), target: end(connection.target) };
	if (connection.kind === 'event' && connection.targetType !== null) {
		wire.targetType = connection.targetType;
	}
	return wire;
}

function setWire(connection: LevelConnection, wire: LevelWire) {
	connection.source = { ...wire.source, name: hashName(wire.source.id) };
	connection.target = { ...wire.target, name: hashName(wire.target.id) };
	connection.targetType = wire.targetType === undefined ? null : wire.targetType;
}

function activeAdditions(list: LevelConnection[]) {
	return list.filter((connection) => connection.added && !connection.removed);
}

function applyEdit(list: LevelConnection[], edit: LevelRequest, pending: boolean) {
	if (edit.index > 0) {
		let slot = list.find((c) => !c.added && c.kind === edit.kind && c.index === edit.index);

		// The reader skips original slots with a missing end, so an edit can name a slot that is not listed.
		if (!slot) {
			if (!edit.after) {
				return;
			}
			slot = { kind: edit.kind, key: edit.kind + ':' + edit.index, index: edit.index } as LevelConnection;
			slot.editIndex = edit.index;
			slot.added = false;
			list.push(slot);
		}

		if (edit.after) {
			setWire(slot, edit.after);
			slot.removed = false;
			slot.changed = slot.changed || !pending;
		} else {
			slot.removed = true;
		}
		slot.pending = slot.pending || pending;
		return;
	}

	if (edit.index === 0) {
		if (!edit.after) {
			return;
		}

		const addition = { kind: edit.kind, index: null, added: true, removed: false } as LevelConnection;
		addition.changed = false;
		addition.pending = pending;
		setWire(addition, edit.after);

		const next = edit.insertAt ? activeAdditions(list)[edit.insertAt - 1] : undefined;
		if (next) {
			list.splice(list.indexOf(next), 0, addition);
		} else {
			list.push(addition);
		}
		return;
	}

	const addition = activeAdditions(list)[-edit.index - 1];
	if (!addition) {
		return;
	}

	addition.pending = addition.pending || pending;
	if (edit.after) {
		setWire(addition, edit.after);
	} else if (pending) {
		addition.removed = true;
	} else {
		list.splice(list.indexOf(addition), 1);
	}
}

/**
 * The owner's connections with its edits and own pending requests applied. base is the unfiltered original list
 * from readPartition. Removed slots stay, flagged. Additions follow the original slots in their order.
 */
export function applyLevelEdits(owner: LevelOwnerRef, base: BlueprintConnection[]): LevelConnection[] {
	const list: LevelConnection[] = base.map((connection) => ({
		...connection,
		editIndex: connection.index || 0,
		pending: false,
		changed: false
	}));

	const state = levelConnections.owners[ownerKey(owner)];
	if (!state) {
		return list;
	}

	state.edits.forEach((edit) => applyEdit(list, edit, false));
	state.pending.forEach((edit) => applyEdit(list, edit, true));

	activeAdditions(list).forEach((addition, i) => (addition.editIndex = -(i + 1)));

	// Keyed by wire, so a key survives the removal of an earlier addition. Repeated wires get a count.
	const seen: Record<string, number> = {};
	for (const addition of list.filter((c) => c.added)) {
		const wireKey = addition.kind + ':add:' + connectionKey(addition);
		seen[wireKey] = (seen[wireKey] || 0) + 1;
		addition.key = wireKey + ':' + seen[wireKey];
		if (addition.removed) {
			addition.editIndex = 0;
		}
	}

	return list;
}

function refuse(state: LevelOwnerState, error: unknown) {
	const message = errorText(error);
	state.error = message;
	levelConnections.error = message;
	refusals++;

	// No answer can still mean the server took the request.
	const reply = (error as ReplyError).reply;
	if (!reply) {
		reload();
	} else {
		isCurrent(reply);
	}
}

function receive(state: LevelOwnerState, reply: EditReply) {
	if (isCurrent(reply)) {
		receiveRecord(reply.record);
		state.error = '';
	}
	return reply;
}

function editsOf({ edits, objects }: OwnerEdits): OwnerEdits {
	return { edits, objects };
}

function setEdits(state: LevelOwnerState, expect: OwnerEdits, next: OwnerEdits): Promise<EditReply> {
	if (state.local) {
		Object.assign(state, next);
		return Promise.resolve({ record: { ...state }, before: expect });
	}

	const { partitionGuid, instanceGuid } = state;
	return request<EditReply>('setLevelConnection', {
		partitionGuid,
		instanceGuid,
		generation: serverGeneration,
		expect,
		next
	}).then((reply) => receive(state, reply));
}

// Undo and redo set the edits that the reply holds.
function editCommand(state: LevelOwnerState, name: string, first: () => Promise<EditReply>, mergeKey?: string) {
	return new ServerEditCommand<EditReply>(
		name,
		first,
		(reply, undo) => {
			const after = editsOf(reply.record);
			return undo ? setEdits(state, after, reply.before) : setEdits(state, reply.before, after);
		},
		(error) => refuse(state, error),
		mergeKey ? { key: mergeKey, join: (earlier, later) => ({ ...later, before: earlier.before }) } : undefined
	);
}

// Resolves false when the server refused the edit.
function execute(command: ServerEditCommand<EditReply>) {
	window.editor.execute(command);
	return command.reply.then(
		() => true,
		() => false
	);
}

function isEditable(state: LevelOwnerState) {
	levelConnections.error = '';
	state.error = '';

	if (!state.local && !levelConnections.synced) {
		state.error = 'The level connection edits are not loaded. Reopen the graph to retry';
		levelConnections.error = state.error;
		return false;
	}
	return true;
}

function send(owner: LevelOwnerRef, edit: LevelRequest, name: string): Promise<boolean> {
	const state = stateOf(owner);
	if (!isEditable(state)) return Promise.resolve(false);

	// A request made before a project load or a map change is refused, also when it is sent after it.
	const generation = serverGeneration;
	const { partitionGuid, instanceGuid } = state;
	const { insertAt, ...change } = edit;

	const first = () => {
		if (state.local) {
			const now = editsOf(state);
			return setEdits(state, now, { ...now, edits: [...now.edits, edit] });
		}
		return request<EditReply>('editLevelConnection', {
			partitionGuid,
			instanceGuid,
			generation,
			edit: change,
			insertAt
		})
			.then((reply) => receive(state, reply))
			.finally(() => state.pending.splice(state.pending.indexOf(edit), 1));
	};

	if (!state.local) {
		state.pending.push(edit);
	}
	return execute(editCommand(state, name, first));
}

type Change = (now: OwnerEdits) => OwnerEdits;

// Replaces the edits of an owner. `change` gets the ones the server has when the step runs.
function changeCommand(state: LevelOwnerState, name: string, change: Change, mergeKey?: string) {
	const first = () => setEdits(state, editsOf(state), change(editsOf(state)));
	return editCommand(state, name, first, mergeKey);
}

function change(owner: LevelOwnerRef, name: string, change: Change, mergeKey?: string) {
	const state = stateOf(owner);
	if (!isEditable(state)) return Promise.resolve(false);
	return execute(changeCommand(state, name, change, mergeKey));
}

/**
 * Waits until the server answered every queued edit, undo and redo, so a save or build that follows includes them.
 * Rejects when one was refused.
 */
export async function settleLevelConnections() {
	const before = refusals;
	await settleServerEdits();

	if (refusals > before) {
		const reason = levelConnections.error ? ': ' + levelConnections.error : '';
		throw new Error('A level connection edit was not stored' + reason);
	}
}

/** One edit relative to the current state, pending requests included. Resolves false when refused. */
export function editLevelConnection(owner: LevelOwnerRef, edit: LevelEdit) {
	return send(owner, edit, 'Edit level wire');
}

export function addLevelConnection(owner: LevelOwnerRef, kind: ConnectionKind, wire: LevelWire) {
	return send(owner, { kind, index: 0, after: wire }, 'Add level wire');
}

export function removeLevelConnection(owner: LevelOwnerRef, connection: LevelConnection) {
	if (connection.removed || !connection.editIndex) {
		return Promise.resolve(false);
	}
	return send(
		owner,
		{ kind: connection.kind, index: connection.editIndex, before: wireOf(connection) },
		'Remove level wire'
	);
}

/** Rewires a connection, or restores a removed original slot with this wire. */
export function replaceLevelConnection(owner: LevelOwnerRef, connection: LevelConnection, wire: LevelWire) {
	if (!connection.editIndex) {
		return Promise.resolve(false);
	}

	const edit: LevelEdit = { kind: connection.kind, index: connection.editIndex, after: wire };
	if (!connection.removed) {
		edit.before = wireOf(connection);
	}
	return send(owner, edit, 'Rewire level wire');
}

export function levelObject(owner: LevelOwnerRef, id: string): IEbxElement | undefined {
	return stateOf(owner).objects.find((object) => object.guid.toLowerCase() === id);
}

/** Adds an object of one of the objectTypes to the owner. Resolves its graph id, or '' when refused. */
export async function addLevelObject(owner: LevelOwnerRef, type: string): Promise<string> {
	const realm = { value: window.editor.config.componentRealm(type) };
	const object: IEbxElement = { type, guid: newElementKey(), fields: { realm } };
	const added = await change(owner, 'Add ' + type, (now) => ({ ...now, objects: [...now.objects, object] }));
	return added ? object.guid.toLowerCase() : '';
}

/**
 * A history step for a copy of some objects. `copies` holds the guid of the copy by the graph id of the original. The
 * step makes the added objects and the wires between all of them. Placed objects come from the editor's own copy.
 */
export function copyLevelObjects(owner: LevelOwnerRef, name: string, copies: Record<string, string>) {
	const copyOf = (end: WireEnd) => ({ ...end, instanceGuid: copies[end.instanceGuid.toLowerCase()] });

	return changeCommand(stateOf(owner), name, (now) => {
		const wires = now.edits.flatMap(({ kind, after }) => {
			if (!after) return [];
			const wire = { ...after, source: copyOf(after.source), target: copyOf(after.target) };
			return wire.source.instanceGuid && wire.target.instanceGuid ? [{ kind, index: 0, after: wire }] : [];
		});
		const objects = now.objects.flatMap((object) => {
			const guid = copies[object.guid.toLowerCase()];
			return guid ? [{ ...object, guid }] : [];
		});
		return { edits: [...now.edits, ...wires], objects: [...now.objects, ...objects] };
	});
}

/** Removes added objects and every wire that ends at one of them. */
export function removeLevelObjects(owner: LevelOwnerRef, ids: string[]) {
	const isEnd = ({ instanceGuid }: WireEnd) => ids.includes(instanceGuid.toLowerCase());
	const isWired = (edit: LevelEdit) => !!edit.after && (isEnd(edit.after.source) || isEnd(edit.after.target));

	return change(owner, 'Remove ' + (ids.length === 1 ? 'object' : ids.length + ' objects'), (now) => ({
		edits: now.edits
			.filter((edit) => edit.index > 0 || !isWired(edit))
			.map((edit) => (isWired(edit) ? { ...edit, after: undefined } : edit)),
		objects: now.objects.filter((object) => !ids.includes(object.guid.toLowerCase()))
	}));
}

/** Sets one field of an added object. field is a name, or names with dots for a value inside a struct. */
export function setLevelObjectField(owner: LevelOwnerRef, id: string, field: string, value: any) {
	const set = (object: IEbxElement) =>
		object.guid.toLowerCase() === id ? { ...object, fields: { ...object.fields, [field]: { value } } } : object;
	return change(owner, 'Edit ' + field, (now) => ({ ...now, objects: now.objects.map(set) }), id + '/' + field);
}
