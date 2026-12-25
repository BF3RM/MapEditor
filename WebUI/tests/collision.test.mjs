// Offline test: the Collision box of the inspector (GH #349).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { collisionChange, collisionField, hasCollision } = require(process.argv[2]);
const { mergeOverride, revertValueChain, sameReference, valueLeaf } = require(process.argv[3]);
const isPrintable = () => false;

const blueprint = (typeName, networked, physics) => ({
	primaryInstance: { fields: { object: { value: { instanceGuid: 'AA' } }, needNetworkId: { value: networked } } },
	instances: {
		// the page keeps ids in lower case
		aa: { typeName, fields: { physicsData: { name: 'physicsData', type: 'PhysicsEntityData', value: physics } } }
	}
});
const physics = { partitionGuid: 'P', instanceGuid: 'HAVOK' };
const field = collisionField(blueprint('StaticModelEntityData', false, physics));
assert.ok(field);
assert.equal(collisionField(blueprint('StaticModelEntityData', true, physics)), null, 'not for networked objects');
assert.equal(collisionField(blueprint('StaticModelEntityData', false, null)), null, 'nothing to switch off');
assert.equal(collisionField(blueprint('VehicleEntityData', false, physics)), null, 'only for static models');
assert.equal(collisionField({ primaryInstance: { fields: { objects: {} } }, instances: {} }), null, 'not for prefabs');
assert.equal(collisionField(null), null);

const tree = (change) => {
	const out = {};
	// as it comes back from the game: a key without a value is gone
	mergeOverride(out, JSON.parse(JSON.stringify({ field: 'object', value: change })), isPrintable);
	return out.object;
};
const off = collisionChange(field, false);
assert.equal(hasCollision(undefined), true);
assert.equal(hasCollision({ physicsData: { asset: {} } }), true);
assert.equal(hasCollision(tree(off)), false);
assert.equal(hasCollision(tree(collisionChange(field, true))), true);

// Undo of off, and on again, are the blueprint's own collision, so nothing is saved.
for (const chain of [revertValueChain(off, isPrintable), collisionChange(field, true)]) {
	const leaf = valueLeaf(chain, isPrintable);
	assert.ok(sameReference(leaf.value, leaf.oldValue) && sameReference(leaf.value, physics));
}
assert.ok(!sameReference(off.value, off.oldValue), 'off is a change');

console.log('collision: ok');
