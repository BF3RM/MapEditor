import type { GraphEdge, GraphNode, GraphPin } from '@/script/modules/Graph';
import { isSchematic } from '@/script/modules/Graph';

const headHeight = 24;
const headLine = 15;
// GraphEditor cuts longer lines off.
const maxHeadLine = 260;
// Below the title of a node with head lines, a realm or a head pin.
const schematicHeadBottom = 3;
const pinRow = 20;
const bodyPadding = { top: 5, bottom: 5 };
const pinGroupGap = 10;
const oneLineHeight = 22;

const columnGap = 80;
const maxColumnGap = 200;
const rowGap = 24;
const oneLineRowGap = 10;
const groupGap = 64;
const attachedColumnGap = 48;
const attachedRowGap = 4;
// Height kept free for a wire that passes a column.
const wireRoom = 16;

const sweeps = 12;
const nodeWeight = 2;

// Estimated rendered size of a node. The keys of `inputs` and `outputs` are pin keys, the values the distance of the
// pin's centre from the top of the node.
interface NodeBox {
	width: number;
	height: number;
	inputs: Map<string, number>;
	outputs: Map<string, number>;
}

// An edge between two different nodes, by node index. `fromY` and `toY` are pin offsets as in NodeBox.
interface Link {
	from: number;
	to: number;
	output: string;
	fromY: number;
	toY: number;
}

// The wires of all nodes, by node index. `hosts` maps a one-line node to the node it is attached to. `next` and
// `previous` are the nodes at the other end of a node's wires, without attached nodes.
interface Wires {
	hosts: Map<number, number>;
	linksTo: Link[][];
	linksFrom: Link[][];
	next: Set<number>[];
	previous: Set<number>[];
}

// A one-line node next to the only node it connects to. `y` is its top, relative to the top of that node.
interface Attached {
	node: number;
	y: number;
}

// The end of a wire at another row of a neighbouring column. `ownY` and `otherY` are the distances of the wire from the
// tops of the two rows.
interface Tie {
	row: Row;
	ownY: number;
	otherY: number;
}

// One entry of a column: a node with its attached nodes, or the room for a wire that passes this column.
// `height` includes the gap to the next row.
interface Row {
	node?: number;
	nodeY: number;
	left: Attached[];
	right: Attached[];
	y: number;
	height: number;
	before: Tie[];
	after: Tie[];
}

interface Span {
	left: number;
	right: number;
}

type Side = 'before' | 'after';

function pinOffsets(pins: GraphPin[], top: number) {
	const offsets = new Map<string, number>();
	let y = top;
	for (const pin of pins) {
		if (pin.startsGroup) y += pinGroupGap;
		offsets.set(pin.key, y + pinRow / 2);
		y += pinRow;
	}
	return { offsets, bottom: y };
}

function measure(node: GraphNode): NodeBox {
	const titleWidth = node.title.length * 7.5;

	if (node.shape) {
		const middle = (pins: GraphPin[]) =>
			new Map(pins.map((pin) => [pin.key, oneLineHeight / 2] as [string, number]));
		return {
			width: titleWidth + 40,
			height: oneLineHeight,
			inputs: middle(node.inputs),
			outputs: middle(node.outputs)
		};
	}

	const lines = [...(node.subtitle ? [node.subtitle] : []), ...(node.values || [])];
	const labelWidth = (pins: GraphPin[]) => Math.max(0, ...pins.map((pin) => pin.label.length)) * 7 + 22;
	const badgeWidth = node.badge ? node.badge.length * 6.2 + 16 : 0;

	const headBottom = isSchematic(node) ? schematicHeadBottom : 0;
	const bodyTop = headHeight + lines.length * headLine + headBottom + bodyPadding.top;
	const inputs = pinOffsets(node.inputs, bodyTop);
	const outputs = pinOffsets(node.outputs, bodyTop);
	if (node.headPin) inputs.offsets.set(node.headPin.key, headHeight / 2);

	return {
		width: Math.max(
			150,
			titleWidth + 16 + badgeWidth + (node.realm ? 26 : 0),
			...lines.map((line) => Math.min(maxHeadLine, line.length * 6.2 + 16)),
			labelWidth(node.inputs) + labelWidth(node.outputs) + 12
		),
		height: Math.max(inputs.bottom, outputs.bottom, bodyTop + pinRow) + bodyPadding.bottom,
		inputs: inputs.offsets,
		outputs: outputs.offsets
	};
}

