// Graphs of Rime's inspect_shader and inspect_animation reports, and the types of the shader report and of its edit
// request and report. The reports are Rime's JSON, unchanged. RimeRequests has the types of the animation report.
import { operationLabel } from './AssetGraph';
import type { GraphEdge, GraphNode, GraphPin } from './Graph';
import type {
	AnimationLink,
	AnimationNode,
	AnimationReference,
	AnimationResolution,
	ShaderEdit,
	SurfaceGenerationRequest
} from './RimeRequests';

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
	interface: {
		inputs: ShaderSignature[];
		outputs: ShaderSignature[];
		resources?: { name: string; kind: string; register: number }[];
		constantBuffers?: { name: string; variables: { name: string; offset: number; size: number }[] }[];
	} | null;
	instructions: ShaderInstruction[];
	graph?: RecoveredGraph;
	// What generate_surface can change in this program. Absent means nothing.
	editing?: ShaderEditing;
	diagnostics: ShaderDiagnostic[];
}

export interface NodeEditing {
	node: string;
	opcodes?: string[];
	saturate?: boolean;
	pins?: { pin: string; sources?: boolean; modifiers?: boolean; registers?: string[] }[];
	values?: boolean;
	channels?: boolean;
}

export interface ShaderEditing {
	editable: boolean;
	status: string;
	problem?: string;
	nodes: NodeEditing[];
}

// One change to a node of the original graph. Pin fields need pin. values are a literal's words.
export type { ShaderEdit };

// The edit fields of one node and one of its pins. key is node|pin, empty for fields of the node itself.
export function editKey(node: string, pin = '') {
	return node + '|' + pin;
}

// programs holds the edits by the id of the program they were made on. Rime makes them in every pixel program of the
// surface that renders in the mode of that program and regenerates those programs. With apply the game then runs the
// edited surface. With name, the edited surface is a new surface of that name, which one material names in place of the
// original. original names that surface by name for the game. Rime ignores apply and original, since the request can
// name the surface by key.
export type ShaderEditRequest = SurfaceGenerationRequest & { apply?: boolean; original?: string };

// One pixel program of the surface. kept means an edit has no counterpart in it, and detail says which. detail of a
// generated program names its output lanes that compute something else than the edited program, if any.
export interface GeneratedProgram {
	program: string;
	variants: string[];
	modes: string[];
	status: 'generated' | 'kept' | 'other-mode' | 'failed';
	detail?: string;
	size?: number;
	matchingOutputs?: string;
}

// refusal says why the edits do not apply to the program they were made on. surfaceKey names the edited surface,
// which shader-revert takes, when any program was generated. privateSurface is the asset of an applied named surface,
// for the material to name.
export interface ShaderEditReport {
	request: ShaderEditRequest;
	programs: GeneratedProgram[];
	surfaceKey?: string;
	refusal?: string;
	privateSurface?: { name: string; partitionGuid: string; instanceGuid: string };
	diagnostics: ShaderDiagnostic[];
}

export interface ShaderReport {
	request: Record<string, unknown>;
	// streamedTextures name the vertex texture coordinates each texture of the surface reads.
	surfaces: { database: string; key: string; variants: ShaderVariant[]; streamedTextures?: ShaderBinding[] }[];
	programs: ShaderProgram[];
	diagnostics: ShaderDiagnostic[];
}

// The views Rime names a character's animatables by.
export type AnimationView = 'firstPerson' | 'thirdPerson';

export interface ProjectedGraph {
	nodes: GraphNode[];
	edges: GraphEdge[];
	// A second line under the title, such as a literal's values or a sample's texture register.
	notes: Record<string, string>;
	// The texture path each sample node reads, by node id, where the binding names one.
	textures?: Record<string, string>;
	// The CSS colour of each colour parameter node, by node id.
	swatches?: Record<string, string>;
}

// The size of a texture preview inside a node.
export const THUMBNAIL = 80;
// The height of a colour swatch inside a node.
export const SWATCH = 24;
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

const kindTitles: Record<string, string> = {
	branch: 'If',
	merge: 'Branch result',
	indexed: 'Indexed read'
};

