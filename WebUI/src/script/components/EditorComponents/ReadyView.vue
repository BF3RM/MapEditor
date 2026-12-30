<template>
	<div class="ready-overlay" :style="offset">
		<template v-if="camera">
			<PointerLabel v-if="output && pointer" :x="pointer.x" :y="pointer.y" :text="hint" />
			<div v-for="wire in wires" :key="wire.id" class="wire" :style="wire.style">
				<div class="arrow"></div>
			</div>
			<div v-for="line in lines" :key="line.id" class="direction" :style="line.style">
				<div v-if="line.arrow" class="arrow"></div>
			</div>
			<div
				v-for="mark in markers"
				:key="'symbol-' + mark.item.id"
				class="mark"
				:data-id="mark.item.id"
				:class="{
					selected: mark.selected,
					muted: !inMode(mark.item),
					dot: mark.dot,
					warning: mark.warning,
					possible: output && mark.target,
					dim: output && !mark.target && !mark.selected
				}"
				:style="at(mark)"
				:title="mark.members.map((member) => member.name).join(', ')"
				@mousedown.left.stop="pick(mark)"
				@mouseenter="hover = mark.target"
				@mouseleave="hover = null"
			>
				<img v-if="!mark.dot" :src="readyIcon(mark.item.type)" />
				<div v-if="mark.members.length > 1" class="count">{{ mark.members.length }}</div>
				<div
					v-if="mark.selected || ['flag', 'station', 'ctf'].includes(mark.item.type)"
					class="caption"
				>
					{{ mark.item.name }}
				</div>
				<div v-if="mark.warning" class="alert">!</div>
				<div
					v-if="mark.selected && inMode(mark.item) && !output && definitions[mark.item.type].outputs"
					class="pin"
					title="Drag to connect"
					@mousedown.left.stop="startLink(mark.item)"
				></div>
			</div>
			<template v-if="selection && !output">
				<TransformHandle
					v-if="mode !== 'select' && selection.type !== 'score'"
					:camera="camera"
					:mode="mode"
					:position="position"
					:width="screen.width"
					:height="screen.height"
					:turns="['turn']"
					:begin="begin"
				/>
				<div
					v-for="(knob, i) in knobs"
					:key="i"
					class="knob"
					:title="knob.title"
					:style="at(knob)"
					@mousedown.left.stop="resize($event, knob)"
				></div>
			</template>
		</template>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { MathUtils, Vector3 } from 'three';
import { desktopWindows } from '@/script/modules/DesktopWindows';
import PointerLabel from '@/script/components/widgets/PointerLabel.vue';
import { trackDrag } from '@/script/modules/Drag';
import { levelView } from '@/script/modules/LevelView';
import type { Outline } from '@/script/modules/OutlineEditor';
import { canJoin, definitions, ladderHeights, readyIcon } from '@/script/modules/ReadyDefinitions';
import {
	editReady,
	inMode,
	linkTarget,
	pickReady,
	ready,
	ReadyObject,
	selectedObject,
	startLink
} from '@/script/modules/ReadyObjects';
import { signals } from '@/script/modules/Signals';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { projectPoint, PreviewCameraView } from './EnginePreview';
import TransformHandle, { Axis, HandleDrag, lineStyle } from './TransformHandle.vue';

interface Pixel {
	x: number;
	y: number;
}

/** The symbol of an object, and of others that are at the same place of the screen. */
interface Marker extends Pixel {
	item: ReadyObject;
	members: ReadyObject[];
	selected: boolean;
	dot: boolean;
	warning: boolean;
	target: ReadyObject | null;
}

/** A point to drag that changes a setting. dx and dy are the pixels of one meter. */
interface Knob extends Pixel {
	title: string;
	key: string;
	value: number;
	dx: number;
	dy: number;
}

const OUTLINE_COLOR: Outline['color'] = [0.55, 0.9, 0.6];
const CIRCLE_POINTS = 48;
// Pixels between symbols that become one, and between the dots of spawns.
const SYMBOL_DISTANCE = 20;
const DOT_DISTANCE = 6;
const ARROW_METERS = 3;
// Meters. What is nearer to the camera, or behind it, is not shown.
const LEAST_DEPTH = 0.1;

// The setting that has the radius.
function radiusKey({ type, v }: ReadyObject) {
	return type === 'pickup' && v.kind !== 'ammo' ? 'reach' : 'radius';
}

