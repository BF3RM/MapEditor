// Read-only graphs of Rime's inspect_shader and inspect_animation reports. The reports are Rime's inspection.json, unchanged.
import { operationLabel } from './AssetGraph';
import type { GraphEdge, GraphNode, GraphPin } from './Graph';

export interface ShaderArgument {
	pin: string;
	operand: number;
	sources: string[];
	negate: boolean;
	absolute: boolean;
	register?: string;
}

export interface ShaderNode {
	id: string;
	kind: string;
	lanes: string[];
	arguments: ShaderArgument[];
	saturate: boolean;
	register?: string;
	instruction?: number;
	lastInstruction?: number;
	opcode?: string;
	op?: string;
	type?: string;
	values?: number[];
	channels?: number[];
	dimension?: string;
	offset?: number;
	length?: number;
	reason?: string;
}

export interface ShaderGroup {
	id: string;
	kind: string;
	op: string;
	members: string[];
	inputs: ShaderArgument[];
	output: string;
	shared: string[];
}

export interface ShaderOutput {
	register: string;
	lane: string;
	source: string;
	readOnly: string[];
}

export interface RecoveredGraph {
	nodes: ShaderNode[];
	outputs: ShaderOutput[];
	sideEffects: string[];
	groups: ShaderGroup[];
	coverage: Record<string, number>;
}

export interface ShaderDiagnostic {
	code: string;
	message: string;
	program?: string;
	instruction?: number;
}

export interface ShaderBinding {
	kind: string;
	block: string;
	blockIndex: number;
	entry: number;
	slot: number;
	name?: string;
	fields: Record<string, string>;
	floats?: number[];
	register?: string;
	evidence: string;
}

export interface ShaderStage {
	stage: string;
	permutation: number;
	program: string;
	bindings: ShaderBinding[];
}

export interface ShaderVariant {
	id: string;
	database: string;
	path: string;
	solution: number;
	stateHash: string;
	state: Record<string, string>;
	stages: ShaderStage[];
}

export interface ShaderSignature {
	semanticName: string;
	semanticIndex: number;
	register: number;
}

export interface ShaderInstruction {
	index: number;
	offset: number;
	length: number;
	text: string;
}

export interface ShaderProgram {
	id: string;
	stage: string;
	profile: string;
	size: number;
	variants: string[];
	interface: { inputs: ShaderSignature[]; outputs: ShaderSignature[] } | null;
	instructions: ShaderInstruction[];
	graph?: RecoveredGraph;
	diagnostics: ShaderDiagnostic[];
}

export interface ShaderReport {
	request: Record<string, unknown>;
	surfaces: { database: string; key: string; variants: ShaderVariant[] }[];
	programs: ShaderProgram[];
	diagnostics: ShaderDiagnostic[];
}

export interface AnimationResolution {
	status: string;
	via: string | null;
	reason: string | null;
	nodes: string[];
}

export interface AnimationLink {
	field: string;
	key: string;
	expects: string;
	type: string | null;
	name: string | null;
	resolution: AnimationResolution;
}

export interface AnimationNode {
	projectId: number;
	slot: number;
	package: string;
	index: number;
	key: string;
	type: string;
	name: string | null;
	clip: Record<string, any> | null;
	refs: AnimationLink[];
	userCount: number;
	users: AnimationLink[];
}

export interface AnimationReference {
	instance: string;
	instanceType: string;
	path: string;
	kind: string;
	assetId: number | null;
	projectId: number | null;
	slot: number | null;
	index: number | null;
	enumerationValue: number | null;
	enumerator: string | null;
	package: string | null;
	owners: { instance: string; instanceType: string; path: string }[];
	resolution: AnimationResolution;
}

export interface AnimationPackage {
	projectId: number;
	slot: number;
	name: string;
	partitionFound: boolean;
	loaded: boolean;
	error: string | null;
	staticBank: boolean;
	objects: number;
	contents: string[];
}

export interface AnimationReport {
	request: { level: string; subject: string; depth: number; packages: string[] | null };
	packages: AnimationPackage[];
	references: AnimationReference[];
	nodes: Record<string, AnimationNode>;
	notes: string[];
}

