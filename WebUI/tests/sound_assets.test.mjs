// Offline test: the asset that Assets > Place sound makes for a sound (GH #252).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { searchSounds, soundAsset, soundMember } = createRequire(import.meta.url)(process.argv[2]);

const drip = { name: 'Sound/Levels/Shared/Rain/Drip_02', partitionGuid: 'P1', instanceGuid: 'AB1' };
const other = { name: 'Sound/Levels/MP01/Rain/Drip_02', partitionGuid: 'P2', instanceGuid: 'AB2' };

assert.deepEqual(searchSounds([drip, other], 'rain SHARED'), [drip]);
assert.equal(searchSounds([drip, other], ' ').length, 2);

const recipes = {};
const make = (sound) => {
	const asset = soundAsset(sound, recipes);
	recipes[asset.name] = recipes[asset.name] || { name: asset.name, members: [soundMember(sound)] };
	return asset;
};
assert.deepEqual(make(drip), { name: 'Sound Drip_02', exists: false });
assert.deepEqual(make({ ...drip, instanceGuid: 'ab1' }), { name: 'Sound Drip_02', exists: true });
assert.deepEqual(make(other), { name: 'Sound Drip_02 2', exists: false });
assert.deepEqual(make(other), { name: 'Sound Drip_02 2', exists: true });

// An asset that the author changed is not the plain sound any more.
recipes['Sound Drip_02'].members.push({ typeName: 'PointLightEntityData' });
assert.deepEqual(make(drip), { name: 'Sound Drip_02 3', exists: false });

const long = soundAsset({ ...drip, name: 'Sound/' + "a'b".repeat(40) }, {}).name;
assert.match(long, /^[\w .-]{1,64}$/);

console.log('sound assets: ok');