// The radius that the view shows, or 0.
function radiusOf(item: ReadyObject) {
	const { type, v } = item;
	const isShown =
		['lamp', 'switch', 'pickup'].includes(type) ||
		v.shape === 'circle' ||
		(type === 'explosive' && v.explodes) ||
		(type === 'door' && v.opens === 'near') ||
		(type === 'base' && v.enemies);
	return isShown ? Number(v[radiusKey(item)]) : 0;
}

function hasCorners({ type, v }: ReadyObject) {
	return type === 'border' || v.shape === 'corners';
}

function isBox({ type, v }: ReadyObject) {
	return type === 'zone' || type === 'fog' || v.shape === 'box';
}

function boxAxes(rot: number) {
	const angle = MathUtils.degToRad(rot);
	const cos = Math.cos(angle);
	const sin = Math.sin(angle);
	return { right: { x: cos, y: 0, z: -sin }, forward: { x: sin, y: 0, z: cos } };
}

function outlineOf(item: ReadyObject): Outline | null {
	const { id, x, y, z, points } = item;
	if (points && hasCorners(item)) return { id, points, color: OUTLINE_COLOR };

	if (isBox(item)) {
		const { right, forward } = boxAxes(item.rot);
		const width = Number(item.v.w) / 2;
		const depth = Number(item.v.d) / 2;
		const offsets = [
			[width, depth],
			[width, -depth],
			[-width, -depth],
			[-width, depth]
		];
		const corners = offsets.map(([w, d]) => ({
			x: x + w * right.x + d * forward.x,
			z: z + w * right.z + d * forward.z
		}));
		return { id, points: corners, color: OUTLINE_COLOR, height: y, ceiling: y + Number(item.v.h) };
	}

	const radius = radiusOf(item);
	if (!radius) return null;

	const circle = Array.from({ length: CIRCLE_POINTS }, (_, index) => {
		const angle = (index / CIRCLE_POINTS) * 2 * Math.PI;
		return { x: x + radius * Math.cos(angle), z: z + radius * Math.sin(angle) };
	});
	return { id, points: circle, color: OUTLINE_COLOR, height: y };
}

// The symbols, areas and handles of the ready-made objects over the level. Nothing of them is in the level itself.
@Component({ components: { PointerLabel, TransformHandle } })
export default class ReadyView extends Vue {
	@Prop() symbols!: boolean;
	/** Whether to show the areas and lines of all objects, not only of the selected ones. */
	@Prop() areas!: boolean;
	/** The symbols end at this many meters. 0 is no end. */
	@Prop() distance!: number;
	readyIcon = readyIcon;
	inMode = inMode;
	definitions = definitions;
	startLink = startLink;
	pointer: Pixel | null = null;
	hover: ReadyObject | null = null;
	screen = desktopWindows;
	camera: PreviewCameraView | null = null;
	mode = 'translate';
	/** The selected object while a drag changes it. */
	preview: ReadyObject | null = null;
	connections: { disconnect(): void }[] = [];

	mounted() {
		document.addEventListener('mousemove', this.movePointer);
		document.addEventListener('mouseup', this.release);
		this.connections = [
			signals.gizmoChanged.connect(this.readCamera),
			signals.gizmoModeChanged.connect(this.readCamera)
		];
		this.readCamera();
		this.showOutlines();
	}

	beforeDestroy() {
		document.removeEventListener('mousemove', this.movePointer);
		document.removeEventListener('mouseup', this.release);
		ready.output = '';
		this.connections.forEach((connection) => connection.disconnect());
		window.editor.outlineEditor.hide(this);
	}

	@Watch('objects')
	readCamera() {
		if (!ready.objects.length) return;

		const { camera, gizmoMode } = window.editor.threeManager;
		const view = new LinearTransform().setFromMatrix(camera.matrixWorld);
		this.camera = Object.freeze({ ...view, fov: MathUtils.degToRad(camera.fov) });
		this.mode = gizmoMode;
	}

	/** The output that waits for a target. */
	get output() {
		return ready.output;
	}

	movePointer(e: MouseEvent) {
		if (this.output) this.pointer = { x: e.clientX, y: e.clientY };
	}

	// The end of a drag from the pin.
	release(e: MouseEvent) {
		if (e.button === 0 && this.output && this.hover) pickReady(this.hover);
	}

	@Watch('output')
	clearPointer() {
		this.pointer = null;
		this.hover = null;
	}

	get hint() {
		const target = this.hover;
		if (!target) return 'Pick a blue symbol or an object in the Outliner. Escape cancels.';
		const actions = definitions[target.type].actions!;
		const output = definitions[this.selection!.type].outputs![this.output];
		return output + ': ' + Object.values(actions)[0] + ' ' + target.name;
	}

