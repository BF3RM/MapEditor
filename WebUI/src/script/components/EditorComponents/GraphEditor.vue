<template>
	<div
		ref="board"
		class="graph"
		:class="{ far: zoom < 0.5, 'over-dot': overDot, panning: gesture && gesture.kind === 'pan' && gesture.moved }"
		tabindex="0"
		:style="gridStyle"
		@contextmenu.prevent
		@keydown="key"
		@focusout="focusOut"
	>
		<canvas ref="wires" class="wires" :style="{ width: size.w + 'px', height: size.h + 'px' }"></canvas>
		<div class="canvas" :style="canvasStyle">
			<div
				v-for="box in commentBoxes"
				:key="'frame' + box.id"
				class="comment-frame"
				:class="{ selected: box.selected }"
				:style="{ left: box.x + 'px', top: box.y + 'px', width: box.w + 'px', height: box.h + 'px' }"
			></div>
			<div
				v-for="box in commentBoxes"
				:key="'comment' + box.id"
				class="comment"
				:class="{ selected: box.selected, movable, editing: editing && editing.id === box.id }"
				:style="{ left: box.x + 'px', top: box.y + 'px', width: box.w + 'px' }"
				:data-comment="box.id"
			>
				<div v-if="editing && editing.id === box.id" class="comment-edit">
					<InputPlaceholder :value="editing.title" text="Title">
						<input
							v-model="editing.title"
							aria-label="Comment title"
							@keydown.stop="commentKey"
							@blur="commentBlur"
						/>
					</InputPlaceholder>
					<InputPlaceholder :value="editing.text" text="Text" multiline>
						<textarea
							v-model="editing.text"
							rows="3"
							aria-label="Comment text"
							@keydown.stop="commentKey"
							@blur="commentBlur"
						></textarea>
					</InputPlaceholder>
				</div>
				<template v-else>
					<div class="title" :style="zoom < 0.5 ? { fontSize: 12 * readableScale + 'px' } : null">
						{{ box.title || 'Comment' }}
					</div>
					<div v-for="(line, i) in box.lines" :key="i" class="text">{{ line }}</div>
				</template>
			</div>
			<div
				v-for="wire in labelled"
				:key="'label' + wire.id"
				class="wire-label"
				:class="{ live: wire.live, selected: edgeSelection.includes(wire.id) }"
				:style="{ left: wire.labelX + 'px', top: wire.labelY + 'px' }"
				:data-edge="wire.id"
			>
				{{ wire.label }}
			</div>
			<div
				v-for="wire in ranked"
				:key="'rank' + wire.id"
				class="wire-rank"
				:class="{ selected: edgeSelection.includes(wire.id) }"
				:style="rankStyle(wire)"
				:data-edge="wire.id"
			>
				{{ wire.rank }}
			</div>
			<div
				v-for="node in nodes"
				:key="node.id"
				class="node"
				:data-node="node.id"
				:class="[node.shape, { selected: selection.includes(node.id), live: node.live }]"
				:style="nodeStyle(node)"
			>
				<template v-if="node.shape">
					<div
						v-for="{ pin, direction } in [linePin(node)]"
						:key="pin.key"
						class="line"
						:class="[direction, { movable }]"
					>
						<template v-if="node.shape === 'tag'">
							<span class="tag-box"></span>
							<span class="tag-end"><span :style="{ backgroundColor: pinColor(pin.type) }"></span></span>
						</template>
						<span v-else class="arrow" :style="{ backgroundColor: pinColor(pin.type) }"></span>
						<span class="line-title">{{ node.title }}</span>
						<div
							class="pin bare"
							:class="[direction, pinClass(node.id, direction, pin.key)]"
							v-bind="pinAttributes(node.id, direction, pin)"
						>
							<span class="dot" :style="dotStyle(node.id, direction, pin)"></span>
						</div>
					</div>
				</template>
				<template v-else>
					<div class="head" :class="[node.category, { movable, schematic: isSchematic(node) }]">
						<div class="head-row">
							<span class="grow">{{ node.title }}</span>
							<span v-if="node.badge" class="badge">{{ node.badge }}</span>
							<span v-if="node.live" class="badge">Live</span>
							<span v-if="node.realm" class="realm" :data-help="node.realmHelp">
								<span :class="realmClass(node, 'Client')">C</span>
								<span :class="realmClass(node, 'Server')">S</span>
							</span>
						</div>
						<div v-if="node.subtitle" class="head-line">{{ node.subtitle }}</div>
						<div
							v-for="(value, i) in node.values"
							:key="i"
							class="head-line value-line"
							:data-help="node.valueHelp && node.valueHelp[i]"
						>
							<span class="cut-name" :class="{ explained: node.valueHelp && node.valueHelp[i] }">{{
								value
							}}</span>
						</div>
						<div
							v-if="node.headPin"
							class="pin bare"
							:class="pinClass(node.id, 'in', node.headPin.key)"
							v-bind="pinAttributes(node.id, 'in', node.headPin)"
						>
							<span class="dot" :style="dotStyle(node.id, 'in', node.headPin)"></span>
						</div>
					</div>
					<div class="body" :class="{ movable }">
						<div class="pins">
							<div
								v-for="pin in node.inputs"
								:key="pin.key"
								class="pin"
								:class="[pinClass(node.id, 'in', pin.key), { 'starts-group': pin.startsGroup }]"
								v-bind="pinAttributes(node.id, 'in', pin)"
							>
								<span class="dot" :style="dotStyle(node.id, 'in', pin)"></span>
								<span class="label">{{ pin.label }}</span>
							</div>
						</div>
						<div class="value"><slot name="body" :node="node"></slot></div>
						<div class="pins outputs">
							<div
								v-for="pin in node.outputs"
								:key="pin.key"
								class="pin"
								:class="[pinClass(node.id, 'out', pin.key), { 'starts-group': pin.startsGroup }]"
								v-bind="pinAttributes(node.id, 'out', pin)"
							>
								<span class="label">{{ pin.label }}</span>
								<span class="dot" :style="dotStyle(node.id, 'out', pin)"></span>
							</div>
						</div>
					</div>
					<div
						v-if="zoom < 0.5"
						class="far-title"
						:class="node.category"
						:style="{ fontSize: 13 * readableScale + 'px' }"
					>
						{{ node.title }}
					</div>
				</template>
			</div>
		</div>
		<div v-if="marquee" class="marquee" :style="marquee"></div>
		<div v-if="reason" class="reason" :style="{ left: pointer.x + 14 + 'px', top: pointer.y + 10 + 'px' }">
			{{ reason }}
		</div>
		<div v-else-if="tip" class="tip" :style="tipStyle(tip)">
			<div v-for="(line, i) in tip.lines" :key="i">{{ line }}</div>
		</div>
		<!-- The entries stop their press. A menu that closes on the press leaves the page before the event gets to the
			document, and the viewport would take the press as a click in the world. -->
		<div v-if="menu" class="menu" :style="{ left: menu.x + 'px', top: menu.y + 'px' }" @mousedown.stop>
			<InputPlaceholder class="query" :value="menu.query" text="Search actions">
				<input
					ref="search"
					v-model="menu.query"
					aria-label="Search actions"
					@input="menu.index = 0"
					@keydown.stop="menuKey"
				/>
			</InputPlaceholder>
			<div class="items">
				<template v-for="(action, i) in listedActions">
					<div v-if="startsGroup(i)" :key="action.group" class="empty">{{ action.group }}</div>
					<div
						:key="action.key"
						class="item"
						:class="{ active: i === menu.index, disabled: !!action.disabled }"
						@mousemove="menu.index = i"
						@mousedown.prevent.stop="create(action)"
					>
						<div class="row">
							<span class="grow">{{ action.label }}</span>
							<span class="category">{{ action.category }}</span>
						</div>
						<div v-if="action.disabled || action.note" class="why">
							{{ action.disabled || action.note }}
						</div>
					</div>
				</template>
				<div v-if="!menuActions.length" class="empty">No matching actions</div>
				<div v-if="menuActions.length > listedActions.length" class="empty">
					{{ menuActions.length - listedActions.length }} more. Type to narrow the list.
				</div>
			</div>
		</div>
		<div
			v-if="itemMenu"
			class="menu item-menu"
			:style="{ left: itemMenu.x + 'px', top: itemMenu.y + 'px' }"
			@mousedown.stop
		>
			<div class="items">
				<div
					v-for="(item, i) in itemMenu.items"
					:key="i"
					class="item"
					:class="{ disabled: !!item.disabled, 'starts-group': item.startsGroup }"
					:title="item.disabled"
					@mousedown.prevent.stop="runItem(item)"
				>
					<div class="row">
						<span class="grow">{{ item.label }}</span>
						<span v-if="item.shortcut" class="category">{{ item.shortcut }}</span>
					</div>
				</div>
			</div>
		</div>
		<div class="zoom">{{ Math.round(zoom * 100) }}%</div>
		<div v-if="finding" class="find" @mousedown.stop>
			<InputPlaceholder class="query" :value="finding.query" text="Find nodes">
				<input
					ref="find"
					v-model="finding.query"
					aria-label="Find nodes"
					@input="findNext(0)"
					@keydown.stop="findKey"
				/>
			</InputPlaceholder>
			<span class="count">{{ findCount }}</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type {
	GraphAction,
	GraphComment,
	GraphEdge,
	GraphEdit,
	GraphNode,
	GraphPin,
	GraphView,
	PinDirection,
	PinRef
} from '@/script/modules/Graph';
import { inputPins, isSchematic, keyName, pinColor } from '@/script/modules/Graph';
import { afterLayout } from '@/script/modules/Utils';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

interface Point {
	x: number;
	y: number;
}

interface NodeLayout {
	w: number;
	h: number;
	pins: Record<string, Point>;
}

interface Box {
	x: number;
	y: number;
	w: number;
	h: number;
}

interface Wire extends GraphEdge {
	color: string;
	curve: Point[];
	arrow: Point[];
	points: Point[];
	labelX: number;
	labelY: number;
	rank?: number;
	rankAt?: Point;
}

interface CommentBox extends Box {
	id: string;
	title: string;
	lines: string[];
	selected: boolean;
}

interface Tip {
	key: string;
	x: number;
	y: number;
	lines: string[];
}

interface ActionMenu {
	x: number;
	y: number;
	// Where the new node goes.
	at: Point;
	pin?: PinRef;
	// In place of the actions of the graph.
	actions?: GraphAction[];
	query: string;
	index: number;
}

// An entry of the context menu of a node, pin, wire or comment.
interface MenuItem {
	label: string;
	run: () => void;
	shortcut?: string;
	// Why the entry cannot be used here.
	disabled?: string;
	// Draws a line above the entry.
	startsGroup?: boolean;
}

type Edge = 'left' | 'right' | 'top' | 'bottom';

type Gesture =
	| { kind: 'pan'; start: Point; panX: number; panY: number; moved: boolean; menu: boolean }
	| { kind: 'move'; start: Point; ids: string[]; dx: number; dy: number; moved: boolean; only: string; open: string }
	| { kind: 'marquee'; start: Point; end: Point; base: string[] }
	| { kind: 'wire'; anchor: PinRef; edge: string; target: PinRef | null; compatible: string[] };

const alignKeys: Record<string, Edge> = { a: 'left', d: 'right', w: 'top', s: 'bottom' };