function median(sorted: number[]) {
	return sorted[(sorted.length - 1) >> 1];
}

function sortNumbers(values: number[]) {
	return values.sort((a, b) => a - b);
}

// Weakly connected groups of node indices, each in node order, ordered by their first node.
function connectedGroups(near: Set<number>[]): number[][] {
	const seen = near.map(() => false);
	const groups: number[][] = [];

	near.forEach((_, start) => {
		if (seen[start]) return;

		const members = [start];
		seen[start] = true;
		for (const i of members) {
			for (const j of near[i]) {
				if (seen[j]) continue;
				seen[j] = true;
				members.push(j);
			}
		}
		groups.push(members.sort((a, b) => a - b));
	});

	return groups;
}

// The nodes that one-line nodes are attached to, by one-line node. A one-line node is attached when it has one
// neighbour and shares that neighbour's pin only with other such nodes. Otherwise it would sit in the way of the pin's
// other wires.
function attachedHosts(nodes: GraphNode[], near: Set<number>[], links: Link[]): Map<number, number> {
	const isSingle = (i: number) => !!nodes[i].shape && near[i].size === 1;

	const sharedPins = new Set<string>();
	for (const link of links) {
		if (!isSingle(link.from)) sharedPins.add(link.to + ':in:' + link.toY);
		if (!isSingle(link.to)) sharedPins.add(link.from + ':out:' + link.fromY);
	}

	const hosts = new Map<number, number>();
	for (const link of links) {
		if (isSingle(link.from) && !hosts.has(link.to) && !sharedPins.has(link.to + ':in:' + link.toY)) {
			hosts.set(link.from, link.to);
		} else if (isSingle(link.to) && !hosts.has(link.from) && !sharedPins.has(link.from + ':out:' + link.fromY)) {
			hosts.set(link.to, link.from);
		}
	}
	return hosts;
}

// The nodes that `start` leads to along the wires, itself included.
function reachableFrom(start: number, next: Set<number>[]): Set<number> {
	const reached = new Set([start]);
	for (const i of reached) {
		for (const j of next[i]) reached.add(j);
	}
	return reached;
}

// Numbers the members of a loop breadth first from its entry: the first member with a wire from outside, else the
// first member.
function rankLoop(loop: Set<number>, next: Set<number>[], previous: Set<number>[], rank: Map<number, number>) {
	const members = [...loop].sort((a, b) => a - b);
	const entry = members.find((i) => [...previous[i]].some((j) => !loop.has(j))) ?? members[0];

	const visited = new Set([entry]);
	for (const i of visited) {
		rank.set(i, rank.size);
		for (const j of next[i]) {
			if (loop.has(j)) visited.add(j);
		}
	}
}

// Column of each node, by longest path. Inside a loop only the wires that lead away from its entry count, so the
// members stay close together.
function assignColumns(group: number[], next: Set<number>[], previous: Set<number>[]): Map<number, number> {
	const reached = new Map(group.map((i) => [i, reachableFrom(i, next)] as [number, Set<number>]));
	const inOneLoop = (i: number, j: number) => reached.get(i)!.has(j) && reached.get(j)!.has(i);

	const rank = new Map<number, number>();
	for (const i of group) {
		if (rank.has(i)) continue;
		const loop = new Set([...reached.get(i)!].filter((j) => inOneLoop(i, j)));
		rankLoop(loop, next, previous, rank);
	}

	const isForward = (i: number, j: number) => !inOneLoop(i, j) || rank.get(i)! < rank.get(j)!;
	const forward = new Map(group.map((i) => [i, [...next[i]].filter((j) => isForward(i, j))] as [number, number[]]));

	// Every forward wire leads to a node that reaches fewer nodes or, inside a loop, has a higher rank.
	const order = [...group].sort((a, b) => reached.get(b)!.size - reached.get(a)!.size || rank.get(a)! - rank.get(b)!);
	const column = new Map(group.map((i) => [i, 0] as [number, number]));
	for (const i of order) {
		for (const j of forward.get(i)!) {
			column.set(j, Math.max(column.get(j)!, column.get(i)! + 1));
		}
	}

	// Move nodes with mostly outgoing wires right, next to the first node they feed.
	for (const i of order.reverse()) {
		const targets = forward.get(i)!;
		const sources = [...previous[i]].filter((j) => isForward(j, i));
		if (targets.length > sources.length) {
			column.set(i, Math.min(...targets.map((j) => column.get(j)!)) - 1);
		}
	}

	return column;
}