	get selection() {
		const item = this.preview || selectedObject();
		return item && inMode(item) ? item : undefined;
	}

	// During a drag, what belongs to the selected object moves with it, as the server does it at the end.
	get objects() {
		const { preview } = this;
		const start = selectedObject();
		if (!preview || !start) return ready.objects;

		const turn = preview.rot - start.rot;
		const cos = Math.cos(MathUtils.degToRad(turn));
		const sin = Math.sin(MathUtils.degToRad(turn));
		return ready.objects.map((item) => {
			if (item.id === preview.id) return preview;
			if (item.parent !== preview.id) return item;

			const dx = item.x - start.x;
			const dz = item.z - start.z;
			return {
				...item,
				x: preview.x + dx * cos + dz * sin,
				y: preview.y + item.y - start.y,
				z: preview.z + dz * cos - dx * sin,
				rot: item.rot + turn
			};
		});
	}

	// The game camera fills the screen, and the panel shows a part of it.
	get offset() {
		const { width, height } = this.screen;
		return {
			width: width + 'px',
			height: height + 'px',
			left: (-(1 + levelView.left) * width) / 2 + 'px',
			top: (-(1 - levelView.top) * height) / 2 + 'px'
		};
	}

	get position() {
		const { x, y, z } = this.selection!;
		return new Vector3(x, y, z);
	}

	project(point: { x: number; y: number; z: number }) {
		return projectPoint(this.camera!, this.screen.width, this.screen.height, point);
	}

	at({ x, y }: Pixel) {
		return { left: x + 'px', top: y + 'px' };
	}

	// The areas and lines of the selected object, its flag or base, and what belongs to that.
	hasDetails(item: ReadyObject) {
		if (!inMode(item)) return false;
		if (this.areas) return true;

		const selected = this.selection;
		if (!selected) return false;
		const set = selected.parent || selected.id;
		return item.id === selected.id || item.id === set || item.parent === set;
	}

	get markers() {
		const markers: Marker[] = [];
		if (!this.camera) return markers;

		const problems = new Set(ready.problems.map((problem) => problem.id));
		for (const item of this.objects) {
			const selected = item.id === ready.selected;
			if (item.type === 'score' || (!this.symbols && !selected && !this.output)) continue;

			const { x, y, depth } = this.project(item);
			if (depth < LEAST_DEPTH || (this.distance && depth > this.distance)) continue;
			if (x < 0 || y < 0 || x > this.screen.width || y > this.screen.height) continue;

			const warning = problems.has(item.id);
			const dot = item.type === 'spawn' && !!item.parent && !warning && !selected && !this.hasDetails(item);
			const target = this.output && linkTarget(item) ? item : null;
			const marker = markers.find((other) => {
				const distance = dot && other.dot ? DOT_DISTANCE : SYMBOL_DISTANCE;
				return Math.hypot(x - other.x, y - other.y) < distance;
			});

			if (!marker) {
				markers.push({ item, x, y, selected, members: [item], dot, warning, target });
				continue;
			}

			marker.members.push(item);
			marker.target ||= target;
			marker.warning ||= warning;
			if (marker.selected) continue;
			const prefer = inMode(item) && (!inMode(marker.item) || (marker.dot && !dot));
			if (selected || target || prefer) {
				Object.assign(marker, { item, x, y, selected, dot });
			}
		}
		return markers;
	}

	// More clicks on one symbol go through the objects under it.
	pick({ members, target }: Marker) {
		if (this.output) {
			if (target) pickReady(target);
			return;
		}
		const index = members.findIndex((member) => member.id === ready.selected);
		pickReady(members[(index + 1) % members.length]);
	}

	// From each object to its flag or base, and an arrow in its direction.
	get lines() {
		const lines: { id: string; style: ReturnType<typeof lineStyle>; arrow: boolean }[] = [];
		const objects = new Map(this.objects.map((object) => [object.id, object]));

		for (const item of this.objects) {
			if (!this.hasDetails(item)) continue;
			const from = this.project(item);
			if (from.depth < LEAST_DEPTH) continue;

			const add = (id: string, point: { x: number; y: number; z: number }, arrow: boolean) => {
				const to = this.project(point);
				if (to.depth >= LEAST_DEPTH) lines.push({ id, style: lineStyle(from, to), arrow });
			};
			const parent = item.parent && objects.get(item.parent);
			if (parent) add(item.id, parent, false);

			if (canJoin(item.type) || ['ladder', 'door', 'camera', 'target'].includes(item.type)) {
				const angle = MathUtils.degToRad(item.rot);
				const x = item.x + Math.sin(angle) * ARROW_METERS;
				const z = item.z + Math.cos(angle) * ARROW_METERS;
				add(item.id + '-arrow', { x, y: item.y, z }, true);
			}
		}
		return lines;
	}