// Names of the operations that generate_surface can swap. Other opcodes show as they are.
const opcodeLabels: Record<string, string> = {
	add: 'Add',
	mul: 'Multiply',
	mad: 'Multiply add',
	div: 'Divide',
	min: 'Min',
	max: 'Max',
	sqrt: 'Square root',
	rsq: 'Reciprocal square root',
	rcp: 'Reciprocal',
	frc: 'Fraction',
	round_ni: 'Floor',
	round_pi: 'Ceiling',
	round_ne: 'Round',
	round_z: 'Truncate',
	exp: 'Exp2',
	log: 'Log2',
	dp2: 'Dot 2',
	dp3: 'Dot 3',
	dp4: 'Dot 4',
	eq: 'Equal',
	ne: 'Not equal',
	lt: 'Less than',
	ge: 'Greater or equal',
	iadd: 'Integer add',
	imul: 'Integer multiply',
	imin: 'Integer min',
	imax: 'Integer max',
	umin: 'Unsigned min',
	umax: 'Unsigned max',
	and: 'And',
	or: 'Or',
	xor: 'Xor'
};

export function opcodeLabel(opcode: string) {
	return opcodeLabels[opcode] || opcode;
}

const readOnlyKinds = ['region', 'indirect', 'undefined'];

export function isReadOnly(node: ShaderNode) {
	return readOnlyKinds.includes(node.kind);
}

// A lane source is "node:lane". Region lanes are registers, such as "region147:r1.x".
export function splitSource(source: string) {
	const split = source.indexOf(':');
	return { node: source.slice(0, split), lane: source.slice(split + 1) };
}

export function nodeOf(source: string) {
	return source.slice(0, source.indexOf(':'));
}

export function laneOf(source: string) {
	return source.slice(source.indexOf(':') + 1);
}

// A literal word as the consuming operation reads it. Bit patterns and unknown types stay hexadecimal.
export function literalText(word: number, type = 'float') {
	if (type === 'int') return String(word | 0);
	if (type === 'uint') return String(word >>> 0);
	const value = new Float32Array(new Uint32Array([word]).buffer)[0];
	const hex = '0x' + (word >>> 0).toString(16).padStart(8, '0');
	return type === 'float' && Number.isFinite(value) ? String(Number(value.toPrecision(6))) : hex;
}

// The word of a typed literal, or undefined when text is not a value of that type. 0x and 8 hex digits give bits.
export function literalWord(text: string, type = 'float') {
	const value = text.trim();
	if (/^0x[0-9a-f]{1,8}$/i.test(value)) return parseInt(value, 16) >>> 0;
	if (value === '' || !Number.isFinite(Number(value))) return undefined;
	const number = Number(value);
	if (type === 'int' || type === 'uint') return Number.isInteger(number) ? number >>> 0 : undefined;
	if (type !== 'float') return undefined;
	return new Uint32Array(new Float32Array([number]).buffer)[0];
}

// A literal lane as its value, other sources unchanged.
export function sourceText(source: string, nodes: Record<string, ShaderNode>, type?: string) {
	const { node, lane } = splitSource(source);
	const literal = nodes[node];
	if (literal?.kind !== 'literal') return source;
	return literalText(literal.values![literal.lanes.indexOf(lane)], type);
}

export function shaderLabel(name: string) {
	const text = name.split(/[\\/]/).pop() || name;
	return operationLabel(text.replace(/_/g, ' ').trim())
		.replace(/^TEXCOORD(\d+)$/i, 'Vertex data $1')
		.replace(/^SV Position0$/i, 'Screen position')
		.replace(/^SV Target(\d+)$/i, 'Surface output $1')
		.replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2')
		.replace('Scatch Amount', 'Scratch Amount')
		.replace('Diffuse Brighness', 'Diffuse Brightness')
		.replace(/^./, (letter) => letter.toUpperCase());
}

