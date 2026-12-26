export type PinDirection = 'in' | 'out';

const pinColors: Record<string, string> = {
	float: '#8fd18f',
	float2: '#a59cf5',
	float3: '#a59cf5',
	floatN: '#a59cf5',
	float4: '#e2c35b',
	bool: '#e07a7a',
	state: '#65b5ed',
	event: '#ffffff',
	reference: '#80b9df',
	property: '#57d953',
	link: '#58b6eb'
};

export const pinColor = (type: string) => pinColors[type] || '#8a9096';

export interface GraphPin {
	key: string;
	label: string;
	type: string;
	// Hover text, one line per '\n'.
	hint?: string;
	// Leaves a gap above the pin, between groups of pins.
	startsGroup?: boolean;
}

// A node one line high with a single pin. An input or output is a pin of the graph's own interface. A tag stands for
// an object outside this graph.
export type GraphNodeShape = 'input' | 'output' | 'tag';

export interface GraphNode {
	id: string;
	title: string;
	x: number;
	y: number;
	inputs: GraphPin[];
	outputs: GraphPin[];
	badge?: string;
	live?: boolean;
	// Extra text that Find matches, such as a state's clip name.
	keywords?: string;
	shape?: GraphNodeShape;
	// Smaller text under the title, such as the instance's own name.
	subtitle?: string;
	// Lines in the head under the title, such as a few effective field values.
	values?: string[];
	// What each value does, shown on hover over its line instead of the node's hover text. Empty where a value has none.
	valueHelp?: string[];
	// Shown in the head as the letters C and S.
	realm?: 'Client' | 'Server' | 'Both';
	realmHelp?: string;
	// Input pin on the head, for wires that end at the object itself.
	headPin?: GraphPin;
	// Hover text on the node, one line per '\n', after the title, realm and values.
	hint?: string;
	// Colours the head by what the node is: texture, input, parameter, operation, output, prefab or object.
	category?: string;
}

// The pin on the head comes first.
export function inputPins(node: GraphNode) {
	return node.headPin ? [node.headPin, ...node.inputs] : node.inputs;
}

// Whether the head holds more than a title.
export function isSchematic(node: GraphNode) {
	return !!(node.subtitle || node.values || node.realm || node.headPin);
}

export interface GraphEdge {
	id: string;
	from: string;
	output: string;
	to: string;
	input: string;
	// A labelled wire is drawn as a state transition between node bounds instead of between pins.
	label?: string;
	live?: boolean;
	// Position in the owner's array. Wires that leave the same output pin show their rank by this order.
	order?: number;
	// Hover text, one line per '\n'.
	hint?: string;
}

export interface PinRef {
	node: string;
	pin: string;
	direction: PinDirection;
}

export interface GraphAction {
	key: string;
	label: string;
	category: string;
	keywords?: string;
	// The heading above the first action of a group.
	group?: string;
	// What the author has to know before.
	note?: string;
	// Why the action cannot be used here. The menu shows it with this reason and does not create it.
	disabled?: string;
}

export interface GraphView {
	panX: number;
	panY: number;
	zoom: number;
}

// A box around a group of nodes with a title and text.
export interface GraphComment {
	id: string;
	title: string;
	text: string;
	members: string[];
}

export type GraphEdit =
	| { kind: 'move'; positions: { id: string; x: number; y: number }[] }
	| { kind: 'comment'; id: string; comment?: GraphComment }
	| { kind: 'connect'; from: string; output: string; to: string; input: string }
	| { kind: 'reconnect'; edge: string; from: string; output: string; to: string; input: string }
	| { kind: 'disconnect'; edges: string[] }
	| { kind: 'delete'; nodes: string[]; edges: string[] }
	| { kind: 'create'; action: string; x: number; y: number; pin?: PinRef }
	| { kind: 'copy' | 'cut' | 'duplicate'; nodes: string[] }
	| { kind: 'paste'; x: number; y: number };

const namedKeys: Record<number, string> = {
	8: 'backspace',
	9: 'tab',
	13: 'enter',
	27: 'escape',
	33: 'pageup',
	36: 'home',
	37: 'arrowleft',
	38: 'arrowup',
	39: 'arrowright',
	40: 'arrowdown',
	46: 'delete',
	113: 'f2'
};

// Gameface can leave e.key undefined, so keys are identified by their key code.
export function keyName(e: KeyboardEvent) {
	const code = e.keyCode || e.which;
	return namedKeys[code] || String.fromCharCode(code).toLowerCase();
}
