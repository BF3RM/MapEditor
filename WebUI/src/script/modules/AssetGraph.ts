// Written by RimeREPL's list_material_nodes from MaterialExpressionSource. Regenerate it instead of editing it, as
// docs/workspace/materials.md describes under Palette.
import palette from './MaterialPalette.json';

export interface NodePosition {
	id: string;
	x: number;
	y: number;
}

export interface ClipState extends NodePosition {
	name: string;
	clip: string;
}

export interface Transition {
	from: string;
	to: string;
	input: string;
	op: '>' | '<';
	value: number;
	blend: number;
}

export interface AnimationGraph {
	states: ClipState[];
	transitions: Transition[];
	initial: string;
}

export interface PalettePin {
	key: string;
	type: string;
	default: string | null;
}

export interface PaletteOperation {
	op: string;
	category: string;
	fields: string[];
	inputs: PalettePin[];
	outputs: PalettePin[];
}

// A node in Rime's material expression schema. Fields the palette does not know are kept as they are.
export interface ExpressionNode {
	id: string;
	op: string;
	value?: number[];
	texture?: string;
	code?: string;
	components?: string;
}

export interface ExpressionLink {
	id: string;
	from: string;
	output: string;
	to: string;
	input: string;
}

// nodes, links and output go to Rime unchanged. layout is editor-only and VU never reads it.
export interface MaterialGraph {
	// The PNG that the author opened for the slot instead of the Blender texture. data is a data URL.
	image?: { name: string; data: string };
	nodes: ExpressionNode[];
	links: ExpressionLink[];
	output: string;
	layout: { nodes: Record<string, number[]> };
}

// The form MapEditor saved before typed graphs, with the material source in editor.sources.
export interface LegacyGraph {
	nodes: (NodePosition & { type: string; value?: number[]; code?: string })[];
	links: { from: string; to: string; input: string }[];
}

export const operations: Record<string, PaletteOperation> = {};
for (const operation of palette.operations) operations[operation.op] = operation;

export const unavailable: { op: string; input: string | null; reason: string }[] = palette.unavailable;

// Kept for saved graphs only: Vector replaces Color, and MaterialColor holds a source saved before typed graphs.
// Surface is the one mandatory output.
const hidden = ['Color', 'MaterialColor', 'Surface'];

const aliases: Record<string, string> = {
	Scalar: 'float number constant',
	Vector: 'color tint constant rgb float3',
	Multiply: 'times product mul tint',
	Add: 'sum plus',
	Subtract: 'minus difference',
	Lerp: 'mix blend interpolate mask',
	OneMinus: 'invert 1-x',
	Saturate: 'clamp 0 1',
	Swizzle: 'channel component mask',
	Split: 'channel break components',
	Append: 'combine make vector',
	Sample: 'texture image diffuse',
	TextureCoordinate: 'uv texcoord',
	ScaleOffset: 'tiling uv',
	Custom: 'hlsl code'
};

const widths: Record<string, number> = { float: 1, float2: 2, float3: 3, float4: 4 };

export function isTyped(graph: MaterialGraph | LegacyGraph): graph is MaterialGraph {
	return typeof (graph as MaterialGraph).output === 'string';
}

export function operationLabel(op: string) {
	return op.replace(/([a-z])([A-Z])/g, '$1 $2');
}

export function pinLabel(key: string) {
	if (key === 'uv' || /^[rgba]{1,4}$/.test(key)) return key.toUpperCase();
	return key[0].toUpperCase() + key.slice(1);
}

// What the add menu offers, in palette order.
export function creatableOperations() {
	return palette.operations
		.filter((operation) => !hidden.includes(operation.op))
		.map((operation) => ({ ...operation, keywords: aliases[operation.op] || '' }));
}

export function isSupported(node: ExpressionNode) {
	const operation = operations[node.op];
	if (!operation) return false;
	const fields = ['id', 'op', ...operation.fields];
	return Object.keys(node).every((field) => fields.includes(field));
}

// The palette pins, plus any pin a saved link uses that the palette does not have, so its wire stays visible.
export function nodePins(graph: MaterialGraph, node: ExpressionNode) {
	const operation = operations[node.op];
	const inputs: PalettePin[] = operation ? operation.inputs.slice() : [];
	const outputs: PalettePin[] = operation ? operation.outputs.slice() : [];
	for (const link of graph.links) {
		if (link.to === node.id && !inputs.some((pin) => pin.key === link.input))
			inputs.push({ key: link.input, type: 'unknown', default: null });
		if (link.from === node.id && !outputs.some((pin) => pin.key === link.output))
			outputs.push({ key: link.output, type: 'unknown', default: null });
	}
	return { inputs, outputs };
}

