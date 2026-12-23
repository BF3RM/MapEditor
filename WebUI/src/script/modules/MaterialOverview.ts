import {
	arrange,
	collapsedGroups,
	editKey,
	laneOf,
	literalText,
	nodeOf,
	shaderGraph,
	shaderLabel,
	splitSource,
	SWATCH,
	THUMBNAIL
} from './InspectionGraph';
import type {
	GraphMarks,
	NodeEditing,
	ProjectedGraph,
	RecoveredGraph,
	ShaderBinding,
	ShaderDisplay,
	ShaderEdit,
	ShaderGroup,
	ShaderNode
} from './InspectionGraph';
import type { GraphEdge, GraphPin } from './Graph';

interface Channel {
	id: string;
	name: string;
	register: string;
	lanes: string;
	members: Set<string>;
	samples: Map<string, Set<number>>;
	constant?: { node: string; index: number };
}

// The operands of the original program behind one pin of a graph node: the lanes at indices of node's pin.
export interface PinSlot {
	node: string;
	pin: string;
	indices: number[];
}

export function shaderBindings(bindings: ShaderBinding[]) {
	// The binding of each constant lane, such as cb1[0]:x, and of each texture, such as t1. Packed parameters share a
	// row with different lanes. A range, such as cb1[0..7], covers every lane of its rows.
	const fields = new Map<string, ShaderBinding>();
	for (const b of bindings) {
		if (!b.register || !b.name) continue;
		const match = /^(\w+)\[(\d+)(?:\.\.(\d+))?\](?:\.([xyzw]+))?$/.exec(b.register);
		if (!match) {
			fields.set(b.register, b);
			continue;
		}
		const [, buffer, first, last = first, lanes = 'xyzw'] = match;
		for (let row = Number(first); row <= Number(last); row++) {
			for (const lane of lanes) fields.set(buffer + '[' + row + ']:' + lane, b);
		}
	}
	return fields;
}

// The texture coordinate set and axis of each input lane that a sample reads as its coordinate, such as v6:z as U of
// set 1. streamed names the set each texture of the surface reads. A lane that two sets claim stays unnamed.
export function textureCoordinates(graph: RecoveredGraph, bindings: ShaderBinding[], streamed: ShaderBinding[]) {
	const sets: Record<string, Set<number>> = {};
	for (const texture of streamed) {
		const usage = /TexCoord(\d+)$/.exec(texture.fields.vertexUsage || '');
		if (!usage || !texture.name) continue;
		(sets[texture.name] = sets[texture.name] || new Set()).add(Number(usage[1]));
	}
	const fields = shaderBindings(bindings);
	const byId = Object.fromEntries(graph.nodes.map((node) => [node.id, node]));
	const claims: Record<string, Set<string>> = {};
	for (const node of graph.nodes) {
		if (node.kind !== 'resource') continue;
		const register = node.arguments.find((arg) => arg.pin === 'texture')?.register || '';
		const textureSets = sets[fields.get(register)?.name || ''];
		if (textureSets?.size !== 1) continue;
		const set = Array.from(textureSets)[0];
		const coordinate = node.arguments.find((arg) => arg.pin === 'coordinate');
		coordinate?.sources.slice(0, 2).forEach((source, i) => {
			const input = inputLane(source, byId);
			if (input) (claims[input] = claims[input] || new Set()).add(set + ':' + 'UV'[i]);
		});
	}
	const lanes: Record<string, { set: number; axis: string }> = {};
	for (const [source, claim] of Object.entries(claims)) {
		if (claim.size !== 1) continue;
		const [set, axis] = Array.from(claim)[0].split(':');
		lanes[source] = { set: Number(set), axis };
	}
	return lanes;
}

// The input lane a source carries through per-lane operations, such as v6:x through a tiling multiply.
export function inputLane(source: string, byId: Record<string, ShaderNode>): string | undefined {
	const node = byId[nodeOf(source)];
	if (node?.kind === 'input') return source;
	if (node?.kind !== 'operation') return undefined;
	const index = node.lanes.indexOf(laneOf(source));
	for (const arg of node.arguments) {
		if (arg.sources.length !== node.lanes.length) continue;
		const found = inputLane(arg.sources[index], byId);
		if (found) return found;
	}
	return undefined;
}

