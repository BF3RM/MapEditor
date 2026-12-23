// Offline test: adding a parent to the selection must find every selected object below it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { descendantsAmong, isDescendantOf } = createRequire(import.meta.url)(process.argv[2]);

const node = (name, parent = null) => ({ name, parent });
const scene = node('scene');
const prefab = node('prefab', scene);
const [a, b, c] = ['a', 'b', 'c'].map((n) => node(n, prefab));
const deep = node('deep', b);
const other = node('other', scene);

assert.ok(isDescendantOf(a, prefab));
assert.ok(isDescendantOf(deep, prefab)); // not only direct children
assert.ok(!isDescendantOf(prefab, prefab));
assert.ok(!isDescendantOf(prefab, a));
assert.ok(!isDescendantOf(other, prefab));

// Neighbours in the list are all found, also while each one is removed from it.
const selected = [a, b, c, other, deep];
for (const go of descendantsAmong(selected, prefab)) {
	selected.splice(selected.indexOf(go), 1);
}
assert.deepEqual(selected, [other]);

console.log('ancestry: all passed');