export interface ProjectedGraph {
	nodes: GraphNode[];
	edges: GraphEdge[];
	// A second line under the title, such as a literal's values or a sample's texture register.
	notes: Record<string, string>;
}

const COLUMN = 230;
const ROW_GAP = 16;
const PIN_LABEL = 24;

const regionTitles: Record<string, string> = {
	'control-flow': 'Control flow',
	call: 'Call',
	'conditional-return': 'Conditional return',
	'indirect-write': 'Indirect write',
	'unsupported-opcode': 'Unsupported operation'
};

const readOnlyKinds = ['region', 'indirect', 'undefined'];

function isReadOnly(node: ShaderNode) {
	return readOnlyKinds.includes(node.kind);
}

// A lane source is "node:lane". Region lanes are registers, such as "region147:r1.x".
function splitSource(source: string) {
	const split = source.indexOf(':');
	return { node: source.slice(0, split), lane: source.slice(split + 1) };
}

// A literal word as the consuming operation reads it. Bit patterns and unknown types stay hexadecimal.
function literalText(word: number, type = 'float') {
	if (type === 'int') return String(word | 0);
	if (type === 'uint') return String(word >>> 0);
	const value = new Float32Array(new Uint32Array([word]).buffer)[0];
	const hex = '0x' + (word >>> 0).toString(16).padStart(8, '0');
	return type === 'float' && Number.isFinite(value) ? String(Number(value.toPrecision(6))) : hex;
}

// A literal lane as its value, other sources unchanged.
export function sourceText(source: string, nodes: Record<string, ShaderNode>, type?: string) {
	const { node, lane } = splitSource(source);
	const literal = nodes[node];
	if (literal?.kind !== 'literal') return source;
	return literalText(literal.values![literal.lanes.indexOf(lane)], type);
}

export function shaderNodeTitle(node: ShaderNode) {
	if (node.kind === 'input' || node.kind === 'constant') return node.register || node.id;
	if (node.kind === 'region') return regionTitles[node.reason || ''] || 'Read-only region';
	if (node.kind === 'indirect') return 'Indirect read';
	if (node.kind === 'undefined') return 'Undefined';
	return node.op ? operationLabel(node.op) : node.opcode || node.kind;
}

function shaderNote(node: ShaderNode) {
	if (node.kind === 'region') return node.opcode + ' - ' + node.instruction + '-' + node.lastInstruction;
	if (node.kind === 'indirect' || node.kind === 'undefined') return node.register || '';
	if (node.kind === 'resource') {
		return node.arguments
			.filter((a) => a.pin === 'texture' || a.pin === 'sampler')
			.map((a) => a.register)
			.join(' ');
	}
	return '';
}

function shaderBadge(node: ShaderNode) {
	if (node.kind === 'undefined') return 'Undefined';
	if (isReadOnly(node)) return 'Read-only';
	if (node.kind === 'discard') return 'Side effect';
	return undefined;
}

const pin = (key: string, label: string, type = ''): GraphPin => ({ key, label, type });

// Lays nodes out in columns by their longest path to a sink, sinks on the right. Rows follow the given order.
function arrange(nodes: GraphNode[], edges: GraphEdge[], order: Record<string, number>) {
	const consumers: Record<string, string[]> = {};
	for (const edge of edges) (consumers[edge.from] = consumers[edge.from] || []).push(edge.to);
	const depth: Record<string, number> = {};
	const visiting = new Set<string>();
	const rank = (id: string): number => {
		if (depth[id] !== undefined) return depth[id];
		// A collapsed group can feed a node that feeds the group again. The loop counts once.
		if (visiting.has(id)) return 0;
		visiting.add(id);
		let value = 0;
		for (const next of consumers[id] || []) value = Math.max(value, rank(next) + 1);
		visiting.delete(id);
		return (depth[id] = value);
	};
	let widest = 0;
	for (const node of nodes) widest = Math.max(widest, rank(node.id));

	const columns: GraphNode[][] = [];
	for (const node of nodes) (columns[widest - depth[node.id]] = columns[widest - depth[node.id]] || []).push(node);
	columns.forEach((column, i) => {
		column.sort((a, b) => order[a.id] - order[b.id]);
		let y = 0;
		for (const node of column) {
			node.x = i * COLUMN;
			node.y = y;
			y += 34 + 20 * Math.max(node.inputs.length, node.outputs.length, 1) + ROW_GAP;
		}
	});
}

