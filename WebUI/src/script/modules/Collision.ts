/**
 * Collision of one placed object, on or off (the Collision box of the inspector). The collision of a static model is
 * the asset that its `physicsData` points at. Off clears that reference on this object; the game has models without
 * one too, like signs and carpets.
 * No imports on purpose, so that it is tested offline (WebUI/tests/collision.test.mjs).
 */

/**
 * The physicsData field of the object that this blueprint builds, or null when the box is not for it: no static model,
 * no collision to begin with, or a networked blueprint (one that can break), which is never built anew from an edited
 * copy.
 */
export function collisionField(partition: any): any {
	const primary = partition && partition.primaryInstance;
	const object = primary && primary.fields.object && primary.fields.object.value;
	if (!object || (primary.fields.needNetworkId && primary.fields.needNetworkId.value)) {
		return null;
	}
	const model = partition.instances[String(object.instanceGuid).toUpperCase()];
	const field = model && model.typeName === 'StaticModelEntityData' && model.fields.physicsData;
	return field && field.value ? field : null;
}

/** The change for the inspector: a reference without a target, or the blueprint's own target again. */
export function collisionChange(field: any, on: boolean): any {
	const base = {
		partitionGuid: String(field.value.partitionGuid),
		instanceGuid: String(field.value.instanceGuid)
	};
	return { field: field.name, type: field.type, ref: true, value: on ? base : undefined, oldValue: base };
}

/** `overrides` is the tree of the object's changes (mergeOverride in StructuralOverrides.ts). */
export function hasCollision(overrides: any): boolean {
	const physics = overrides && overrides.physicsData;
	return !(physics && '__ref' in physics && !physics.__ref);
}
