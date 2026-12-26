/**
 * EbxEdits records (MapEditor ext/Shared/EbxEdits.lua) as the WebUI builds and shows them.
 *
 * A record names a path from the blueprint: a string step is a field name, a number a 1-based array index and
 * { guid, index } the array element with that instance guid (index is for display only). Every map of records is
 * keyed by recordId, the id the ext derives with the same rule (EbxEdits.Id).
 *
 * This module has NO imports on purpose: it is tested offline with plain node (WebUI/tests/), so it must compile
 * standalone.
 */

export type PathStep = string | number | { guid: string; index?: number };

export interface IEbxElement {
	type: string;
	guid: string;
	fields: { [name: string]: { value: any; ref?: boolean } };
}

/** Is `value` a reference value that makes a new record? */
export function isNewRecord(value: any): value is IEbxElement {
	return !!value && typeof value.type === 'string' && typeof value.guid === 'string' && !!value.fields;
}

export interface IEbxRecord {
	id: string;
	op: 'set' | 'add' | 'remove';
	path: PathStep[];
	type?: string;
	value?: any;
	ref?: boolean;
	stock?: any;
	element?: IEbxElement;
	key?: string;
	target?: { partition: string; instance: string };
	label?: string;
	/** It is from "Apply to Blueprint", and the object has no change of its own here. */
	isShared?: boolean;
}

/** A record whose path is not complete yet: each inspector level prepends its step, the top sets the id. */
export type IEbxRecordDraft = Omit<IEbxRecord, 'id'> & {
	/** The object behind a reference that the field belongs to, and the path below it, where such an object has its own edits. */
	behind?: { reference: { partition: string; instance: string }; path: PathStep[] };
	/** Drops the change of this object. `value` is the one of the game. */
	restores?: boolean;
};

/** A value in the inspector's override tree that comes from a shared record. */
export class SharedValue {
	constructor(readonly value: any) {}
}

/** A value of the inspector's override tree, wherever it comes from. */
export function treeValue(value: any): any {
	return value instanceof SharedValue ? value.value : value;
}

export function isRecord(value: any): value is IEbxRecordDraft {
	return (
		!!value &&
		typeof value === 'object' &&
		Array.isArray(value.path) &&
		(value.op === 'set' || value.op === 'add' || value.op === 'remove')
	);
}

function stepId(step: PathStep): string {
	return typeof step === 'object' ? step.guid.toUpperCase() : String(step);
}

export function recordId(record: IEbxRecordDraft): string {
	const path = record.path.map(stepId).join('.');
	if (record.op === 'add') {
		return path + '#add:' + record.element!.guid;
	}
	if (record.op === 'remove') {
		return path + '#remove:' + record.key;
	}
	return path;
}

export function withId(record: IEbxRecordDraft): IEbxRecord {
	return { ...record, id: recordId(record) };
}

/** The step for the field `name`. Array elements have numeric names, and those that hold a reference have a guid. */
export function fieldStep(name: string, instanceGuid?: string): PathStep {
	if (isNaN(Number(name))) {
		return name;
	}
	return instanceGuid ? { guid: instanceGuid.toUpperCase(), index: Number(name) } : Number(name);
}

export function withSteps(steps: PathStep[], record: IEbxRecordDraft): IEbxRecordDraft {
	return { ...record, path: [...steps, ...record.path] };
}

/** A set back to its stock value is not a record. */
export function isStock(record: IEbxRecordDraft): boolean {
	return record.op === 'set' && JSON.stringify(record.value) === JSON.stringify(record.stock);
}

/** A fresh element guid for an add. Random v4-shaped, upper-case like every other guid on the wire. */
export function newElementKey(random: () => number = Math.random): string {
	const hex = (n: number) => {
		let out = '';
		for (let i = 0; i < n; i++) {
			out += ((random() * 16) | 0).toString(16);
		}
		return out;
	};
	// 4 = version nibble; the variant nibble is one of 8,9,a,b.
	const variant = ((random() * 4) | 0) + 8;
	return `${hex(8)}-${hex(4)}-4${hex(3)}-${variant.toString(16)}${hex(3)}-${hex(12)}`.toUpperCase();
}

