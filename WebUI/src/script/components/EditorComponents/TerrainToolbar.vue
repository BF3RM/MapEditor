<template>
	<!-- Terrain mode's tool options: shown under the main toolbar while terrain mode is on.
	     Gameface port rules apply: plain divs and <input type="text"> only (element-ui widgets and
	     <input type="range"> do not work in Gameface), <img> icons, no canvas. The wrapper is
	     click-through; the bar itself is a "window" so THREEManager's overUi() keeps clicks on it
	     from painting the terrain behind it. -->
	<div v-if="active" class="fx-terrain-anchor" :style="anchorStyle">
		<div id="terrain-toolbar" class="fx-terrain-window" @mousedown.stop @mouseup="refocus">
			<div class="tt-title">
				<img class="tt-icon" :src="icon" alt="" />
				<span>Terrain</span>
			</div>

			<div class="tt-group tt-ops">
				<div
					v-for="(item, index) in ops"
					:key="item.op"
					class="tt-op"
					:class="['tt-op-' + item.op, { active: op === item.op }]"
					:id="'terrain-op-' + item.op"
					v-tooltip="item.hint + ' (' + (index + 1) + ')'"
					@click="setOp(item.op)"
				>
					{{ item.label }}
				</div>
			</div>

			<div class="tt-group">
				<span class="tt-label">Size</span>
				<div
					class="tt-slider"
					id="terrain-size-slider"
					@mousedown.prevent="startSlide('radius', $event)"
					v-tooltip="'Brush radius in metres  ( [  /  ] )'"
				>
					<div class="tt-fill" :style="{ width: radiusPercent + '%' }"></div>
					<div class="tt-thumb" :style="{ left: radiusPercent + '%' }"></div>
				</div>
				<input
					id="terrain-size-input"
					class="tt-number"
					type="text"
					:value="radiusText"
					@keyup.enter="$event.target.blur()"
					@blur="commitNumber('radius', $event)"
				/>
				<span class="tt-unit">m</span>
			</div>

			<div class="tt-group">
				<span class="tt-label">Strength</span>
				<div
					class="tt-slider"
					id="terrain-strength-slider"
					@mousedown.prevent="startSlide('strength', $event)"
					v-tooltip="'Height change per second at the centre  ( Shift+[  /  Shift+] )'"
				>
					<div class="tt-fill" :style="{ width: strengthPercent + '%' }"></div>
					<div class="tt-thumb" :style="{ left: strengthPercent + '%' }"></div>
				</div>
				<input
					id="terrain-strength-input"
					class="tt-number"
					type="text"
					:value="strengthText"
					@keyup.enter="$event.target.blur()"
					@blur="commitNumber('strength', $event)"
				/>
				<span class="tt-unit">m/s</span>
			</div>

			<div class="tt-group tt-status">
				<span v-if="painting" class="tt-painting">painting</span>
				<span v-else>{{ strokeCount }} {{ strokeCount === 1 ? 'stroke' : 'strokes' }}</span>
			</div>

			<div class="tt-hint">LMB paint · Shift invert · [ ] size · Shift+[ ] strength · 1-4 tool · Esc exit</div>
			<div v-if="warning" id="terrain-warning" class="tt-warning" :class="{ flash: flashing }">
				<div class="tt-warning-text">{{ warning }}</div>
				<div v-if="serverFrozen" class="tt-warning-actions">
					<span v-if="boot" id="terrain-boot-armed" class="tt-armed">
						Armed: "{{ boot.projectName }}" loads with the next server start.
					</span>
					<div
						v-if="project !== null && (!boot || boot.id !== project)"
						id="terrain-boot-arm"
						class="tt-action"
						@click="armBoot(project)"
					>
						Load this project at the next server start
					</div>
					<span v-if="project === null" class="tt-armed">Save the project first (File &gt; Save as).</span>
					<div v-if="boot" id="terrain-boot-disarm" class="tt-action" @click="armBoot(-1)">Disarm</div>
				</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Vue, Component } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';
import { TERRAIN_LIMITS, TERRAIN_OPS, TerrainOp } from '@/script/modules/TerrainBrush';
import { RequestBootProjectMessage } from '@/script/messages/MessagesIndex';

// Both sliders are logarithmic: a 3 m brush and a 150 m brush both need fine control.
const RANGES = {
	radius: { min: TERRAIN_LIMITS.minRadius, max: 100 },
	strength: { min: 0.1, max: 20 }
};