const pinKey = (node: string, direction: PinDirection, pin: string) => node + '\n' + direction + '\n' + pin;

const lines = (text?: string) => (text ? text.split('\n') : []);

function curve(a: Point, b: Point, bend = 0) {
	const c = Math.max(40, Math.abs(b.x - a.x) / 2);
	return [a, { x: a.x + c, y: a.y + bend }, { x: b.x - c, y: b.y + bend }, b];
}

const BACK_BEND = 40;
const BACK_GAP = 12;

// A wire that goes back to a node of the same row, in three pieces: around the end of its node, along y, up to its pin.
function backCurve(a: Point, b: Point, y: number) {
	const x = (t: number) => a.x + (b.x - a.x) * t;
	return [
		a,
		{ x: a.x + BACK_BEND, y: a.y },
		{ x: a.x + BACK_BEND, y },
		{ x: x(0), y },
		{ x: x(1 / 3), y },
		{ x: x(2 / 3), y },
		{ x: x(1), y },
		{ x: b.x - BACK_BEND, y },
		{ x: b.x - BACK_BEND, y: b.y },
		b
	];
}

// Range of the line origin + direction * t that is inside the box.
function clip(origin: Point, direction: Point, box: Box): [number, number] | null {
	let near = -Infinity;
	let far = Infinity;
	for (const axis of ['x', 'y'] as const) {
		const low = box[axis];
		const high = low + (axis === 'x' ? box.w : box.h);
		if (Math.abs(direction[axis]) < 1e-9) {
			if (origin[axis] < low || origin[axis] > high) return null;
			continue;
		}
		const a = (low - origin[axis]) / direction[axis];
		const b = (high - origin[axis]) / direction[axis];
		near = Math.max(near, Math.min(a, b));
		far = Math.min(far, Math.max(a, b));
	}
	return near <= far ? [near, far] : null;
}

const COMMENT_PAD = 16;
// A press this many pixels from the middle of a dot is on the dot.
const DOT_REACH = 8;
// A drag this close to the edge of the board pans the view.
const EDGE_PAN = 32;
const MAX_LISTED_ACTIONS = 100;
const ITEM_MENU_HEIGHT = 340;
const ACTION_MENU_HEIGHT = 264;

const RANK_SIZE = 16;

function inBox(p: Point, box: Box, margin: number) {
	return p.x > box.x - margin && p.x < box.x + box.w + margin && p.y > box.y - margin && p.y < box.y + box.h + margin;
}

function overlaps(a: Box, b: Box, margin: number) {
	return a.x < b.x + b.w + margin && a.x + a.w > b.x - margin && a.y < b.y + b.h + margin && a.y + a.h > b.y - margin;
}

function bounds(points: Point[]): Box {
	const xs = points.map((p) => p.x);
	const ys = points.map((p) => p.y);
	const x = Math.min(...xs);
	const y = Math.min(...ys);
	return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y };
}

function enclosing(boxes: Box[]): Box {
	return bounds(
		boxes.flatMap((box) => [
			{ x: box.x, y: box.y },
			{ x: box.x + box.w, y: box.y + box.h }
		])
	);
}

const LANE = 18;
const REPEAT = 34;
const LABEL_GAP = 16;
const ARROW = 8;

// A straight lane between the facing sides of two nodes, shifted to the right of its direction of travel.
// Opposite transitions therefore take different lanes. The label sits beside the lane, away from the other one.
function transition(from: Box, to: Box, offset: number) {
	const a = { x: from.x + from.w / 2, y: from.y + from.h / 2 };
	const b = { x: to.x + to.w / 2, y: to.y + to.h / 2 };
	const length = Math.hypot(b.x - a.x, b.y - a.y) || 1;
	const u = { x: (b.x - a.x) / length, y: (b.y - a.y) / length };
	const n = { x: -u.y, y: u.x };
	const origin = { x: a.x + n.x * offset, y: a.y + n.y * offset };
	const start = ((clip(origin, u, from) ?? clip(a, u, from))?.[1] ?? 0) + 2;
	const end = Math.max(((clip(origin, u, to) ?? clip(a, u, to))?.[0] ?? length) - 2, start + ARROW);
	const at = (t: number, side = 0, along = 0): Point => ({
		x: origin.x + u.x * (t + along) + n.x * side,
		y: origin.y + u.y * (t + along) + n.y * side
	});

	const tip = at(end);

	return {
		curve: [at(start), at(start + (end - start) / 3), at(start + ((end - start) * 2) / 3), tip],
		arrow: [at(end - ARROW, -ARROW / 2), tip, at(end - ARROW, ARROW / 2)],
		label: at((start + end) / 2, LABEL_GAP, 10)
	};
}

// Each piece begins with the last point of the piece before it.
function bezierPieces(curve: Point[]) {
	const pieces: Point[][] = [];
	for (let i = 0; i + 3 < curve.length; i += 3) pieces.push(curve.slice(i, i + 4));
	return pieces;
}

function strokeCurve(context: CanvasRenderingContext2D, curve: Point[], arrow: Point[]) {
	context.beginPath();
	context.moveTo(curve[0].x, curve[0].y);
	for (const [, b, c, d] of bezierPieces(curve)) context.bezierCurveTo(b.x, b.y, c.x, c.y, d.x, d.y);
	arrow.forEach((p, i) => (i ? context.lineTo(p.x, p.y) : context.moveTo(p.x, p.y)));
	context.stroke();
}

function sample(curve: Point[], steps = 24) {
	const points = [curve[0]];
	for (const p of bezierPieces(curve)) {
		for (let i = 1; i <= steps; i++) {
			const t = i / steps;
			const u = 1 - t;
			const a = u * u * u;
			const b = 3 * u * u * t;
			const c = 3 * u * t * t;
			const d = t * t * t;
			points.push({
				x: a * p[0].x + b * p[1].x + c * p[2].x + d * p[3].x,
				y: a * p[0].y + b * p[1].y + c * p[2].y + d * p[3].y
			});
		}
	}
	return points;
}

function distanceToSegment(p: Point, a: Point, b: Point) {
	const dx = b.x - a.x;
	const dy = b.y - a.y;
	const length = dx * dx + dy * dy;
	const t = length ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0;
	const x = p.x - a.x - t * dx;
	const y = p.y - a.y - t * dy;
	return Math.sqrt(x * x + y * y);
}

interface Segment {
	wire: number;
	a: Point;
	b: Point;
}

const CELL = 64;

const cellKey = (column: number, row: number) => column * 100000 + row;

// The wire segments that can be within range of a point, by the grid cell of the point.
function segmentCells(wires: Wire[], range: number) {
	const cells = new Map<number, Segment[]>();
	const cell = (n: number) => Math.floor(n / CELL);

	wires.forEach(({ points }, wire) => {
		for (let i = 1; i < points.length; i++) {
			const a = points[i - 1];
			const b = points[i];
			const segment = { wire, a, b };
			const right = cell(Math.max(a.x, b.x) + range);
			const top = cell(Math.min(a.y, b.y) - range);
			const bottom = cell(Math.max(a.y, b.y) + range);

			for (let column = cell(Math.min(a.x, b.x) - range); column <= right; column++) {
				for (let row = top; row <= bottom; row++) {
					const key = cellKey(column, row);
					const segments = cells.get(key);
					if (segments) segments.push(segment);
					else cells.set(key, [segment]);
				}
			}
		}
	});

	return (p: Point) => cells.get(cellKey(cell(p.x), cell(p.y))) || [];
}

@Component({ components: { InputPlaceholder } })
export default class GraphEditor extends Vue {
	@Prop({ required: true }) nodes!: GraphNode[];
	@Prop({ required: true }) edges!: GraphEdge[];
	@Prop({ required: true }) selection!: string[];
	@Prop({ default: false }) editable!: boolean;
	@Prop({ default: false }) movable!: boolean;
	@Prop({ required: true }) actions!: (pin?: PinRef) => GraphAction[];
	@Prop({ required: true }) canConnect!: (output: PinRef, input: PinRef) => string;
	@Prop({ default: null }) view!: GraphView | null;
	// Smallest zoom when the graph opens. A graph that needs less to fit opens on a part of it instead.
	@Prop({ default: 0.2 }) openZoom!: number;
	// Null when the graph has no comments.
	@Prop({ default: null }) comments!: GraphComment[] | null;
	// Entries above the usual ones in the context menu of a node. Choosing one emits node-action.
	@Prop({ default: () => () => [] }) nodeActions!: (node: string) => GraphAction[];
	// Why these nodes cannot be deleted or duplicated, or '' when they can.
	@Prop({ default: () => () => '' }) editProblem!: (kind: 'delete' | 'duplicate', nodes: string[]) => string;

	pinColor = pinColor;
	isSchematic = isSchematic;
	panX = 0;
	panY = 0;
	zoom = 1;
	layout: Record<string, NodeLayout> = {};
	gesture: Gesture | null = null;
	pointer: Point = { x: 0, y: 0 };
	reason = '';
	edgeSelection: string[] = [];
	menu: ActionMenu | null = null;
	itemMenu: { x: number; y: number; items: MenuItem[] } | null = null;
	frame = 0;
	stopGesture: (() => void) | null = null;
	finding: { query: string; index: number } | null = null;
	size = { w: 0, h: 0 };
	// The nodes last asked to frame. A board without a size, such as a dock panel not laid out yet, frames them later.
	framing: string[] = [];
	observer: ResizeObserver | null = null;
	tip: Tip | null = null;
	editing: { id: string; title: string; text: string } | null = null;
	lastPress = '';
	// The wires under the pointer, or of the pin under it. The others fade.
	hoveredWires: string[] = [];
	overDot = false;
	origin: Point = { x: 0, y: 0 };

	get gridStyle() {
		const large = 100 * this.zoom + 'px';
		const small = 20 * this.zoom + 'px';
		const position = this.panX + 'px ' + this.panY + 'px';
		return {
			backgroundSize: [large, large, small, small].map((size) => size + ' ' + size).join(', '),
			backgroundPosition: [position, position, position, position].join(', ')
		};
	}

	get canvasStyle() {
		return { transform: 'translate(' + this.panX + 'px, ' + this.panY + 'px) scale(' + this.zoom + ')' };
	}

	get byId() {
		const map: Record<string, GraphNode> = {};
		for (const node of this.nodes) map[node.id] = node;
		return map;
	}

	get connectedPins() {
		const keys = new Set<string>();
		for (const edge of this.edges) {
			keys.add(pinKey(edge.from, 'out', edge.output));
			keys.add(pinKey(edge.to, 'in', edge.input));
		}
		return keys;
	}

	position(node: GraphNode): Point {
		const g = this.gesture;
		if (g?.kind === 'move' && g.ids.includes(node.id)) return { x: node.x + g.dx, y: node.y + g.dy };
		return { x: node.x, y: node.y };
	}

	nodeStyle(node: GraphNode) {
		const p = this.position(node);
		return { left: p.x + 'px', top: p.y + 'px' };
	}

	pinPoint(ref: PinRef): Point {
		const node = this.byId[ref.node];
		const p = this.position(node);
		const layout = this.layout[ref.node];
		const offset = layout?.pins[pinKey('', ref.direction, ref.pin)];
		if (offset) return { x: p.x + offset.x, y: p.y + offset.y };
		return { x: p.x + (ref.direction === 'out' ? layout?.w || 142 : 0), y: p.y + 40 };
	}