	get wires() {
		const wires: { id: string; style: ReturnType<typeof lineStyle> }[] = [];
		const objects = new Map(this.objects.filter(inMode).map((item) => [item.id, item]));
		for (const source of objects.values()) {
			for (const [index, link] of source.links.entries()) {
				if (!this.areas && source.id !== ready.selected && link.target !== ready.selected) continue;
				const target = objects.get(link.target);
				if (!target) continue;
				const from = this.project(source);
				const to = this.project(target);
				if (from.depth < LEAST_DEPTH || to.depth < LEAST_DEPTH) continue;

				wires.push({ id: source.id + '-wire-' + index, style: lineStyle(from, to) });
			}
		}

		if (this.output && this.selection && this.pointer) {
			const from = this.project(this.selection);
			const { left, top } = this.$el.getBoundingClientRect();
			const to = { x: this.pointer.x - left, y: this.pointer.y - top };
			if (from.depth >= LEAST_DEPTH) wires.push({ id: 'drawing', style: lineStyle(from, to) });
		}
		return wires;
	}

	get outlines() {
		return this.objects.filter(this.hasDetails).flatMap((item) => outlineOf(item) || []);
	}

	@Watch('outlines')
	showOutlines() {
		const { outlines, selection } = this;
		const { outlineEditor } = window.editor;
		if (!outlines.length) return outlineEditor.hide(this);

		outlineEditor.show(this, {
			outlines,
			edited: selection && hasCorners(selection) ? selection.id : undefined,
			onChange: (id, points) => editReady(this.objects.find((object) => object.id === id)!, { points })
		});
	}

	get knobs() {
		const item = this.selection;
		const knobs: Knob[] = [];
		if (!item || !this.camera) return knobs;

		// A knob that many meters from the object, along an axis.
		const add = (title: string, key: string, meters: number, axis: { x: number; y: number; z: number }) => {
			const along = (distance: number) =>
				this.project({
					x: item.x + axis.x * distance,
					y: item.y + axis.y * distance,
					z: item.z + axis.z * distance
				});
			const { x, y, depth } = along(meters);
			const next = along(meters + 1);
			const dx = next.x - x;
			const dy = next.y - y;
			// Nobody can drag along an axis that points at the camera.
			if (depth < LEAST_DEPTH || Math.hypot(dx, dy) < 0.1) return;
			knobs.push({ x, y, title, key, value: meters, dx, dy });
		};

		const radius = radiusOf(item);
		if (radius) {
			const key = radiusKey(item);
			add('Radius', key, radius, { x: 1, y: 0, z: 0 });
			add('Radius', key, radius, { x: -1, y: 0, z: 0 });
			add('Radius', key, radius, { x: 0, y: 0, z: 1 });
			add('Radius', key, radius, { x: 0, y: 0, z: -1 });
		}
		if (isBox(item)) {
			const { right, forward } = boxAxes(item.rot);
			add('Width', 'w', Number(item.v.w) / 2, right);
			add('Depth', 'd', Number(item.v.d) / 2, forward);
		}
		if (item.v.h && item.v.shape !== 'circle') add('Height', 'h', Number(item.v.h), { x: 0, y: 1, z: 0 });
		if (item.type === 'ladder') add('Height', 'height', Number(item.v.height), { x: 0, y: 1, z: 0 });

		return knobs;
	}

	resize(e: MouseEvent, { key, value: start, dx: x, dy: y }: Knob) {
		const item = this.selection!;

		trackDrag(
			e,
			(dx, dy) => {
				const meters = start + (dx * x + dy * y) / (x * x + y * y);
				// The object is in the middle of its box.
				const size = key === 'w' || key === 'd' ? meters * 2 : meters;
				const least = ['w', 'd', 'h'].includes(key) ? 0.5 : 1;
				let value: number | string = Math.max(least, Math.round(size * 2) / 2);
				if (item.type === 'ladder') {
					const heights = ladderHeights[String(item.v.style)];
					const distance = (height: number) => Math.abs(height - meters);
					value = String(heights.reduce((a, b) => (distance(a) < distance(b) ? a : b)));
				}
				this.preview = { ...item, v: { ...item.v, [key]: value } };
			},
			(released) => {
				if (released && this.preview) editReady(item, { v: { [key]: this.preview.v[key] } });
				this.preview = null;
			}
		);
	}

