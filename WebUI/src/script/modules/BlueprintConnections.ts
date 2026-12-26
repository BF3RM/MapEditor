/**
 * Reads a blueprint's EBX connections and edits them on one placed instance.
 *
 * The base comes from the blueprint partition (live serializer or WebX, the same data the
 * Inspector shows). The blueprint layer and the instance's own overrides go on top.
 *
 * Every edit is an add or remove record on the blueprint's `eventConnections`, `propertyConnections`
 * or `linkConnections`. A rewire is a remove and an add in one history step. A connection is named by
 * its connection key, not by array index, because a remove shifts the index of every later element.
 */
import Instance from '@/script/types/ebx/Instance';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { GameObject } from '@/script/types/GameObject';
import SetEBXFieldCommand, { dropEdit, IEbxEdit, recordEdit } from '@/script/commands/SetEBXFieldCommand';
import {
	addRecord,
	fieldStep,
	IEbxElement,
	IEbxRecord,
	IEbxRecordDraft,
	PathStep,
	removeRecord,
	withSteps
} from '@/script/modules/StructuralOverrides';
import type { BlueprintComponent } from '@/script/modules/BlueprintGraph';
import type { LevelGraphFocus } from '@/script/modules/LevelGraph';
import eventHashes from '@/data/eventHashes.json';

export type ConnectionKind = 'event' | 'property' | 'link';

export const connectionFields: Record<ConnectionKind, string> = {
	event: 'eventConnections',
	property: 'propertyConnections',
	link: 'linkConnections'
};

const connectionTypes: Record<ConnectionKind, string> = {
	event: 'EventConnection',
	property: 'PropertyConnection',
	link: 'LinkConnection'
};

export interface ConnectionEndRef {
	instanceGuid: string;
	partitionGuid: string;
	/** EventSpec.id for an event, sourceFieldId / targetFieldId otherwise: the name hash. */
	id: number;
}

export interface ConnectionEnd extends ConnectionEndRef {
	name: string;
}

export interface BlueprintConnection {
	kind: ConnectionKind;
	/** Stable identity: `event:3` for a base element, `event:add:<guid>` for an added one. */
	key: string;
	/** 1-based slot in the base array, null for an added connection. */
	index: number | null;
	source: ConnectionEnd;
	target: ConnectionEnd;
	/** EventConnectionTargetType, events only. */
	targetType: number | null;
	added: boolean;
	removed: boolean;
	/** The add record of an added connection: removing it drops this record. */
	addRecord?: IEbxRecord;
}

export interface BlueprintEbx {
	partition: FBPartition;
	blueprint: Instance;
	instances: Instance[];
	connections: BlueprintConnection[];
	/** Lowercase instance guid to lowercase partition guid, for each of `instances` outside `partition`. */
	instancePartitions?: Record<string, string>;
	/** Set on a level owner's graph read by LevelGraph.readLevelGraph. */
	level?: LevelGraphFocus;
	/** The objects of a level graph that the author added or placed. They are not in the level's data. */
	authored?: BlueprintComponent[];
}

const hashNames = eventHashes as Record<string, string>;

/** Frostbite's name hash, as used by FieldId and EventSpec.id. */
export function nameHash(name: string): number {
	let hash = 5381;
	for (let i = 0; i < name.length; i++) {
		hash = Math.imul(hash, 33) ^ name.charCodeAt(i);
	}
	return hash | 0;
}

export function hashName(id: number): string {
	return hashNames[String(id | 0)] || '0x' + (id >>> 0).toString(16).toUpperCase();
}

// The live serializer sends the hash as a number, WebX sends the name.
export function idOf(value: any): number {
	if (typeof value === 'number') {
		return value | 0;
	}
	if (typeof value === 'string' && /^-?\d+$/.test(value)) {
		return Number(value) | 0;
	}
	return nameHash(String(value || ''));
}

function fieldValue(fields: any, name: string): any {
	const field = fields && fields[name];
	return field instanceof Field ? field.value : undefined;
}

function readEnd(fields: any, kind: ConnectionKind, end: 'source' | 'target'): ConnectionEnd | null {
	const reference = fieldValue(fields, end);
	if (!(reference instanceof Reference)) {
		return null;
	}

	const raw =
		kind === 'event' ? fieldValue(fieldValue(fields, end + 'Event'), 'id') : fieldValue(fields, end + 'FieldId');
	const id = idOf(raw);

	return {
		instanceGuid: reference.instanceGuid.toString().toUpperCase(),
		partitionGuid: reference.partitionGuid.toString().toUpperCase(),
		id,
		name: hashName(id)
	};
}