	box(id: string): Box {
		const p = this.position(this.byId[id]);
		const layout = this.layout[id];
		return { x: p.x, y: p.y, w: layout?.w || 142, h: layout?.h || 60 };
	}

	// Where a wire that goes back runs: below its nodes and the nodes between them, which would cover it. Null when a
	// plain curve is in view, as the nodes are not beside each other.
	backLane(edge: GraphEdge) {
		const from = this.box(edge.from);
		const to = this.box(edge.to);
		const bottom = (box: Box) => box.y + box.h;
		if (to.x > from.x || to.y > bottom(from) || from.y > bottom(to)) return null;

		const below = this.nodes
			.map((node) => this.box(node.id))
			.filter((box) => box.x < from.x + from.w && box.x + box.w > to.x)
			.sort((a, b) => a.y - b.y);
		return below.reduce(
			(y, box) => (box.y < y && bottom(box) + BACK_GAP > y ? bottom(box) + BACK_GAP : y),
			Math.max(bottom(from), bottom(to)) + BACK_GAP
		);
	}

	// Rank of each wire among the ordered wires that leave the same output pin, when there is more than one.
	get ranks() {
		const groups: Record<string, GraphEdge[]> = {};
		for (const edge of this.edges) {
			if (edge.order === undefined) continue;
			const key = pinKey(edge.from, 'out', edge.output);
			if (!groups[key]) groups[key] = [];
			groups[key].push(edge);
		}

		const ranks: Record<string, number> = {};
		for (const group of Object.values(groups)) {
			if (group.length < 2) continue;
			group.sort((a, b) => a.order! - b.order!).forEach((edge, i) => (ranks[edge.id] = i + 1));
		}
		return ranks;
	}

	// Overlay text grows as the view zooms out, so titles and ranks stay readable in a fitted graph.
	get readableScale() {
		return Math.min(3.5, Math.max(1, 0.7 / this.zoom));
	}

	get wires(): Wire[] {
		const repeats: Record<string, number> = {};
		const wires: Wire[] = [];
		const labelled = new Set(this.edges.filter((edge) => edge.label).map((edge) => edge.from + '\n' + edge.to));
		for (const edge of this.edges) {
			if (!this.byId[edge.from] || !this.byId[edge.to]) continue;
			const pair = edge.from + '\n' + edge.to;
			const repeat = (repeats[pair] = (repeats[pair] ?? -1) + 1);
			const output = this.byId[edge.from].outputs.find((pin) => pin.key === edge.output);
			const color = pinColor(output?.type || '');

			if (edge.label && edge.from !== edge.to) {
				const opposite = labelled.has(edge.to + '\n' + edge.from);
				const lane = transition(
					this.box(edge.from),
					this.box(edge.to),
					(opposite ? LANE : 0) + repeat * REPEAT
				);
				wires.push({
					...edge,
					color,
					curve: lane.curve,
					arrow: lane.arrow,
					points: sample(lane.curve),
					labelX: lane.label.x,
					labelY: lane.label.y
				});
				continue;
			}

			const a = this.pinPoint({ node: edge.from, pin: edge.output, direction: 'out' });
			const b = this.pinPoint({ node: edge.to, pin: edge.input, direction: 'in' });
			const lane = this.backLane(edge);
			const p = lane === null ? curve(a, b, repeat * 24) : backCurve(a, b, lane + repeat * BACK_GAP);
			const points = sample(p);
			const middle = points[points.length >> 1];
			wires.push({
				...edge,
				color,
				curve: p,
				arrow: [],
				points,
				labelX: middle.x,
				labelY: middle.y,
				rank: this.ranks[edge.id]
			});
		}
		return wires;
	}

	// Each comment frames its members that are in this graph, at their current positions, so it follows a move.
	// A comment without a visible member is kept but not drawn.
	get commentBoxes(): CommentBox[] {
		const boxes: CommentBox[] = [];
		for (const comment of this.comments || []) {
			const members = comment.members.filter((id) => this.byId[id]);
			if (!members.length) continue;

			const area = enclosing(members.map((id) => this.box(id)));
			boxes.push({
				id: comment.id,
				title: comment.title,
				lines: lines(comment.text),
				selected: members.every((id) => this.selection.includes(id)),
				x: area.x - COMMENT_PAD,
				y: area.y - COMMENT_PAD,
				w: area.w + 2 * COMMENT_PAD,
				h: area.h + 2 * COMMENT_PAD
			});
		}
		return boxes;
	}

	// Order badges sit near the source pin, away from other wires that meet at the target. A badge moves along its wire
	// while it covers an earlier badge, another wire or a node, which also clears the start where siblings overlap.
	get ranked(): Wire[] {
		const size = RANK_SIZE * this.readableScale;
		const boxes = this.nodes.map((node) => this.box(node.id));
		const segmentsNear = segmentCells(this.wires, size / 2);
		const placed: Point[] = [];
		const ranked: Wire[] = [];

		this.wires.forEach((wire, w) => {
			if (!wire.rank) return;

			let best = wire.points[1];
			let bestCost = Infinity;
			const candidates = wire.points.slice(1, Math.floor(wire.points.length * 0.6) + 1);
			const reach = bounds(candidates);
			const nearPlaced = placed.filter((q) => inBox(q, reach, size));
			const nearBoxes = boxes.filter((box) => overlaps(box, reach, size / 2));
			for (const p of candidates) {
				let cost = 0;
				for (const q of nearPlaced) {
					if (Math.abs(p.x - q.x) < size && Math.abs(p.y - q.y) < size) cost += 4;
				}
				for (const box of nearBoxes) {
					if (inBox(p, box, size / 2)) cost += 2;
				}

				// The segments of one wire follow each other, so each wire counts once.
				let counted = -1;
				for (const { wire: other, a, b } of segmentsNear(p)) {
					if (cost >= bestCost) break;
					if (other === w || other === counted) continue;
					if (distanceToSegment(p, a, b) < size / 2) {
						counted = other;
						cost += 1;
					}
				}
				if (cost < bestCost) {
					best = p;
					bestCost = cost;
				}
				if (!cost) break;
			}

			placed.push(best);
			ranked.push({ ...wire, rankAt: best });
		});
		return ranked;
	}

	get labelled() {
		return this.zoom < 0.5 ? [] : this.wires.filter((wire) => wire.label);
	}

	get provisional() {
		const g = this.gesture;
		if (g?.kind !== 'wire') return null;
		const anchor = this.pinPoint(g.anchor);
		const end = g.target ? this.pinPoint(g.target) : this.toGraph(this.pointer);
		return g.anchor.direction === 'out' ? curve(anchor, end) : curve(end, anchor);
	}

	get scene() {
		return [
			this.wires,
			this.provisional,
			this.reason,
			this.selection,
			this.edgeSelection,
			this.hoveredWires,
			this.panX,
			this.panY,
			this.zoom,
			this.size
		];
	}

	get marquee() {
		const g = this.gesture;
		if (g?.kind !== 'marquee') return null;
		return {
			left: Math.min(g.start.x, g.end.x) + 'px',
			top: Math.min(g.start.y, g.end.y) + 'px',
			width: Math.abs(g.end.x - g.start.x) + 'px',
			height: Math.abs(g.end.y - g.start.y) + 'px'
		};
	}

	// Apart from the search, so typing does not build the list again.
	get openActions() {
		return this.menu ? this.menu.actions || this.actions(this.menu.pin) : [];
	}

	get menuActions() {
		if (!this.menu) return [];
		const words = this.menu.query.toLowerCase().split(/\s+/).filter(Boolean);
		return this.openActions.filter((action) => {
			const text = (action.label + ' ' + action.category + ' ' + (action.keywords || '')).toLowerCase();
			return words.every((word) => text.includes(word));
		});
	}

	get listedActions() {
		return this.menuActions.slice(0, MAX_LISTED_ACTIONS);
	}

	startsGroup(i: number) {
		const { group } = this.listedActions[i];
		return !!group && (i === 0 || this.listedActions[i - 1].group !== group);
	}

	get matches() {
		const words = this.finding?.query.toLowerCase().split(/\s+/).filter(Boolean) || [];
		if (!words.length) return [];
		return this.nodes.filter((node) => {
			const text = (node.title + ' ' + (node.keywords || '')).toLowerCase();
			return words.every((word) => text.includes(word));
		});
	}

	get findCount() {
		if (!this.finding?.query.trim()) return '';
		if (!this.matches.length) return 'No match';
		return this.finding.index + 1 + ' / ' + this.matches.length;
	}

	@Watch('edges')
	pruneEdges() {
		const ids = new Set(this.edges.map((edge) => edge.id));
		this.edgeSelection = this.edgeSelection.filter((id) => ids.has(id));
	}

	@Watch('edgeSelection')
	edgeSelectionChanged(ids: string[], old: string[]) {
		if (ids.join('\n') !== old.join('\n')) this.$emit('wire-selection', ids.slice());
	}

	@Watch('panX')
	@Watch('panY')
	@Watch('zoom')
	viewChanged() {
		this.tip = null;
		const view: GraphView = { panX: this.panX, panY: this.panY, zoom: this.zoom };
		this.$emit('view', view);
	}

	get popupOpen() {
		return !!this.menu || !!this.itemMenu || !!this.finding;
	}

	@Watch('popupOpen')
	popupToggled(open: boolean) {
		if (open) document.addEventListener('keydown', this.popupKey, true);
		else document.removeEventListener('keydown', this.popupKey, true);
	}

	// Gameface lays out changed nodes after the update, so their pins are measured again once it has.
	@Watch('nodes')
	nodesChanged() {
		afterLayout(() => {
			if (this.$refs.board) this.measure();
		});
	}

	@Watch('scene')
	sceneChanged() {
		this.draw();
	}

	mounted() {
		this.measure();
		this.size = this.boardSize();
		if (this.view) {
			this.panX = this.view.panX;
			this.panY = this.view.panY;
			this.zoom = this.view.zoom;
		} else {
			this.frameOpening();
		}
		this.draw();

		// Vue template listeners skip events from child elements when the event timeStamp is older than the listener,
		// and Gameface timestamps fail that check. Native listeners get every press, move and wheel over the nodes.
		const board = this.$refs.board as HTMLElement;
		board.addEventListener('mousedown', this.press);
		board.addEventListener('mousemove', this.hover);
		board.addEventListener('wheel', this.wheel, { passive: false });
		board.addEventListener('mouseleave', this.leave);
		document.addEventListener('keydown', this.pageKey, true);

		// Gameface can lay out a resized board after its parent's animation frame callbacks, so watch the board itself.
		if (typeof ResizeObserver !== 'undefined') {
			this.observer = new ResizeObserver(() => this.resized());
			this.observer.observe(this.$refs.board as HTMLElement);
		} else {
			window.addEventListener('resize', this.resized);
		}
	}

	updated() {
		this.measure();
	}

	beforeDestroy() {
		this.cancel();
		document.removeEventListener('keydown', this.popupKey, true);
		document.removeEventListener('keydown', this.pageKey, true);
		this.observer?.disconnect();
		window.removeEventListener('resize', this.resized);
		const board = this.$refs.board as HTMLElement;
		board.removeEventListener('mousedown', this.press);
		board.removeEventListener('mousemove', this.hover);
		board.removeEventListener('wheel', this.wheel);
		board.removeEventListener('mouseleave', this.leave);
	}