// The type shown on a pin. floatN, floatA, floatB and floatK all take their width from the connected values.
export function displayType(type: string) {
	return widths[type] || type === 'unknown' ? type : 'floatN';
}

// The width of an output when it is fixed by its type or by the node's own value, otherwise undefined.
function outputWidth(node: ExpressionNode, pin: PalettePin) {
	if (widths[pin.type]) return widths[pin.type];
	if (node.value && (node.op === 'Vector' || node.op === 'Scalar')) return node.value.length;
}

// Width checks the editor can make before Rime compiles: a float broadcasts, and Surface's diffuse takes a float4's rgb.
function widthProblem(width: number | undefined, input: PalettePin, op: string) {
	const expected = widths[input.type];
	if (!width || !expected || width === 1 || width === expected) return '';
	if (op === 'Surface' && input.key === 'diffuse' && width === 4) return '';
	const takes = pinLabel(input.key) + ' takes a ' + input.type + '.';
	return expected === 1 ? takes : takes + ' Connect a ' + input.type + ' or a float.';
}

export function connectionProblem(
	graph: MaterialGraph,
	from: string,
	output: string,
	to: string,
	input: string
): string {
	const source = graph.nodes.find((node) => node.id === from);
	const target = graph.nodes.find((node) => node.id === to);
	if (!source || !target) return 'Both nodes must exist.';
	for (const node of [source, target]) {
		if (!operations[node.op]) return operationLabel(node.op) + " isn't supported here. Its saved links are kept.";
	}

	const pending = [to];
	const seen = new Set<string>();
	while (pending.length) {
		const id = pending.pop()!;
		if (id === from) return 'This link would create a cycle.';
		if (seen.has(id)) continue;
		seen.add(id);
		for (const link of graph.links) {
			if (link.from === id) pending.push(link.to);
		}
	}

	const outputPin = operations[source.op].outputs.find((pin) => pin.key === output);
	const inputPin = operations[target.op].inputs.find((pin) => pin.key === input);
	if (!outputPin || !inputPin) return 'Connect pins that ' + operationLabel(target.op) + ' has.';
	return widthProblem(outputWidth(source, outputPin), inputPin, target.op);
}

// The first input of an operation that accepts this output, for creating a node from a dragged output pin.
export function compatibleInput(operation: PaletteOperation, source: ExpressionNode, output: string) {
	const pin = operations[source.op]?.outputs.find((p) => p.key === output);
	const width = pin && outputWidth(source, pin);
	return operation.inputs.find((input) => !widthProblem(width, input, operation.op));
}

// The first output of an operation that fits this input, for creating a node from a dragged input pin.
export function compatibleOutput(operation: PaletteOperation, target: ExpressionNode, input: string) {
	const pin = operations[target.op]?.inputs.find((p) => p.key === input);
	if (!pin) return;
	const node = createNode(operation.op, '');
	return operation.outputs.find((output) => !widthProblem(outputWidth(node, output), pin, target.op));
}

export function newLinkId(graph: MaterialGraph) {
	let n = graph.links.length + 1;
	while (graph.links.some((link) => link.id === 'l' + n)) n++;
	return 'l' + n;
}

// Replaces the link into the input, as a single input takes one link.
export function connectNodes(graph: MaterialGraph, from: string, output: string, to: string, input: string) {
	const problem = connectionProblem(graph, from, output, to, input);
	if (problem) return problem;
	const id = newLinkId(graph);
	graph.links = graph.links.filter((link) => link.to !== to || link.input !== input);
	graph.links.push({ id, from, output, to, input });
	return '';
}

export function createNode(op: string, id: string): ExpressionNode {
	const node: ExpressionNode = { id, op };
	const fields = operations[op]?.fields || [];
	if (op === 'Scalar') node.value = [1];
	if (op === 'Vector') node.value = [1, 1, 1];
	if (op === 'Color') node.value = [1, 1, 1, 1];
	if (fields.includes('texture')) node.texture = 'Diffuse';
	if (fields.includes('components')) node.components = 'x';
	if (op === 'Custom') node.code = 'return Color;';
	if (op === 'MaterialColor') node.code = 'return float4(1, 1, 1, 1);';
	return node;
}

