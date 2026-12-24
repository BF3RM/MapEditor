import { SpatialGameEntity } from '@/script/types/SpatialGameEntity';
import { BoxGeometry, Color, DynamicDrawUsage, InstancedMesh, Matrix4, MeshBasicMaterial, Vector3 } from 'three';

/***
 * Singleton that handles an InstancedMesh with all the SpatialEntities. The material and mesh is shared for all
 * instances and are scaled and positioned correctly with the AABB matrix. The array of instances is rearranged so
 * visible entities are first and the count property is the amount of visible instances, so invisible instances
 * aren't rendered.
 * */

export default class InstanceManager {
	private static instance: InstanceManager;
	private readonly maxCount = 100000;
	// Keyed by the object: the game reuses instanceIds as soon as an entity is freed.
	private entities: SpatialGameEntity[] = [];
	private indices = new Map<SpatialGameEntity, number>();
	private boxGeom = new BoxGeometry(1, 1, 1);

	private material = new MeshBasicMaterial({
		color: SpatialGameEntity.HIGHLIGHTED_COLOR,
		wireframe: true,
		visible: true
	});

	public instancedMesh = new InstancedMesh(this.boxGeom, this.material, this.maxCount);

	private constructor() {
		// this.instancedMesh.instanceMatrix.setUsage(DynamicDrawUsage);
		editor.threeManager.scene.add(this.instancedMesh);
		this.instancedMesh.count = 0;
	}

	public static getInstance(): InstanceManager {
		if (!InstanceManager.instance) {
			InstanceManager.instance = new InstanceManager();
		}

		return InstanceManager.instance;
	}

	public getNumberOfEntities(): number {
		return this.entities.length;
	}

	public getEntity(index: number): SpatialGameEntity | undefined {
		return this.entities[index];
	}

	private swapInstances(index1: number, index2: number) {
		// Cache stuff in entities[index1]
		const cachedMatrix = new Matrix4();
		this.instancedMesh.getMatrixAt(index1, cachedMatrix);
		const cachedEntity = this.entities[index1];

		// Put entities[index2] info in entities[index1]
		const matrix = new Matrix4();
		this.instancedMesh.getMatrixAt(index2, matrix);
		this.instancedMesh.setMatrixAt(index1, matrix);
		this.entities[index1] = this.entities[index2];
		this.indices.set(this.entities[index1], index1);

		// Put cached info in entities[index2]
		this.instancedMesh.setMatrixAt(index2, cachedMatrix);
		this.entities[index2] = cachedEntity;
		this.indices.set(cachedEntity, index2);
	}

	private setMatrixFromSpatialEntity(entity: SpatialGameEntity, index: number) {
		this.instancedMesh.setMatrixAt(
			index,
			entity.matrixWorld.clone().multiply(entity.AABBTransformMatrix).scale(entity.AABBScale)
		);
		this.instancedMesh.instanceMatrix.needsUpdate = true;
	}

	AddFromSpatialEntity(entity: SpatialGameEntity) {
		// Adding is deferred by a frame, the entity can be deleted in between.
		if (entity.deleted || this.indices.has(entity)) {
			return;
		}
		const index = this.entities.push(entity) - 1;
		this.indices.set(entity, index);
		this.instancedMesh.setColorAt(index, SpatialGameEntity.HIGHLIGHTED_COLOR);

		this.setMatrixFromSpatialEntity(entity, index);
		// Don't increase count because we assume is not visible yet.
	}

	DeleteSpatialEntity(entity: SpatialGameEntity) {
		let index = this.indices.get(entity);

		if (index === undefined) {
			// Double-delete is harmless and happens when an object is torn down from two paths
			// (respawn refresh + deletion). Don't log per call — see SetVisibility.
			return;
		}

		if (index < this.instancedMesh.count) {
			// If it was visible move it behind the last visible instance
			this.instancedMesh.count--;
			this.swapInstances(this.instancedMesh.count, index);
			index = this.instancedMesh.count;
		}

		// Swap [index] and [length-1] instances and pop
		// instance
		this.swapInstances(this.entities.length - 1, index);
		this.entities.pop();
		this.indices.delete(entity);
		this.instancedMesh.instanceMatrix.needsUpdate = true;
	}

	SetMatrixFromSpatialEntity(entity: SpatialGameEntity) {
		if (entity.deleted) {
			return;
		}

		const n = this.indices.get(entity);
		if (n === undefined) {
			return;
		}

		this.setMatrixFromSpatialEntity(entity, n);
	}

	SetColor(entity: SpatialGameEntity, color: Color) {
		if (entity.deleted) {
			return;
		}

		const n = this.indices.get(entity);
		if (n === undefined) {
			return;
		}

		this.instancedMesh.setColorAt(n, color);
		if (this.instancedMesh.instanceColor) {
			this.instancedMesh.instanceColor.needsUpdate = true;
		}
	}

	SetVisibility(entity: SpatialGameEntity, visible: boolean) {
		// A freed instance is a no-op, not an error. Stale references are reachable in normal
		// operation (an object re-instantiated mid-highlight, a selection surviving a respawn),
		// and the old console.error fired PER CALL while also rescanning the whole instance
		// array — a prefab with many entities turned one stale reference into a log flood that
		// wedged the client. Failing quietly here is correct; the bookkeeping bug it hints at is
		// worth fixing separately, but it must never be able to take the client down.
		if (entity.deleted) {
			return;
		}

		const n = this.indices.get(entity);
		if (n === undefined) {
			return;
		}
		if (visible) {
			if (n < this.instancedMesh.count) {
				// Already visible
			} else {
				// Swap [n] and [count] instances and increase count by 1, so the new visible entity is the last visible
				// instance
				this.swapInstances(this.instancedMesh.count, n);

				// Increase count
				this.instancedMesh.count++;
				this.instancedMesh.instanceMatrix.needsUpdate = true;
			}
		} else {
			if (n < this.instancedMesh.count) {
				// Swap [n] with [count-1] instances and decrease count by 1, so the new invisible instance is after the
				// last visible instance
				this.swapInstances(this.instancedMesh.count - 1, n);

				// Decrease count
				this.instancedMesh.count--;
				this.instancedMesh.instanceMatrix.needsUpdate = true;
			} else {
				// Already invisible
			}
		}
	}
}