	// Gameface 2.2.7 does not paint inline SVG outside the element box, so wires are drawn on a canvas in board space.
	draw() {
		const canvas = this.$refs.wires as HTMLCanvasElement;
		const ratio = window.devicePixelRatio || 1;
		const width = Math.round(this.size.w * ratio);
		const height = Math.round(this.size.h * ratio);
		if (canvas.width !== width) canvas.width = width;
		if (canvas.height !== height) canvas.height = height;

		const context = canvas.getContext('2d');
		if (!context) return;
		context.setTransform(1, 0, 0, 1, 0, 0);
		context.clearRect(0, 0, width, height);
		context.setTransform(this.zoom * ratio, 0, 0, this.zoom * ratio, this.panX * ratio, this.panY * ratio);
		context.lineCap = 'round';
		context.lineJoin = 'round';

		// Selected wires are drawn last over a halo, so they stay visible where wires cross.
		const selected = this.wires.filter((wire) => this.edgeSelection.includes(wire.id));
		const hovered = new Set(this.hoveredWires);
		const others = this.wires
			.filter((wire) => !this.edgeSelection.includes(wire.id))
			.sort((a, b) => Number(hovered.has(a.id)) - Number(hovered.has(b.id)));
		for (const wire of others) {
			const touched = this.selection.includes(wire.from) || this.selection.includes(wire.to);
			const bright = wire.live || touched || hovered.has(wire.id);
			context.strokeStyle = wire.live ? '#53edc2' : wire.color;
			context.lineWidth = bright ? 3 : 2;
			context.globalAlpha = bright ? 1 : 0.75;
			if (hovered.size && !hovered.has(wire.id)) context.globalAlpha = 0.25;
			strokeCurve(context, wire.curve, wire.arrow);
		}
		for (const wire of selected) {
			context.strokeStyle = '#65b5ed';
			context.lineWidth = 8;
			context.globalAlpha = 0.35;
			strokeCurve(context, wire.curve, wire.arrow);

			context.strokeStyle = wire.live ? '#53edc2' : '#ffffff';
			context.lineWidth = 3;
			context.globalAlpha = 1;
			strokeCurve(context, wire.curve, wire.arrow);
		}
		context.globalAlpha = 1;
		if (this.provisional) {
			context.strokeStyle = this.reason ? '#e07a7a' : '#dfe3e8';
			context.lineWidth = 2;
			strokeCurve(context, this.provisional, []);
		}
	}

	boardSize() {
		const board = this.$refs.board as HTMLElement;
		return { w: board.clientWidth, h: board.clientHeight };
	}

	// Keeps the graph point at the centre of the board in place when the board changes size. During a gesture the graph
	// keeps its place on the screen: a press can select a node, and the toolbar above may then take a second row. A
	// board that was mounted in a hidden tab has no size and no measured nodes, so it measures and frames the graph once
	// it is first shown.
	resized() {
		const size = this.boardSize();
		if (!size.w || !size.h) return;
		this.measure();
		if (this.gesture) {
			this.holdStill(this.gesture);
		} else if (this.size.w && this.size.h) {
			this.panX += (size.w - this.size.w) / 2;
			this.panY += (size.h - this.size.h) / 2;
		} else if (!this.view) {
			if (this.framing.length) this.frameNodes(this.framing);
			else this.frameOpening();
		}
		this.size = size;
	}

	holdStill(gesture: Gesture) {
		const before = this.origin;
		this.origin = this.boardOrigin();
		const x = before.x - this.origin.x;
		const y = before.y - this.origin.y;
		this.panX += x;
		this.panY += y;
		if (gesture.kind === 'pan') {
			gesture.panX += x;
			gesture.panY += y;
		}
		if (gesture.kind !== 'wire') gesture.start = { x: gesture.start.x + x, y: gesture.start.y + y };
	}

	boardOrigin(): Point {
		const { left, top } = (this.$refs.board as HTMLElement).getBoundingClientRect();
		return { x: left, y: top };
	}

	// Pin offsets do not change during a gesture, so the wires follow without measuring each frame.
	// A hidden board lays out nothing, so it keeps the last layout.
	measure() {
		if (this.gesture) return;
		const board = this.$refs.board as HTMLElement;
		if (!board.clientWidth || !board.clientHeight) return;
		const layout: Record<string, NodeLayout> = {};
		board.querySelectorAll<HTMLElement>('.node').forEach((element) => {
			const origin = element.getBoundingClientRect();
			// Gameface reports the previous zoom until its next layout, so the scale comes from the same rectangle.
			const scale = origin.width / element.offsetWidth || 1;
			const pins: Record<string, Point> = {};
			element.querySelectorAll<HTMLElement>('.pin').forEach((pin) => {
				const ref = this.pinOf(pin)!;
				const dot = (pin.querySelector('.dot') as HTMLElement).getBoundingClientRect();
				pins[pinKey('', ref.direction, ref.pin)] = {
					x: Math.round((dot.left + dot.width / 2 - origin.left) / scale),
					y: Math.round((dot.top + dot.height / 2 - origin.top) / scale)
				};
			});
			layout[element.getAttribute('data-node')!] = { w: element.offsetWidth, h: element.offsetHeight, pins };
		});
		if (JSON.stringify(layout) !== JSON.stringify(this.layout)) this.layout = layout;
	}

	local(e: { clientX: number; clientY: number }): Point {
		const origin = this.boardOrigin();
		return { x: e.clientX - origin.x, y: e.clientY - origin.y };
	}

	toGraph(p: Point): Point {
		return { x: (p.x - this.panX) / this.zoom, y: (p.y - this.panY) / this.zoom };
	}

	pointAt(clientX: number, clientY: number): Point {
		const p = this.toGraph(this.local({ clientX, clientY }));
		return { x: Math.round(p.x), y: Math.round(p.y) };
	}

	focus() {
		(this.$refs.board as HTMLElement).focus({ preventScroll: true });
	}

	select(ids: string[]) {
		this.$emit('select', ids);
	}

	edgesAt(ref: PinRef) {
		return this.edges.filter((edge) =>
			ref.direction === 'in'
				? edge.to === ref.node && edge.input === ref.pin
				: edge.from === ref.node && edge.output === ref.pin
		);
	}

	realmClass(node: GraphNode, realm: 'Client' | 'Server') {
		if (node.realm === 'Both') return '';
		return node.realm === realm ? 'active' : 'off';
	}

	linePin(node: GraphNode): { pin: GraphPin; direction: PinDirection } {
		if (node.inputs.length) return { pin: node.inputs[0], direction: 'in' };
		return { pin: node.outputs[0], direction: 'out' };
	}

	pinAttributes(node: string, direction: PinDirection, pin: GraphPin) {
		return {
			'data-node': node,
			'data-direction': direction,
			'data-pin': pin.key,
			title: pin.hint ? null : pin.type
		};
	}

	pinClass(node: string, direction: PinDirection, pin: string) {
		const g = this.gesture;
		const key = pinKey(node, direction, pin);
		const classes: Record<string, boolean> = { connected: this.connectedPins.has(key) };
		if (g?.kind === 'wire' && direction !== g.anchor.direction) {
			classes.compatible = g.compatible.includes(key);
			classes.incompatible = !classes.compatible;
			classes.target = !!g.target && pinKey(g.target.node, g.target.direction, g.target.pin) === key;
		}
		return classes;
	}

	rankStyle(wire: Wire) {
		const selected = this.edgeSelection.includes(wire.id);
		return {
			left: wire.rankAt!.x + 'px',
			top: wire.rankAt!.y + 'px',
			borderColor: selected ? '#ffffff' : wire.color,
			transform: 'translate(-50%, -50%) scale(' + this.readableScale + ')'
		};
	}

	tipStyle(tip: Tip) {
		const style: Record<string, string> = { top: tip.y + 10 + 'px' };
		if (tip.x > this.size.w - 240) style.right = this.size.w - tip.x + 14 + 'px';
		else style.left = tip.x + 14 + 'px';
		return style;
	}

	dotStyle(node: string, direction: PinDirection, pin: GraphPin) {
		const color = pinColor(pin.type);
		const connected = this.connectedPins.has(pinKey(node, direction, pin.key));
		return { borderColor: color, backgroundColor: connected ? color : '#1b1e22' };
	}

	problem(a: PinRef, b: PinRef) {
		const output = a.direction === 'out' ? a : b;
		const input = a.direction === 'out' ? b : a;
		return this.canConnect(output, input);
	}

	wireAt(p: Point) {
		const g = this.toGraph(p);
		const tolerance = 6 / this.zoom;
		let best: Wire | undefined;
		let distance = tolerance;
		for (const wire of this.wires) {
			for (let i = 1; i < wire.points.length; i++) {
				const d = distanceToSegment(g, wire.points[i - 1], wire.points[i]);
				if (d <= distance) {
					distance = d;
					best = wire;
				}
			}
		}
		return best;
	}

	closeMenus() {
		this.menu = null;
		this.itemMenu = null;
	}

	pressBoard(e: MouseEvent) {
		const p = this.local(e);
		this.pointer = p;

		if (e.button === 1 || e.button === 2) {
			this.begin(e, {
				kind: 'pan',
				start: p,
				panX: this.panX,
				panY: this.panY,
				moved: false,
				menu: e.button === 2
			});
			return;
		}
		if (e.button !== 0) return;

		const additive = e.shiftKey || e.ctrlKey;
		const wire = this.wireAt(p);
		if (wire) {
			this.selectWire(wire, e);
			return;
		}
		if (!additive) this.edgeSelection = [];
		this.begin(e, { kind: 'marquee', start: p, end: p, base: additive ? this.selection.slice() : [] });
	}

	selectWire(wire: Wire, e: MouseEvent) {
		if (e.altKey && this.editable) {
			this.edit({ kind: 'disconnect', edges: [wire.id] });
			return;
		}

		const additive = e.shiftKey || e.ctrlKey;
		if (!additive) this.select([]);
		const selected = this.edgeSelection.includes(wire.id);
		if (e.ctrlKey && selected) this.edgeSelection = this.edgeSelection.filter((id) => id !== wire.id);
		else this.edgeSelection = additive && !selected ? [...this.edgeSelection, wire.id] : [wire.id];
	}

	// The board takes every press and finds the node, pin or wire label under it. Presses in the menus and the find box
	// are theirs: the @mousedown.stop on them does not run in Gameface for presses on their children.
	press(e: MouseEvent) {
		this.tip = null;
		this.hoveredWires = [];
		if (this.inPopup(e.target)) return;

		e.preventDefault();
		this.focus();
		this.closeMenus();

		const element = this.itemAt(e.target);
		const pin = this.pressedPin(element, e);
		const node = this.byId[element?.getAttribute('data-node') ?? ''];
		const wire = this.wires.find((wire) => wire.id === element?.getAttribute('data-edge'));
		const comment = element?.getAttribute('data-comment');

		if (e.button !== 0) this.pressBoard(e);
		else if (pin && this.editable) this.pressPin(pin, e);
		else if (node) this.pressNode(node, e);
		else if (wire) this.selectWire(wire, e);
		else if (comment) this.pressComment(comment, e);
		else this.pressBoard(e);
	}

	// A press on the name of a pin drags the node. Only the dot starts a wire, or the whole pin with Alt or Ctrl.
	pressedPin(element: HTMLElement | null, e: MouseEvent): PinRef | null {
		return this.dotAt(element, e) ?? (e.altKey || e.ctrlKey ? this.pinOf(element) : null);
	}

