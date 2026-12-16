export interface NodePosition {
	id: string;
	x: number;
	y: number;
}

export type Operation = 'Color' | 'Scalar' | 'Multiply' | 'Add' | 'Custom' | 'Material';

export interface MaterialNode extends NodePosition {
	type: Operation;
	value?: number[];
	code?: string;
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

export interface MaterialGraph {
	nodes: MaterialNode[];
	links: { from: string; to: string; input: string }[];
}

export interface AnimationGraph {
	states: ClipState[];
	transitions: Transition[];
	initial: string;
}

export function createMaterialGraph(value: number[]): MaterialGraph {
	return {
		nodes: [
			{ id: 'color', type: 'Color', x: 24, y: 22, value: value.slice() },
			{ id: 'output', type: 'Material', x: 344, y: 22 }
		],
		links: [{ from: 'color', to: 'output', input: 'Base color' }]
	};
}

export const ports: Record<Operation, string[]> = {
	Color: [],
	Scalar: [],
	Multiply: ['A', 'B'],
	Add: ['A', 'B'],
	Custom: ['Color'],
	Material: ['Base color']
};

export function connectNodes(graph: MaterialGraph, from: string, to: string, input: string) {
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
	const source = graph.nodes.find((n) => n.id === from);
	if (source?.type === 'Scalar' && input !== 'A' && input !== 'B') {
		return 'Connect a scalar through Multiply or Add to produce a color.';
	}
	graph.links = graph.links.filter((l) => l.to !== to || l.input !== input);
	graph.links.push({ from, to, input });
	return '';
}

interface Value {
	name: string;
	color?: number[];
}

export function compileMaterial(graph: MaterialGraph) {
	const values = new Map<string, Value | undefined>();
	const functions: string[] = [];
	const body: string[] = [];

	function resolve(id: string): Value | undefined {
		if (values.has(id)) return values.get(id);
		const node = graph.nodes.find((n) => n.id === id);
		if (!node) return;
		values.set(id, undefined);
		const get = (input: string) => {
			const link = graph.links.find((l) => l.to === id && l.input === input);
			return link && resolve(link.from);
		};

		if (node.type === 'Material') return get('Base color');
		const name = 'v' + values.size;
		let expression: string;
		let color: number[] | undefined;
		if (node.value) {
			color = node.type === 'Scalar' ? new Array<number>(4).fill(node.value[0]) : node.value;
			expression = 'float4(' + color.map((channel) => Number(channel.toPrecision(8))).join(', ') + ')';
		} else if (node.type === 'Custom') {
			const input = get('Color');
			if (!input || !node.code?.trim()) return;
			functions.push(
				'float4 custom_' +
					name +
					'(float4 Color, float2 UV) {\n' +
					node.code
						.split('\n')
						.map((line) => '    ' + line)
						.join('\n') +
					'\n}'
			);
			expression = 'custom_' + name + '(' + input.name + ', UV)';
		} else {
			const a = get('A');
			const b = get('B');
			if (!a || !b) return;
			const add = node.type === 'Add';
			expression = a.name + (add ? ' + ' : ' * ') + b.name;
			const right = b.color;
			if (right) color = a.color?.map((left, i) => (add ? left + right[i] : left * right[i]));
		}

		body.push('    float4 ' + name + ' = ' + expression + ';');
		const result = { name, color };
		values.set(id, result);
		return result;
	}

	const output = resolve('output');
	if (!output) return;
	body.push('    return ' + output.name + ';');
	functions.push('float4 MaterialColor(float2 UV) {\n' + body.join('\n') + '\n}');
	return { source: functions.join('\n\n'), color: output.color };
}
