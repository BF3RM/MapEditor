import Field, { normalizeFieldName } from '@/script/types/ebx/Field';
import type Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { Guid } from '@/script/types/Guid';
import { fieldState, gameplay, readInstance, resetField, storedState, withSources } from './Gameplay';
import type { FieldTarget, GameplayAsset, GameplayChange, GameplayLink } from './Gameplay';
import { errorText } from './Utils';

// Reads the records behind a gameplay document with the project's changes to them.

// An instance with the guid of the partition that owns it, which every edit target needs.
export interface Owner {
	partition: string;
	instance: Instance;
	// A copied vehicle uses this record together with its source. A change of it is a change of the source.
	isInherited?: boolean;
}

export interface RefValue {
	partition: string;
	instance: string;
}

// Splits 'Shot.InitialSpeed.z' or 'FireLogic.FireLogicTypeArray[1]' into names and zero-based indices.
function segments(path: string): (string | number)[] {
	const out: (string | number)[] = [];
	for (const part of path.split('.')) {
		const match = /^([^[]+)((?:\[\d+\])*)$/.exec(part);
		if (!match) return [];
		out.push(match[1]);
		for (const index of match[2].match(/\d+/g) || []) out.push(Number(index));
	}
	return out;
}

// The Field at a path, or undefined. A vector axis is not a Field, see valueAt.
export function fieldAt(instance: Instance, path: string): Field<any> | undefined {
	let fields: Record<string, Field<any>> | undefined = instance.fields;
	let field: Field<any> | undefined;

	for (const segment of segments(path)) {
		if (typeof segment === 'number') {
			const items = field && Array.isArray(field.value) ? field.value : null;
			field = items ? items[segment] : undefined;
		} else {
			field = fields ? fields[normalizeFieldName(segment)] : undefined;
		}

		if (!field) return undefined;
		fields =
			field.value && typeof field.value === 'object' && !Array.isArray(field.value) ? field.value : undefined;
	}

	return field;
}

export function refValue(reference: Reference): RefValue {
	return {
		partition: reference.partitionGuid.toString().toLowerCase(),
		instance: reference.instanceGuid.toString().toLowerCase()
	};
}

// The plain value at a path: a number, boolean, string, enum number, RefValue or a list of these. undefined when the path
// is absent.
export function valueAt(instance: Instance, path: string): unknown {
	const axis = /^(.*)\.([xyzw])$/.exec(path);
	if (axis) {
		const vector = fieldAt(instance, axis[1]);
		if (vector && vector.value && typeof vector.value[axis[2]] === 'number') return vector.value[axis[2]];
	}

	const field = fieldAt(instance, path);
	return field && plainValue(field.value);
}

function plainValue(value: unknown): unknown {
	if (value instanceof Reference) return refValue(value);
	return Array.isArray(value) ? value.map((item: Field<any>) => plainValue(item.value)) : value;
}

export function guidOf(owner: Owner) {
	return owner.instance.guid.toString().toLowerCase();
}

export function referenceTo(owner: Owner): RefValue {
	return { partition: owner.partition, instance: guidOf(owner) };
}

export function sameInstance(ref: unknown, owner: Owner) {
	return !!ref && (ref as RefValue).instance === guidOf(owner);
}

export function targetOf(owner: Owner, field: string): FieldTarget {
	return { partition: owner.partition, instance: guidOf(owner), field };
}

// The project's change when there is one, else the value the partition was read with.
export function stateAt(owner: Owner, field: string) {
	return fieldState(targetOf(owner, field), valueAt(owner.instance, field));
}

export function currentValue(owner: Owner, field: string) {
	return stateAt(owner, field).value;
}

export function isEmptyReference(value: RefValue | null | undefined): value is null | undefined {
	return !value || !value.instance || value.instance === Guid.EMPTY;
}

// The reference that a field has, or null when it has none.
export function referenceAt(owner: Owner, field: string): RefValue | null {
	const value = currentValue(owner, field) as RefValue | null | undefined;
	return isEmptyReference(value) ? null : value;
}

// The records are read with the values that the server has. Restore can give a list copied records, which its stock
// value does not name.
function storedValue(owner: Owner, field: string) {
	return storedState(targetOf(owner, field), valueAt(owner.instance, field)).value;
}

// An internal reference has a zero partition guid and lives in the partition of the instance that holds it.
export function partitionOf(ref: RefValue, from: Owner | null) {
	return !ref.partition || ref.partition === Guid.EMPTY ? from?.partition || '' : ref.partition;
}

export async function readRecord(
	ref: RefValue | null | undefined,
	from: Owner | null,
	name = ''
): Promise<Owner | null> {
	if (isEmptyReference(ref)) return null;
	const partition = partitionOf(ref, from);
	if (!partition) return null;
	const instance = await readInstance(partition, ref.instance, name);
	return instance ? { partition, instance } : null;
}

// Follows the reference at a path, using the project's change to it when there is one.
export function follow(owner: Owner, field: string) {
	return readRecord(storedValue(owner, field) as RefValue | null, owner);
}

// The same for an owner that is still being read.
export async function followFrom(owner: Promise<Owner | null>, field: string) {
	const from = await owner;
	return from && follow(from, field);
}

export async function followAll(owner: Owner, field: string) {
	const entries = Array.from({ length: listLength(owner, field) }, (_, i) => follow(owner, `${field}[${i}]`));
	return (await Promise.all(entries)).filter(Boolean) as Owner[];
}

export async function followAllFrom(owner: Promise<Owner | null>, field: string) {
	const from = await owner;
	return from ? followAll(from, field) : [];
}

export function readLink(link: GameplayLink) {
	return readRecord(
		{ partition: link.partition.toLowerCase(), instance: link.instance.toLowerCase() },
		null,
		link.path
	);
}

export async function linked(asset: GameplayAsset, role: string): Promise<Owner | null> {
	const link = asset.links.find((l) => l.role === role);
	return link ? readLink(link) : null;
}

// The asset name an Asset instance carries, such as weapons/ak74m/u_ak74m.
export function assetName(owner: Owner) {
	const name = valueAt(owner.instance, 'Name');
	return typeof name === 'string' && name ? name : '';
}

export function listLength(owner: Owner, field: string) {
	const items = storedValue(owner, field);
	return Array.isArray(items) ? items.length : 0;
}

let editedChanges: typeof gameplay.changes | null = null;
let editsText = '';

// Changes when an edit points a reference at another record, changes a list or the order of the seats of a vehicle.
export function referenceEdits() {
	const { changes } = gameplay;
	if (changes !== editedChanges) {
		editedChanges = changes;
		editsText = changes
			.filter(({ field, value }) => field === 'EntryOrderNumber' || (value && typeof value === 'object'))
			.map((change) => change.id + '=' + JSON.stringify(change.value))
			.join();
	}
	return editsText;
}

// Makes the refresh of a kind of document, which reads the records again when an edit changed which ones it uses, and
// resolves when they are read. read resolves to a function that puts them into the document.
export function documentRefresh<T extends { error: string }>(read: (document: T) => Promise<() => unknown>) {
	// The reference edits each document's records were read with.
	const readWith = new Map<T, string>();
	const reads = new Map<T, Promise<void>>();

	async function reload(document: T) {
		const edits = referenceEdits();
		readWith.set(document, edits);
		try {
			const show = await read(document);
			if (readWith.get(document) !== edits) return;
			document.error = '';
			await show();
		} catch (error) {
			if (readWith.get(document) !== edits) return;
			document.error = errorText(error);
			// The next refresh tries again.
			readWith.delete(document);
		}
	}

	return async function refresh(document: T): Promise<void> {
		if (readWith.get(document) !== referenceEdits()) reads.set(document, reload(document));
		const done = reads.get(document);
		await done;
		// A newer edit started another read.
		if (reads.get(document) !== done) await refresh(document);
	};
}

// Goes back to the inherited value.
export function restoreField(owner: Owner, field: string, name = field) {
	return resetField(targetOf(owner, field), name);
}

// The project's changes to these records.
export function changesIn(...owners: (Owner | null)[]): GameplayChange[] {
	const guids = new Set(owners.filter((owner) => owner && !owner.isInherited).map((owner) => guidOf(owner!)));
	return gameplay.changes.filter((change) => !change.redirect && guids.has(change.instance.toLowerCase()));
}

// Whether the author changed a record, or one that it is a copy of.
export function isAuthored(owner: Owner) {
	const guids = withSources(referenceTo(owner)).map(({ instance }) => instance.toLowerCase());
	return gameplay.changes.some(({ instance }) => guids.includes(instance.toLowerCase()));
}