	// A small graph has small dots, so the reach around a dot has a least size on the screen. The dots of a node that
	// another item covers do not count, and a name is never part of a dot.
	dotAt(element: HTMLElement | null, e: MouseEvent): PinRef | null {
		const isText = ['label', 'grow', 'line-title'].some((name) =>
			(e.target as HTMLElement).classList.contains(name)
		);
		if (isText || element?.getAttribute('data-edge')) return null;
		const covering = element?.getAttribute('data-node');
		const p = this.toGraph(this.local(e));
		let nearest = Math.max(DOT_REACH, DOT_REACH * this.zoom) / this.zoom;
		let found: PinRef | null = null;
		for (const node of covering ? [this.byId[covering]] : this.nodes) {
			for (const key of Object.keys(this.layout[node?.id]?.pins ?? {})) {
				const [, direction, pin] = key.split('\n');
				const ref = { node: node.id, pin, direction } as PinRef;
				const dot = this.pinPoint(ref);
				const distance = Math.hypot(dot.x - p.x, dot.y - p.y);
				if (distance > nearest) continue;
				nearest = distance;
				found = ref;
			}
		}
		return found;
	}

	// Gameface may return '' or undefined instead of null for a missing attribute, so only a non-empty value counts.
	itemAt(target: EventTarget | null) {
		const board = this.$refs.board as HTMLElement;
		let element = target as HTMLElement | null;
		while (element && element !== board) {
			if (
				element.getAttribute &&
				(element.getAttribute('data-node') ||
					element.getAttribute('data-edge') ||
					element.getAttribute('data-comment'))
			)
				return element;
			element = element.parentElement;
		}
		return null;
	}

	inPopup(target: EventTarget | null) {
		const board = this.$refs.board as HTMLElement;
		let element = target as HTMLElement | null;
		while (element && element !== board) {
			const classes = element.classList;
			if (classes?.contains('menu') || classes?.contains('find') || classes?.contains('comment-edit'))
				return true;
			element = element.parentElement;
		}
		return false;
	}

	pinOf(element: HTMLElement | null): PinRef | null {
		const pin = element?.getAttribute('data-pin');
		if (!element || !pin) return null;
		return {
			node: element.getAttribute('data-node')!,
			pin,
			direction: element.getAttribute('data-direction') as PinDirection
		};
	}

	// The first press can close a menu that was over the item.
	isDoublePress(id: string, e: MouseEvent) {
		const isRepeated = e.detail % 2 === 0 && this.lastPress === id;
		this.lastPress = id;
		return isRepeated;
	}

	// A press on a comment selects its members and drags them with the node move. A double press edits it.
	pressComment(id: string, e: MouseEvent) {
		if (this.isDoublePress(id, e)) {
			this.editComment(id);
			return;
		}

		const comment = this.comments!.find((comment) => comment.id === id);
		if (!comment) return;
		const additive = e.shiftKey || e.ctrlKey;
		const members = comment.members.filter((member) => this.byId[member]);
		const ids = additive ? Array.from(new Set([...this.selection, ...members])) : members;
		if (!additive) this.edgeSelection = [];
		this.select(ids);
		if (this.movable)
			this.begin(e, { kind: 'move', start: this.local(e), ids, dx: 0, dy: 0, moved: false, only: '', open: '' });
	}

	addComment() {
		this.closeMenus();
		if (!this.selection.length) return;
		const id = 'comment' + Date.now().toString(36);
		const comment = { id, title: 'Comment', text: '', members: this.selection.slice() };
		this.edit({ kind: 'comment', id, comment });
		this.$nextTick(() => this.editComment(id));
	}

	editComment(id: string) {
		this.closeMenus();
		const comment = this.comments!.find((comment) => comment.id === id);
		if (!comment) return;
		this.editing = { id, title: comment.title, text: comment.text };

		// Once the press has finished, as in focusInput. Gameface would also type the C of the shortcut into a title that
		// has the focus earlier.
		setTimeout(() => {
			const board = this.$refs.board as HTMLElement | undefined;
			const title = board?.querySelector<HTMLInputElement>('.comment-edit input');
			title?.focus({ preventScroll: true });
			title?.select();
		}, 0);
	}

	changeComment(id: string, change: Partial<GraphComment>) {
		const old = this.comments!.find((comment) => comment.id === id);
		const comment = { ...old!, ...change };
		if (old && JSON.stringify(comment) !== JSON.stringify(old)) this.edit({ kind: 'comment', id, comment });
	}

	commitComment() {
		const editing = this.editing;
		if (!editing) return;
		this.editing = null;
		this.changeComment(editing.id, { title: editing.title.trim(), text: editing.text.trim() });
	}

	// Enter in the title or Ctrl+Enter in the text keeps the edit, Escape drops it.
	commentKey(e: KeyboardEvent) {
		const key = keyName(e);
		const input = (e.target as HTMLElement).tagName === 'INPUT';
		if (key === 'escape') {
			e.preventDefault();
			this.editing = null;
			this.focus();
		} else if (key === 'enter' && (input || e.ctrlKey)) {
			e.preventDefault();
			this.commitComment();
			this.focus();
		}
	}

	// Leaving both fields keeps the edit. Moving between them does not.
	commentBlur() {
		setTimeout(() => {
			const edit = (this.$refs.board as HTMLElement | undefined)?.querySelector('.comment-edit');
			if (edit && !edit.contains(document.activeElement)) this.commitComment();
		}, 0);
	}

	fitComment(id: string) {
		this.changeComment(id, { members: this.selection.slice() });
		this.focus();
	}

	removeComment(id: string) {
		this.edit({ kind: 'comment', id });
		this.focus();
	}

	pressNode(node: GraphNode, e: MouseEvent) {
		if (!e.shiftKey && !e.ctrlKey) this.edgeSelection = [];

		const selected = this.selection.includes(node.id);
		let ids = this.selection;
		if (e.ctrlKey) ids = selected ? ids.filter((id) => id !== node.id) : [...ids, node.id];
		else if (e.shiftKey) ids = selected ? ids : [...ids, node.id];
		else if (!selected) ids = [node.id];
		if (ids !== this.selection) this.select(ids);

		const plain = !e.shiftKey && !e.ctrlKey;
		const open = this.isDoublePress(node.id, e) && plain ? node.id : '';
		if (!this.movable || !ids.includes(node.id)) {
			if (open) this.$emit('open', open);
			return;
		}

		const only = plain && selected && ids.length > 1 ? node.id : '';
		this.begin(e, { kind: 'move', start: this.local(e), ids, dx: 0, dy: 0, moved: false, only, open });
	}

	pressPin(ref: PinRef, e: MouseEvent) {
		const linked = this.edgesAt(ref);
		if (e.altKey) {
			if (linked.length) this.edit({ kind: 'disconnect', edges: linked.map((edge) => edge.id) });
			return;
		}

		let anchor = ref;
		let edge = '';
		if (e.ctrlKey && linked.length) {
			const moving = linked[linked.length - 1];
			edge = moving.id;
			anchor =
				ref.direction === 'in'
					? { node: moving.from, pin: moving.output, direction: 'out' }
					: { node: moving.to, pin: moving.input, direction: 'in' };
		}

		const compatible: string[] = [];
		const opposite = anchor.direction === 'out' ? 'in' : 'out';
		for (const other of this.nodes) {
			for (const pin of opposite === 'in' ? inputPins(other) : other.outputs) {
				const target = { node: other.id, pin: pin.key, direction: opposite } as PinRef;
				if (!this.problem(anchor, target)) compatible.push(pinKey(other.id, opposite, pin.key));
			}
		}
		this.pointer = this.local(e);
		this.begin(e, { kind: 'wire', anchor, edge, target: null, compatible });
	}

	begin(e: MouseEvent, gesture: Gesture) {
		this.cancel();
		this.gesture = gesture;
		this.origin = this.boardOrigin();
		let latest: MouseEvent | null = null;

		const apply = () => {
			this.frame = 0;
			if (!latest) return;
			const panned = this.panAtEdge(this.local(latest));
			this.drag(latest);
			if (panned) this.frame = requestAnimationFrame(apply);
		};
		const move = (ev: MouseEvent) => {
			if (ev.buttons === 0) return up(ev);
			latest = ev;
			if (!this.frame) this.frame = requestAnimationFrame(apply);
		};
		const up = (ev: MouseEvent) => {
			if (this.frame) apply();
			this.drag(ev);
			this.finish(ev);
		};
		const blur = () => this.cancel();

		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', up);
		window.addEventListener('blur', blur);
		this.stopGesture = () => {
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', up);
			window.removeEventListener('blur', blur);
			if (this.frame) cancelAnimationFrame(this.frame);
			this.frame = 0;
			this.stopGesture = null;
		};
	}

	// Pans while a node, a wire or a selection rectangle is dragged at the edge of the board or past it.
	panAtEdge(p: Point) {
		const g = this.gesture;
		if (!g || g.kind === 'pan') return false;

		const push = (at: number, size: number) => {
			const past = at < EDGE_PAN ? EDGE_PAN - at : Math.min(0, size - EDGE_PAN - at);
			return Math.max(-EDGE_PAN, Math.min(EDGE_PAN, past)) / 3;
		};
		const x = push(p.x, this.size.w);
		const y = push(p.y, this.size.h);
		if (!x && !y) return false;

		this.panX += x;
		this.panY += y;
		if (g.kind !== 'wire') g.start = { x: g.start.x + x, y: g.start.y + y };
		return true;
	}

	drag(e: MouseEvent) {
		const g = this.gesture;
		if (!g) return;
		const p = this.local(e);
		this.pointer = p;

		if (g.kind === 'pan') {
			g.moved = g.moved || Math.hypot(p.x - g.start.x, p.y - g.start.y) > 3;
			this.panX = g.panX + p.x - g.start.x;
			this.panY = g.panY + p.y - g.start.y;
		} else if (g.kind === 'move') {
			g.moved = g.moved || Math.hypot(p.x - g.start.x, p.y - g.start.y) > 3;
			if (g.moved) {
				g.dx = Math.round((p.x - g.start.x) / this.zoom);
				g.dy = Math.round((p.y - g.start.y) / this.zoom);
			}
		} else if (g.kind === 'marquee') {
			g.end = p;
			const area = bounds([this.toGraph(g.start), this.toGraph(p)]);
			const inside = this.nodes.map((node) => node.id).filter((id) => overlaps(this.box(id), area, 0));
			const ids = Array.from(new Set([...g.base, ...inside]));
			if (ids.join('\n') !== this.selection.join('\n')) this.select(ids);
		} else {
			const pin = this.pinOf(this.itemAt(e.target));
			g.target = pin && pin.direction !== g.anchor.direction ? pin : null;
			const unchanged = g.target && g.edge && this.edgesAt(g.target).some((edge) => edge.id === g.edge);
			this.reason = g.target && !unchanged ? this.problem(g.anchor, g.target) : '';
		}
	}

