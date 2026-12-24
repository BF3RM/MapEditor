// Consecutive spawns become one response, in order; everything else stays where it was.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { mergeSpawns } = createRequire(import.meta.url)(process.argv[2]);
const spawn = (...ids) => ({ path: 'HandleResponse', payload: ids.map((id) => ({ type: 'SpawnedGameObject', id })) });
const removed = { path: 'HandleResponse', payload: [{ type: 'DeletedGameObject', id: 1 }] };
const realm = { path: 'HandleRealmUpdate', payload: {} };

const input = [spawn(1, 2), spawn(3), realm, spawn(4), removed, spawn(1), spawn(5)];
const before = JSON.stringify(input);
assert.deepEqual(mergeSpawns(input), [spawn(1, 2, 3), realm, spawn(4), removed, spawn(1, 5)]);
assert.equal(JSON.stringify(input), before);

const empty = { path: 'HandleResponse', payload: [] };
assert.deepEqual(mergeSpawns([empty, { path: 'HandleResponse', payload: {} }]), [empty, { path: 'HandleResponse', payload: {} }]);
console.log('web_updates: ok');