function readBase(blueprint: Instance): BlueprintConnection[] {
	const out: BlueprintConnection[] = [];

	for (const kind of Object.keys(connectionFields) as ConnectionKind[]) {
		const list = fieldValue(blueprint.fields, connectionFields[kind]);
		if (!Array.isArray(list)) {
			continue;
		}

		list.forEach((element: Field<any>, i: number) => {
			const source = readEnd(element.value, kind, 'source');
			const target = readEnd(element.value, kind, 'target');
			if (!source || !target) {
				return;
			}

			const targetType = kind === 'event' ? fieldValue(element.value, 'targetType') : undefined;

			out.push({
				kind,
				key: kind + ':' + (i + 1),
				index: i + 1,
				source,
				target,
				targetType: typeof targetType === 'number' ? targetType : null,
				added: false,
				removed: false
			});
		});
	}

	return out;
}

/** The identity the ext matches a connection remove by (EBXManager m_ConnectionKey). */
export function connectionKey(connection: { source: ConnectionEndRef; target: ConnectionEndRef }): string {
	const { source, target } = connection;
	return [source.instanceGuid.toUpperCase(), source.id, target.instanceGuid.toUpperCase(), target.id].join('_');
}

function kindOfField(field: string): ConnectionKind | null {
	const kinds = Object.keys(connectionFields) as ConnectionKind[];
	return kinds.find((kind) => connectionFields[kind] === field) || null;
}

function endOfAdd(fields: IEbxElement['fields'], kind: ConnectionKind, end: 'source' | 'target'): ConnectionEnd {
	const reference = fields[end].value;
	const id = kind === 'event' ? fields[end + 'Event.id'].value : fields[end + 'FieldId'].value;

	return {
		instanceGuid: String(reference.instance).toUpperCase(),
		partitionGuid: String(reference.partition).toUpperCase(),
		id,
		name: hashName(id)
	};
}

function connectionOfAdd(kind: ConnectionKind, record: IEbxRecord): BlueprintConnection {
	const { guid, fields } = record.element!;

	return {
		kind,
		key: kind + ':add:' + guid,
		index: null,
		source: endOfAdd(fields, kind, 'source'),
		target: endOfAdd(fields, kind, 'target'),
		targetType: fields.targetType ? Number(fields.targetType.value) : null,
		added: true,
		removed: false,
		addRecord: record
	};
}

// The connection array a record adds to or removes from, when it names one.
function kindOfRecord(record: IEbxRecord): ConnectionKind | null {
	return record.path.length === 1 && typeof record.path[0] === 'string' ? kindOfField(record.path[0]) : null;
}

/** Base connections with the blueprint layer and the instance's overrides applied, in the ext's order. */
function applyOverrides(gameObject: GameObject, base: BlueprintConnection[]): BlueprintConnection[] {
	const result = base.map((connection) => ({ ...connection }));
	const records = [
		...Object.values(gameObject.blueprintOverrides || {}),
		...Object.values(gameObject.overrides || {})
	];

	for (const record of records) {
		const kind = kindOfRecord(record);
		if (kind && record.op === 'add') {
			result.push(connectionOfAdd(kind, record));
		}
	}

	for (const record of records) {
		const kind = kindOfRecord(record);
		if (!kind || record.op !== 'remove') {
			continue;
		}

		const hit = result.find((c) => c.kind === kind && !c.removed && connectionKey(c) === record.key);
		if (hit) {
			hit.removed = true;
		}
	}

	return result;
}

/** A wire to add. */
export type NewConnection = Pick<BlueprintConnection, 'kind' | 'targetType'> & {
	source: ConnectionEndRef;
	target: ConnectionEndRef;
};

/** The blueprint as stored, no overrides. The partition must be loaded (await partition.data). */
export function readPartition(partition: FBPartition, blueprint = partition.primaryInstance): BlueprintEbx {
	if (!blueprint) {
		throw new Error(partition.name + ' has no primary instance');
	}

	return {
		partition,
		blueprint,
		instances: Object.values(partition.instances),
		connections: readBase(blueprint)
	};
}

/** The placed object's blueprint with its connection overrides applied. Removed ones stay, flagged. */
export async function readBlueprint(gameObject: GameObject): Promise<BlueprintEbx> {
	const partition = await gameObject.partition;
	if (!partition) {
		throw new Error('No blueprint partition for ' + gameObject.name);
	}

	// A build adds a changed copy of a blueprint to the same partition.
	const ebx = readPartition(partition, partition.getInstance(gameObject.blueprintCtrRef.instanceGuid));
	ebx.connections = applyOverrides(gameObject, ebx.connections);
	return ebx;
}

export function addEdit(
	gameObject: GameObject,
	kind: ConnectionKind,
	source: ConnectionEndRef,
	target: ConnectionEndRef,
	targetType?: number
): IEbxEdit {
	const fields: IEbxElement['fields'] = {};

	for (const [end, ref] of [
		['source', source],
		['target', target]
	] as [string, ConnectionEndRef][]) {
		fields[end] = {
			ref: true,
			value: { partition: ref.partitionGuid.toUpperCase(), instance: ref.instanceGuid.toUpperCase() }
		};

		if (kind === 'event') {
			fields[end + 'Event.id'] = { value: ref.id | 0 };
		} else {
			fields[end + 'FieldId'] = { value: ref.id | 0 };
		}
	}

	if (kind === 'event' && targetType !== undefined) {
		fields.targetType = { value: targetType };
	}

	return recordEdit(gameObject, addRecord([connectionFields[kind]], connectionTypes[kind], fields));
}