	finish(e: MouseEvent) {
		const g = this.gesture;
		this.stopGesture?.();
		this.gesture = null;
		this.reason = '';
		if (!g) return;

		if (g.kind === 'pan') {
			if (!g.moved && g.menu) this.openContextMenu(e);
		} else if (g.kind === 'move') {
			if (g.moved) this.lastPress = '';
			if (g.moved && (g.dx || g.dy)) {
				const positions = g.ids
					.filter((id) => this.byId[id])
					.map((id) => ({ id, x: this.byId[id].x + g.dx, y: this.byId[id].y + g.dy }));
				this.edit({ kind: 'move', positions });
			} else if (g.open) {
				this.$emit('open', g.open);
			} else if (g.only) {
				this.select([g.only]);
			}
		} else if (g.kind === 'marquee') {
			if (Math.hypot(g.end.x - g.start.x, g.end.y - g.start.y) <= 3 && !g.base.length) this.select([]);
		} else if (g.kind === 'wire') {
			this.connectWire(g, e);
		}
	}

	connectWire(g: Extract<Gesture, { kind: 'wire' }>, e: MouseEvent) {
		const target = g.target;
		if (!target) {
			if (!g.edge && !this.itemAt(e.target)) this.openMenu(this.local(e), g.anchor);
			return;
		}
		if (g.edge && this.edgesAt(target).some((edge) => edge.id === g.edge)) return;
		const problem = this.problem(g.anchor, target);
		if (problem) {
			this.$emit('problem', problem);
			return;
		}
		const output = g.anchor.direction === 'out' ? g.anchor : target;
		const input = g.anchor.direction === 'out' ? target : g.anchor;
		const link = { from: output.node, output: output.pin, to: input.node, input: input.pin };
		this.edit(g.edge ? { kind: 'reconnect', edge: g.edge, ...link } : { kind: 'connect', ...link });
	}

	cancel() {
		const cancelled = !!this.gesture || !!this.menu || !!this.itemMenu;
		this.stopGesture?.();
		this.gesture = null;
		this.reason = '';
		this.closeMenus();
		return cancelled;
	}

	// Gameface leaves relatedTarget empty, so check where focus went once it has moved.
	focusOut() {
		setTimeout(() => {
			const board = this.$refs.board as HTMLElement | undefined;
			if (board && !board.contains(document.activeElement)) this.cancel();
		}, 0);
	}

	// Popups take focus and Escape from anything except an input outside the board.
	typingElsewhere() {
		const active = document.activeElement as HTMLElement | null;
		const board = this.$refs.board as HTMLElement;
		const editable = active?.tagName === 'INPUT' || active?.tagName === 'TEXTAREA' || active?.tagName === 'SELECT';
		return editable && !board.contains(active);
	}

	hover(e: MouseEvent) {
		if (this.gesture) return;
		this.pointer = this.local(e);

		const inPopup = this.popupOpen || this.inPopup(e.target);
		const element = inPopup ? null : this.itemAt(e.target);
		const wires = inPopup ? [] : this.wiresUnder(element);
		this.overDot = !inPopup && this.editable && !!this.pressedPin(element, e);
		if (wires.join('\n') !== this.hoveredWires.join('\n')) this.hoveredWires = wires;

		// The hint stays where it first appeared until the pointer reaches another item, so moving within an item does
		// not render the graph again.
		const hint = this.hintAt(element, wires, this.helpAt(e.target));
		if (hint.key === (this.tip?.key ?? '')) return;
		this.tip = hint.lines.length ? { ...hint, x: this.pointer.x, y: this.pointer.y } : null;
	}

	leave() {
		this.tip = null;
		this.overDot = false;
		this.hoveredWires = [];
	}

	wiresUnder(element: HTMLElement | null): string[] {
		const ref = this.pinOf(element);
		if (ref) return this.edgesAt(ref).map((edge) => edge.id);

		const id = element ? element.getAttribute('data-edge') : this.wireAt(this.pointer)?.id;
		return id ? [id] : [];
	}

	helpAt(target: EventTarget | null): string {
		const element = (target as HTMLElement).closest('[data-help]');
		return element ? element.getAttribute('data-help')! : '';
	}

	hintAt(element: HTMLElement | null, wires: string[], help: string): { key: string; lines: string[] } {
		const ref = this.pinOf(element);
		if (ref) {
			const node = this.byId[ref.node];
			const pin = (ref.direction === 'in' ? inputPins(node) : node.outputs).find((pin) => pin.key === ref.pin);
			return { key: pinKey(ref.node, ref.direction, ref.pin), lines: lines(pin?.hint) };
		}

		const node = this.byId[element?.getAttribute('data-node') ?? ''];
		if (node && help) return { key: 'help\n' + node.id + '\n' + help, lines: [help] };
		if (node) {
			const values = node.values || [];
			const text = values.length || node.realm || node.hint ? [node.title, node.realm, ...values] : [];
			return {
				key: 'node\n' + node.id,
				lines: [...text.filter((line): line is string => !!line), ...lines(node.hint)]
			};
		}

		const edge = this.edges.find((edge) => edge.id === wires[0]);
		return edge ? { key: 'edge\n' + edge.id, lines: lines(edge.hint) } : { key: '', lines: [] };
	}

	wheel(e: WheelEvent) {
		e.preventDefault();
		if (!e.deltaY) return;
		const p = this.local(e);
		const zoom = Math.min(2, Math.max(0.2, this.zoom * Math.exp(-e.deltaY * 0.0015)));
		this.panX = p.x - ((p.x - this.panX) * zoom) / this.zoom;
		this.panY = p.y - ((p.y - this.panY) * zoom) / this.zoom;
		this.zoom = zoom;
	}

	// Frames the selected nodes and the ends of the selected wires, or every node when nothing is selected.
	frameSelection() {
		const ids = new Set(this.selection);
		for (const edge of this.edges) {
			if (!this.edgeSelection.includes(edge.id)) continue;
			ids.add(edge.from);
			ids.add(edge.to);
		}
		this.frameNodes(Array.from(ids));
	}

	fit() {
		this.frameNodes([]);
	}

	selectWires(ids: string[]) {
		this.edgeSelection = ids.slice();
	}

	frameOpening() {
		this.frameNodes([]);
		if (this.zoom >= this.openZoom) return;

		const selected = this.selection.filter((id) => this.byId[id]);
		const first = this.nodes.reduce((left, node) => (node.x < left.x ? node : left));
		this.frameNodes(selected.length ? selected : [first.id], this.openZoom);
		if (selected.length) return;
		this.panX = 40 - first.x * this.zoom;
		this.panY = 40 - Math.min(...this.nodes.map((node) => node.y)) * this.zoom;
	}

	frameNodes(ids: string[], zoom?: number) {
		this.framing = ids;
		this.measure();
		const nodes = ids.length ? this.nodes.filter((node) => ids.includes(node.id)) : this.nodes;
		if (!nodes.length) return;
		const board = this.$refs.board as HTMLElement;
		if (!board.clientWidth || !board.clientHeight) return;
		const area = enclosing(nodes.map((node) => this.box(node.id)));
		const margin = 40;
		const fit = Math.min((board.clientWidth - margin) / area.w, (board.clientHeight - margin) / area.h);
		this.zoom = zoom ?? Math.min(1, Math.max(0.2, fit));
		this.panX = board.clientWidth / 2 - (area.x + area.w / 2) * this.zoom;
		this.panY = board.clientHeight / 2 - (area.y + area.h / 2) * this.zoom;
	}

	/** Opens the action menu in the middle of the view, or where a node of an earlier choice goes. */
	showActions(at?: Point, actions?: GraphAction[]) {
		const p = at
			? { x: at.x * this.zoom + this.panX, y: at.y * this.zoom + this.panY }
			: { x: this.size.w / 2, y: this.size.h / 3 };
		this.openMenu(p, undefined, actions);
	}

	openMenu(p: Point, pin?: PinRef, actions?: GraphAction[]) {
		const board = this.$refs.board as HTMLElement;
		this.menu = {
			x: Math.max(0, Math.min(p.x, board.clientWidth - 230)),
			y: Math.max(0, Math.min(p.y, board.clientHeight - ACTION_MENU_HEIGHT)),
			at: this.toGraph(p),
			pin,
			actions,
			query: '',
			index: 0
		};
		this.focusInput('search');
	}

	// Gameface can move focus away from a popup input after the mouse press that opened it, so focus again once the
	// press has finished and close the popup on Escape wherever focus ended up.
	focusInput(name: 'search' | 'find') {
		const focus = () => {
			const input = this.$refs[name] as HTMLInputElement | undefined;
			if (input && document.activeElement !== input && !this.typingElsewhere())
				input.focus({ preventScroll: true });
		};
		this.$nextTick(focus);
		setTimeout(focus, 0);
	}

	popupKey(e: KeyboardEvent) {
		if (keyName(e) !== 'escape' || this.typingElsewhere()) return;

		this.cancel();
		this.closeFind();
		this.focus();
		e.preventDefault();
		e.stopPropagation();
	}

	menuKey(e: KeyboardEvent) {
		const menu = this.menu;
		if (!menu) return;
		const count = this.listedActions.length;
		const key = keyName(e);
		if (key === 'arrowdown' || key === 'arrowup') {
			e.preventDefault();
			if (count) menu.index = (menu.index + (key === 'arrowdown' ? 1 : count - 1)) % count;
		} else if (key === 'enter') {
			e.preventDefault();
			const action = this.menuActions[menu.index];
			if (action) this.create(action);
		} else if (key === 'escape' || key === 'tab') {
			e.preventDefault();
			this.menu = null;
			this.focus();
		}
	}

	create(action: GraphAction) {
		const menu = this.menu;
		if (!menu || action.disabled) return;
		this.menu = null;
		this.focus();
		this.edit({
			kind: 'create',
			action: action.key,
			x: Math.round(menu.at.x),
			y: Math.round(menu.at.y),
			pin: menu.pin
		});
	}

	// The menu of the item under the pointer, or the action menu on empty space.
	openContextMenu(e: MouseEvent) {
		const p = this.local(e);
		const element = this.itemAt(e.target);
		const pin = this.pinOf(element);
		const node = element?.getAttribute('data-node');
		const comment = element?.getAttribute('data-comment');
		const wire = element?.getAttribute('data-edge') || (element ? '' : this.wireAt(p)?.id);

		if (pin && this.edgesAt(pin).length) this.openItemMenu(p, this.pinItems(pin));
		else if (node) this.openNodeMenu(p, node);
		else if (comment) this.openItemMenu(p, this.commentItems(comment));
		else if (wire) this.openWireMenu(p, wire);
		else if (this.editable) this.openMenu(p);
	}

	openItemMenu(p: Point, items: MenuItem[]) {
		if (!items.length) return;
		const height = Math.min(ITEM_MENU_HEIGHT, items.length * 23 + 12);
		this.itemMenu = {
			x: Math.max(0, Math.min(p.x, this.size.w - 240)),
			y: Math.max(0, Math.min(p.y, this.size.h - height)),
			items
		};
	}

	runItem(item: MenuItem) {
		if (item.disabled) return;
		this.closeMenus();
		this.focus();
		item.run();
	}

	openNodeMenu(p: Point, node: string) {
		if (!this.selection.includes(node)) {
			this.edgeSelection = [];
			this.select([node]);
		}
		// The new selection arrives with the next update.
		this.$nextTick(() => this.openItemMenu(p, this.nodeItems(node)));
	}