// The graph of one recovered pixel program. Groups not in expanded start collapsed. With focus set to an output register
// or "discard", only the nodes behind it are shown. names labels registers, such as cb1[0] with its binding name.
export function shaderGraph(
	graph: RecoveredGraph,
	expanded: string[],
	focus: string,
	names: Record<string, string>
): ProjectedGraph {
	const byId: Record<string, ShaderNode> = {};
	for (const node of graph.nodes) byId[node.id] = node;

	const owner: Record<string, string> = {};
	const groups: Record<string, ShaderGroup> = {};
	for (const group of graph.groups) {
		if (expanded.includes(group.id) || group.members.some((id) => owner[id])) continue;
		groups[group.id] = group;
		for (const id of group.members) owner[id] = group.id;
	}

	const outputs = graph.outputs.filter((output) => !focus || output.register === focus);
	const sinks = focus === 'discard' ? graph.sideEffects : focus ? [] : graph.sideEffects;
	let visible: Set<string>;
	if (focus) {
		visible = new Set();
		const stack = [...outputs.map((output) => splitSource(output.source).node), ...sinks];
		while (stack.length) {
			const id = stack.pop()!;
			if (visible.has(id) || !byId[id]) continue;
			visible.add(id);
			for (const argument of byId[id].arguments) {
				for (const source of argument.sources) stack.push(splitSource(source).node);
			}
		}
	} else {
		visible = new Set(graph.nodes.map((node) => node.id));
	}

	const endpoint = (source: string) => {
		const { node, lane } = splitSource(source);
		return owner[node] ? { node: owner[node], pin: source } : { node, pin: lane };
	};

	const nodes: GraphNode[] = [];
	const edges: GraphEdge[] = [];
	const notes: Record<string, string> = {};
	const order: Record<string, number> = {};
	const ids = new Set<string>();

	// Literals belong to one instruction operand, so their values label the input pin instead of a node of their own.
	// Long labels are cut to keep the node inside its column. Details show the full values.
	const isLiteral = (source: string) => byId[splitSource(source).node]?.kind === 'literal';
	const inputPin = (key: string, sources: string[], type?: string) => {
		const values = sources.filter(isLiteral).map((source) => sourceText(source, byId, type));
		const label = values.length ? key + ' = ' + values.join(', ') : key;
		return pin(key, label.length > PIN_LABEL ? label.slice(0, PIN_LABEL - 3) + '...' : label);
	};
	const link = (sources: string[], to: string, input: string) => {
		for (const source of Array.from(new Set(sources))) {
			if (isLiteral(source)) continue;
			const from = endpoint(source);
			if (from.node === to) continue;
			edges.push({ id: to + '\n' + input + '\n' + source, from: from.node, output: from.pin, to, input });
		}
	};

	for (const node of graph.nodes) {
		if (!visible.has(node.id) || node.kind === 'literal') continue;
		const group = owner[node.id];
		if (group) {
			if (ids.has(group)) continue;
			ids.add(group);
			const g = groups[group];
			nodes.push({
				id: g.id,
				title: operationLabel(g.op),
				x: 0,
				y: 0,
				inputs: g.inputs.map((argument) => inputPin(argument.pin, argument.sources)),
				outputs: byId[g.output].lanes.map((lane) => pin(g.output + ':' + lane, lane, byId[g.output].type)),
				badge: 'Group',
				keywords: g.kind + ' group ' + g.members.join(' ')
			});
			notes[g.id] = g.members.length + (g.members.length === 1 ? ' operation' : ' operations');
			order[g.id] = byId[g.output].instruction ?? 0;
			for (const argument of g.inputs) link(argument.sources, g.id, argument.pin);
			continue;
		}
		ids.add(node.id);
		const label = names[node.register || ''];
		nodes.push({
			id: node.id,
			title: shaderNodeTitle(node) + (label ? ' - ' + label : ''),
			x: 0,
			y: 0,
			inputs: node.arguments.map((argument) => inputPin(argument.pin, argument.sources, node.type)),
			outputs: node.lanes.map((lane) => pin(lane, lane, node.type)),
			badge: shaderBadge(node),
			keywords: [node.id, node.kind, node.opcode, node.op, node.register, label].filter(Boolean).join(' ')
		});
		const note = shaderNote(node);
		if (note) notes[node.id] = note;
		order[node.id] = node.instruction ?? -1;
		for (const argument of node.arguments) link(argument.sources, node.id, argument.pin);
	}

	const registers = Array.from(new Set(outputs.map((output) => output.register)));
	registers.forEach((register, i) => {
		const lanes = outputs.filter((output) => output.register === register);
		const id = 'output:' + register;
		const readOnly = lanes.some((output) => output.readOnly.length);
		nodes.push({
			id,
			title: register + (names[register] ? ' - ' + names[register] : ''),
			x: 0,
			y: 0,
			inputs: lanes.map((output) => inputPin(output.lane, [output.source])),
			outputs: [],
			badge: readOnly ? 'Read-only input' : 'Output',
			keywords: 'output ' + register
		});
		order[id] = 1e9 + i;
		for (const output of lanes) link([output.source], id, output.lane);
	});

	// A collapsed group shows a member's lane only where a node outside the group uses it.
	for (const node of nodes) {
		const group = groups[node.id];
		if (!group) continue;
		const used = new Set(edges.filter((edge) => edge.from === node.id).map((edge) => edge.output));
		for (const id of group.shared) {
			if (id === group.output) continue;
			for (const lane of byId[id].lanes) {
				const key = id + ':' + lane;
				if (used.has(key)) node.outputs.push(pin(key, shaderNodeTitle(byId[id]) + ' ' + lane, byId[id].type));
			}
		}
	}

	arrange(nodes, edges, order);
	return { nodes, edges, notes };
}

