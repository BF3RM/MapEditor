/**
 * Adds, removes and duplicates the components of a placed object's blueprint, on that one instance.
 *
 * Every edit is an add or remove record on `object.components`, the same record ArrayProperty
 * sends and the only component array whose add, remove and save/load were measured
 * (docs/VERIFICATION.md, "Component adding"). A prefab's `objects` array and a vehicle are refused.
 * The ext builds only the types in ME_CONFIG.COMPONENT_ADD_ALLOWED (Config.componentAddAllowed).
 */
import Field from '@/script/types/ebx/Field';
import Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { GameObject } from '@/script/types/GameObject';
import SetEBXFieldCommand, { dropEdit, IEbxEdit, recordEdit } from '@/script/commands/SetEBXFieldCommand';
import { BlueprintConnection, NewConnection, addEdit, removeEdit } from '@/script/modules/BlueprintConnections';
import { isPrintable } from '@/script/modules/Utils';
import { addRecord, IEbxElement, IEbxRecord, removeRecord } from '@/script/modules/StructuralOverrides';

export interface BlueprintMember {
	/** Stable identity: the instance guid of a base component, `add:<guid>` for an added one. */
	key: string;
	typeName: string;
	instanceGuid: string;
	added: boolean;
	removed: boolean;
	/** The add record of an added component: removing it drops this record. */
	addRecord?: IEbxRecord;
}

export interface BlueprintMembers {
	/** Why this blueprint has no component array that the editor can change, or ''. */
	reason: string;
	members: BlueprintMember[];
}

// The ext assigns the next free index to a new component.
const notCopied = ['indexInBlueprint'];

function unsupported(reason: string): BlueprintMembers {
	return { reason, members: [] };
}

/** The types the ext will build, as it pushed them (SetEditorConfig). */
export function allowedMemberTypes(): string[] {
	return window.editor.config.componentAddAllowed.slice();
}

async function readRoot(gameObject: GameObject): Promise<{ objectField: Field<any>; object: Instance }> {
	const partition = await gameObject.partition;
	if (!partition) {
		throw new Error('No blueprint partition for ' + gameObject.name);
	}

	const blueprint = partition.primaryInstance;
	if (!blueprint) {
		throw new Error(partition.name + ' has no primary instance');
	}

	if (blueprint.typeName === 'VehicleBlueprint') {
		throw new Error("You can't add or remove components on a vehicle.");
	}

	const objectField = blueprint.fields.object;
	if (!(objectField instanceof Field) || !(objectField.value instanceof Reference)) {
		throw new Error(blueprint.typeName + ' has no root object with components');
	}

	const object = partition.getInstance(objectField.value.instanceGuid);
	if (!object || !(object.fields.components instanceof Field) || !Array.isArray(object.fields.components.value)) {
		throw new Error(blueprint.typeName + ' has no root object with components');
	}

	return { objectField, object };
}

const componentsPath = ['object', 'components'];

// Adds and removes recorded on `object.components`, the blueprint's shared records first, as the ext applies them.
function componentRecords(gameObject: GameObject): IEbxRecord[] {
	const records = [
		...Object.values(gameObject.blueprintOverrides || {}),
		...Object.values(gameObject.overrides || {})
	];
	return records.filter((record) => record.op !== 'set' && record.path.join('.') === componentsPath.join('.'));
}

/** The root object's components with this instance's adds and removes applied. Removed ones stay, flagged. */
export async function readMembers(gameObject: GameObject): Promise<BlueprintMembers> {
	let object: Instance;
	try {
		object = (await readRoot(gameObject)).object;
	} catch (error) {
		return unsupported((error as Error).message);
	}

	const partition = await gameObject.partition;
	const members: BlueprintMember[] = [];

	for (const element of object.fields.components.value as Field<any>[]) {
		if (!(element.value instanceof Reference)) {
			continue;
		}

		const instanceGuid = element.value.instanceGuid.toString().toUpperCase();
		const instance = partition!.getInstance(element.value.instanceGuid);

		members.push({
			key: instanceGuid,
			typeName: instance ? instance.typeName : 'Unknown',
			instanceGuid,
			added: false,
			removed: false
		});
	}

	const records = componentRecords(gameObject);

	for (const record of records) {
		if (record.op === 'add') {
			const { type, guid } = record.element!;
			members.push({
				key: 'add:' + guid,
				typeName: type,
				instanceGuid: guid.toUpperCase(),
				added: true,
				removed: false,
				addRecord: record
			});
		}
	}

	for (const record of records) {
		if (record.op !== 'remove') {
			continue;
		}

		const hit = members.find(
			(member) => !member.removed && member.instanceGuid === String(record.key).toUpperCase()
		);
		if (hit) {
			hit.removed = true;
		}
	}

	return { reason: '', members };
}

function execute(gameObject: GameObject, edits: IEbxEdit[], name: string) {
	window.editor.execute(new SetEBXFieldCommand(gameObject.guid, edits, name));
}

/** Adds components and wires between them in one history step. */
export async function addMembers(gameObject: GameObject, members: IEbxElement[], wires: NewConnection[] = []) {
	await readRoot(gameObject);
	const edits = members.map(({ type, guid, fields }) =>
		recordEdit(gameObject, addRecord(componentsPath, type, fields, guid))
	);
	const name = members.length === 1 ? members[0].type : members.length + ' components';
	execute(
		gameObject,
		[
			...edits,
			...wires.map((wire) =>
				addEdit(gameObject, wire.kind, wire.source, wire.target, wire.targetType ?? undefined)
			)
		],
		'Add ' + name
	);
}

/**
 * Remove the components and `wires`, the live connections that name them, in one history step. No wire
 * is left pointing at a component the placement no longer builds, and undo restores both.
 */
export async function removeMembers(
	gameObject: GameObject,
	members: BlueprintMember[],
	wires: BlueprintConnection[] = []
) {
	await readRoot(gameObject);
	const edits = members.map((member) =>
		member.addRecord
			? dropEdit(gameObject, member.addRecord.id)
			: recordEdit(gameObject, removeRecord(componentsPath, member.instanceGuid))
	);

	const name = members.length === 1 ? members[0].typeName : members.length + ' components';
	execute(gameObject, [...wires.map((wire) => removeEdit(gameObject, wire)), ...edits], 'Remove ' + name);
}

/**
 * The scalar, vector, transform and enum values of an object for a copy of it, and the names of its other fields.
 * References, arrays and structs are not copied: a copied reference to an object of this blueprint would share it.
 */
export function copiedValues(instance: Instance) {
	const fields: IEbxElement['fields'] = {};
	const skipped: string[] = [];

	for (const field of Object.values(instance.fields)) {
		const isEmpty = field.value === null || field.value === undefined;
		if (notCopied.includes(field.name) || isEmpty || (Array.isArray(field.value) && !field.value.length)) continue;

		const isEnum = field.isEnum() && typeof field.value === 'number';
		if (isEnum || isPrintable(field.type)) fields[field.name] = { value: field.value };
		else skipped.push(field.name);
	}
	return { fields, skipped };
}