	nodeItems(node: string): MenuItem[] {
		const nodes = this.selection.slice();
		const linked = this.edges.filter((edge) => nodes.includes(edge.from) || nodes.includes(edge.to));
		const items: MenuItem[] = this.nodeActions(node).map((action) => ({
			label: action.label,
			disabled: action.disabled,
			run: () => this.$emit('node-action', action.key, node)
		}));

		items.push({ label: 'Frame selection', shortcut: 'F', startsGroup: !!items.length, run: this.frameSelection });
		if (this.comments) items.push({ label: 'Comment selection', shortcut: 'C', run: this.addComment });

		if (this.movable) {
			items.push({ label: 'Straighten wires', shortcut: 'Q', startsGroup: true, run: this.straighten });
		}
		if (this.movable && nodes.length > 1) {
			items.push(
				{ label: 'Align left', shortcut: 'Shift+A', run: () => this.align('left') },
				{ label: 'Align right', shortcut: 'Shift+D', run: () => this.align('right') },
				{ label: 'Align top', shortcut: 'Shift+W', run: () => this.align('top') },
				{ label: 'Align bottom', shortcut: 'Shift+S', run: () => this.align('bottom') }
			);
		}

		if (this.editable) {
			items.push(
				{
					label: 'Break all links',
					startsGroup: true,
					disabled: linked.length ? '' : 'Nothing is linked to the selection',
					run: () => this.edit({ kind: 'disconnect', edges: linked.map((edge) => edge.id) })
				},
				{
					label: 'Duplicate',
					shortcut: 'Ctrl+D',
					disabled: this.editProblem('duplicate', nodes),
					run: () => this.edit({ kind: 'duplicate', nodes })
				},
				{
					label: 'Delete',
					shortcut: 'Del',
					disabled: this.editProblem('delete', nodes),
					run: () => this.edit({ kind: 'delete', nodes, edges: [] })
				}
			);
		}
		return items;
	}

	pinItems(pin: PinRef): MenuItem[] {
		const links = this.edgesAt(pin).map((edge) => {
			const id = pin.direction === 'in' ? edge.from : edge.to;
			return { edge: edge.id, node: id, title: this.byId[id].title };
		});
		const items: MenuItem[] = links.map(({ node, title }) => ({
			label: 'Go to ' + title,
			run: () => this.goTo(node)
		}));
		if (!this.editable) return items;

		links.forEach(({ edge, title }, i) =>
			items.push({
				label: 'Break link to ' + title,
				startsGroup: !i,
				run: () => this.edit({ kind: 'disconnect', edges: [edge] })
			})
		);
		if (links.length > 1) {
			items.push({
				label: 'Break all links',
				shortcut: 'Alt+click',
				run: () => this.edit({ kind: 'disconnect', edges: links.map(({ edge }) => edge) })
			});
		}
		return items;
	}

	openWireMenu(p: Point, id: string) {
		const edge = this.edges.find((edge) => edge.id === id);
		if (!edge) return;
		this.edgeSelection = [id];

		const items: MenuItem[] = [edge.from, edge.to].map((node) => ({
			label: 'Go to ' + this.byId[node].title,
			run: () => this.goTo(node)
		}));
		if (this.editable) {
			items.push({
				label: 'Break link',
				shortcut: 'Alt+click',
				startsGroup: true,
				run: () => this.edit({ kind: 'disconnect', edges: [id] })
			});
		}
		this.openItemMenu(p, items);
	}

	commentItems(id: string): MenuItem[] {
		const items: MenuItem[] = [{ label: 'Edit comment', run: () => this.editComment(id) }];
		if (this.selection.length) items.push({ label: 'Fit to selection', run: () => this.fitComment(id) });
		items.push({ label: 'Remove comment', run: () => this.removeComment(id) });
		return items;
	}

	goTo(node: string) {
		this.edgeSelection = [];
		this.select([node]);
		this.frameNodes([node], Math.max(0.6, this.zoom));
	}

	moveNodes(place: (id: string) => Partial<Point>) {
		const positions = this.selection
			.filter((id) => this.byId[id])
			.map((id) => ({ id, x: this.byId[id].x, y: this.byId[id].y, ...place(id) }));
		if (positions.length) this.edit({ kind: 'move', positions });
	}

	align(edge: Edge) {
		const area = enclosing(this.selection.filter((id) => this.byId[id]).map((id) => this.box(id)));

		this.moveNodes((id) => {
			if (edge === 'left') return { x: area.x };
			if (edge === 'right') return { x: area.x + area.w - this.box(id).w };
			if (edge === 'top') return { y: area.y };
			return { y: area.y + area.h - this.box(id).h };
		});
	}

	// Levels the wires between the selected nodes, from the leftmost node on. A single node levels with a node it is
	// linked to.
	straighten() {
		const ids = this.selection.filter((id) => this.byId[id]).sort((a, b) => this.byId[a].x - this.byId[b].x);
		const placed = new Set(ids.length > 1 ? [ids[0]] : this.nodes.map((node) => node.id));
		if (ids.length === 1) placed.delete(ids[0]);
		const shift: Record<string, number> = {};

		for (const id of ids) {
			if (placed.has(id)) continue;
			const wire = this.edges.find(
				(edge) => (edge.to === id && placed.has(edge.from)) || (edge.from === id && placed.has(edge.to))
			);
			if (wire) {
				const from = this.pinPoint({ node: wire.from, pin: wire.output, direction: 'out' });
				const to = this.pinPoint({ node: wire.to, pin: wire.input, direction: 'in' });
				const drop = to.y + (shift[wire.to] || 0) - from.y - (shift[wire.from] || 0);
				shift[id] = wire.to === id ? -drop : drop;
			}
			placed.add(id);
		}

		this.moveNodes((id) => ({ y: this.byId[id].y + (shift[id] || 0) }));
	}

	edit(edit: GraphEdit) {
		this.$emit('edit', edit);
	}

	openFind() {
		if (!this.finding) this.finding = { query: '', index: 0 };
		this.focusInput('find');
		this.$nextTick(() => (this.$refs.find as HTMLInputElement | undefined)?.select());
	}

	closeFind() {
		if (!this.finding) return false;
		this.finding = null;
		this.focus();
		return true;
	}

	// Selects and frames the next match. A step of 0 shows the first match for a new query.
	findNext(step: number) {
		const finding = this.finding;
		const count = this.matches.length;
		if (!finding || !count) return;
		finding.index = step ? (finding.index + step + count) % count : 0;
		const node = this.matches[finding.index];
		this.select([node.id]);
		this.frameNodes([node.id]);
	}

	findKey(e: KeyboardEvent) {
		const key = keyName(e);
		if (key === 'enter') {
			e.preventDefault();
			this.findNext(e.shiftKey ? -1 : 1);
		} else if (key === 'escape') {
			e.preventDefault();
			this.closeFind();
		} else if ((e.ctrlKey || e.metaKey) && key === 'f') {
			e.preventDefault();
			(e.target as HTMLInputElement).select();
		}
	}

	// The graph under the pointer gets the keys when nothing has the focus, such as after Enter in a field.
	pageKey(e: KeyboardEvent) {
		if (document.activeElement !== document.body || this.popupOpen) return;
		const board = this.$refs.board as HTMLElement;
		// In Gameface a board that gets hidden under a still pointer keeps :hover.
		if (board.offsetWidth && board.matches(':hover')) this.key(e);
	}