type Field = 'radius' | 'strength';

@Component
export default class TerrainToolbar extends Vue {
	active = false;
	op: TerrainOp = 'raise';
	radius = 12;
	strength = 2;
	painting = false;
	strokeCount = 0;
	clientLive: boolean | null = null;
	serverLive: boolean | null = null;
	clientFrozen = false;
	serverFrozen = false;
	levelLoads = 0;
	serverLevelLoads = 0;
	foreignTerrain: string | null = null;
	foreignContent: string | null = null;
	projectCount: number | null = null;
	boot: { id: number; projectName: string } | null = null;
	project: number | null = null;
	flashing = false;
	private flashTimer: any = null;
	anchorTop = 46;
	anchorLeft = 0;
	anchorWidth = 0;
	ops = TERRAIN_OPS;
	sliding: Field | null = null;
	sliderEl: HTMLElement | null = null;

	private boundMove = this.onSlideMove.bind(this);
	private boundUp = this.onSlideUp.bind(this);
	private boundPlace = () => this.place();

	get icon(): string {
		// eslint-disable-next-line @typescript-eslint/no-var-requires
		return require('@/icons/editor/terrain.png');
	}

	mounted() {
		this.sync();
		window.addEventListener('resize', this.boundPlace);
		signals.terrainBrushChanged.connect(this.onBrushChanged.bind(this));
		signals.terrainLayerChanged.connect((count: number) => {
			this.strokeCount = count;
		});
	}

	beforeDestroy() {
		window.removeEventListener('resize', this.boundPlace);
		document.removeEventListener('mousemove', this.boundMove);
		document.removeEventListener('mouseup', this.boundUp);
	}

	private sync() {
		const brush = window.editor.terrainBrush;
		if (brush.active && !this.active) {
			this.place();
		}
		this.active = brush.active;
		this.op = brush.op;
		this.radius = brush.radius;
		this.strength = brush.strength;
		this.painting = brush.isPainting;
		this.strokeCount = brush.strokes.size;
		const status = brush.status;
		this.clientLive = status.clientLive;
		this.serverLive = status.serverLive;
		this.clientFrozen = status.clientFrozen;
		this.serverFrozen = status.serverFrozen;
		this.levelLoads = status.levelLoads;
		this.serverLevelLoads = status.serverLevelLoads;
		this.foreignTerrain = status.foreignTerrain;
		this.foreignContent = status.foreignContent;
		this.projectCount = status.projectCount;
		this.boot = status.boot;
		this.project = status.project;
	}

	armBoot(projectId: number) {
		window.vext.SendMessage(new RequestBootProjectMessage(projectId));
	}

	/**
	 * VU applies terrain edits on the first level a game process loads only (ext TerrainEdits.lua): past it,
	 * a realm's terrain is frozen. Painting is off then (it would change nothing, or not everywhere), and this
	 * says why and what brings editing back.
	 */
	get warning(): string {
		const pending =
			this.projectCount !== null
				? ' The loaded project has ' +
				  this.projectCount +
				  ' terrain stroke(s) that are not in it; they stay saved with the project and are applied when the server starts with it.'
				: '';
		if (this.foreignTerrain) {
			return (
				"Terrain painting is off on this level: it loads another level's terrain (" +
				this.foreignTerrain +
				", from the extra bundles a RealityMod map mounts), and VU's terrain editing crashes the game when one is loaded. Objects can still be edited."
			);
		}
		if (this.foreignContent) {
			return (
				"Terrain painting is off on this level: it loads extra content (" +
				this.foreignContent +
				", added by a content pack or another mod), and VU's terrain editing crashes the game client while any is loaded (VU issue #945). Objects can still be edited. Remove the extra bundles in the Bundle Manager to paint terrain."
			);
		}
		if (this.serverFrozen) {
			return (
				'Terrain painting is off: the server can no longer change its terrain. VU applies terrain edits only on the first level a server process loads, and this one has loaded ' +
				this.serverLevelLoads +
				' (a project load or round restart reloads the level). Every player sees the terrain the server has.' +
				pending +
				' To edit terrain again: load the project at the next server start (below), restart the server, and rejoin with a freshly started game.'
			);
		}
		if (this.clientFrozen) {
			return (
				'Terrain painting is off for you: your game can no longer change or show terrain edits. VU applies them only on the first level a game process loads, and your game has loaded ' +
				this.levelLoads +
				' (a project load or round restart while you were in, or an earlier server). The server and the other players are not affected. Restart your game and rejoin to edit terrain.'
			);
		}
		return '';
	}

