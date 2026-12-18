export type PinDirection = 'in' | 'out';

export interface GraphPin {
	key: string;
	label: string;
	type: string;
}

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
}

export interface GraphEdge {
	id: string;
	from: string;
	output: string;
	to: string;
	input: string;
	label?: string;
	live?: boolean;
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
	// Why the action cannot be used here. The menu shows it with this reason and does not create it.
	disabled?: string;
}

export interface GraphView {
	panX: number;
	panY: number;
	zoom: number;
}

export type GraphEdit =
	| { kind: 'move'; positions: { id: string; x: number; y: number }[] }
	| { kind: 'connect'; from: string; output: string; to: string; input: string }
	| { kind: 'reconnect'; edge: string; from: string; output: string; to: string; input: string }
	| { kind: 'disconnect'; edges: string[] }
	| { kind: 'delete'; nodes: string[]; edges: string[] }
	| { kind: 'create'; action: string; x: number; y: number; pin?: PinRef }
	| { kind: 'copy' | 'cut' | 'duplicate'; nodes: string[] }
	| { kind: 'paste'; x: number; y: number };

export function isLayoutEdit(edit: GraphEdit) {
	return edit.kind === 'move' || edit.kind === 'copy';
}