	key(e: KeyboardEvent) {
		const target = e.target as HTMLElement;
		if (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.tagName === 'SELECT') return;
		const control = e.ctrlKey || e.metaKey;
		const key = keyName(e);
		const nodes = this.selection;
		const at = this.toGraph(this.pointer);
		let handled = true;

		if (key === 'escape') handled = this.cancel() || this.closeFind();
		else if (control && key === 'f') this.openFind();
		else if (key === 'f2') {
			if (this.editable && nodes.length) this.$emit('rename', nodes[nodes.length - 1]);
		} else if (key === 'tab' && !control) {
			if (this.editable) this.openMenu(this.pointer);
		} else if (key === 'f' && !control) this.frameSelection();
		else if (key === 'home') this.frameNodes([]);
		else if (control && key === 'a') this.select(this.nodes.map((node) => node.id));
		else if (key === 'c' && !control && this.comments) this.addComment();
		else if (key === 'enter' && nodes.length === 1) this.$emit('open', nodes[0]);
		else if (key === 'q' && !control && this.movable) this.straighten();
		else if (e.shiftKey && !control && this.movable && alignKeys[key]) this.align(alignKeys[key]);
		else if (control && key === 'c') {
			if (nodes.length) this.edit({ kind: 'copy', nodes: nodes.slice() });
		} else if (!this.editable) handled = false;
		else if (key === 'delete' || key === 'backspace') {
			if (nodes.length || this.edgeSelection.length)
				this.edit({ kind: 'delete', nodes: nodes.slice(), edges: this.edgeSelection.slice() });
		} else if (control && key === 'z') this.$emit(e.shiftKey ? 'redo' : 'undo');
		else if (control && key === 'y') this.$emit('redo');
		else if (control && (key === 'x' || key === 'd')) {
			if (nodes.length) this.edit({ kind: key === 'x' ? 'cut' : 'duplicate', nodes: nodes.slice() });
		} else if (control && key === 'v') this.edit({ kind: 'paste', x: Math.round(at.x), y: Math.round(at.y) });
		else handled = false;

		if (!handled) return;
		e.preventDefault();
		e.stopPropagation();
	}
}
</script>
<style lang="scss" scoped>
.graph {
	position: relative;
	width: 100%;
	min-width: 0;
	height: 100%;
	box-sizing: border-box;
	overflow: hidden;
	outline: none;
	font-size: 13px;
	color: #dfe3e8;
	background-color: #1b1e22;
	background-image: linear-gradient(90deg, #2a2e34 1px, transparent 1px),
		linear-gradient(#2a2e34 1px, transparent 1px), linear-gradient(90deg, #21252a 1px, transparent 1px),
		linear-gradient(#21252a 1px, transparent 1px);
	border-top: 1px solid #15181b;
	border-bottom: 1px solid #15181b;
}
.graph.panning {
	cursor: grabbing;
}
.graph:focus-visible {
	border-color: #65b5ed;
}
.canvas {
	position: absolute;
	left: 0;
	top: 0;
	transform-origin: 0 0;
}
.wires {
	position: absolute;
	left: 0;
	top: 0;
	pointer-events: none;
}
.wire-label {
	position: absolute;
	transform: translate(-50%, -50%);
	padding: 0 5px;
	font-size: 12px;
	line-height: 16px;
	white-space: nowrap;
	color: #dfe3e8;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	z-index: 1;
}
.wire-rank {
	position: absolute;
	min-width: 14px;
	padding: 0 3px;
	box-sizing: border-box;
	font-size: 11px;
	line-height: 13px;
	text-align: center;
	color: #abb3bd;
	background-color: #1b1e22;
	border: 1px solid #8a9096;
	border-radius: 7px;
	z-index: 1;
}
.wire-rank.selected {
	color: #ffffff;
}
.wire-label.selected {
	border-color: #65b5ed;
}
.wire-label.live {
	border-color: #53edc2;
}
.node {
	position: absolute;
	min-width: 150px;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 2px 6px rgba(0, 0, 0, 0.45);
}
.node.selected {
	border-color: #65b5ed;
	box-shadow: 0 0 0 1px #65b5ed, 0 2px 6px rgba(0, 0, 0, 0.45);
}
.node.selected .head,
.node.selected .far-title {
	background-color: #34506a;
}
.head.texture,
.far-title.texture {
	background-color: #2f5a3a;
}
.head.input,
.far-title.input {
	background-color: #5a3463;
}
.head.parameter,
.far-title.parameter {
	background-color: #625a2a;
}
.head.operation,
.far-title.operation {
	background-color: #2f4a66;
}
.head.output,
.far-title.output {
	background-color: #6a2e2e;
}
.head.prefab,
.far-title.prefab {
	background-color: #6b4a22;
}
.head.object,
.far-title.object {
	background-color: #5a2024;
}
.node.live {
	border-color: #53edc2;
}
.node.live .head {
	background-color: #2e5249;
}
.head {
	position: relative;
	padding: 0 8px;
	font-weight: 500;
	white-space: nowrap;
	background-color: #3a3f46;
	border-bottom: 1px solid #15181b;
	border-radius: 3px 3px 0 0;
}
.head.schematic {
	padding: 0 8px 3px 10px;
	font-weight: 700;
}
.head-row {
	display: flex;
	align-items: center;
	height: 24px;
}
.head-line {
	max-width: 260px;
	font-size: 11px;
	font-weight: 400;
	line-height: 15px;
	color: #c9ced5;
	overflow: hidden;
	text-overflow: ellipsis;
}
.value-line {
	position: relative;
	padding-left: 9px;
}
.value-line::before {
	content: '';
	position: absolute;
	left: 1px;
	top: 6px;
	width: 3px;
	height: 3px;
	background-color: #c9ced5;
	border-radius: 50%;
}
.realm {
	margin-left: 10px;
	font-size: 12px;

	.active {
		color: #ffe14d;
	}
	.off {
		opacity: 0.35;
	}
}
.node.input,
.node.output,
.node.tag {
	min-width: 0;
}
// One-line nodes have their pin on one side and the arrow or the slanted end on the other.
.line {
	position: relative;
	height: 20px;
	padding: 0 11px 0 26px;
	font-size: 12px;
	line-height: 20px;
	white-space: nowrap;
}
.line.in {
	padding: 0 26px 0 11px;
}
.line-title {
	position: relative;
}
.node.selected .line {
	background-color: #34506a;
}
.arrow {
	position: absolute;
	left: 0;
	top: 0;
	width: 20px;
	height: 20px;
	border-radius: 3px 0 0 3px;

	&::before {
		content: '';
		position: absolute;
		left: 7px;
		top: 5px;
		border-left: 8px solid #1b1e22;
		border-top: 5px solid transparent;
		border-bottom: 5px solid transparent;
	}
}
.line.in .arrow {
	left: auto;
	right: 0;
	border-radius: 0 3px 3px 0;
}
// A tag's box and its skewed end draw the outline together, so the node itself has none.
.node.tag,
.node.tag .line {
	background-color: transparent;
	border-color: transparent;
	box-shadow: none;
}
.tag-box,
.tag-end {
	position: absolute;
	top: -1px;
	height: 22px;
	box-sizing: border-box;
	background-color: #292d32;
	border: 1px solid #15181b;
}
.tag-box {
	left: 16px;
	right: -1px;
	border-left: none;
	border-radius: 0 4px 4px 0;
}
.tag-end {
	left: 7px;
	width: 18px;
	border-right: none;
	transform: skewX(-35deg);

	span {
		position: absolute;
		left: 0;
		top: 0;
		width: 7px;
		height: 20px;
	}
}
.line.in .tag-box {
	left: -1px;
	right: 16px;
	border-left: 1px solid #15181b;
	border-right: none;
	border-radius: 4px 0 0 4px;
}
.line.in .tag-end {
	left: auto;
	right: 7px;
	border-left: none;
	border-right: 1px solid #15181b;

	span {
		left: auto;
		right: 0;
	}
}
.node.live .tag-box,
.node.live .tag-end {
	border-color: #53edc2;
}
.node.selected .tag-box,
.node.selected .tag-end {
	top: -2px;
	height: 24px;
	background-color: #34506a;
	border-color: #65b5ed;
	border-width: 2px;
}
// Covers the node when zoomed out, where the head text is too small to read. It does not change the node size, and
// presses go through to the pins under it.
.far-title {
	position: absolute;
	left: 0;
	top: 0;
	right: 0;
	bottom: 0;
	padding: 2px 6px;
	box-sizing: border-box;
	overflow: hidden;
	line-height: 1.15;
	text-align: center;
	word-wrap: break-word;
	color: #dfe3e8;
	background-color: #3a3f46;
	border-radius: 3px;
	pointer-events: none;
}
.node.live .far-title {
	background-color: #2e5249;
}
.head.movable,
.body.movable,
.line.movable {
	cursor: move;
}
.body .value {
	cursor: default;
}
.graph.over-dot,
.graph.over-dot .node * {
	cursor: crosshair;
}
.grow {
	flex: 1;
	min-width: 0;
	overflow: hidden;
}
.badge {
	margin-left: 6px;
	padding: 0 4px;
	font-size: 11px;
	font-weight: normal;
	line-height: 14px;
	color: #abb3bd;
	border: 1px solid #abb3bd;
	border-radius: 2px;
}
.body {
	display: flex;
	align-items: flex-start;
	padding: 3px 0 4px;
}
.pins {
	display: flex;
	flex-direction: column;
	align-items: flex-start;
}
.pins.outputs {
	align-items: flex-end;
}
.value {
	flex: 1;
	display: flex;
	align-items: center;
	justify-content: center;
	min-height: 20px;
	padding: 0 6px;
	overflow: hidden;
}
.far .value,
.far .pin .label {
	visibility: hidden;
}
.pin {
	display: flex;
	align-items: center;
	height: 20px;
	padding-right: 8px;
	font-size: 12px;
	white-space: nowrap;
	color: #c9ced5;
}
.outputs .pin {
	padding-right: 0;
	padding-left: 8px;
}
.pin.starts-group {
	margin-top: 10px;
}
.pin.bare {
	position: absolute;
	left: 0;
	top: 0;
	width: 8px;
	padding: 0;
}
.head .pin.bare {
	height: 24px;
}
.pin.bare.out {
	left: auto;
	right: 0;
	justify-content: flex-end;
}
.pin:hover,
.pin.target {
	background-color: #3a4048;
}
.pin.incompatible {
	opacity: 0.35;
}
.pin.compatible .label {
	color: #fff;
	text-decoration: underline;
}
.pin.connected .label {
	color: #dfe3e8;
}
.pin.bare:hover,
.pin.bare.target {
	background-color: transparent;
}
.pin.bare:hover .dot,
.pin.bare.compatible .dot {
	box-shadow: 0 0 0 2px rgba(255, 255, 255, 0.4);
}
.pin.bare.target .dot {
	box-shadow: 0 0 0 3px #ffffff;
}
// Dots sit on the node border so wires meet the edge of the node.
.dot {
	flex-shrink: 0;
	width: 10px;
	height: 10px;
	margin: 0 6px 0 -6px;
	border: 2px solid #8a9096;
	box-sizing: border-box;
	border-radius: 50%;
}
.outputs .dot,
.pin.out .dot {
	margin: 0 -6px 0 6px;
}
// Presses inside the frame reach the board, so a marquee can start there. The strip above it takes presses.
.comment-frame {
	position: absolute;
	box-sizing: border-box;
	background-color: rgba(101, 181, 237, 0.05);
	border: 1px solid #7d848c;
	border-top: none;
	border-radius: 0 0 4px 4px;
	pointer-events: none;
}
.comment {
	position: absolute;
	box-sizing: border-box;
	padding: 2px 8px 3px;
	transform: translateY(-100%);
	font-size: 12px;
	line-height: 16px;
	color: #abb3bd;
	background-color: rgba(41, 45, 50, 0.85);
	border: 1px solid #7d848c;
	border-radius: 4px 4px 0 0;

	.title {
		overflow: hidden;
		text-overflow: ellipsis;
		font-weight: 500;
		white-space: nowrap;
		color: #dfe3e8;
	}
	.text {
		word-wrap: break-word;
	}
	.comment-edit > * {
		flex: none;
	}
	input,
	textarea {
		display: block;
		width: 100%;
		margin: 1px 0;
		box-sizing: border-box;
	}
}
.comment.editing {
	z-index: 2;
}
.comment.movable {
	cursor: move;
}
.comment.selected,
.comment-frame.selected {
	border-color: #65b5ed;
}
.marquee {
	position: absolute;
	border: 1px solid #65b5ed;
	background-color: rgba(101, 181, 237, 0.12);
	pointer-events: none;
}
.reason {
	position: absolute;
	padding: 2px 6px;
	color: #fff;
	background-color: #5a2a2c;
	border: 1px solid #e07a7a;
	border-radius: 3px;
	pointer-events: none;
	white-space: nowrap;
}
.tip {
	position: absolute;
	max-width: 360px;
	padding: 3px 6px;
	font-size: 12px;
	line-height: 16px;
	color: #dfe3e8;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	box-shadow: 0 4px 12px rgba(0, 0, 0, 0.5);
	pointer-events: none;
	z-index: 2;
}
.find {
	position: absolute;
	top: 6px;
	right: 6px;
	display: flex;
	align-items: center;
	padding: 3px;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	z-index: 1;

	.query {
		flex: none;
	}
	input {
		width: 160px;
		margin: 0;
	}
	.count {
		min-width: 52px;
		padding: 0 6px;
		color: #abb3bd;
		font-size: 12px;
		text-align: right;
	}
}
.menu {
	position: absolute;
	width: 220px;
	padding: 4px;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	box-shadow: 0 4px 12px rgba(0, 0, 0, 0.5);
	z-index: 1;

	.query {
		flex: none;
		margin-bottom: 4px;
	}
	input {
		width: 100%;
		margin: 0;
		box-sizing: border-box;
	}
	.items {
		max-height: 220px;
		overflow: auto;
	}
	.items::-webkit-scrollbar {
		width: 8px;
	}
	.items::-webkit-scrollbar-thumb {
		background-color: #4a5058;
		border-radius: 4px;
	}
	.item {
		padding: 3px 6px;
		cursor: default;
	}
	.item .row {
		display: flex;
	}
	// The press must target the .item itself, or its @mousedown does not run in Gameface.
	.item > * {
		pointer-events: none;
	}
	.item.active {
		color: #fff;
		background-color: #3a4048;
	}
	.item.disabled {
		color: #7d848c;
	}
	.why {
		color: #abb3bd;
		font-size: 12px;
		line-height: 15px;
		white-space: normal;
	}
	.category,
	.empty {
		color: #abb3bd;
		font-size: 12px;
	}
	.empty {
		padding: 3px 6px;
	}
}
.item-menu {
	width: 230px;

	.items {
		max-height: 330px;
	}
	.item .grow {
		display: block;
		overflow: hidden;
		white-space: nowrap;
		text-overflow: ellipsis;
	}
	.item .category {
		flex-shrink: 0;
		margin-left: 10px;
	}
	.item:hover {
		color: #fff;
		background-color: #3a4048;
	}
	.item.disabled:hover {
		color: #7d848c;
		background-color: transparent;
	}
	.item.starts-group {
		margin-top: 3px;
		padding-top: 6px;
		border-top: 1px solid #3a4048;
	}
}
.zoom {
	position: absolute;
	right: 8px;
	bottom: 6px;
	color: #7d848c;
	font-size: 12px;
	pointer-events: none;
}
</style>