	/**
	 * Over the viewport panel, under its title, not over the side panels; and under the standalone
	 * build's level picker, which sits top centre too.
	 */
	private place() {
		const viewport = document.getElementById('viewport-component');
		const rect = viewport ? viewport.getBoundingClientRect() : null;
		if (rect && rect.width > 0) {
			this.anchorLeft = Math.round(rect.left);
			this.anchorWidth = Math.round(rect.width);
			this.anchorTop = Math.round(rect.top + 30);
		} else {
			this.anchorLeft = 0;
			this.anchorWidth = 0;
			this.anchorTop = 46;
		}
		const bar = document.getElementById('standalone-bar');
		const barRect = bar ? bar.getBoundingClientRect() : null;
		if (barRect && barRect.height > 0 && barRect.bottom + 6 > this.anchorTop) {
			this.anchorTop = Math.round(barRect.bottom + 6);
		}
	}

	get anchorStyle(): Record<string, string> {
		const style: Record<string, string> = { top: this.anchorTop + 'px' };
		if (this.anchorWidth > 0) {
			style.left = this.anchorLeft + 'px';
			style.width = this.anchorWidth + 'px';
			style.right = 'auto';
		}
		return style;
	}

	private onBrushChanged(change?: any) {
		this.sync();
		if (change && change.refused) {
			this.flashing = true;
			clearTimeout(this.flashTimer);
			this.flashTimer = setTimeout(() => {
				this.flashing = false;
			}, 600);
		}
	}

	get radiusText(): string {
		return this.radius.toFixed(this.radius < 10 ? 1 : 0);
	}

	get strengthText(): string {
		return this.strength.toFixed(this.strength < 1 ? 2 : 1);
	}

	get radiusPercent(): number {
		return this.toPercent('radius', this.radius);
	}

	get strengthPercent(): number {
		return this.toPercent('strength', this.strength);
	}

	private toPercent(field: Field, value: number): number {
		const r = RANGES[field];
		const t = Math.log(Math.min(r.max, Math.max(r.min, value)) / r.min) / Math.log(r.max / r.min);
		return Math.round(t * 1000) / 10;
	}

	private fromFraction(field: Field, t: number): number {
		const r = RANGES[field];
		return r.min * Math.pow(r.max / r.min, Math.min(1, Math.max(0, t)));
	}

	setOp(op: TerrainOp) {
		window.editor.terrainBrush.setOp(op);
	}

	private apply(field: Field, value: number) {
		if (field === 'radius') {
			window.editor.terrainBrush.setRadius(value);
		} else {
			window.editor.terrainBrush.setStrength(value);
		}
	}

	startSlide(field: Field, e: MouseEvent) {
		this.sliding = field;
		this.sliderEl = e.currentTarget as HTMLElement;
		this.onSlideMove(e);
		document.addEventListener('mousemove', this.boundMove);
		document.addEventListener('mouseup', this.boundUp);
	}

	private onSlideMove(e: MouseEvent) {
		if (this.sliding === null || this.sliderEl === null) {
			return;
		}
		const rect = this.sliderEl.getBoundingClientRect();
		const t = rect.width > 0 ? (e.clientX - rect.left) / rect.width : 0;
		const value = this.fromFraction(this.sliding, t);
		// Round to what the number field shows, so the two always agree.
		const step = value < 1 ? 0.01 : value < 10 ? 0.1 : 1;
		this.apply(this.sliding, Math.round(value / step) * step);
	}

	private onSlideUp() {
		this.sliding = null;
		this.sliderEl = null;
		document.removeEventListener('mousemove', this.boundMove);
		document.removeEventListener('mouseup', this.boundUp);
		this.refocus();
	}

	commitNumber(field: Field, e: Event) {
		const input = e.target as HTMLInputElement;
		const value = parseFloat(String(input.value).replace(',', '.'));
		if (Number.isFinite(value)) {
			this.apply(field, value);
		}
		// Show the clamped value even when it did not change (a typed 0 comes back as the minimum).
		input.value = field === 'radius' ? this.radiusText : this.strengthText;
	}

	/** Hand the keyboard back to the viewport so [ ] and 1-4 work right after using the bar. */
	refocus(e?: MouseEvent) {
		const target = e && (e.target as HTMLElement);
		if (target && target.tagName && target.tagName.toUpperCase() === 'INPUT') {
			return;
		}
		const viewport = document.getElementById('viewport');
		if (viewport) {
			viewport.focus();
		}
	}
}
</script>