// Depth first order from the nodes without inputs, so a branch stays together.
function branchOrder(group: number[], next: Set<number>[], previous: Set<number>[]): number[] {
	const order = new Set<number>();
	const visit = (i: number) => {
		if (order.has(i)) return;
		order.add(i);
		next[i].forEach(visit);
	};

	group.filter((i) => !previous[i].size).forEach(visit);
	group.forEach(visit);
	return [...order];
}

// Tops for boxes stacked in the given order without overlap, each as close as possible to its wanted top. Boxes that
// would overlap form a cluster, and the cluster moves to the median of what its boxes want, so that at least one wire
// is straight. A box with a greater weight counts more often.
function stackBoxes(boxes: { wanted: number; height: number; weight: number }[]): number[] {
	const clusters: { top: number; height: number; wanted: number[]; count: number }[] = [];

	for (const { wanted, height, weight } of boxes) {
		let cluster = { top: wanted, height, wanted: Array<number>(weight).fill(wanted), count: 1 };
		while (clusters.length) {
			const above = clusters[clusters.length - 1];
			if (above.top + above.height <= cluster.top) break;

			clusters.pop();
			const merged = sortNumbers(above.wanted.concat(cluster.wanted.map((y) => y - above.height)));
			cluster = {
				top: median(merged),
				height: above.height + cluster.height,
				wanted: merged,
				count: above.count + cluster.count
			};
		}
		clusters.push(cluster);
	}

	const tops: number[] = [];
	for (const cluster of clusters) {
		let y = cluster.top;
		for (let k = 0; k < cluster.count; k++) {
			tops.push(y);
			y += boxes[tops.length - 1].height;
		}
	}
	return tops;
}

// Stacks the one-line nodes on one side of their host in pin order. Pins with wires to other nodes get room between
// them. `links` are the host's wires on this side.
function attachBeside(host: number, side: Side, links: Link[], hosts: Map<number, number>): Attached[] {
	const pinYs = new Map<number, number[]>();
	const wireYs = new Set<number>();
	for (const link of links) {
		const other = side === 'before' ? link.from : link.to;
		const pinY = side === 'before' ? link.toY : link.fromY;
		if (hosts.get(other) === host) {
			pinYs.set(other, [...(pinYs.get(other) || []), pinY]);
		} else {
			wireYs.add(pinY);
		}
	}

	const entries = [
		...[...wireYs].map((pinY) => ({ node: -1, pinY, height: wireRoom })),
		...[...pinYs].map(([node, ys]) => ({
			node,
			pinY: median(sortNumbers(ys)),
			height: oneLineHeight + attachedRowGap
		}))
	].sort((a, b) => a.pinY - b.pinY);

	const tops = stackBoxes(entries.map(({ pinY, height }) => ({ wanted: pinY - height / 2, height, weight: 1 })));
	return entries
		.map((entry, k) => ({ node: entry.node, y: tops[k] + attachedRowGap / 2 }))
		.filter((entry) => entry.node >= 0);
}

function tieTo(from: Row, fromY: number, to: Row, toY: number) {
	from.after.push({ row: to, ownY: fromY, otherY: toY });
	to.before.push({ row: from, ownY: toY, otherY: fromY });
}

// Connects the rows of linked nodes. A wire that skips columns goes through a row of its own in each of them. Wires of
// one output share these rows. A wire that closes a loop is connected as if it ran forward, which keeps room for it.
function connectRows(columns: Row[][], rowOf: Map<number, Row>, column: Map<number, number>, links: Link[]) {
	const passing = new Map<string, Row[]>();

	for (const link of links) {
		const source = { node: link.from, y: rowOf.get(link.from)!.nodeY + link.fromY };
		const target = { node: link.to, y: rowOf.get(link.to)!.nodeY + link.toY };
		const isForward = column.get(link.from)! <= column.get(link.to)!;
		const [left, right] = isForward ? [source, target] : [target, source];

		const start = column.get(left.node)!;
		const length = column.get(right.node)! - start;
		if (!length) continue;

		const key = [link.from, link.output, isForward ? '' : link.to].join('\n');
		const rows = passing.get(key) || [rowOf.get(left.node)!];
		passing.set(key, rows);

		const wireY = (k: number) => (k ? wireRoom / 2 : left.y);
		while (rows.length < length) {
			const k = rows.length;
			const row: Row = { nodeY: 0, left: [], right: [], y: 0, height: wireRoom, before: [], after: [] };
			tieTo(rows[k - 1], wireY(k - 1), row, wireY(k));
			columns[start + k].push(row);
			rows.push(row);
		}
		tieTo(rows[length - 1], wireY(length - 1), rowOf.get(right.node)!, right.y);
	}
}