export function shaderNodeTitle(node: ShaderNode, names: Record<string, string> = {}) {
	if (node.kind === 'input' || node.kind === 'constant') {
		const name = names[node.register || ''];
		if (name) return shaderLabel(name);
		return node.kind === 'input' ? 'Shader input' : 'Unnamed parameter';
	}
	if (node.kind === 'resource') {
		const texture = node.arguments.find((arg) => arg.pin === 'texture');
		const name = texture?.register && names[texture.register];
		if (name) return shaderLabel(name);
	}
	if (node.kind === 'region') return regionTitles[node.reason || ''] || 'Read-only region';
	if (node.kind === 'indirect') return 'Indirect read';
	if (node.kind === 'undefined') return 'Undefined';
	if (kindTitles[node.kind]) return kindTitles[node.kind];
	return node.op ? operationLabel(node.op) : node.opcode || node.kind;
}

const categories: Record<string, string> = {
	input: 'input',
	constant: 'parameter',
	resource: 'texture',
	operation: 'operation'
};

// The texture a sample reads when its binding names a texture asset. A material parameter, such as Diffuse, has no path.
function texturePath(node: ShaderNode, names: Record<string, string>) {
	const register = node.arguments.find((arg) => arg.pin === 'texture')?.register;
	const name = register ? names[register] : '';
	return name && name.includes('/') && !name.includes(' - ') ? name : undefined;
}

function shaderBadge(node: ShaderNode, marks: GraphMarks) {
	if (marks.edited.has(node.id)) return 'Edited';
	if (node.kind === 'undefined') return 'Undefined';
	if (isReadOnly(node)) return 'Read-only';
	if (node.kind === 'discard') return 'Side effect';
	return undefined;
}

const pin = (key: string, label: string, type = ''): GraphPin => ({ key, label, type });

// What the graph shows beyond binding names. lanes names node lanes by source, such as "U" for v6:x of a texture
// coordinate. engine holds the constant registers the engine sets, such as the camera position, which a material does not.
export interface ShaderDisplay {
	lanes: Record<string, string>;
	engine: Set<string>;
	// The value of each parameter lane, such as cb1[2]:x, that the material or the shader's defaults give.
	values: Record<string, number>;
}

function toSrgb(c: number) {
	c = Math.max(0, Math.min(1, c));
	return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
}

// Material colours are linear, as the material editor's colour picker reads them.
function cssColor(values: number[]) {
	return 'rgb(' + values.map((c) => Math.round(toSrgb(c) * 255)).join(', ') + ')';
}

export const channelLetters = ['R', 'G', 'B', 'A'];

export function pinLabel(pin: string) {
	if (pin === 'coordinate') return 'UV';
	return pin.charAt(0).toUpperCase() + pin.slice(1);
}

// A sample's lane by the texture channel it reads, other lanes by their display name.
function laneLabel(node: ShaderNode, lane: string, display: ShaderDisplay) {
	if (node.kind === 'resource' && node.channels)
		return channelLetters[node.channels[node.lanes.indexOf(lane)]] ?? lane;
	return display.lanes[node.id + ':' + lane] || lane;
}

// Lays nodes out in columns by their longest path to a sink, sinks on the right. Rows follow the given order.
// bodies gives the height of a node's body content, such as a texture preview, by node id.
export function arrange(
	nodes: GraphNode[],
	edges: GraphEdge[],
	order: Record<string, number>,
	bodies: Record<string, number> = {}
) {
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
			const pins = 20 * Math.max(node.inputs.length, node.outputs.length, 1);
			y += 34 + Math.max(pins, bodies[node.id] || 0) + ROW_GAP;
		}
	});
}

// Nodes with a pending edit, and nodes that generate_surface can change.
export interface GraphMarks {
	edited: Set<string>;
	editable: Set<string>;
}

// The groups shown collapsed, by id, and the collapsed group that holds each node. An expanded group shows its members
// and the groups inside it.
export function collapsedGroups(graph: RecoveredGraph, expanded: string[]) {
	const owner: Record<string, string> = {};
	const groups: Record<string, ShaderGroup> = {};
	for (const group of graph.groups) {
		if (expanded.includes(group.id) || group.members.some((id) => owner[id])) continue;
		groups[group.id] = group;
		for (const id of group.members) owner[id] = group.id;
	}
	return { owner, groups };
}