// A new slot graph: the Blender texture times the slot color, or the slot color alone.
export function createMaterialGraph(color: number[], textured: boolean): MaterialGraph {
	const tint = { ...createNode('Vector', 'tint'), value: color.slice(0, 3) };
	const surface = createNode('Surface', 'surface');
	if (!textured) {
		return {
			nodes: [tint, surface],
			links: [{ id: 'l1', from: 'tint', output: 'value', to: 'surface', input: 'diffuse' }],
			output: 'surface',
			layout: { nodes: { tint: [24, 22], surface: [344, 22] } }
		};
	}
	return {
		nodes: [createNode('Sample', 'texture'), tint, createNode('Multiply', 'tint_multiply'), surface],
		links: [
			{ id: 'l1', from: 'texture', output: 'rgb', to: 'tint_multiply', input: 'a' },
			{ id: 'l2', from: 'tint', output: 'value', to: 'tint_multiply', input: 'b' },
			{ id: 'l3', from: 'tint_multiply', output: 'value', to: 'surface', input: 'diffuse' }
		],
		output: 'surface',
		layout: { nodes: { texture: [24, 22], tint: [24, 210], tint_multiply: [264, 110], surface: [504, 110] } }
	};
}

// The tint of a graph that is still as createMaterialGraph makes it without a texture.
export function untexturedTint({ nodes, links }: MaterialGraph) {
	const [tint, surface] = nodes;
	const isNew =
		nodes.length === 2 &&
		links.length === 1 &&
		links[0].from === 'tint' &&
		links[0].to === surface.id &&
		links[0].input === 'diffuse';
	return isNew ? tint.value : undefined;
}

const legacyInputs: Record<string, string> = { 'Base color': 'diffuse', A: 'a', B: 'b', Color: 'color' };

// The typed graph that builds what VU builds for a legacy slot: the saved graph, or the saved source when it has no
// graph, multiplied once by the Blender texture as VU did implicitly. Positions move to the layout.
export function fromLegacy(legacy: LegacyGraph | undefined, source: string | undefined, textured: boolean) {
	const graph: MaterialGraph = { nodes: [], links: [], output: 'output', layout: { nodes: {} } };
	if (legacy) {
		for (const old of legacy.nodes) {
			const node: ExpressionNode = { id: old.id, op: old.type === 'Material' ? 'Surface' : old.type };
			if (old.value) node.value = old.value.slice();
			if (old.code !== undefined) node.code = old.code;
			graph.nodes.push(node);
			graph.layout.nodes[old.id] = [old.x, old.y];
		}
		for (const old of legacy.links) {
			const input = legacyInputs[old.input] || old.input;
			if (graph.links.some((link) => link.to === old.to && link.input === input)) continue;
			graph.links.push({ id: newLinkId(graph), from: old.from, output: 'value', to: old.to, input });
		}
	} else {
		graph.nodes.push({ id: 'source', op: 'MaterialColor', code: source || '' }, { id: 'output', op: 'Surface' });
		graph.links.push({ id: 'l1', from: 'source', output: 'value', to: 'output', input: 'diffuse' });
		graph.layout.nodes = { source: [24, 22], output: [344, 22] };
	}
	if (!graph.nodes.some((node) => node.id === 'output')) graph.nodes.push(createNode('Surface', 'output'));
	if (!graph.layout.nodes.output) graph.layout.nodes.output = [344, 22];

	if (textured) {
		// Below the saved nodes, so the added nodes cover none of them.
		const x = graph.layout.nodes.output[0];
		const y = Math.max(...Object.values(graph.layout.nodes).map((position) => position[1])) + 140;
		const result = graph.links.find((link) => link.to === 'output' && link.input === 'diffuse');
		graph.nodes.push(createNode('Sample', 'blender_texture'), createNode('Multiply', 'blender_multiply'));
		graph.layout.nodes.blender_texture = [x - 240, y];
		graph.layout.nodes.blender_multiply = [x, y];
		graph.links.push({
			id: newLinkId(graph),
			from: 'blender_texture',
			output: 'rgba',
			to: 'blender_multiply',
			input: 'a'
		});
		if (result) {
			result.to = 'blender_multiply';
			result.input = 'b';
		}
		graph.links.push({
			id: newLinkId(graph),
			from: 'blender_multiply',
			output: 'value',
			to: 'output',
			input: 'diffuse'
		});
	}
	return graph;
}