// How many wires of `a` and `b` cross while `a` is above `b`.
function crossings(a: Row, b: Row, side: Side) {
	let count = 0;
	for (const upper of a[side]) {
		const y = upper.row.y + upper.otherY;
		for (const lower of b[side]) {
			if (lower.row.y + lower.otherY < y) count++;
		}
	}
	return count;
}

// How many wires that end at different pins of one row cross on their way there.
function crossingsAtRow(row: Row) {
	let count = 0;
	row.before.forEach((a, i) => {
		for (const b of row.before.slice(i + 1)) {
			const sourceOrder = a.row.y + a.otherY - b.row.y - b.otherY;
			if (sourceOrder * (a.ownY - b.ownY) < 0) count++;
		}
	});
	return count;
}

function totalCrossings(columns: Row[][]) {
	let count = 0;
	for (const rows of columns) {
		rows.forEach((a, i) => {
			count += crossingsAtRow(a);
			for (let k = i + 1; k < rows.length; k++) count += crossings(a, rows[k], 'before');
		});
	}
	return count;
}

function swapCrossedNeighbours(rows: Row[]) {
	const crossingsOf = (a: Row, b: Row) => crossings(a, b, 'before') + crossings(a, b, 'after');

	for (let i = 1; i < rows.length; i++) {
		if (crossingsOf(rows[i - 1], rows[i]) > crossingsOf(rows[i], rows[i - 1])) {
			[rows[i - 1], rows[i]] = [rows[i], rows[i - 1]];
		}
	}
}

// Moves the rows of a column towards the wires on the given sides.
function alignColumn(rows: Row[], sides: Side[]) {
	const tops = stackBoxes(
		rows.map((row) => {
			const ties = sides.flatMap((side) => row[side]);
			const wanted = ties.length
				? median(sortNumbers(ties.map((tie) => tie.row.y + tie.otherY - tie.ownY)))
				: row.y;
			return { wanted, height: row.height, weight: row.node === undefined ? 1 : nodeWeight };
		})
	);
	rows.forEach((row, i) => (row.y = tops[i]));
}

// Sorts a column by where the wires on one side come from.
function orderColumn(rows: Row[], side: Side) {
	const keys = new Map<Row, number>();
	for (const row of rows) {
		const ties = row[side];
		const sum = ties.reduce((total, tie) => total + tie.row.y + tie.otherY, 0);
		keys.set(row, ties.length ? sum / ties.length : row.y + row.height / 2);
	}
	rows.sort((a, b) => keys.get(a)! - keys.get(b)!);
	swapCrossedNeighbours(rows);
}

// Sweeps over the columns in alternating directions and keeps the order with the fewest crossings.
function arrangeRows(columns: Row[][]) {
	for (const rows of columns) {
		let y = 0;
		for (const row of rows) {
			row.y = y;
			y += row.height;
		}
	}

	const sweep = (side: Side, visit: (rows: Row[]) => void) => {
		const ordered = side === 'before' ? columns.slice(1) : columns.slice(0, -1).reverse();
		ordered.forEach(visit);
	};

	let fewest = Infinity;
	let best: { rows: Row[]; tops: number[] }[] = [];
	for (let k = 0; k < sweeps && fewest > 0; k++) {
		const side = k % 2 ? 'after' : 'before';
		sweep(side, (rows) => {
			orderColumn(rows, side);
			alignColumn(rows, [side]);
		});

		const count = totalCrossings(columns);
		if (count < fewest) {
			fewest = count;
			best = columns.map((rows) => ({ rows: [...rows], tops: rows.map((row) => row.y) }));
		}
	}

	best.forEach(({ rows, tops }, c) => {
		columns[c] = rows;
		rows.forEach((row, i) => (row.y = tops[i]));
	});

	sweep('after', (rows) => alignColumn(rows, ['after']));
	sweep('before', (rows) => alignColumn(rows, ['before', 'after']));
	sweep('after', (rows) => alignColumn(rows, ['before', 'after']));
	sweep('before', (rows) => alignColumn(rows, ['before']));
}