// The operands behind a pin of a graph node. A pin of a collapsed group is every operand of its members that reads the
// group input's lanes.
export function pinSlots(graph: RecoveredGraph, node: string, pin: string, group?: ShaderGroup): PinSlot[] {
	if (!group) {
		const argument = graph.nodes.find((n) => n.id === node)?.arguments.find((a) => a.pin === pin);
		return argument?.sources.length ? [{ node, pin, indices: argument.sources.map((_, i) => i) }] : [];
	}
	const input = group.inputs.find((a) => a.pin === pin);
	if (!input) return [];
	const sources = new Set(input.sources);
	const slots: PinSlot[] = [];
	for (const member of graph.nodes.filter((n) => group.members.includes(n.id))) {
		for (const argument of member.arguments) {
			const indices = argument.sources.flatMap((source, i) => (sources.has(source) ? [i] : []));
			if (indices.length) slots.push({ node: member.id, pin: argument.pin, indices });
		}
	}
	return slots;
}

// The current lane sources of a slot, with pending edits.
export function slotSources(slot: PinSlot, nodes: Record<string, ShaderNode>, edits: Record<string, ShaderEdit>) {
	const sources =
		edits[editKey(slot.node, slot.pin)]?.sources ||
		nodes[slot.node].arguments.find((a) => a.pin === slot.pin)!.sources;
	return slot.indices.map((i) => sources[i]);
}

// The edits that make the slots read source instead of what they read now, or why generate_surface cannot. With replacing
// only that source changes. Otherwise a pin that reads one value reads source, and a pin that reads several reads
// source's lane and the lanes after it, in the order it read them.
export function relink(
	slots: PinSlot[],
	nodes: Record<string, ShaderNode>,
	editing: Record<string, NodeEditing>,
	edits: Record<string, ShaderEdit>,
	source: string,
	replacing = ''
): { changes: [string, ShaderEdit | null][]; problem: string } {
	const refuse = (problem: string) => ({ changes: [], problem });
	const from = nodes[nodeOf(source)];
	if (!slots.length) return refuse('This pin is not an operand that Rime can relink.');
	if (!from || !['input', 'constant', 'operation', 'resource'].includes(from.kind))
		return refuse('Links come from inputs, parameters, operations and samples.');

	const old: string[] = [];
	for (const slot of slots) {
		const target = nodes[slot.node];
		if (!editing[slot.node]?.pins?.find((p) => p.pin === slot.pin)?.sources)
			return refuse('Rime cannot relink this pin.');
		const original = target.arguments.find((a) => a.pin === slot.pin)!.sources;
		if (slot.indices.some((i) => nodes[nodeOf(original[i])]?.kind === 'literal'))
			return refuse('This pin reads a fixed value. Change the value instead.');
		const operation = from.kind === 'operation' || from.kind === 'resource';
		if (from.id === target.id || (operation && (from.instruction ?? -1) >= (target.instruction ?? -1)))
			return refuse('Links come only from values computed before this operation.');
		for (const lane of slotSources(slot, nodes, edits)) if (!old.includes(lane)) old.push(lane);
	}

	const map = (lane: string) => {
		if (replacing) return lane === replacing ? source : lane;
		const first = from.lanes.indexOf(laneOf(source));
		return from.id + ':' + from.lanes[Math.min(first + old.indexOf(lane), from.lanes.length - 1)];
	};
	return { changes: slotEdits(slots, nodes, edits, map), problem: '' };
}

// The edits that make the operands of the slots that read original in the original program read source instead.
export function relane(
	slots: PinSlot[],
	nodes: Record<string, ShaderNode>,
	edits: Record<string, ShaderEdit>,
	original: string,
	source: string
) {
	return slotEdits(slots, nodes, edits, (lane, read) => (read === original ? source : lane));
}

// The edits that make each operand of the slots read map(what it reads now, what it read in the original program).
function slotEdits(
	slots: PinSlot[],
	nodes: Record<string, ShaderNode>,
	edits: Record<string, ShaderEdit>,
	map: (lane: string, original: string) => string
) {
	const changes: [string, ShaderEdit | null][] = [];
	for (const slot of slots) {
		const key = editKey(slot.node, slot.pin);
		const original = nodes[slot.node].arguments.find((a) => a.pin === slot.pin)!.sources;
		const sources = [...(edits[key]?.sources || original)];
		for (const i of slot.indices) sources[i] = map(sources[i], original[i]);
		const edit: ShaderEdit = { ...edits[key], node: slot.node, pin: slot.pin, sources };
		if (sources.every((lane, i) => lane === original[i])) delete edit.sources;
		changes.push([key, Object.keys(edit).length > 2 ? edit : null]);
	}
	return changes;
}