/** Append a new `type` element to the array `path` names. */
export function addRecord(
	path: PathStep[],
	type: string,
	fields: IEbxElement['fields'] = {},
	guid: string = newElementKey()
): IEbxRecordDraft {
	return { op: 'add', path, element: { type, guid, fields } };
}

/** Remove the element whose instance guid (or connection key) is `key` from the array `path` names. */
export function removeRecord(path: PathStep[], key: string): IEbxRecordDraft {
	return { op: 'remove', path, key: String(key).toUpperCase() };
}

function treeKey(step: PathStep): string | number {
	return typeof step === 'object' ? step.index ?? step.guid.toUpperCase() : step;
}

/** The path as the inspector tree indexes it: a { guid, index } step shows its index. */
export function displayPath(path: PathStep[]): string {
	return path.map(treeKey).join('.');
}

function lastField(path: PathStep[]): string {
	const names = path.filter((step) => typeof step === 'string') as string[];
	return names[names.length - 1] || '';
}

/** One row of the Overrides panel. */
export function describe(record: IEbxRecord): { path: string; label: string; newValue: any; oldValue: any } {
	const path = displayPath(record.path);
	const field = lastField(record.path);
	if (record.op === 'add') {
		const type = record.element!.type;
		return { path, label: `${field} + ${type}`, oldValue: 'absent', newValue: `added ${type}` };
	}
	if (record.op === 'remove') {
		const short = String(record.key || '').slice(0, 8);
		return { path, label: `${field} − ${short}`, oldValue: 'present', newValue: 'removed' };
	}
	return { path, label: field, newValue: record.value, oldValue: record.stock };
}

function isNode(value: any): boolean {
	return !!value && Object.getPrototypeOf(value) === Object.prototype && !isNewRecord(value);
}

/** The override tree `shared` with the values of `own` over it. */
export function mergeTrees(shared: any, own: any): any {
	if (own === undefined) return shared;
	if (!isNode(shared) || !isNode(own)) return own;
	const out = { ...shared };
	for (const key of Object.keys(own)) out[key] = mergeTrees(shared[key], own[key]);
	return out;
}

/** The value that an override tree has at `path`, or undefined. */
export function valueInTree(tree: any, path: PathStep[]): any {
	const value = path.reduce((node, step) => (isNode(node) ? node[treeKey(step)] : undefined), tree);
	if (!isNode(value)) return treeValue(value);
	return value.__list || (value.instance && { partition: value.partition, instance: value.instance });
}

// The element of a list has its index and its guid, because the list can be in another order now.
function putChild(node: any, step: PathStep, child: any) {
	node[treeKey(step)] = child;
	if (typeof step === 'object') node[step.guid.toUpperCase()] = child;
	return child;
}

/**
 * Put `record` into the inspector's override tree at `path` (record.path, or the part of it below the instance a
 * tree is built for). A set puts its value at the leaf, a whole list under `__list` of its array. Adds and removes are
 * listed under `__ops` of their array.
 */
export function addToTree(out: any, path: PathStep[], record: IEbxRecord) {
	const nodeSteps = record.op === 'set' ? path.slice(0, -1) : path;

	let node = out;
	for (const step of nodeSteps) {
		const child = node[treeKey(step)];
		// A new record in this place has its values in its own record.
		if (isNewRecord(child)) return;
		node = child && typeof child === 'object' ? child : putChild(node, step, {});
	}

	if (record.op === 'set') {
		const step = path[path.length - 1];
		const { value } = record;
		const below = node[treeKey(step)];
		if (Array.isArray(value)) putChild(node, step, { ...below, __list: value });
		else if (value && value.instance) putChild(node, step, { ...below, ...value });
		else putChild(node, step, record.isShared && !isNewRecord(value) ? new SharedValue(value) : value);
	} else {
		node.__ops = [...(node.__ops || []), record];
	}
}
