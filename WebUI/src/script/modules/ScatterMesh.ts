import type { IScatterMesh } from '@/script/modules/Config';
import type { IAssetMember } from '@/script/modules/Signals';

/** The one part of the prefab that shows a scatter mesh: a static model without physics. */
export function scatterMember(mesh: IScatterMesh, label: string): Partial<IAssetMember> {
	return {
		typeName: 'StaticModelEntityData',
		label,
		transform: {
			left: { x: 1, y: 0, z: 0 },
			up: { x: 0, y: 1, z: 0 },
			forward: { x: 0, y: 0, z: 1 },
			trans: { x: 0, y: 0, z: 0 }
		},
		fields: {
			mesh: {
				type: 'MeshAsset',
				value: { partitionGuid: mesh.partition, instanceGuid: mesh.instance },
				ref: true
			},
			visible: { type: 'Boolean', value: true }
		}
	};
}