// The surface graph: the program's inputs, samples, operations and collapsed groups, wired into one Material node with a
// pin per channel. A known packing of a deferred output folds into its pin, so a pin reads the value before the
// square root of o1, the v * 0.5 + 0.5 of o0 or the RGBM encoding of o3. A plain copy folds into any output.
export function materialOverview(
	graph: RecoveredGraph,
	layout0: boolean,
	names: Record<string, string>,
	marks?: GraphMarks,
	display?: ShaderDisplay
) {
	const nodes = new Map(graph.nodes.map((n) => [n.id, n]));
	const byId = Object.fromEntries(nodes);
	const channels: Channel[] = [];
	const slots: Record<string, PinSlot[]> = {};

	const channel = (name: string, register: string, lanes: string) => {
		const roots = graph.outputs.filter((o) => o.register === register && lanes.includes(o.lane));
		// A node and the lane that is read, or all of its lanes for a side effect.
		const stack: { node: string; lane?: string }[] =
			register === 'discard'
				? graph.sideEffects.map((id) => ({ node: id }))
				: roots.map((o) => splitSource(o.source));
		if (!stack.length) return;
		const id = 'channel:' + register + lanes;
		const channel: Channel = { id, name, register, lanes, members: new Set(), samples: new Map() };
		channels.push(channel);
		const seen = new Set<string>();
		// Follow only the recorded sources. A register may be overwritten later in the program. A lane of a per-lane
		// operation reads only the same lane of each operand, so channels that share an output register or an operation
		// keep their own inputs.
		while (stack.length) {
			const { node: id, lane } = stack.pop()!;
			if (seen.has(id + ':' + lane)) continue;
			seen.add(id + ':' + lane);
			const node = nodes.get(id);
			if (!node) continue;
			channel.members.add(id);
			if (node.channels && lane) {
				if (!channel.samples.has(id)) channel.samples.set(id, new Set());
				channel.samples.get(id)!.add(node.lanes.indexOf(lane));
			}
			for (const arg of node.arguments) {
				const perLane =
					lane !== undefined &&
					node.kind === 'operation' &&
					node.op !== 'Dot' &&
					arg.sources.length === node.lanes.length;
				const sources = perLane ? [arg.sources[node.lanes.indexOf(lane!)]] : arg.sources;
				for (const s of sources) stack.push(splitSource(s));
			}
		}

		if (roots.length !== 1 || !layout0 || (name !== 'Smoothness' && name !== 'Specular')) return;
		const { node: source, lane } = splitSource(roots[0].source);
		const move = nodes.get(source);
		const arg = move?.arguments[0];
		if (move?.opcode !== 'mov' || move.saturate || !arg || arg.negate || arg.absolute) return;
		const input = arg.sources[move.lanes.indexOf(lane)] || arg.sources[0];
		const literal = input ? nodes.get(nodeOf(input)) : undefined;
		if (literal?.values) channel.constant = { node: literal.id, index: literal.lanes.indexOf(laneOf(input)) };
	};

	if (layout0) {
		channel('Base color', 'o1', 'xyz');
		channel('Specular', 'o1', 'w');
		channel('Smoothness', 'o0', 'w');
		channel('Normal', 'o0', 'xyz');
		channel('Material data', 'o2', 'xyzw');
		channel('Indirect lighting', 'o3', 'xyzw');
	}
	for (const reg of new Set(graph.outputs.map((o) => o.register))) {
		if (!channels.some((c) => c.register === reg)) channel(shaderLabel(names[reg] || 'Shader output'), reg, 'xyzw');
	}
	channel('Discard', 'discard', '');

	// The normal encoding opens so that its transform shows and its final v * 0.5 + 0.5 folds into the Normal pin.
	const expanded = layout0 ? graph.groups.filter((g) => g.op === 'EncodeNormal').map((g) => g.id) : [];
	const base = shaderGraph(graph, expanded, '', names, '', marks, display);
	const { owner, groups } = collapsedGroups(graph, expanded);

	// Nodes whose lanes another node reads. A node that only outputs read can fold.
	const read = new Map<string, Set<string>>();
	for (const node of graph.nodes) {
		for (const arg of node.arguments) {
			for (const source of arg.sources) {
				const from = nodeOf(source);
				if (!read.has(from)) read.set(from, new Set());
				read.get(from)!.add(node.id);
			}
		}
	}
	const readOutside = (members: string[]) =>
		members.some((id) => Array.from(read.get(id) || []).some((reader) => !members.includes(reader)));

	const packing: Record<string, string> = layout0 ? { o0: 'SignedToUnsigned', o1: 'Sqrt', o3: 'EncodeRGBM' } : {};
	const folded = new Set<string>();
	// The source a pin of register shows for an output source, empty for a lane of the packing itself, and the slots that
	// relink it.
	const fold = (source: string, register: string): { source: string; slots: PinSlot[] } => {
		const node = byId[nodeOf(source)];
		if (!node) return { source, slots: [] };
		const group = groups[owner[node.id]];
		if (group) {
			if (group.op !== packing[register] || group.inputs.length !== 1 || readOutside(group.members))
				return { source, slots: [] };
			folded.add(group.id);
			const output = byId[group.output];
			const lane = node.id === output.id ? group.inputs[0].sources[output.lanes.indexOf(laneOf(source))] : '';
			return { source: lane || '', slots: pinSlots(graph, group.id, group.inputs[0].pin, group) };
		}
		const arg = node.arguments[0];
		const copy = node.op === 'Swizzle' || node.op === packing[register];
		if (!copy || node.saturate || node.arguments.length !== 1 || arg.negate || arg.absolute || read.has(node.id))
			return { source, slots: [] };
		folded.add(node.id);
		const index = node.lanes.indexOf(laneOf(source));
		return { source: arg.sources[index], slots: [{ node: node.id, pin: arg.pin, indices: [index] }] };
	};

	const edges: GraphEdge[] = [];
	const pins: GraphPin[] = [];
	for (const channel of channels) {
		if (channel.register === 'discard') continue;
		const roots = graph.outputs.filter((o) => o.register === channel.register && channel.lanes.includes(o.lane));
		const values: string[] = [];
		const pinSlotsOf: PinSlot[] = [];
		const linked = new Set<string>();
		for (const root of roots) {
			const result = fold(root.source, channel.register);
			for (const slot of result.slots) {
				const same = pinSlotsOf.find((s) => s.node === slot.node && s.pin === slot.pin);
				if (same) same.indices = Array.from(new Set([...same.indices, ...slot.indices])).sort();
				else pinSlotsOf.push({ ...slot, indices: [...slot.indices] });
			}
			const source = result.source;
			if (!source) continue;
			const literal = byId[nodeOf(source)];
			if (literal?.kind === 'literal') {
				values.push(literalText(literal.values![literal.lanes.indexOf(laneOf(source))]));
				continue;
			}
			if (linked.has(source)) continue;
			linked.add(source);
			const from = owner[nodeOf(source)];
			edges.push({
				id: 'surface\n' + channel.id + '\n' + source,
				from: from || nodeOf(source),
				output: from ? source : laneOf(source),
				to: 'surface',
				input: channel.id
			});
		}
		slots[channel.id] = pinSlotsOf;
		const label = values.length && values.length === roots.length ? channel.name + ' = ' + values.join(', ') : '';
		pins.push({ key: channel.id, label: label || channel.name, type: 'float' });
	}

	const shown = base.nodes.filter((node) => !node.id.startsWith('output:') && !folded.has(node.id));
	const ids = new Set(shown.map((node) => node.id));
	const projected: ProjectedGraph = {
		nodes: [
			...shown,
			{ id: 'surface', title: 'Material', x: 0, y: 0, inputs: pins, outputs: [], category: 'output' }
		],
		edges: [...base.edges, ...edges].filter(
			(edge) => ids.has(edge.from) && (ids.has(edge.to) || edge.to === 'surface')
		),
		notes: base.notes,
		textures: base.textures,
		swatches: base.swatches
	};
	const order: Record<string, number> = { surface: 1e9 };
	for (const node of shown) {
		order[node.id] = byId[groups[node.id]?.output || node.id]?.instruction ?? -1;
	}
	const bodies: Record<string, number> = {};
	for (const id of Object.keys(base.textures || {})) bodies[id] = THUMBNAIL;
	for (const id of Object.keys(base.swatches || {})) bodies[id] = SWATCH;
	arrange(projected.nodes, projected.edges, order, bodies);
	return { projected, channels, slots };
}
