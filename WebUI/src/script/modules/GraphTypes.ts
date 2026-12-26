import Vue from 'vue';
import type { RecordRef } from '@/script/modules/Gameplay';
import { request } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import { asList } from '@/script/modules/VEXT';
import { newElementKey } from '@/script/modules/StructuralOverrides';
import type { IEbxElement } from '@/script/modules/StructuralOverrides';

export type GraphPlace = 'level' | 'prefab' | 'object' | 'vehicle';

/** What each place can have (ext/Shared/GameData/GraphTypes.lua). The types of a list are in order of use in the game. */
export interface GraphTypeTable extends Record<GraphPlace, { used: string[]; others: string[] }> {
	vehiclePart: Record<string, string[]>;
	needs: Record<string, string[]>;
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

/** The parts that a part of a vehicle can carry. */
export function partTypes(above: string): GraphType[] {
	const { table } = state;
	return table ? choices(table.vehiclePart[above] || [], true) : [];
}

const instances: Record<string, Promise<EBX.JSON.Instance>> = {};

/** A new object of a type with its default values, as the inspector shows an instance. */
export function newInstance(type: string): Promise<EBX.JSON.Instance> {
	if (!instances[type]) {
		instances[type] = request('newInstance', { type }).then(({ instance }) => instance);
		instances[type].catch(() => delete instances[type]);
	}
	return instances[type];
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
