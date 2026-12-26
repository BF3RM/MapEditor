/**
 * Field edits of the entities that a level, a subworld or a layer holds itself.
 *
 * The server keeps them with the gameplay edits (ext/Server/GameplayEdits.lua, kind 'level'). They reach the game only
 * through a project build. A placed object keeps its edits on its GameObject instead.
 */
import { clearError, gameplay, isPart, keysOf, loadChanges, runOp, showError } from '@/script/modules/Gameplay';
import { BlueprintComponent, partitionPath } from '@/script/modules/BlueprintGraph';
import {
	addToTree,
	IEbxElement,
	IEbxRecord,
	IEbxRecordDraft,
	isNewRecord,
	PathStep
} from '@/script/modules/StructuralOverrides';
import { errorText } from '@/script/modules/Utils';
import { inEngine } from '@/script/modules/VEXT';
import { normalizeFieldName } from '@/script/types/ebx/Field';
import { typedTable } from '@/script/types/GameObject';

// The level graphs show an error under this name.
export const levelFields = 'level fields';

export async function loadLevelFields() {
	if (!inEngine) return;
	clearError(levelFields);
	try {
		await loadChanges();
	} catch (error) {
		showError("Couldn't load the field edits: " + errorText(error), levelFields);
	}
}

/** Why the fields of an object in a level graph cannot change, or ''. */
export function levelFieldProblem(component: BlueprintComponent, isRoot: boolean): string {
	if (/ReferenceObjectData$/.test(component.typeName)) return 'Placed object. Select it in the level to edit it.';
	if (isRoot || component.typeName === 'InterfaceDescriptorData') return 'Values are read-only here.';
	return inEngine ? '' : 'Values can change only in the game.';
}

// The server counts array elements from zero, a record path from one.
export function fieldText(path: PathStep[]): string {
	let text = '';
	for (const step of path) {
		const key = typeof step === 'object' ? step.index! : step;
		if (typeof key === 'number') text += '[' + (key - 1) + ']';
		else text += (text ? '.' : '') + key;
	}
	return text;
}

function fieldPath(text: string): PathStep[] {
	return keysOf(text).map((key) => (/^\d+$/.test(key) ? Number(key) + 1 : normalizeFieldName(key)));
}

export function setLevelField(component: BlueprintComponent, draft: IEbxRecordDraft) {
	if (draft.op !== 'set') {
		return Promise.reject(new Error("Components of a level entity can't be added or removed"));
	}

	const field = fieldText(draft.path);
	const change = {
		kind: 'level',
		path: partitionPath(component.partitionGuid),
		partition: component.partitionGuid,
		instance: component.id,
		field,
		value: draft.value
	};
	const name = 'Edit ' + component.name + ' ' + field;
	return runOp(name, 'edit', change, levelFields, { key: component.id + '/' + field }).catch((error) => {
		// The graph that sent the edit shows the refusal.
		clearError(levelFields);
		throw error;
	});
}

/** The saved edits that the loaded level has no place for, or whose stock value it changed. */
export function unfitLevelFields(): string {
	return gameplay.changes
		.filter((change) => change.kind === 'level' && (change.missing || change.conflict))
		.map((change) => change.label + ': ' + change.note)
		.join('. ');
}

/** Values by field, as the property rows show them. isShared as in a record. */
export function editedValues(edits: { field: string; type?: string; value?: unknown }[], isShared = false): any {
	const out: any = {};
	for (const { field, type, value } of edits) {
		const record = { op: 'set', value: typedTable(type || '', value), isShared } as IEbxRecord;
		addToTree(out, fieldPath(field), record);
	}
	return out;
}

/** Edited values as an added object keeps them. */
export function elementFields(edits: { field: string; value?: unknown }[]): IEbxElement['fields'] {
	return Object.fromEntries(edits.map(({ field, value }) => [fieldText(fieldPath(field)), { value }]));
}

/** The edits of one entity. Reactive. */
export function levelEdits(id: string) {
	return gameplay.changes.filter((change) => change.kind === 'level' && change.instance === id);
}

/** The edited values of one entity. Reactive on the edits. */
export function levelOverrides(id: string): any {
	return editedValues(levelEdits(id));
}

/** The values of an object that the author added to a level or an asset, as the property rows show them. */
export function objectOverrides(fields: IEbxElement['fields'] = {}): any {
	const out: any = {};
	for (const [field, { value }] of Object.entries(fields)) {
		addToTree(out, fieldPath(field), { op: 'set', value } as IEbxRecord);
	}
	return out;
}

/** A copy of `value` with `part` at the path. A step counts the elements of a list from one. */
export function withPart(value: any, path: PathStep[], part: any): any {
	if (!path.length) return part;
	if (isNewRecord(value)) return { ...value, fields: withField(value.fields, path, { value: part }) };
	const [step, ...rest] = path;
	const list = Array.isArray(value);
	let key: string | number = typeof step === 'object' ? step.index! : step;
	if (list) key = Number(key) - 1;
	// The server names the fields of a struct as the game does.
	else key = Object.keys(value).find((name) => name.toLowerCase() === String(key).toLowerCase()) || key;
	const copy = list ? value.slice() : { ...value };
	copy[key] = withPart(value[key], rest, part);
	return copy;
}

/** `fields` of an object with the entry at the path in place of everything below it. */
export function withField<T extends { value: any }>(
	fields: Record<string, T>,
	path: PathStep[],
	entry: T
): Record<string, T> {
	const text = fieldText(path);
	const holder = Object.keys(fields).find((name) => isPart(text, name));
	if (holder) {
		const depth = holder.split(/[.[]/).length;
		const value = withPart(fields[holder].value, path.slice(depth), entry.value);
		return { ...fields, [holder]: { ...fields[holder], value } };
	}
	const kept = Object.entries(fields).filter(([name]) => !isPart(name, text));
	return { ...Object.fromEntries(kept), [text]: entry };
}