// A Math group for each tree of operations whose results only the next operation of the tree reads, so that a chain
// of math between textures, parameters and outputs shows as one node. A tree holds Rime's groups whole, so expanding a
// Math group shows them collapsed.
export function mathGroups(graph: RecoveredGraph): ShaderGroup[] {
	const byId: Record<string, ShaderNode> = {};
	for (const node of graph.nodes) byId[node.id] = node;

	const unitOf: Record<string, string> = {};
	const members: Record<string, string[]> = {};
	for (const group of graph.groups) {
		if (group.members.some((id) => unitOf[id])) continue;
		for (const id of group.members) unitOf[id] = group.id;
		members[group.id] = group.members;
	}
	for (const node of graph.nodes) {
		if (node.kind !== 'operation' || unitOf[node.id]) continue;
		unitOf[node.id] = node.id;
		members[node.id] = [node.id];
	}

	// The units that read each unit. Program outputs and side effects count as readers outside any tree.
	const readers: Record<string, Set<string>> = {};
	for (const unit of Object.keys(members)) readers[unit] = new Set();
	for (const node of graph.nodes) {
		const reader = unitOf[node.id] || node.id;
		for (const a of node.arguments) {
			for (const source of a.sources) {
				const unit = unitOf[nodeOf(source)];
				if (unit && unit !== reader) readers[unit].add(reader);
			}
		}
	}
	for (const output of graph.outputs) readers[unitOf[nodeOf(output.source)]]?.add('output');
	for (const id of graph.sideEffects) readers[unitOf[id]]?.add('output');

	const parent: Record<string, string> = {};
	for (const [unit, units] of Object.entries(readers)) {
		const [reader] = Array.from(units);
		if (units.size === 1 && members[reader]) parent[unit] = reader;
	}
	// A collapsed group can feed a node that feeds the group again. The loop roots its tree at one of them.
	for (const unit of Object.keys(parent)) {
		const seen = new Set<string>();
		let at = unit;
		while (parent[at] && !seen.has(at)) {
			seen.add(at);
			at = parent[at];
		}
		if (seen.has(at)) delete parent[at];
	}

	const trees: Record<string, string[]> = {};
	for (const unit of Object.keys(members)) {
		let root = unit;
		while (parent[root]) root = parent[root];
		(trees[root] = trees[root] || []).push(unit);
	}

	const result: ShaderGroup[] = [];
	for (const [root, units] of Object.entries(trees)) {
		if (units.length < 2) continue;
		const ids = new Set(units.flatMap((unit) => members[unit]));
		const external: Record<string, string[]> = {};
		const used = new Set(graph.outputs.map((o) => nodeOf(o.source)));
		for (const node of graph.nodes) {
			for (const a of node.arguments) {
				for (const source of a.sources) {
					const from = byId[nodeOf(source)];
					if (!ids.has(node.id)) {
						used.add(from.id);
						continue;
					}
					if (ids.has(from.id) || from.kind === 'literal') continue;
					const sources = (external[from.id] = external[from.id] || []);
					if (!sources.includes(source)) sources.push(source);
				}
			}
		}
		const output = graph.groups.find((group) => group.id === root)?.output || root;
		const ordered = graph.nodes.filter((node) => ids.has(node.id)).map((node) => node.id);
		result.push({
			id: 'view:Math:' + output,
			kind: 'math',
			op: 'Math',
			members: ordered,
			inputs: Object.values(external).map((sources, i) => ({
				pin: String.fromCharCode(65 + (i % 26)) + (i < 26 ? '' : Math.floor(i / 26)),
				operand: 0,
				sources,
				negate: false,
				absolute: false
			})),
			output,
			shared: ordered.filter((id) => id !== output && used.has(id))
		});
	}
	return result;
}

// The graph with pending edits applied to its nodes. A group of Rime with an edited member no longer describes its
// operations and is left out.
export function editedGraph(graph: RecoveredGraph, edits: ShaderEdit[]): RecoveredGraph {
	if (!edits.length) return graph;
	const byNode: Record<string, ShaderEdit[]> = {};
	for (const edit of edits) (byNode[edit.node] = byNode[edit.node] || []).push(edit);
	const nodes = graph.nodes.map((node) => {
		let edited = node;
		for (const edit of byNode[node.id] || []) {
			const fields: Partial<ShaderEdit> = { ...edit };
			delete fields.node;
			delete fields.pin;
			if (!edit.pin) edited = { ...edited, ...fields };
			if (edit.opcode) edited.op = opcodeLabel(edit.opcode);
			else {
				const args = edited.arguments.map((a) => (a.pin === edit.pin ? { ...a, ...fields } : a));
				edited = { ...edited, arguments: args };
			}
		}
		return edited;
	});
	return { ...graph, nodes, groups: graph.groups.filter((g) => !g.members.some((id) => byNode[id])) };
}