function buildRow(node: number, box: NodeBox, isOneLine: boolean, left: Attached[], right: Attached[]): Row {
	const attached = [...left, ...right];
	const gap = isOneLine && !attached.length ? oneLineRowGap : rowGap;
	const top = Math.min(0, ...attached.map((entry) => entry.y));
	const bottom = Math.max(box.height, ...attached.map((entry) => entry.y + oneLineHeight));
	return { node, nodeY: -top, left, right, y: 0, height: bottom - top + gap, before: [], after: [] };
}

// Horizontal extent of the nodes of each column. Nodes attached on the left and right get room outside it.
function columnSpans(columns: Row[][], boxes: NodeBox[], links: Link[], column: Map<number, number>): Span[] {
	const widest = (list: number[]) => Math.max(0, ...list.map((i) => boxes[i].width));
	const attachedRoom = (list: Attached[]) =>
		list.length ? widest(list.map((entry) => entry.node)) + attachedColumnGap : 0;

	const leaving = columns.map(() => 0);
	for (const link of links) leaving[column.get(link.from)!]++;

	const spans: Span[] = [];
	let left = 0;
	let rightRoom = 0;
	columns.forEach((rows, c) => {
		const leftRoom = attachedRoom(rows.flatMap((row) => row.left));
		if (c) {
			const wireGap = Math.min(maxColumnGap, columnGap + leaving[c - 1] * 4);
			left += Math.max(wireGap, rightRoom + leftRoom + attachedColumnGap);
		} else {
			left += leftRoom;
		}

		const right = left + widest(rows.flatMap((row) => (row.node === undefined ? [] : [row.node])));
		spans.push({ left, right });
		rightRoom = attachedRoom(rows.flatMap((row) => row.right));
		left = right;
	});
	return spans;
}

function placeRow(row: Row, nodes: GraphNode[], boxes: NodeBox[], span: Span, top: number) {
	const i = row.node!;
	const { width } = boxes[i];

	// A one-line node without inputs sits at the right edge of its column, close to the nodes it feeds.
	const isSource = nodes[i].shape && !row.before.length;
	const x = isSource ? span.right - width : span.left;
	const y = top + row.y + row.nodeY;
	nodes[i].x = x;
	nodes[i].y = y;

	for (const entry of row.left) {
		nodes[entry.node].x = x - attachedColumnGap - boxes[entry.node].width;
		nodes[entry.node].y = y + entry.y;
	}
	for (const entry of row.right) {
		nodes[entry.node].x = x + width + attachedColumnGap;
		nodes[entry.node].y = y + entry.y;
	}
}

// Places connected nodes with their top left corner at 0, `top` and returns their bottom.
function placeGroup(group: number[], nodes: GraphNode[], boxes: NodeBox[], wires: Wires, top: number): number {
	const { hosts, linksTo, linksFrom, next, previous } = wires;
	const members = group.filter((i) => !hosts.has(i));
	const column = assignColumns(members, next, previous);

	const columns: Row[][] = [];
	const rowOf = new Map<number, Row>();
	for (const i of branchOrder(members, next, previous)) {
		const left = attachBeside(i, 'before', linksTo[i], hosts);
		const right = attachBeside(i, 'after', linksFrom[i], hosts).filter(
			(entry) => !left.some((other) => other.node === entry.node)
		);
		const row = buildRow(i, boxes[i], !!nodes[i].shape, left, right);
		const c = column.get(i)!;
		if (!columns[c]) columns[c] = [];
		columns[c].push(row);
		rowOf.set(i, row);
	}

	const links = members.flatMap((i) => linksFrom[i]).filter((link) => !hosts.has(link.to));
	connectRows(columns, rowOf, column, links);
	arrangeRows(columns);

	const spans = columnSpans(columns, boxes, links, column);

	const rows = [...rowOf.values()];
	const highest = Math.min(...rows.map((row) => row.y));
	columns.forEach((list, c) => {
		for (const row of list) {
			if (row.node !== undefined) placeRow(row, nodes, boxes, spans[c], top - highest);
		}
	});
	return top + Math.max(...rows.map((row) => row.y + row.height)) - highest - rowGap;
}