export function animationTitle(node: AnimationNode) {
	return (node.name || node.type) + ' - ' + node.key.slice(0, 8);
}

function linkTitle(link: AnimationLink) {
	return (link.name || link.type || link.expects) + ' - ' + link.key.slice(0, 8);
}

function statusBadge(resolution: AnimationResolution) {
	return resolution.status === 'resolved'
		? undefined
		: resolution.status[0].toUpperCase() + resolution.status.slice(1);
}

// One animation record with its users on the left and its references on the right. Targets that the report does not
// list, or that did not resolve, are nodes of their own with the resolution status.
export function animationGraph(nodesById: Record<string, AnimationNode>, focus: string): ProjectedGraph {
	const center = nodesById[focus];
	const nodes: Record<string, GraphNode> = {};
	const edges: GraphEdge[] = [];
	const notes: Record<string, string> = {};
	const columns: string[][] = [[], [focus], []];

	const add = (id: string, column: number, make: () => GraphNode) => {
		if (!nodes[id]) {
			nodes[id] = make();
			columns[column].push(id);
		}
		return nodes[id];
	};
	const record = (id: string, column: number) =>
		add(id, column, () => {
			const node = nodesById[id];
			notes[id] = node.type;
			return {
				id,
				title: animationTitle(node),
				x: 0,
				y: 0,
				inputs: [],
				outputs: [],
				keywords: [id, node.key, node.type, node.name, node.package].join(' ')
			};
		});
	const missing = (id: string, link: AnimationLink, column: number) =>
		add(id, column, () => {
			notes[id] = link.resolution.reason || link.expects;
			return {
				id,
				title: linkTitle(link),
				x: 0,
				y: 0,
				inputs: [],
				outputs: [],
				badge: statusBadge(link.resolution) || 'Not listed',
				keywords: [link.key, link.type, link.name, link.resolution.status].join(' ')
			};
		});
	const addPin = (list: GraphPin[], key: string, label: string) => {
		if (!list.some((p) => p.key === key)) list.push(pin(key, label));
	};

	const main = record(focus, 1);
	center.refs.forEach((ref, i) => {
		const key = 'ref' + i;
		addPin(main.outputs, key, ref.field);
		const targets = ref.resolution.nodes.length ? ref.resolution.nodes : ['status:' + i];
		for (const target of targets) {
			const node = nodesById[target] ? record(target, 2) : missing(target, ref, 2);
			if (node.badge === undefined && ref.resolution.status !== 'resolved')
				node.badge = statusBadge(ref.resolution);
			addPin(node.inputs, 'target', 'Target');
			edges.push({ id: key + '\n' + target, from: focus, output: key, to: target, input: 'target' });
		}
	});

	if (center.users.length) addPin(main.inputs, 'users', 'Used by');
	center.users.forEach((user, i) => {
		for (const id of user.resolution.nodes) {
			const node = nodesById[id] ? record(id, 0) : missing(id, user, 0);
			addPin(node.outputs, 'user' + i, user.field);
			edges.push({ id: 'user' + i + '\n' + id, from: id, output: 'user' + i, to: focus, input: 'users' });
		}
	});
	if (center.userCount > center.users.length) {
		notes[focus] += ' - ' + center.userCount + ' users, ' + center.users.length + ' listed';
	}

	const list = Object.values(nodes);
	const order: Record<string, number> = {};
	columns.forEach((column, c) => column.forEach((id, i) => (order[id] = c * 1e6 + i)));
	columns.forEach((column, c) => {
		let y = 0;
		for (const id of column) {
			const node = nodes[id];
			node.x = c * (COLUMN + 90);
			node.y = y;
			y += 34 + 20 * Math.max(node.inputs.length, node.outputs.length, 1) + ROW_GAP;
		}
	});
	return { nodes: list.sort((a, b) => order[a.id] - order[b.id]), edges, notes };
}