// The graph of one recovered pixel program. Groups not in expanded start collapsed. With focus set to an output register
// or "discard", only the nodes behind it are shown. names labels registers, such as cb1[0] with its binding name.
export function shaderGraph(
	graph: RecoveredGraph,
	expanded: string[],
	focus: string,
	names: Record<string, string>,
	lanes = '',
	marks: GraphMarks = { edited: new Set(), editable: new Set() },
	display: ShaderDisplay = { lanes: {}, engine: new Set(), values: {} }
): ProjectedGraph {
	const byId: Record<string, ShaderNode> = {};
	for (const node of graph.nodes) byId[node.id] = node;

	const { owner, groups } = collapsedGroups(graph, expanded);

	const outputs = graph.outputs.filter(
		(output) => !focus || (output.register === focus && (!lanes || lanes.includes(output.lane)))
	);
	const sinks = focus === 'discard' ? graph.sideEffects : focus ? [] : graph.sideEffects;
	let visible: Set<string>;
	if (focus) {
		visible = new Set();
		const stack = [...outputs.map((output) => nodeOf(output.source)), ...sinks];
		while (stack.length) {
			const id = stack.pop()!;
			if (visible.has(id) || !byId[id]) continue;
			visible.add(id);
			for (const argument of byId[id].arguments) {
				for (const source of argument.sources) stack.push(nodeOf(source));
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
	const textures: Record<string, string> = {};
	const swatches: Record<string, string> = {};
	const bodies: Record<string, number> = {};
	const order: Record<string, number> = {};
	const ids = new Set<string>();

	// Literals belong to one instruction operand, so their values label the input pin instead of a node of their own.
	// Long labels are cut to keep the node inside its column. Details show the full values.
	const isLiteral = (source: string) => byId[nodeOf(source)]?.kind === 'literal';
	const inputPin = (key: string, sources: string[], type?: string) => {
		const values = sources.filter(isLiteral).map((source) => sourceText(source, byId, type));
		const label = values.length ? pinLabel(key) + ' = ' + values.join(', ') : pinLabel(key);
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
				outputs: byId[g.output].lanes.map((lane) =>
					pin(g.output + ':' + lane, laneLabel(byId[g.output], lane, display), byId[g.output].type)
				),
				badge: g.members.some((id) => marks.edited.has(id)) ? 'Edited' : 'Group',
				category: 'operation',
				keywords:
					g.kind +
					' group ' +
					g.members.join(' ') +
					(g.members.some((id) => marks.editable.has(id)) ? ' editable' : '')
			});
			notes[g.id] = g.members.length + (g.members.length === 1 ? ' operation' : ' operations');
			order[g.id] = byId[g.output].instruction ?? 0;
			for (const argument of g.inputs) link(argument.sources, g.id, argument.pin);
			continue;
		}
		ids.add(node.id);
		const label = names[node.register || ''];
		const texture = node.kind === 'resource' ? texturePath(node, names) : undefined;
		if (texture) {
			textures[node.id] = texture;
			bodies[node.id] = THUMBNAIL;
		}
		nodes.push({
			id: node.id,
			title: shaderNodeTitle(node, names),
			x: 0,
			y: 0,
			inputs: node.arguments
				.filter((arg) => arg.sources.length || !['texture', 'sampler'].includes(arg.pin))
				.map((argument) => inputPin(argument.pin, argument.sources, node.type)),
			outputs: node.lanes.map((lane) => pin(lane, laneLabel(node, lane, display), node.type)),
			badge: shaderBadge(node, marks),
			category: display.engine.has(node.register || '') ? 'input' : categories[node.kind],
			keywords: [
				node.id,
				node.kind,
				node.opcode,
				node.op,
				node.register,
				label,
				marks.editable.has(node.id) && 'editable'
			]
				.filter(Boolean)
				.join(' ')
		});
		if (node.kind === 'resource' && !texture) notes[node.id] = operationLabel(node.op || 'Texture sample');
		// A parameter fills only the lanes its binding covers, such as x, y and z of a colour.
		const values = (node.kind === 'constant' ? node.lanes : [])
			.map((lane) => display.values[node.register + ':' + lane])
			.filter((value) => value !== undefined);
		if (values.length) {
			if (values.length >= 3 && /colou?r|tint/i.test(label || '')) {
				swatches[node.id] = cssColor(values.slice(0, 3));
				bodies[node.id] = SWATCH;
			} else notes[node.id] = values.map((value) => Number(value.toFixed(3))).join(', ');
		}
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
			title: shaderLabel(names[register] || 'Shader output'),
			x: 0,
			y: 0,
			inputs: lanes.map((output) => inputPin(output.lane, [output.source])),
			outputs: [],
			badge: readOnly ? 'Read-only input' : 'Output',
			category: 'output',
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
				if (used.has(key))
					node.outputs.push(pin(key, shaderNodeTitle(byId[id], names) + ' ' + lane, byId[id].type));
			}
		}
	}

	const attached = new Set(edges.map((edge) => edge.from + ':' + edge.output));
	for (const node of nodes) {
		const original = byId[node.id];
		if (original?.kind === 'constant' || original?.kind === 'input') {
			node.outputs = node.outputs.filter((output) => attached.has(node.id + ':' + output.key));
		}
	}
	arrange(nodes, edges, order, bodies);
	return { nodes, edges, notes, textures, swatches };
}

