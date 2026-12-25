import Reference from '@/script/types/ebx/Reference';
import type Field from '@/script/types/ebx/Field';
import { partitionName, resolve } from '@/script/modules/MeshMaterials';
import type { Target } from '@/script/modules/MeshMaterials';

// The seats of a vehicle from the loaded EBX: VehicleBlueprint -> VehicleEntityData -> component tree.

export interface VehicleSeatLabel {
	index: number;
	order: number;
	name: string;
	antEntryId: string;
	antEntryEnumeration: string;
}

function referenceName(ref: Reference | null | undefined): string {
	if (!(ref instanceof Reference)) return '';
	return ref.name || partitionName(ref.partitionGuid) || ref.instanceGuid.toString();
}

async function componentsOf(owner: Target): Promise<Target[]> {
	const fields: Field<Reference>[] = owner.instance.fields.components?.value || [];
	const targets = await Promise.all(fields.map((field) => resolve(owner.partition, field.value)));
	// The engine does not create excluded components.
	return targets.filter((target) => target && !target.instance.fields.excluded?.value) as Target[];
}

async function entriesBelow(owner: Target): Promise<Target[]> {
	const components = await componentsOf(owner);
	const entries = components.filter(({ instance }) => instance.typeName === 'PlayerEntryComponentData');
	for (const component of components) entries.push(...(await entriesBelow(component)));
	return entries;
}

// Player seats for labels. index is the position among player entries in authored order, before unlocks are
// evaluated, so it is not the runtime entry index.
export async function readVehicleSeats(path: string): Promise<VehicleSeatLabel[]> {
	const partition = window.editor.fbdMan.getPartitionByName(path);
	if (!partition) return [];
	await partition.data;
	const blueprint = partition.primaryInstance;
	if (!blueprint || blueprint.typeName !== 'VehicleBlueprint') throw new Error(path + ' is not a VehicleBlueprint');
	const entity = await resolve(partition, blueprint.fields.object?.value);
	if (!entity) throw new Error(path + ' has no VehicleEntityData');
	const entries = await entriesBelow(entity);
	return entries.map(({ instance: { fields } }, index) => ({
		index,
		order: fields.entryOrderNumber?.value ?? 0,
		name: 'Seat ' + (index + 1),
		antEntryId: fields.antEntryId?.enumValue || '',
		antEntryEnumeration: referenceName(fields.antEntryEnumeration?.value)
	}));
}