/** Removing an added connection drops its add record. */
export function removeEdit(gameObject: GameObject, connection: BlueprintConnection): IEbxEdit {
	if (connection.addRecord) {
		return dropEdit(gameObject, connection.addRecord.id);
	}
	return recordEdit(gameObject, removeRecord([connectionFields[connection.kind]], connectionKey(connection)));
}

function execute(gameObject: GameObject, edits: IEbxEdit[], name: string) {
	window.editor.execute(new SetEBXFieldCommand(gameObject.guid, edits, name));
}

export function addConnection(
	gameObject: GameObject,
	kind: ConnectionKind,
	source: ConnectionEndRef,
	target: ConnectionEndRef,
	targetType?: number
) {
	execute(gameObject, [addEdit(gameObject, kind, source, target, targetType)], 'Add ' + kind + ' connection');
}

export function removeConnections(gameObject: GameObject, connections: BlueprintConnection[]) {
	const name = connections.length === 1 ? connections[0].kind + ' connection' : connections.length + ' connections';
	execute(
		gameObject,
		connections.map((connection) => removeEdit(gameObject, connection)),
		'Remove ' + name
	);
}

export function rewireConnection(
	gameObject: GameObject,
	connection: BlueprintConnection,
	source: ConnectionEndRef,
	target: ConnectionEndRef,
	targetType?: number
) {
	execute(
		gameObject,
		[removeEdit(gameObject, connection), addEdit(gameObject, connection.kind, source, target, targetType)],
		'Rewire ' + connection.kind + ' connection'
	);
}

interface OwnedInstance {
	/** Lowercase guid of the instance whose field holds this one. */
	owner: string;
	/** Field path from the blueprint. */
	path: PathStep[];
}

// The instances of the blueprint's partition that it reaches through references, arrays and structs, by lowercase
// guid, each on its shortest path. Connection arrays are skipped: they reference objects but do not own them.
export function ownedInstances(ebx: BlueprintEbx): Map<string, OwnedInstance> {
	const partitionGuid = ebx.partition.guid.toString().toLowerCase();
	const root = ebx.blueprint.guid.toString().toLowerCase();
	const skipped = Object.values(connectionFields);

	const owned = new Map<string, OwnedInstance>();
	const queue: { owner: string; fields: any; path: PathStep[] }[] = [
		{ owner: root, fields: ebx.blueprint.fields, path: [] }
	];

	while (queue.length) {
		const { owner, fields, path } = queue.shift()!;

		for (const field of Object.values(fields || {}) as Field<any>[]) {
			if (!(field instanceof Field) || (path.length === 0 && skipped.includes(field.name))) {
				continue;
			}

			const value = field.value;
			const next = [
				...path,
				fieldStep(field.name, value instanceof Reference ? value.instanceGuid.toString() : undefined)
			];

			if (value instanceof Reference) {
				const guid = value.instanceGuid.toString().toLowerCase();
				const isOutside = value.partitionGuid.toString().toLowerCase() !== partitionGuid;
				if (isOutside || guid === root || owned.has(guid)) {
					continue;
				}

				owned.set(guid, { owner, path: next });
				const instance = ebx.partition.getInstance(value.instanceGuid);
				if (instance) {
					queue.push({ owner: guid, fields: instance.fields, path: next });
				}
			} else if (Array.isArray(value)) {
				const elements: { [name: string]: Field<any> } = {};
				value.forEach((element: Field<any>) => (elements[element.name] = element));
				queue.push({ owner, fields: elements, path: next });
			} else if (value && typeof value === 'object' && !(value instanceof Field)) {
				queue.push({ owner, fields: value, path: next });
			}
		}
	}

	return owned;
}

function instancePath(ebx: BlueprintEbx, instanceGuid: string): PathStep[] | null {
	const wanted = instanceGuid.toLowerCase();
	if (ebx.blueprint.guid.toString().toLowerCase() === wanted) {
		return [];
	}

	const owned = ownedInstances(ebx).get(wanted);
	return owned ? owned.path : null;
}

/**
 * Edit a field of one instance in the placed object's blueprint. `draft` is the record an
 * Inspector/EBXComponents property emits for that instance. `added` is the add record of a component that the
 * author added.
 */
export async function setInstanceField(
	gameObject: GameObject,
	instanceGuid: string,
	draft: IEbxRecordDraft,
	added?: IEbxRecord
) {
	const path = added
		? [...added.path, { guid: added.element!.guid }]
		: instancePath(await readBlueprint(gameObject), instanceGuid);
	if (path === null) {
		throw new Error('Instance ' + instanceGuid + ' is not reachable from the blueprint');
	}

	execute(gameObject, [recordEdit(gameObject, withSteps(path, draft))], 'Change EBX Data');
}
