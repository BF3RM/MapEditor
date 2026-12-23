/**
 * Edits of level connection arrays, owned by a LevelData or SubWorldData partition's primary instance.
 *
 * The server keeps one record per owner with the edits compacted against the original arrays
 * (ext/Server/LevelConnections.lua). Each edit is a History entry: undo and redo set the owner's edits back to the
 * ones the server replied with, and the server refuses that when another author changed them since.
 * Accepted edits reach the game only through a project build. In the standalone browser edits stay in the page.
 */
import Vue from 'vue';
import { onGameplayPush, request } from '@/script/modules/Gameplay';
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

/** A request to the server. insertAt places an addition among the current additions, 1-based. */
interface LevelRequest extends LevelEdit {
	insertAt?: number;
}

export interface LevelOwnerState extends LevelOwnerRef {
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

interface OwnerRecord extends LevelOwnerRef {
	edits: LevelEdit[];
	buildRequired: boolean;
}

// The server's generation changes when its records are replaced, by a project load or a map change.
interface Reply {
	generation?: number;
}

// before is the owner's edits before the request, record holds them after it.
interface EditReply extends Reply {
	record: OwnerRecord;
	before: LevelEdit[];
}

export const levelConnections = Vue.observable({
	owners: {} as Record<string, LevelOwnerState>,
	error: '',
	online: inEngine,
	// The server's records are loaded and current. Edits wait for this.
	synced: false,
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
	state.buildRequired = record.buildRequired !== false;
}

function receiveReset(records: OwnerRecord[], generation: number | undefined, testing = false) {
	serverGeneration = generation;
	levelConnections.synced = true;
	levelConnections.testing = testing;

	for (const state of Object.values(levelConnections.owners)) {
		state.edits = [];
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
		const result = await request<{ records: OwnerRecord[]; generation?: number; testing?: boolean }>(
			'levelConnections'
		);
		const records = asList<OwnerRecord>(result.records);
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
export async function watchOwner(owner: LevelOwnerRef): Promise<LevelOwnerState> {
	if (levelConnections.online) {
		loading = loading || loadRecords();
		await loading;
	}
	return stateOf(owner);
}

export function wireOf(connection: BlueprintConnection): LevelWire {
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

function editLocal(state: LevelOwnerState, edit: LevelRequest): EditReply {
	const before = state.edits;
	state.edits = [...before, edit];
	return { record: { ...state, edits: state.edits }, before };
}

function setEdits(state: LevelOwnerState, expect: LevelEdit[], edits: LevelEdit[]) {
	if (state.local) {
		state.edits = edits;
		return Promise.resolve();
	}

	const { partitionGuid, instanceGuid } = state;
	return request<EditReply>('setLevelConnection', {
		partitionGuid,
		instanceGuid,
		generation: serverGeneration,
		expect,
		edits
	}).then((reply) => receive(state, reply));
}

function send(owner: LevelOwnerRef, edit: LevelRequest, name: string): Promise<boolean> {
	const state = stateOf(owner);
	levelConnections.error = '';
	state.error = '';

	if (!state.local && !levelConnections.synced) {
		state.error = 'The level connection edits are not loaded. Reopen the graph to retry';
		levelConnections.error = state.error;
		return Promise.resolve(false);
	}

	// A request made before a project load or a map change is refused, also when it is sent after it.
	const generation = serverGeneration;
	const { partitionGuid, instanceGuid } = state;
	const { insertAt, ...change } = edit;

	const first = () => {
		if (state.local) {
			return Promise.resolve(editLocal(state, edit));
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

	const command = new ServerEditCommand<EditReply>(
		name,
		first,
		(reply, undo) => {
			const after = reply.record.edits;
			return undo ? setEdits(state, after, reply.before) : setEdits(state, reply.before, after);
		},
		(error) => refuse(state, error)
	);

	if (!state.local) {
		state.pending.push(edit);
	}
	window.editor.execute(command);
	return command.reply.then(
		() => true,
		() => false
	);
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