<style lang="scss" scoped>
.fx-terrain-anchor {
	position: absolute;
	top: 46px;
	left: 0;
	right: 0;
	display: flex;
	justify-content: center;
	pointer-events: none;
	z-index: 5;
}
.fx-terrain-window {
	pointer-events: auto;
	display: flex;
	flex-direction: row;
	flex-wrap: wrap;
	align-items: center;
	max-width: calc(100% - 16px);
	padding: 6px 10px;
	background-color: rgba(22, 25, 36, 0.92);
	border: 1px solid #05070b;
	border-radius: 8px;
	box-shadow: 0 4px 14px rgba(0, 0, 0, 0.5);
	color: #dfe4ea;
	font-size: 12px;
	user-select: none;
}
.tt-title {
	display: flex;
	align-items: center;
	font-weight: 700;
	font-size: 13px;
	margin-right: 12px;
	color: #fff;
}
.tt-icon {
	width: 18px;
	height: 18px;
	margin-right: 6px;
}
.tt-group {
	display: flex;
	align-items: center;
	margin-right: 14px;
	height: 28px;
}
.tt-ops {
	background-color: #1f2633;
	border-radius: 6px;
	overflow: hidden;
}
.tt-op {
	height: 28px;
	line-height: 28px;
	padding: 0 11px;
	cursor: pointer;
	border-right: 1px solid #05070b;
	color: #dfe4ea;
}
.tt-op:last-child {
	border-right: none;
}
.tt-op:hover {
	background-color: #2a3446;
}
.tt-op.active {
	color: #0b0e14;
	font-weight: 700;
}
.tt-op-raise.active {
	background-color: #59ff73;
}
.tt-op-lower.active {
	background-color: #ff8033;
}
.tt-op-flatten.active {
	background-color: #59bfff;
}
.tt-op-smooth.active {
	background-color: #ffe04d;
}
.tt-label {
	margin-right: 8px;
	color: #929ead;
	text-transform: uppercase;
	font-size: 11px;
	font-weight: 700;
}
.tt-slider {
	position: relative;
	width: 130px;
	height: 6px;
	border-radius: 3px;
	background-color: #0d1118;
	cursor: pointer;
	/* a taller hit area than the visible track */
	border-top: 11px solid transparent;
	border-bottom: 11px solid transparent;
	background-clip: padding-box;
}
.tt-fill {
	position: absolute;
	left: 0;
	top: 0;
	height: 6px;
	border-radius: 3px;
	background-color: #037fff;
}
.tt-thumb {
	position: absolute;
	top: -5px;
	width: 14px;
	height: 14px;
	margin-left: -7px;
	border-radius: 7px;
	background-color: #fff;
	box-shadow: 0 0 4px rgba(0, 0, 0, 0.6);
}
.tt-number {
	width: 46px;
	height: 24px;
	margin-left: 10px;
	padding: 0 6px;
	border: 1px solid #05070b;
	border-radius: 4px;
	background-color: #1f2633;
	color: #fff;
	font-size: 12px;
	text-align: right;
}
.tt-unit {
	margin-left: 4px;
	color: #929ead;
	width: 26px;
}
.tt-status {
	color: #929ead;
	min-width: 64px;
}
.tt-painting {
	color: #fff;
	font-weight: 700;
}
.tt-warning {
	flex-basis: 100%;
	margin-top: 4px;
	padding: 4px 8px;
	border-radius: 4px;
	background-color: rgba(180, 110, 20, 0.35);
	border: 1px solid rgba(255, 170, 60, 0.6);
	color: #ffd9a0;
	font-size: 11px;
	line-height: 1.35;
}
.tt-warning.flash {
	background-color: rgba(220, 120, 20, 0.75);
}
.tt-warning-actions {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
	margin-top: 4px;
}
.tt-armed {
	margin-right: 8px;
	color: #ffe9c4;
}
.tt-action {
	margin-right: 8px;
	padding: 2px 8px;
	border-radius: 4px;
	background-color: #1f2633;
	border: 1px solid rgba(255, 170, 60, 0.6);
	color: #fff;
	cursor: pointer;
}
.tt-action:hover {
	background-color: #2a3446;
}
.tt-hint {
	color: #6c7787;
	font-size: 11px;
}
</style>
