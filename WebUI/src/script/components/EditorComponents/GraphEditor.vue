<template>
	<div
		ref="board"
		class="graph"
		:class="{ far: zoom < 0.5 }"
		tabindex="0"
		:style="gridStyle"
		@contextmenu.prevent
		@keydown="key"
		@focusout="focusOut"
	>
		<canvas ref="wires" class="wires" :style="{ width: size.w + 'px', height: size.h + 'px' }"></canvas>
		<div class="canvas" :style="canvasStyle">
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
				v-for="node in nodes"
				:key="node.id"
				class="node"
				:data-node="node.id"
				:class="{ selected: selection.includes(node.id), live: node.live }"
				:style="nodeStyle(node)"
			>
				<div class="head" :class="{ movable }">
					<span class="grow">{{ node.title }}</span>
					<span v-if="node.badge" class="badge">{{ node.badge }}</span>
					<span v-if="node.live" class="badge">Live</span>
				</div>
				<div class="body">
					<div class="pins">
						<div
							v-for="pin in node.inputs"
							:key="pin.key"
							class="pin"
							:class="pinClass(node.id, 'in', pin.key)"
							:data-node="node.id"
							data-direction="in"
							:data-pin="pin.key"
							:title="pin.type"
						>
							<span class="dot" :class="pin.type"></span>
							<span class="label">{{ pin.label }}</span>
						</div>
					</div>
					<div class="value"><slot name="body" :node="node"></slot></div>
					<div class="pins outputs">
						<div
							v-for="pin in node.outputs"
							:key="pin.key"
							class="pin"
							:class="pinClass(node.id, 'out', pin.key)"
							:data-node="node.id"
							data-direction="out"
							:data-pin="pin.key"
							:title="pin.type"
						>
							<span class="label">{{ pin.label }}</span>
							<span class="dot" :class="pin.type"></span>
						</div>
					</div>
				</div>
			</div>
		</div>
		<div v-if="marquee" class="marquee" :style="marquee"></div>
		<div v-if="reason" class="reason" :style="{ left: pointer.x + 14 + 'px', top: pointer.y + 10 + 'px' }">
			{{ reason }}
		</div>
		<div v-if="menu" class="menu" :style="{ left: menu.x + 'px', top: menu.y + 'px' }" @mousedown.stop>
			<input
				ref="search"
				v-model="menu.query"
				placeholder="Search actions"
				aria-label="Search actions"
				@input="menu.index = 0"
				@keydown.stop="menuKey"
			/>
			<div class="items">
				<div
					v-for="(action, i) in menuActions"
					:key="action.key"
					class="item"
					:class="{ active: i === menu.index, disabled: !!action.disabled }"
					@mousemove="menu.index = i"
					@mousedown.prevent="create(action)"
				>
					<div class="row">
						<span class="grow">{{ action.label }}</span>
						<span class="category">{{ action.category }}</span>
					</div>
					<div v-if="action.disabled" class="why">{{ action.disabled }}</div>
				</div>
				<div v-if="!menuActions.length" class="empty">No matching actions</div>
			</div>
		</div>
		<div v-if="wireMenu" class="menu" :style="{ left: wireMenu.x + 'px', top: wireMenu.y + 'px' }" @mousedown.stop>
			<div class="item active" @mousedown.prevent="removeWire">Remove link</div>
		</div>
		<div v-if="finding" class="find" @mousedown.stop>
			<input
				ref="find"
				v-model="finding.query"
				placeholder="Find nodes"
				aria-label="Find nodes"
				@input="findNext(0)"
				@keydown.stop="findKey"
			/>
			<span class="count">{{ findCount }}</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type {
	GraphAction,
	GraphEdge,
	GraphEdit,
	GraphNode,
	GraphView,
	PinDirection,
	PinRef
} from '@/script/modules/Graph';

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
	curve: Point[];
	arrow: Point[];
	points: Point[];
	labelX: number;
	labelY: number;
}

type Gesture =
	| { kind: 'pan'; start: Point; panX: number; panY: number; moved: boolean; menu: boolean }
	| { kind: 'move'; start: Point; ids: string[]; dx: number; dy: number; moved: boolean; only: string }
	| { kind: 'marquee'; start: Point; end: Point; base: string[] }
	| { kind: 'wire'; anchor: PinRef; edge: string; target: PinRef | null; compatible: string[] };

