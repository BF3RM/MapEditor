// Offline test: volume, radius and fade of a sound in the inspector (GH #252).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { soundEntities, soundOutputs, soundValues, soundChanges } = require(process.argv[2]);
const { mergeOverride, chainPath } = require(process.argv[3]);

const isPrintable = (type) => type === 'Float32';
const float = (name, value) => ({ name, type: 'Float32', value });
const list = (name, values) => ({ name, value: values.map((value, i) => ({ name: String(i + 1), value })) });
const ref = (instanceGuid) => ({ instanceGuid });
const instances = {};
const add = (guid, typeName, fields) => (instances[guid] = { typeName, fields });
const resolve = (reference) => instances[reference.instanceGuid];

const output = (guid, gain, near, points) =>
	add(guid, 'ConeOutputNodeData', {
		gain: float('gain', gain),
		minDistance: float('minDistance', near),
		attenuationCurve: {
			name: 'attenuationCurve',
			value: { points: list('points', points.map(([x, y, k]) => ({ x: float('x', x), y: float('y', y), k: float('k', k) }))) }
		}
	});
output('LOUD', -6, 2, [[0, 0, -4], [10, -20, -1], [40, -60, -0.5]]);
output('FAR', -10, 4, [[0, 0, -2], [80, -60, -0.5]]);
output('FLAT', 0, 0, []);
add('SAMPLER', 'SamplerNodeData', {});
add('GRAPH', 'SoundGraphData', { nodes: list('nodes', [ref('SAMPLER'), ref('LOUD'), ref('FAR')]) });
const patch = add('PATCH', 'SoundPatchAsset', {
	graph: { name: 'graph', value: ref('GRAPH') },
	outputNodes: list('outputNodes', [ref('loud'), ref('FAR')])
});
add('ENTITY', 'SoundEntityData', { sound: { name: 'sound', value: ref('PATCH') } });
add('LIGHT', 'PointLightEntityData', {});
add('MODEL', 'StaticModelEntityData', { components: list('components', [ref('LIGHT'), ref('ENTITY')]) });

// Sounds of a prefab, and of a model with a sound.
const [entity] = soundEntities({ fields: { objects: list('objects', [ref('LIGHT'), ref('ENTITY')]) } }, resolve);
assert.deepEqual(entity, { path: ['2', 'sound'], reference: ref('PATCH') });
assert.deepEqual(soundEntities({ fields: { object: { value: ref('MODEL') } } }, resolve)[0].path, ['components', '2', 'sound']);
assert.deepEqual(soundEntities({ fields: { objects: list('objects', [ref('LIGHT')]) } }, resolve), []);

const outputs = soundOutputs(patch, resolve);
assert.deepEqual(outputs.map((o) => o.path), [['graph', 'nodes', '2'], ['graph', 'nodes', '3']]);
assert.deepEqual(soundValues(outputs, undefined), { volume: 0, radius: 2, fade: 40 });

// What a change does to the object, read back the way the inspector reads it.
const overrides = {};
const change = (what, value) => {
	const chains = soundChanges(entity.path, outputs, what, value);
	chains.forEach((chain) => mergeOverride(overrides, chain, isPrintable));
	return chains;
};
assert.deepEqual(change('volume', 6).map((c) => chainPath(c, isPrintable)), [
	'2.sound.graph.nodes.2.gain',
	'2.sound.graph.nodes.3.gain'
]);
change('radius', 5);
assert.equal(change('fade', 100).length, 10);
const nodes = overrides[2].sound.graph.nodes;
assert.deepEqual([nodes[2].gain, nodes[3].gain], [0, -4]);
assert.deepEqual([nodes[2].minDistance, nodes[3].minDistance], [5, 10]);
assert.deepEqual(nodes[2].attenuationCurve.points[2], { x: 25, k: -0.4 });
assert.equal(nodes[3].attenuationCurve.points[2].x, 200);
assert.deepEqual(soundValues(outputs, overrides[2].sound), { volume: 6, radius: 5, fade: 100 });

// Back to the values of the sound: every field equals its oldValue, so no change is kept.
for (const [what, value] of [['volume', 0], ['radius', 2], ['fade', 40]]) {
	for (const chain of soundChanges(entity.path, outputs, what, value)) {
		let leaf = chain;
		while (leaf.type !== 'Float32') leaf = leaf.value;
		assert.equal(leaf.value, leaf.oldValue);
	}
}

// A sound that is as loud everywhere has no fade.
const flat = [{ path: ['graph', 'nodes', '1'], node: instances.FLAT }];
assert.equal(soundValues(flat, {}).fade, null);
assert.deepEqual(soundChanges([], flat, 'fade', 10), []);
assert.equal(soundChanges([], flat, 'radius', 3)[0].value.value.value.value, 3);

console.log('sound fields: ok');
