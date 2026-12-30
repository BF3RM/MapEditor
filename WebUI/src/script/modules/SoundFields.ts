/**
 * Volume, radius and fade of a sound on a placed object (the Sound box of the inspector). The game keeps them on the
 * output nodes of the sound: gain (dB), minDistance (full volume up to here) and attenuationCurve (dB by metres past
 * minDistance). Every value here belongs to the first output; the others keep their relation to it.
 * No imports on purpose, so that it is tested offline (WebUI/tests/sound_fields.test.mjs).
 */

export type SoundValue = 'volume' | 'radius' | 'fade';

export interface ISoundValues {
	/** dB louder or softer than the sound is by itself. */
	volume: number;
	/** Metres with full volume. */
	radius: number;
	/** Metres past the radius over which it fades; null for a sound that does not fade. */
	fade: number | null;
}

type Resolve = (reference: any) => any;

/** The places of the sound entities of a blueprint, as paths under `objects` or `object`. */
export function soundEntities(primary: any, resolve: Resolve): { path: string[]; reference: any }[] {
	const fields = (primary && primary.fields) || {};
	const object = fields.object && fields.object.value && resolve(fields.object.value);
	const prefix = object ? ['components'] : [];
	const members = object ? object.fields.components : fields.objects;
	const found: { path: string[]; reference: any }[] = [];
	for (const member of (members && members.value) || []) {
		const entity = member.value && resolve(member.value);
		const sound = entity && entity.typeName === 'SoundEntityData' && entity.fields.sound;
		if (sound && sound.value) {
			found.push({ path: [...prefix, member.name, 'sound'], reference: sound.value });
		}
	}
	return found;
}

/**
 * The output nodes of a sound, by their place in the nodes of its graph. They are in `outputNodes` of the sound too, but
 * an edit through there copies the node without its graph, and the graph would play the old one.
 */
export function soundOutputs(patch: any, resolve: Resolve): { path: string[]; node: any }[] {
	const graph = patch && patch.fields.graph && patch.fields.graph.value && resolve(patch.fields.graph.value);
	const guid = (field: any) => field.value && String(field.value.instanceGuid).toUpperCase();
	const outputs = ((patch && patch.fields.outputNodes && patch.fields.outputNodes.value) || []).map(guid);
	const found: { path: string[]; node: any }[] = [];
	for (const field of (graph && graph.fields.nodes && graph.fields.nodes.value) || []) {
		const node = field.value && outputs.indexOf(guid(field)) >= 0 && resolve(field.value);
		if (node && node.fields.gain && node.fields.minDistance) {
			found.push({ path: ['graph', 'nodes', field.name], node });
		}
	}
	return found;
}

function curvePoints(node: any): any[] {
	const curve = node.fields.attenuationCurve;
	return (curve && curve.value && curve.value.points && curve.value.points.value) || [];
}

/** How far the curve of a node reaches; 0 without one. */
function reach(node: any): number {
	const points = curvePoints(node);
	return points.length > 1 ? points[points.length - 1].value.x.value : 0;
}

function changed(overrides: any, path: string[], base: number): number {
	const value = path.reduce((node, name) => (node ? node[name] : undefined), overrides);
	return typeof value === 'number' ? value : base;
}

function main(outputs: { path: string[]; node: any }[]) {
	return outputs.find((output) => reach(output.node) > 0) || outputs[0];
}

/** `overrides` is the tree of changes (mergeOverride in StructuralOverrides.ts) from the sound on. */
export function soundValues(outputs: { path: string[]; node: any }[], overrides: any): ISoundValues {
	const { path, node } = main(outputs);
	const { gain, minDistance } = node.fields;
	const last = String(curvePoints(node).length);
	return {
		volume: changed(overrides, [...path, 'gain'], gain.value) - gain.value,
		radius: changed(overrides, [...path, 'minDistance'], minDistance.value),
		fade: reach(node) ? changed(overrides, [...path, 'attenuationCurve', 'points', last, 'x'], reach(node)) : null
	};
}

/** The changes, as chains for the inspector (one per field), that give the sound this value. */
export function soundChanges(
	entityPath: string[],
	outputs: { path: string[]; node: any }[],
	what: SoundValue,
	value: number
): any[] {
	const chains: any[] = [];
	const set = (path: string[], field: any, next: number) => {
		const leaf = { field: field.name, type: field.type, value: next, oldValue: field.value };
		const parents = [...entityPath, ...path];
		chains.push(parents.reduceRight((inner: any, name) => ({ field: name, type: '', value: inner }), leaf));
	};
	const first = main(outputs).node;
	for (const { path, node } of outputs) {
		const { gain, minDistance } = node.fields;
		if (what === 'volume') {
			set(path, gain, gain.value + value);
		} else if (what === 'radius') {
			const base = first.fields.minDistance.value;
			set(path, minDistance, base > 0 ? (minDistance.value * value) / base : value);
		} else if (reach(node) > 0 && value > 0) {
			// A wider curve is a flatter one: k is its slope in dB per metre.
			const scale = value / reach(first);
			for (const point of curvePoints(node)) {
				const at = [...path, 'attenuationCurve', 'points', point.name];
				set(at, point.value.x, point.value.x.value * scale);
				set(at, point.value.k, point.value.k.value / scale);
			}
		}
	}
	return chains;
}