// Fills columns of about equal height, so that the block is a bit wider than high.
function placeUnconnected(list: number[], nodes: GraphNode[], boxes: NodeBox[], top: number) {
	const gapAfter = (i: number) => (nodes[i].shape ? attachedRowGap : rowGap);
	const area = list.reduce((sum, i) => sum + (boxes[i].width + rowGap) * (boxes[i].height + gapAfter(i)), 0);
	const maxHeight = Math.sqrt(area / 2);

	let x = 0;
	let y = 0;
	let width = 0;
	for (const i of list) {
		if (y && y + boxes[i].height > maxHeight) {
			x += width + rowGap;
			y = 0;
			width = 0;
		}
		nodes[i].x = x;
		nodes[i].y = top + y;
		y += boxes[i].height + gapAfter(i);
		width = Math.max(width, boxes[i].width);
	}
}

function resolveLinks(nodes: GraphNode[], edges: GraphEdge[], boxes: NodeBox[]): Link[] {
	const index = new Map(nodes.map((node, i) => [node.id, i] as [string, number]));
	const links: Link[] = [];
	for (const edge of edges) {
		const from = index.get(edge.from);
		const to = index.get(edge.to);
		if (from === undefined || to === undefined || from === to) continue;
		links.push({
			from,
			to,
			output: edge.output,
			fromY: boxes[from].outputs.get(edge.output) ?? headHeight / 2,
			toY: boxes[to].inputs.get(edge.input) ?? headHeight / 2
		});
	}
	return links;
}

// Sets the position of every node. A saved position replaces the computed one, and a node without one moves down past
// the nodes that it would cover.
export function layoutGraph(
	nodes: GraphNode[],
	edges: GraphEdge[],
	positions: Record<string, { x: number; y: number } | null>
): void {
	const placed = nodes.filter((node) => !positions[node.id]);
	if (placed.length) placeNodes(nodes, edges);

	for (const node of nodes) {
		const saved = positions[node.id];
		node.x = saved ? saved.x : Math.round(node.x);
		node.y = saved ? saved.y : Math.round(node.y);
	}

	if (placed.length && placed.length < nodes.length) keepClear(nodes, placed);
}

function keepClear(nodes: GraphNode[], placed: GraphNode[]) {
	const boxes = new Map(nodes.map((node) => [node, measure(node)] as [GraphNode, NodeBox]));
	const covers = (a: GraphNode, b: GraphNode) =>
		a.x < b.x + boxes.get(b)!.width &&
		b.x < a.x + boxes.get(a)!.width &&
		a.y < b.y + boxes.get(b)!.height &&
		b.y < a.y + boxes.get(a)!.height;

	const settled = nodes.filter((node) => !placed.includes(node));
	for (const node of placed.sort((a, b) => a.y - b.y)) {
		let other: GraphNode | undefined;
		while ((other = settled.find((o) => covers(o, node)))) node.y = other.y + boxes.get(other)!.height + rowGap;
		settled.push(node);
	}
}

// Signals flow from left to right. Connected groups are stacked in node order, and the nodes without wires follow in a
// block below.
function placeNodes(nodes: GraphNode[], edges: GraphEdge[]) {
	const boxes = nodes.map(measure);
	const links = resolveLinks(nodes, edges, boxes);

	const near = nodes.map(() => new Set<number>());
	for (const link of links) {
		near[link.from].add(link.to);
		near[link.to].add(link.from);
	}

	const wires: Wires = {
		hosts: attachedHosts(nodes, near, links),
		linksTo: nodes.map(() => []),
		linksFrom: nodes.map(() => []),
		next: nodes.map(() => new Set<number>()),
		previous: nodes.map(() => new Set<number>())
	};
	for (const link of links) {
		wires.linksFrom[link.from].push(link);
		wires.linksTo[link.to].push(link);
		if (wires.hosts.has(link.from) || wires.hosts.has(link.to)) continue;
		wires.next[link.from].add(link.to);
		wires.previous[link.to].add(link.from);
	}

	const groups = connectedGroups(near);
	let top = 0;
	for (const group of groups) {
		if (group.length === 1) continue;
		top = placeGroup(group, nodes, boxes, wires, top) + groupGap;
	}
	placeUnconnected(
		groups.filter((group) => group.length === 1).map(([i]) => i),
		nodes,
		boxes,
		top
	);
}