export function animationTitle(node: AnimationNode) {
	return (node.name || node.type) + ' - ' + node.key.slice(0, 8);
}

// The text a record search matches.
export function recordText(id: string, node: AnimationNode) {
	return [id, node.key, node.type, node.name, node.package].join(' ');
}

// A package that only shares a mounted bundle with the subject. Its records are not listed.
export function isBundlePackage(reference: AnimationReference) {
	return reference.kind === 'bundlePackage';
}

// The subject graph's node of an instance that holds references.
export function instanceNode(instance: string) {
	return 'instance:' + instance;
}

// An animation graph with the report data behind its nodes, by node id. links holds the reference or user link of the
// open record behind each node of a record the report does not list. references holds the subject's references that
// each node holds or that lead to it.
export interface AnimationGraph extends ProjectedGraph {
	links: Record<string, AnimationLink>;
	references: Record<string, AnimationReference[]>;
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
export function animationGraph(nodesById: Record<string, AnimationNode>, focus: string): AnimationGraph {
	const center = nodesById[focus];
	const nodes: Record<string, GraphNode> = {};
	const edges: GraphEdge[] = [];
	const notes: Record<string, string> = {};
	const links: Record<string, AnimationLink> = {};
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
				keywords: recordText(id, node)
			};
		});
	const missing = (id: string, link: AnimationLink, column: number) =>
		add(id, column, () => {
			links[id] = link;
			notes[id] = link.resolution.reason || link.expects || '';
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
	return { nodes: list.sort((a, b) => order[a.id] - order[b.id]), edges, notes, links, references: {} };
}

// The subject's references, except packages that only share its bundle, with their targets on the right.
export function subjectGraph(
	references: AnimationReference[],
	nodesById: Record<string, AnimationNode>
): AnimationGraph {
	const nodes: Record<string, GraphNode> = {};
	const edges: GraphEdge[] = [];
	const notes: Record<string, string> = {};
	const held: Record<string, AnimationReference[]> = {};
	const left: string[] = [];
	const right: string[] = [];
	const hold = (id: string, reference: AnimationReference) => (held[id] = held[id] || []).push(reference);

	references.forEach((reference, i) => {
		if (isBundlePackage(reference)) return;
		const owner = instanceNode(reference.instance);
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
		hold(owner, reference);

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
			hold(target, reference);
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
	return { nodes: [...left, ...right].map((id) => nodes[id]), edges, notes, links: {}, references: held };
}
