import { Guid } from '@/script/types/Guid';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import Instance from '@/script/types/ebx/Instance';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';

export interface Target {
	partition: FBPartition;
	instance: Instance;
}

// One entry of a mesh's materials. index is MeshSubset.materialIndex. surface is the authored surface shader
// partition name, or '' when no name is known for it.
export interface MeshMaterial extends Target {
	index: number;
	field: Field<Reference>;
	surface: string;
}

export interface MeshMaterials {
	object: Target;
	mesh: Target;
	materials: MeshMaterial[];
}

export async function resolve(partition: FBPartition, ref: Reference): Promise<Target | undefined> {
	if (!(ref instanceof Reference)) return;
	if (ref.partitionGuid.toString() !== Guid.EMPTY) {
		partition =
			ref.getPartition() ||
			window.editor.fbdMan.registerPartition(
				ref.partitionGuid.toString(),
				ref.partitionGuid,
				ref.instanceGuid.toString()
			);
		await partition.data;
	}
	if (!partition.getInstance(ref.instanceGuid) && !window.editor.debug) {
		const guid = ref.instanceGuid.toString();
		partition = window.editor.fbdMan.registerPartition(guid, ref.instanceGuid, guid);
		await partition.data;
	}
	const instance = partition.getInstance(ref.instanceGuid);
	return instance && { partition, instance };
}

const GUID_NAME = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// The resource path of a partition, or '' when no name is known. A partition registered on demand is named by its
// guid until the level data names it, so that name is not used. The standalone editor also has the WebX dictionary.
export function partitionName(guid: Guid): string {
	const name = window.editor.fbdMan.getPartitionName(guid);
	if (name && !GUID_NAME.test(name)) return name;
	return (window as any).webxSource?.pathForPartition(guid.toString()) || '';
}

// The materials of a static model blueprint that resolve. Resolves to undefined for any other blueprint.
export async function meshMaterials(blueprint: FBPartition): Promise<MeshMaterials | undefined> {
	const primary = blueprint.primaryInstance;
	if (!primary || primary.fields.needNetworkId?.value) return;
	const object = await resolve(blueprint, primary.fields.object?.value);
	// DynamicModelPatcher replaces the live model with a static one. Its original partition keeps the dynamic type.
	if (!object || !['StaticModelEntityData', 'DynamicModelEntityData'].includes(object.instance.typeName)) return;
	const mesh = await resolve(object.partition, object.instance.fields.mesh?.value);
	if (!mesh) return;
	const fields: Field<Reference>[] = mesh.instance.fields.materials?.value || [];
	const materials: MeshMaterial[] = [];
	for (const [index, field] of fields.entries()) {
		const material = await resolve(mesh.partition, field.value);
		if (!material) continue;
		const shader = material.instance.fields.shader?.value?.shader?.value;
		const surface = shader instanceof Reference ? shader.name || partitionName(shader.partitionGuid) : '';
		materials.push({ ...material, index, field, surface });
	}
	return { object, mesh, materials };
}