	// As beginGizmoDrag of THREEManager, for the selected ready-made object.
	begin(e: MouseEvent, name: Axis, axis: Vector3): HandleDrag | null {
		const item = this.selection!;
		const { mode } = this;
		const { threeManager: manager, terrainBrush, outlineEditor } = window.editor;
		if (e.button !== 0 || e.altKey || manager.isGizmoDragging) return null;
		if (terrainBrush.active || outlineEditor.takesPress) return null;
		if (item.type === 'water' && (name !== 'up' || mode !== 'translate')) return null;
		if (mode === 'scale' && !radiusOf(item)) return null;

		const controlsEnabled = manager.cameraControls.enabled;
		manager.cameraControls.enabled = false;
		manager.isGizmoDragging = true;
		window.vext.SendEvent('controlStart');

		const update = (amount: number, event: MouseEvent) => {
			if (mode === 'rotate') {
				this.preview = { ...item, rot: item.rot + amount };
			} else if (mode === 'scale') {
				const radius = Math.max(1, radiusOf(item) * amount);
				this.preview = { ...item, v: { ...item.v, [radiusKey(item)]: radius } };
			} else {
				const distance = event.ctrlKey ? Math.round(amount * 2) / 2 : amount;
				const { x, y, z } = new Vector3(item.x, item.y, item.z).addScaledVector(axis, distance);
				this.preview = { ...item, x, y, z };
			}
		};

		const end = (released: boolean) => {
			manager.cameraControls.enabled = controlsEnabled;
			manager.isGizmoDragging = false;
			window.vext.SendEvent('controlEnd');

			if (released && this.preview) {
				const { x, y, z, rot, v } = this.preview;
				if (item.type === 'water') editReady(item, { v: { height: y } });
				else if (mode === 'scale') editReady(item, { v: { [radiusKey(item)]: v[radiusKey(item)] } });
				else editReady(item, { x, y, z, rot });
			}
			this.preview = null;
		};
		return { update, end };
	}
}
</script>

<style lang="scss" scoped>
.ready-overlay {
	position: absolute;
	pointer-events: none;
}

.mark,
.knob {
	position: absolute;
	display: flex;
	align-items: center;
	justify-content: center;
	width: 22px;
	height: 22px;
	margin-left: -11px;
	margin-top: -11px;
	cursor: pointer;
	pointer-events: auto;
}
.mark img {
	width: 100%;
	height: 100%;
}
.selected {
	border: 2px solid #ffab4b;
	border-radius: 50%;
}
.dot,
.knob {
	width: 8px;
	height: 8px;
	margin-left: -4px;
	margin-top: -4px;
	border-radius: 50%;
	background: #8ce699;
}

.knob {
	border: 2px solid #121619;
	width: 12px;
	height: 12px;
	cursor: move;
}

.count,
.alert,
.caption {
	position: absolute;
	background: #191c20;
	padding: 1px 3px;
	font: 12px Roboto, sans-serif;
	color: white;
	white-space: nowrap;
}
.count {
	left: 16px;
	top: -6px;
	border-radius: 4px;
}
.caption {
	top: 24px;
}
.alert {
	right: 16px;
	top: -6px;
	background: #ffbf56;
	color: #14171b;
}

.pin {
	position: absolute;
	left: 26px;
	top: 5px;
	width: 14px;
	height: 14px;
	border-radius: 50%;
	border: 2px solid #14171a;
	background: #65b5ed;
	cursor: crosshair;
}
.mark.possible {
	border: 2px solid #65b5ed;
	border-radius: 50%;
	cursor: crosshair;
}
.mark.muted {
	opacity: 0.45;
}
.mark.muted.dot {
	background: #939ca6;
}
.mark.dim {
	opacity: 0.25;
}
.wire,
.direction {
	position: absolute;
	height: 2px;
	transform-origin: 0 50%;
	background: #8ce699;
}
.arrow {
	position: absolute;
	right: 0;
	top: -4px;
	width: 10px;
	height: 10px;
	border-top: 2px solid #8ce699;
	border-right: 2px solid #8ce699;
	transform: rotate(45deg);
}
.wire {
	background: #65b5ed;
}
.wire .arrow {
	right: 15px;
	border-color: #65b5ed;
}
</style>