const namedKeys: Record<number, string> = {
	8: 'backspace',
	9: 'tab',
	13: 'enter',
	27: 'escape',
	36: 'home',
	38: 'arrowup',
	40: 'arrowdown',
	46: 'delete',
	113: 'f2'
};

// Gameface can leave e.key undefined, so keys are identified by their key code.
function keyName(e: KeyboardEvent) {
	const code = e.keyCode || e.which;
	return namedKeys[code] || String.fromCharCode(code).toLowerCase();
}

const pinKey = (node: string, direction: PinDirection, pin: string) => node + '\n' + direction + '\n' + pin;

function curve(a: Point, b: Point, bend = 0) {
	const c = Math.max(40, Math.abs(b.x - a.x) / 2);
	return [a, { x: a.x + c, y: a.y + bend }, { x: b.x - c, y: b.y + bend }, b];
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

function strokeCurve(context: CanvasRenderingContext2D, curve: Point[], arrow: Point[]) {
	const [a, b, c, d] = curve;
	context.beginPath();
	context.moveTo(a.x, a.y);
	context.bezierCurveTo(b.x, b.y, c.x, c.y, d.x, d.y);
	arrow.forEach((p, i) => (i ? context.lineTo(p.x, p.y) : context.moveTo(p.x, p.y)));
	context.stroke();
}

function sample(p: Point[], steps = 24) {
	const points: Point[] = [];
	for (let i = 0; i <= steps; i++) {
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
	return points;
}

function distanceToSegment(p: Point, a: Point, b: Point) {
	const dx = b.x - a.x;
	const dy = b.y - a.y;
	const length = dx * dx + dy * dy;
	const t = length ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0;
	return Math.hypot(p.x - a.x - t * dx, p.y - a.y - t * dy);
}

@Component
export default class GraphEditor extends Vue {
	@Prop({ required: true }) nodes!: GraphNode[];
	@Prop({ required: true }) edges!: GraphEdge[];
	@Prop({ required: true }) selection!: string[];
	@Prop({ default: false }) editable!: boolean;
	@Prop({ default: false }) movable!: boolean;
	@Prop({ required: true }) actions!: (pin?: PinRef) => GraphAction[];
	@Prop({ required: true }) canConnect!: (output: PinRef, input: PinRef) => string;
	@Prop({ default: null }) view!: GraphView | null;

	panX = 0;
	panY = 0;
	zoom = 1;
	layout: Record<string, NodeLayout> = {};
	gesture: Gesture | null = null;
	pointer: Point = { x: 0, y: 0 };
	reason = '';
	edgeSelection: string[] = [];
	menu: { x: number; y: number; at: Point; pin?: PinRef; query: string; index: number } | null = null;
	wireMenu: { x: number; y: number; edge: string } | null = null;
	frame = 0;
	stopGesture: (() => void) | null = null;
	finding: { query: string; index: number } | null = null;
	size = { w: 0, h: 0 };
	observer: ResizeObserver | null = null;

	get gridStyle() {
		const size = 20 * this.zoom;
		return {
			backgroundSize: size + 'px ' + size + 'px',
			backgroundPosition: this.panX + 'px ' + this.panY + 'px'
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

	get wires(): Wire[] {
		const repeats: Record<string, number> = {};
		const wires: Wire[] = [];
		const labelled = new Set(this.edges.filter((edge) => edge.label).map((edge) => edge.from + '\n' + edge.to));
		for (const edge of this.edges) {
			if (!this.byId[edge.from] || !this.byId[edge.to]) continue;
			const pair = edge.from + '\n' + edge.to;
			const repeat = (repeats[pair] = (repeats[pair] ?? -1) + 1);

			if (edge.label && edge.from !== edge.to) {
				const opposite = labelled.has(edge.to + '\n' + edge.from);
				const lane = transition(
					this.box(edge.from),
					this.box(edge.to),
					(opposite ? LANE : 0) + repeat * REPEAT
				);
				wires.push({
					...edge,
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
			const p = curve(a, b, repeat * 24);
			const points = sample(p);
			const middle = points[points.length >> 1];
			wires.push({
				...edge,
				curve: p,
				arrow: [],
				points,
				labelX: middle.x,
				labelY: middle.y
			});
		}
		return wires;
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
			this.edgeSelection,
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

	get menuActions() {
		if (!this.menu) return [];
		const words = this.menu.query.toLowerCase().split(/\s+/).filter(Boolean);
		return this.actions(this.menu.pin).filter((action) => {
			const text = (action.label + ' ' + action.category + ' ' + (action.keywords || '')).toLowerCase();
			return words.every((word) => text.includes(word));
		});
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

	@Watch('panX')
	@Watch('panY')
	@Watch('zoom')
	viewChanged() {
		const view: GraphView = { panX: this.panX, panY: this.panY, zoom: this.zoom };
		this.$emit('view', view);
	}

	get popupOpen() {
		return !!this.menu || !!this.wireMenu || !!this.finding;
	}

	@Watch('popupOpen')
	popupToggled(open: boolean) {
		if (open) document.addEventListener('keydown', this.popupKey, true);
		else document.removeEventListener('keydown', this.popupKey, true);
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
			this.frameNodes([]);
		}
		this.draw();

		// Vue template listeners skip events from child elements when the event timeStamp is older than the listener,
		// and Gameface timestamps fail that check. Native listeners get every press, move and wheel over the nodes.
		const board = this.$refs.board as HTMLElement;
		board.addEventListener('mousedown', this.press);
		board.addEventListener('mousemove', this.hover);
		board.addEventListener('wheel', this.wheel, { passive: false });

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
		this.observer?.disconnect();
		window.removeEventListener('resize', this.resized);
		const board = this.$refs.board as HTMLElement;
		board.removeEventListener('mousedown', this.press);
		board.removeEventListener('mousemove', this.hover);
		board.removeEventListener('wheel', this.wheel);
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

		for (const wire of this.wires) {
			const selected = this.edgeSelection.includes(wire.id);
			context.strokeStyle = wire.live ? '#53edc2' : selected ? '#ffc878' : '#75a7e4';
			context.lineWidth = wire.live || selected ? 3 : 2;
			strokeCurve(context, wire.curve, wire.arrow);
		}
		if (this.provisional) {
			context.strokeStyle = this.reason ? '#e07070' : '#d7e3ef';
			context.lineWidth = 2;
			strokeCurve(context, this.provisional, []);
		}
	}

	boardSize() {
		const board = this.$refs.board as HTMLElement;
		return { w: board.clientWidth, h: board.clientHeight };
	}

	// Keeps the graph point at the centre of the board in place when the board changes size.
	resized() {
		const size = this.boardSize();
		if (!size.w || !size.h) return;
		if (this.size.w && this.size.h) {
			this.panX += (size.w - this.size.w) / 2;
			this.panY += (size.h - this.size.h) / 2;
		}
		this.size = size;
	}

	// Pin offsets do not change while nodes move, so the wires follow without measuring each frame.
	measure() {
		if (this.gesture?.kind === 'move') return;
		const board = this.$refs.board as HTMLElement;
		const layout: Record<string, NodeLayout> = {};
		board.querySelectorAll<HTMLElement>('.node').forEach((element) => {
			const origin = element.getBoundingClientRect();
			const pins: Record<string, Point> = {};
			element.querySelectorAll<HTMLElement>('.pin').forEach((pin) => {
				const ref = this.pinOf(pin)!;
				const dot = (pin.querySelector('.dot') as HTMLElement).getBoundingClientRect();
				pins[pinKey('', ref.direction, ref.pin)] = {
					x: Math.round((dot.left + dot.width / 2 - origin.left) / this.zoom),
					y: Math.round((dot.top + dot.height / 2 - origin.top) / this.zoom)
				};
			});
			layout[element.getAttribute('data-node')!] = { w: element.offsetWidth, h: element.offsetHeight, pins };
		});
		if (JSON.stringify(layout) !== JSON.stringify(this.layout)) this.layout = layout;
	}

	local(e: MouseEvent): Point {
		const rect = (this.$refs.board as HTMLElement).getBoundingClientRect();
		return { x: e.clientX - rect.left, y: e.clientY - rect.top };
	}

	toGraph(p: Point): Point {
		return { x: (p.x - this.panX) / this.zoom, y: (p.y - this.panY) / this.zoom };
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

	pinClass(node: string, direction: PinDirection, pin: string) {
		const g = this.gesture;
		const ref = { node, direction, pin };
		const classes: Record<string, boolean> = { connected: this.edgesAt(ref).length > 0 };
		if (g?.kind === 'wire' && direction !== g.anchor.direction) {
			const key = pinKey(node, direction, pin);
			classes.compatible = g.compatible.includes(key);
			classes.incompatible = !classes.compatible;
			classes.target = !!g.target && pinKey(g.target.node, g.target.direction, g.target.pin) === key;
		}
		return classes;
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
		this.wireMenu = null;
	}

	pressBoard(e: MouseEvent) {
		e.preventDefault();
		this.focus();
		this.closeMenus();
		const p = this.local(e);
		this.pointer = p;

		if (e.button === 1 || e.button === 2) {
			const wire = e.button === 2 && this.editable ? this.wireAt(p) : undefined;
			if (wire) {
				this.edgeSelection = [wire.id];
				this.wireMenu = { x: p.x, y: p.y, edge: wire.id };
				return;
			}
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
		const additive = e.shiftKey || e.ctrlKey;
		if (!additive) this.select([]);
		const selected = this.edgeSelection.includes(wire.id);
		if (e.ctrlKey && selected) this.edgeSelection = this.edgeSelection.filter((id) => id !== wire.id);
		else this.edgeSelection = additive && !selected ? [...this.edgeSelection, wire.id] : [wire.id];
	}

	// The board takes every press and finds the node, pin or wire label under it. Presses in the menus and the find box
	// are theirs: the @mousedown.stop on them does not run in Gameface for presses on their children.
	press(e: MouseEvent) {
		if (this.inPopup(e.target)) return;
		const element = this.itemAt(e.target);
		const pin = this.pinOf(element);
		const node = this.byId[element?.getAttribute('data-node') ?? ''];
		const wire = this.wires.find((wire) => wire.id === element?.getAttribute('data-edge'));

		if (pin && e.button === 0) this.pressPin(pin, e);
		else if (node && e.button === 0) this.pressNode(node, e);
		else if (wire && (e.button === 0 || e.button === 2)) this.pressLabel(wire, e);
		else this.pressBoard(e);
	}

	// Gameface may return '' or undefined instead of null for a missing attribute, so only a non-empty value counts.
	itemAt(target: EventTarget | null) {
		const board = this.$refs.board as HTMLElement;
		let element = target as HTMLElement | null;
		while (element && element !== board) {
			if (element.getAttribute && (element.getAttribute('data-node') || element.getAttribute('data-edge')))
				return element;
			element = element.parentElement;
		}
		return null;
	}

	inPopup(target: EventTarget | null) {
		const board = this.$refs.board as HTMLElement;
		let element = target as HTMLElement | null;
		while (element && element !== board) {
			if (element.classList?.contains('menu') || element.classList?.contains('find')) return true;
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

	pressLabel(wire: Wire, e: MouseEvent) {
		e.preventDefault();
		this.focus();
		this.closeMenus();
		if (e.button === 0) {
			this.selectWire(wire, e);
		} else if (this.editable) {
			const p = this.local(e);
			this.edgeSelection = [wire.id];
			this.wireMenu = { x: p.x, y: p.y, edge: wire.id };
		}
	}

	pressNode(node: GraphNode, e: MouseEvent) {
		e.preventDefault();
		this.focus();
		this.closeMenus();
		if (!e.shiftKey && !e.ctrlKey) this.edgeSelection = [];

		const selected = this.selection.includes(node.id);
		let ids = this.selection;
		if (e.ctrlKey) ids = selected ? ids.filter((id) => id !== node.id) : [...ids, node.id];
		else if (e.shiftKey) ids = selected ? ids : [...ids, node.id];
		else if (!selected) ids = [node.id];
		if (ids !== this.selection) this.select(ids);
		if (!this.movable || !ids.includes(node.id)) return;

		const only = !e.shiftKey && !e.ctrlKey && selected && ids.length > 1 ? node.id : '';
		this.begin(e, { kind: 'move', start: this.local(e), ids, dx: 0, dy: 0, moved: false, only });
	}

	pressPin(ref: PinRef, e: MouseEvent) {
		e.preventDefault();
		this.focus();
		this.closeMenus();
		const linked = this.edgesAt(ref);
		if (!this.editable) return;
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
			for (const pin of opposite === 'in' ? other.inputs : other.outputs) {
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
		let latest: MouseEvent | null = null;

		const apply = () => {
			this.frame = 0;
			if (latest) this.drag(latest);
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
			const a = this.toGraph(g.start);
			const b = this.toGraph(p);
			const left = Math.min(a.x, b.x);
			const right = Math.max(a.x, b.x);
			const top = Math.min(a.y, b.y);
			const bottom = Math.max(a.y, b.y);
			const inside = this.nodes
				.filter((node) => {
					const size = this.layout[node.id] || { w: 142, h: 60 };
					return node.x < right && node.x + size.w > left && node.y < bottom && node.y + size.h > top;
				})
				.map((node) => node.id);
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
			if (!g.moved && g.menu && this.editable && !this.itemAt(e.target)) {
				this.openMenu(this.local(e));
			}
		} else if (g.kind === 'move') {
			if (g.moved && (g.dx || g.dy)) {
				const positions = g.ids
					.filter((id) => this.byId[id])
					.map((id) => ({ id, x: this.byId[id].x + g.dx, y: this.byId[id].y + g.dy }));
				this.edit({ kind: 'move', positions });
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
		const cancelled = !!this.gesture || !!this.menu || !!this.wireMenu;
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
		if (!this.gesture) this.pointer = this.local(e);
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

	frameNodes(ids: string[]) {
		const nodes = ids.length ? this.nodes.filter((node) => ids.includes(node.id)) : this.nodes;
		if (!nodes.length) return;
		const board = this.$refs.board as HTMLElement;
		if (!board.clientWidth || !board.clientHeight) return;
		const left = Math.min(...nodes.map((node) => node.x));
		const top = Math.min(...nodes.map((node) => node.y));
		const right = Math.max(...nodes.map((node) => node.x + (this.layout[node.id]?.w || 142)));
		const bottom = Math.max(...nodes.map((node) => node.y + (this.layout[node.id]?.h || 60)));
		const margin = 40;
		const fit = Math.min(
			(board.clientWidth - margin) / (right - left),
			(board.clientHeight - margin) / (bottom - top)
		);
		this.zoom = Math.min(1, Math.max(0.2, fit));
		this.panX = board.clientWidth / 2 - ((left + right) / 2) * this.zoom;
		this.panY = board.clientHeight / 2 - ((top + bottom) / 2) * this.zoom;
	}

	openMenu(p: Point, pin?: PinRef) {
		const board = this.$refs.board as HTMLElement;
		this.menu = {
			x: Math.max(0, Math.min(p.x, board.clientWidth - 200)),
			y: Math.max(0, Math.min(p.y, board.clientHeight - 150)),
			at: this.toGraph(p),
			pin,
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
		const count = this.menuActions.length;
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

	removeWire() {
		const menu = this.wireMenu;
		this.wireMenu = null;
		this.focus();
		if (menu) this.edit({ kind: 'disconnect', edges: [menu.edge] });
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
		} else if (key === 'f' && !control) this.frameNodes(nodes);
		else if (key === 'home') this.frameNodes([]);
		else if (control && key === 'a') this.select(this.nodes.map((node) => node.id));
		else if (!this.editable) handled = false;
		else if (key === 'delete' || key === 'backspace') {
			if (nodes.length || this.edgeSelection.length)
				this.edit({ kind: 'delete', nodes: nodes.slice(), edges: this.edgeSelection.slice() });
		} else if (control && key === 'z') this.$emit(e.shiftKey ? 'redo' : 'undo');
		else if (control && key === 'y') this.$emit('redo');
		else if (control && (key === 'c' || key === 'x' || key === 'd')) {
			const kind = key === 'c' ? 'copy' : key === 'x' ? 'cut' : 'duplicate';
			if (nodes.length) this.edit({ kind, nodes: nodes.slice() });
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
	height: 260px;
	overflow: hidden;
	outline: none;
	background-color: #0d121b;
	background-image: linear-gradient(#17202c 1px, transparent 1px),
		linear-gradient(90deg, #17202c 1px, transparent 1px);
	border-top: 1px solid #2e3b4e;
	border-bottom: 1px solid #2e3b4e;
}
.graph:focus-visible {
	border-color: #ffc878;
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
	padding: 0 4px;
	font-size: 11px;
	line-height: 15px;
	white-space: nowrap;
	color: #d7e3ef;
	background-color: #161924;
	border: 1px solid #2e3b4e;
	border-radius: 3px;
	z-index: 1;
}
.wire-label.selected {
	border-color: #ffc878;
}
.wire-label.live {
	border-color: #53edc2;
}
.node {
	position: absolute;
	min-width: 142px;
	background-color: #242e3e;
	border: 1px solid #4d627e;
	border-radius: 5px;
}
.node.selected {
	border-color: #ffc878;
	box-shadow: 0 0 0 1px #ffc878;
}
.node.live {
	border-color: #53edc2;
}
.node.live .head {
	background-color: #16695f;
}
.head {
	display: flex;
	align-items: center;
	background-color: #3a4659;
	color: white;
	padding: 4px 8px;
	white-space: nowrap;
	border-radius: 4px 4px 0 0;
}
.head.movable {
	cursor: move;
}
.grow {
	flex: 1;
	min-width: 0;
	overflow: hidden;
}
.badge {
	margin-left: 6px;
	padding: 0 4px;
	font-size: 10px;
	line-height: 14px;
	border: 1px solid #a6bad2;
	border-radius: 3px;
}
.body {
	display: flex;
	align-items: flex-start;
	padding: 3px 0;
}
.pins {
	display: flex;
	flex-direction: column;
}
.value {
	flex: 1;
	display: flex;
	align-items: center;
	justify-content: center;
	min-height: 22px;
	padding: 0 4px;
	overflow: hidden;
}
.far .value,
.far .pin .label {
	visibility: hidden;
}
.pin {
	display: flex;
	align-items: center;
	padding: 2px 6px;
	font-size: 11px;
	line-height: 16px;
	white-space: nowrap;
	cursor: crosshair;
}
.pin:hover,
.pin.target {
	background-color: #303c50;
}
.pin.incompatible {
	opacity: 0.4;
}
.pin.compatible .label {
	color: #fff;
	text-decoration: underline;
}
.pin.connected .label {
	color: #74e9cf;
}
.dot {
	display: inline-block;
	width: 8px;
	height: 8px;
	margin: 0 5px;
	border: 2px solid #8fb4e0;
	box-sizing: border-box;
	border-radius: 50%;
}
.connected .dot {
	background-color: #8fb4e0;
}
.dot.float {
	border-radius: 0;
	transform: rotate(45deg);
	border-color: #9fdc8a;
}
.connected .dot.float {
	background-color: #9fdc8a;
}
.dot.state {
	border-radius: 1px;
	border-color: #c3a6e8;
}
.connected .dot.state {
	background-color: #c3a6e8;
}
.marquee {
	position: absolute;
	border: 1px dashed #ffc878;
	background-color: rgba(255, 200, 120, 0.08);
	pointer-events: none;
}
.reason {
	position: absolute;
	padding: 2px 6px;
	color: #fff;
	background-color: #5a2328;
	border: 1px solid #e07070;
	border-radius: 3px;
	pointer-events: none;
	white-space: nowrap;
}
.find {
	position: absolute;
	top: 6px;
	right: 6px;
	display: flex;
	align-items: center;
	padding: 2px;
	background-color: #1f2633;
	border: 1px solid #05070b;
	border-radius: 4px;
	z-index: 1;

	input {
		width: 160px;
		margin: 0;
	}
	.count {
		min-width: 52px;
		padding: 0 6px;
		color: #a6bad2;
		font-size: 11px;
		text-align: right;
	}
}
.menu {
	position: absolute;
	width: 200px;
	background-color: #1f2633;
	border: 1px solid #05070b;
	border-radius: 4px;
	box-shadow: 0 2px 8px rgba(0, 0, 0, 0.5);
	z-index: 1;

	input {
		width: 100%;
		margin: 0;
		box-sizing: border-box;
	}
	.items {
		max-height: 120px;
		overflow: auto;
	}
	.item {
		padding: 2px 8px;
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
		background-color: #2566a8;
	}
	.item.disabled {
		color: #7d8ea4;
	}
	.item.disabled.active {
		background-color: #303c50;
	}
	.why {
		color: #a6bad2;
		font-size: 11px;
		line-height: 14px;
		white-space: normal;
	}
	.category,
	.empty {
		color: #a6bad2;
		font-size: 11px;
	}
	.empty {
		padding: 2px 8px;
	}
}
</style>