// The subject's references, except packages that only share its bundle, with their targets on the right.
export function subjectGraph(
	references: AnimationReference[],
	nodesById: Record<string, AnimationNode>
): ProjectedGraph {
	const nodes: Record<string, GraphNode> = {};
	const edges: GraphEdge[] = [];
	const notes: Record<string, string> = {};
	const left: string[] = [];
	const right: string[] = [];

	references.forEach((reference, i) => {
		if (reference.kind === 'bundlePackage') return;
		const owner = 'instance:' + reference.instance;
		if (!nodes[owner]) {
			nodes[owner] = {
				id: owner,
				title: reference.instanceType,
				x: 0,
				y: 0,
				inputs: [],
				outputs: [],
				keywords: reference.instance + ' ' + reference.instanceType
			};
			notes[owner] = reference.instance.slice(0, 8);
			left.push(owner);
		}
		nodes[owner].outputs.push(pin('ref' + i, reference.path));

		const targets = reference.resolution.nodes.length
			? reference.resolution.nodes
			: [reference.kind === 'package' ? 'package:' + reference.package : 'reference:' + i];
		for (const target of targets) {
			if (!nodes[target]) {
				const record = nodesById[target];
				const title = record
					? animationTitle(record)
					: reference.package || reference.enumerator || reference.kind + ' ' + (reference.assetId ?? '');
				nodes[target] = {
					id: target,
					title,
					x: 0,
					y: 0,
					inputs: [pin('target', 'Target')],
					outputs: [],
					badge: statusBadge(reference.resolution),
					keywords: [target, title, reference.kind, reference.resolution.status].join(' ')
				};
				notes[target] = record ? record.type : reference.resolution.reason || reference.kind;
				right.push(target);
			}
			edges.push({ id: 'ref' + i + '\n' + target, from: owner, output: 'ref' + i, to: target, input: 'target' });
		}
	});

	[left, right].forEach((column, c) => {
		let y = 0;
		for (const id of column) {
			const node = nodes[id];
			node.x = c * (COLUMN + 150);
			node.y = y;
			y += 34 + 20 * Math.max(node.inputs.length, node.outputs.length, 1) + ROW_GAP;
		}
	});
	return { nodes: [...left, ...right].map((id) => nodes[id]), edges, notes };
}
