/** The value of a list as one set record keeps it, and the fields that show it. */
import { noRecord } from '@/script/modules/Gameplay';
import { enumMembers } from '@/script/modules/GameEnums';
import { isEmptyReference } from '@/script/modules/GameplayRecords';
import { newStruct } from '@/script/modules/GraphTypes';
import { isNewRecord, treeValue } from '@/script/modules/StructuralOverrides';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import { typedTable } from '@/script/types/GameObject';

export const NUMBER_TYPES = new Set([
	'Single',
	'Double',
	'Float8',
	'Float16',
	'Float32',
	'Float64',
	'Int8',
	'Int16',
	'Int32',
	'Int64',
	'Uint8',
	'Uint16',
	'Uint32',
	'Uint64',
	'UInt16',
	'UInt32',
	'UInt64',
	'SByte',
	'Byte'
]);

const vector = { x: 0, y: 0, z: 0 };
const defaults: Record<string, any> = {
	Boolean: false,
	CString: '',
	Vec2: { x: 0, y: 0 },
	Vec3: vector,
	Vec4: { ...vector, w: 0 },
	LinearTransform: {
		left: { x: 1, y: 0, z: 0 },
		up: { x: 0, y: 1, z: 0 },
		forward: { x: 0, y: 0, z: 1 },
		trans: vector
	}
};

function isStruct(value: any): value is Record<string, any> {
	return !!value && typeof value === 'object' && !Array.isArray(value) && !value.toTable && !value.instance;
}

/** The list that a set record gives the field, or null. The game sends an empty list as an empty table. */
export function setList(overrides: any): any[] | null {
	if (!overrides || typeof overrides !== 'object') return null;
	return overrides.__list || (Object.keys(overrides).length ? null : []);
}

export function elementOverrides(overrides: any, element: Field<any>): any {
	if (!overrides) return undefined;
	const { value } = element;
	const byGuid = value instanceof Reference && overrides[value.instanceGuid.toString().toUpperCase()];
	return byGuid || (overrides.__list ? undefined : overrides[element.name]);
}

/** The value of a field with its overrides, as a set record has it. */
export function plainValue({ value }: Field<any>, overrides?: any): any {
	if (Array.isArray(value)) {
		return setList(overrides) || value.map((element) => plainValue(element, elementOverrides(overrides, element)));
	}
	if (isNewRecord(overrides)) return overrides;
	if (overrides && overrides.instance) return { partition: overrides.partition, instance: overrides.instance };
	if (value instanceof Reference) {
		return { partition: String(value.partitionGuid), instance: String(value.instanceGuid) };
	}
	if (value === null) return noRecord;
	if (isStruct(value)) {
		return Object.fromEntries(
			Object.entries(value).map(([name, field]) => [name, plainValue(field, overrides && overrides[name])])
		);
	}
	const now = overrides === undefined ? value : treeValue(overrides);
	return now && now.toTable ? now.toTable() : now;
}

/** The field `name` with the value of an element. Its structs have the fields of `template`. */
export function fieldWith(template: Field<any>, name: string, value: any): Field<any> {
	let shown = typedTable(template.type, value === undefined ? template.value : value);
	if (Array.isArray(template.value)) shown = template.value;
	else if (value && value.instance)
		shown = isEmptyReference(value) ? null : new Reference(value.partition, value.instance);
	else if (isStruct(template.value) && isStruct(value)) {
		const named: Record<string, any> = {};
		for (const [key, part] of Object.entries(value)) named[key.toLowerCase()] = part;
		shown = Object.fromEntries(
			Object.entries(template.value).map(([key, field]) => [key, fieldWith(field, key, named[key.toLowerCase()])])
		);
	}
	const field = new Field(name, template.type, shown, template.enumValue);
	field.declaringType = template.declaringType;
	return field;
}

/** The lists in the value of an element, as overrides of its field. */
export function innerLists(template: Field<any>, value: any): any {
	if (Array.isArray(template.value)) return { __list: value };
	if (!isStruct(template.value) || !isStruct(value)) return undefined;
	const lists: Record<string, any> = {};
	for (const [key, part] of Object.entries(value)) {
		const field = Object.values(template.value).find(({ name }) => name.toLowerCase() === key.toLowerCase());
		const inner = field && innerLists(field, part);
		if (inner) lists[field.name] = inner;
	}
	return Object.keys(lists).length ? lists : undefined;
}

/** A new element of a list. Its value is null when the elements are references. */
export async function newElementField(type: string): Promise<Field<any>> {
	if (type in defaults) return new Field('1', type, typedTable(type, defaults[type]));
	if (NUMBER_TYPES.has(type)) return new Field('1', type, 0);
	const [first] = await enumMembers(type);
	if (first) return new Field('1', type, first.value, first.name);
	const value = await newStruct(type);
	if (!value) return new Field('1', type, null);
	return Field.fromJSON('1', { $type: type, $value: value } as EBX.JSON.Field<any>);
}
