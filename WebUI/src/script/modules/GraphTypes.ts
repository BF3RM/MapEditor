import Vue from 'vue';
import type { RecordRef } from '@/script/modules/Gameplay';
import { request } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import { asList } from '@/script/modules/VEXT';
import Instance from '@/script/types/ebx/Instance';
import { normalizeFieldName } from '@/script/types/ebx/Field';
import type Partition from '@/script/types/ebx/Partition';
import { newElementKey } from '@/script/modules/StructuralOverrides';
import type { IEbxElement } from '@/script/modules/StructuralOverrides';

export type GraphPlace = 'level' | 'prefab' | 'object' | 'vehicle';

/** What each place can have (ext/Shared/GameData/GraphTypes.lua). The types of a list are in order of use in the game. */
export interface GraphTypeTable extends Record<GraphPlace, { used: string[]; others: string[] }> {
	vehiclePart: Record<string, string[]>;
	needs: Record<string, string[]>;
	networked: string[];
	/** The types of the records that the game puts in a reference field or a list of them, by type and field. */
	records: Record<string, Record<string, string[]>>;
}

export interface GraphType {
	type: string;
	/** The game has this type in this place. */
	isUsed: boolean;
	/** The reference fields without which it does not work. */
	needs: string[];
}

/** Values of reference fields, by the names that records have for fields. */
export type RecordValues = Record<string, RecordRef>;

/** What an object of the level has in the fields that a new one needs. */
export interface ObjectExample {
	name: string;
	about: string;
	values: RecordValues;
}

// The table is null until the client has sent it.
const state = Vue.observable({ table: null as GraphTypeTable | null });

signals.setGraphTypes.connect((table: GraphTypeTable) => (state.table = Object.freeze(table)));

function choices(names: string[], isUsed: boolean): GraphType[] {
	const { needs } = state.table!;
	return names.map((type) => ({ type, isUsed, needs: needs[type] || [] }));
}

/** The types that the author can add in a place, most used first. */
export function graphTypes(place: GraphPlace): GraphType[] {
	const { table } = state;
	if (!table) return [];
	const { used, others } = table[place];
	return [...choices(used, true), ...choices(others, false)];
}

/** Whether the server sends the objects of a type to the players on their own. */
export function isNetworked(type: string): boolean {
	return !!state.table && state.table.networked.includes(type);
}

/** The parts that a part of a vehicle can carry. */
export function partTypes(above: string): GraphType[] {
	const { table } = state;
	return table ? choices(table.vehiclePart[above] || [], true) : [];
}

/** The records that the author can add in a reference field or a list of them. `field` is as the page names it. */
export function recordTypes(owner: string, field: string): GraphType[] {
	const fields = (state.table && state.table.records[owner]) || {};
	const name = Object.keys(fields).find((key) => normalizeFieldName(key) === field);
	return name ? choices(fields[name], true) : [];
}

/** Objects of this type do not work without a value in this field. `field` is as the page names it. */
export function isNeeded(owner: string, field: string): boolean {
	const fields = (state.table && state.table.needs[owner]) || [];
	return fields.some((key) => normalizeFieldName(key) === field);
}

interface NewValue {
	/** For a type that references point at. */
	instance?: EBX.JSON.Instance;
	struct?: EBX.JSON.Field<any>;
}
const newValues: Record<string, Promise<NewValue>> = {};

function newValue(type: string): Promise<NewValue> {
	if (!newValues[type]) {
		newValues[type] = request<NewValue>('newInstance', { type });
		newValues[type].catch(() => delete newValues[type]);
	}
	return newValues[type];
}

/** A new object of a type with its default values, as the inspector shows an instance. */
export async function newInstance(type: string): Promise<EBX.JSON.Instance> {
	return (await newValue(type)).instance!;
}

/** A new object as the inspector shows it, with the guid that it has in the project. */
export async function newObject(partition: Partition, type: string, guid: string): Promise<Instance> {
	return Instance.fromJSON(partition, { ...(await newInstance(type)), $guid: guid });
}

/** A new struct, or null when the type is one that references point at. */
export async function newStruct(type: string) {
	return (await newValue(type)).struct || null;
}

/** An object of the level that a reference can point at. */
export interface LoadedObject {
	name: string;
	type: string;
	reference: RecordRef;
}

/** The loaded objects of a type and of those that extend it, and whether there are more. */
export async function loadedObjects(type: string): Promise<{ objects: LoadedObject[]; isCut: boolean }> {
	const { objects, isCut } = await request<{ objects: LoadedObject[]; isCut: boolean }>('loadedObjects', { type });
	return { objects: asList(objects), isCut };
}

export async function objectExamples(type: string): Promise<ObjectExample[]> {
	return asList(((await request('examples', { type })) as { examples: ObjectExample[] }).examples);
}

/** A new object with its default realm and what its type needs. */
export async function newElement(type: string, values: RecordValues): Promise<IEbxElement> {
	const { Realm } = (await newInstance(type)).$fields;
	const fields: IEbxElement['fields'] = Realm ? { realm: { value: Realm.$value } } : {};
	for (const [field, value] of Object.entries(values)) fields[field] = { value, ref: true };
	return { type, guid: newElementKey(), fields };
}
