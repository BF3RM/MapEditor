<template>
	<EditorComponent id="viewport-component" title="Viewport">
		<!-- The tab already says what this is, so the header holds the viewport's tools. The
		     dock-controls class keeps clicks on them from picking the object behind. -->
		<template #header-actions>
			<span ref="tools" class="viewport-tools dock-controls">
				<!-- Standalone only. StandaloneUI and StandaloneProgress fill these. Vue renders
				     nothing inside them, so it leaves what they add alone. -->
				<span id="standalone-tools" class="standalone-tools" />
				<span id="standalone-progress-slot" class="standalone-progress-slot" />
				<span class="viewport-button" :class="{ open: showStats }" @click="showStats = !showStats">Stats</span>
				<span v-if="ready.error" class="viewport-button" :title="ready.error" @click="ready.error = ''">
					{{ ready.error }}
				</span>
				<span class="viewport-button" :class="{ open: areas }" @click="areas = !areas">All areas</span>
				<span v-if="ready.mode" class="overlay-menu">
					<span class="viewport-button" @click="modesOpen = !modesOpen">{{ modeName(ready.mode) }}</span>
					<span v-if="modesOpen" v-over-level class="overlay-popover">
						<span v-for="mode in ready.modes" :key="mode" class="row" @click="openMode(mode)">
							{{ modeName(mode) }}
						</span>
					</span>
				</span>
				<span v-if="ready.problems.length" class="overlay-menu">
					<span class="viewport-button warning" @click="problemsOpen = !problemsOpen">
						{{ ready.problems.length }} {{ ready.problems.length === 1 ? 'problem' : 'problems' }}
					</span>
					<span v-if="problemsOpen" v-over-level class="overlay-popover problems">
						<span
							v-for="(problem, index) in ready.problems"
							:key="index"
							class="row"
							@click="showProblem(problem.id)"
						>
							<span class="label">{{ problem.text }}</span>
							<span
								v-if="problem.action"
								class="viewport-button"
								@click.stop="
									problemsOpen = false;
									repair(problem.id, problem.action);
								"
							>
								{{ problem.fix }}
							</span>
						</span>
					</span>
				</span>
				<!-- Overlay visibility menu (GH #395). Markers are drawn natively every frame by
				     NativeViewport; without an off switch a level full of them sits permanently
				     between you and the geometry you are placing them against. -->
				<span ref="overlayMenu" class="overlay-menu">
					<span
						class="viewport-button"
						:class="{ open: menuOpen, off: !settings.enabled }"
						@click="toggleMenu"
					>
						Overlays<span class="caret"></span>
					</span>
					<span v-if="menuOpen" v-over-level class="overlay-popover">
						<span class="row master" @click="toggle('enabled')">
							<span class="box" :class="{ checked: settings.enabled }"><span class="tick" /></span>
							<span class="label">Show overlays</span>
						</span>
						<span class="sep" />
						<span
							v-for="cat in categories"
							:key="cat.key"
							v-tooltip="cat.hint"
							class="row"
							:class="{ muted: !settings.enabled }"
							@click="toggle(cat.key)"
						>
							<span class="box" :class="{ checked: settings[cat.key] }"><span class="tick" /></span>
							<span class="label">{{ cat.label }}</span>
						</span>
						<span class="sep" />
						<span class="row slider-row" :class="{ muted: !settings.enabled }">
							<span class="label">Draw distance</span>
							<span class="value">{{
								settings.maxDistance === 0 ? 'unlimited' : settings.maxDistance + 'm'
							}}</span>
						</span>
						<input
							class="overlay-slider"
							type="range"
							min="0"
							max="500"
							step="10"
							:value="settings.maxDistance"
							@input="setDistance($event)"
						/>
					</span>
				</span>
			</span>
		</template>
		<ReadyGraph v-if="visible && ready.graphOpen" />
		<ReadyView
			v-if="isUncovered && (settings.enabled || ready.output)"
			:symbols="settings.symbols"
			:areas="areas"
			:distance="settings.maxDistance"
		/>
		<TransformHandle
			v-if="isUncovered && handle"
			class="level-handle"
			:style="handle.offset"
			:camera="handle.camera"
			:mode="handle.mode"
			:space="handle.space"
			:width="screen.width"
			:height="screen.height"
			:can-place="canPlace"
			:begin="begin"
		/>
		<div v-show="showStats" id="stats" ref="stats" />
	</EditorComponent>
</template>

<script lang="ts">
import { Component, Prop, Watch } from 'vue-property-decorator';
import { MathUtils } from 'three';
import type { Matrix4, Vector3 } from 'three';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { WEBGL_AVAILABLE } from '@/script/modules/THREEManager';
import { desktopWindows } from '@/script/modules/DesktopWindows';
import TransformHandle from './TransformHandle.vue';
import type { Axis } from './TransformHandle.vue';
import type { PreviewCameraView } from './EnginePreview';
import EditorComponent from './EditorComponent.vue';
import ReadyGraph from './ReadyGraph.vue';
import ReadyView from './ReadyView.vue';
import { modeName, openReadyMode, ready, repair, selectReady } from '@/script/modules/ReadyObjects';
import { signals } from '@/script/modules/Signals';
import { dialogs } from '@/script/modules/Dialogs';
import { levelView, readLevelView } from '@/script/modules/LevelView';
import { afterLayout } from '@/script/modules/Utils';
import type { GIZMO_MODE } from '@/script/types/Enums';
import { keyName } from '@/script/modules/Graph';

// Session-scoped, NOT durable: Gameface starts each client run with an empty localStorage
// (verified — the key is gone after a client relaunch, though it does survive a WebUI reload,
// which is the common case while editing). Durable settings would need ext-side storage.
const STORAGE_KEY = 'mapeditor.overlaySettings';

interface OverlaySettings {
	enabled: boolean;
	selection: boolean;
	collision: boolean;
	highlight: boolean;
	symbols: boolean;
	scenery: boolean;
	others: boolean;
	maxDistance: number;
}

const DEFAULTS: OverlaySettings = {
	enabled: true,
	selection: true,
	collision: false,
	highlight: true,
	symbols: true,
	scenery: false,
	others: true,
	maxDistance: 0
};

interface LevelHandle {
	camera: PreviewCameraView;
	space: Matrix4;
	mode: GIZMO_MODE;
	offset: { left: string; top: string };
}

@Component({ components: { EditorComponent, TransformHandle, ReadyGraph, ReadyView } })
export default class ViewportComponent extends EditorComponent {
	@Prop({ default: true }) readonly visible!: boolean;
	private screen = desktopWindows;
	private canPlace = WEBGL_AVAILABLE;
	private handle: LevelHandle | null = null;
	private ready = ready;
	private modeName = modeName;
	private repair = repair;
	private areas = false;
	private modesOpen = false;
	private problemsOpen = false;
	private menuOpen = false;
	private showStats = false;
	private settings: OverlaySettings = { ...DEFAULTS };
	// Each entry needs a flag with the same key in NativeViewport.m_Overlays. A level of the game has hundreds of
	// lights, sounds and effects, so their symbols are off at first. Those that the author placed always show.
	private readonly categories = [
		{ key: 'selection', label: 'Selection boxes' },
		{
			key: 'collision',
			label: 'Selection collision',
			hint: 'What vehicles and objects collide with. It can differ for soldiers and bullets.'
		},
		{ key: 'highlight', label: 'Hover highlight' },
		{ key: 'symbols', label: 'Symbols' },
		{ key: 'scenery', label: 'Lights, sounds of the level' },
		{ key: 'others', label: 'Other authors' }
	];

	mounted() {
		signals.editor.Ready.connect(this.drawStats.bind(this));
		this.restore();
		// Push once on boot: the ext defaults to everything-on, so a restored "off" would
		// otherwise only take effect after the first manual toggle.
		signals.editor.Ready.connect(this.push.bind(this));
		signals.editor.Ready.connect(this.resized);
		signals.gizmoChanged.connect(this.drawHandle);
		window.addEventListener('resize', this.resized);
		document.addEventListener('mousedown', this.onMouseDown, true);
		document.addEventListener('keydown', this.onKey, true);
	}

	beforeDestroy() {
		signals.gizmoChanged.disconnect(this.drawHandle);
		window.removeEventListener('resize', this.resized);
		document.removeEventListener('mousedown', this.onMouseDown, true);
		document.removeEventListener('keydown', this.onKey, true);
	}

	private resized() {
		afterLayout(() => {
			readLevelView(this.$el.querySelector('.panel-body') as HTMLElement);
			this.drawHandle();
		});
	}

	private drawHandle() {
		const manager = window.editor.threeManager;
		if (!manager.showsGizmo) {
			this.handle = null;
			return;
		}

		const { camera, gizmoMode } = manager;
		const { width, height } = this.screen;
		const view = new LinearTransform().setFromMatrix(camera.matrixWorld);
		this.handle = Object.freeze({
			camera: { ...view, fov: MathUtils.degToRad(camera.fov) },
			space: manager.gizmoMatrix(),
			mode: gizmoMode,
			// The game camera fills the screen, and the panel shows a part of it.
			offset: {
				left: (-(1 + levelView.left) * width) / 2 + 'px',
				top: (-(1 - levelView.top) * height) / 2 + 'px'
			}
		});
	}

	private begin(e: MouseEvent, name: Axis, axis: Vector3) {
		return window.editor.threeManager.beginGizmoDrag(e, name, axis);
	}

	private openMode(mode: string) {
		this.modesOpen = false;
		if (mode !== ready.mode) openReadyMode(mode);
	}

	private showProblem(id?: string) {
		this.problemsOpen = false;
		if (id) selectReady(id);
	}

	private restore() {
		try {
			const raw = window.localStorage.getItem(STORAGE_KEY);
			if (raw) {
				this.settings = { ...DEFAULTS, ...JSON.parse(raw) };
			}
		} catch (e) {
			// Corrupt/unavailable storage must not take the viewport down with it.
			this.settings = { ...DEFAULTS };
		}
	}

	private persist() {
		try {
			window.localStorage.setItem(STORAGE_KEY, JSON.stringify(this.settings));
		} catch (e) {
			/* not worth surfacing — the toggles simply won't survive a WebUI reload */
		}
	}

	get isUncovered() {
		return this.visible && !ready.graphOpen && dialogs.open === 0;
	}

	@Watch('isUncovered')
	private push() {
		window.vext.SendEvent('SetOverlaySettings', { ...this.settings, visible: this.isUncovered });
	}

	private toggleMenu() {
		this.menuOpen = !this.menuOpen;
	}

	private onMouseDown(e: MouseEvent) {
		if (!(this.$refs.tools as HTMLElement).contains(e.target as Node)) {
			this.problemsOpen = false;
			this.modesOpen = false;
		}
		if (!(this.$refs.overlayMenu as HTMLElement).contains(e.target as Node)) this.menuOpen = false;
	}

	// Esc closes only the menu and keeps the selection.
	private onKey(e: KeyboardEvent) {
		if (keyName(e) !== 'escape') return;
		if (ready.output || ready.graphOpen) {
			ready.output = '';
			ready.graphOpen = false;
			e.stopPropagation();
			return;
		}
		if (!this.menuOpen) return;

		this.menuOpen = false;
		e.stopPropagation();
	}

	private toggle(key: string) {
		(this.settings as any)[key] = !(this.settings as any)[key];
		// Vue 2 reactivity: replace the object so the template re-renders the checkbox.
		this.settings = { ...this.settings };
		this.persist();
		this.push();
	}

	private setDistance(event: any) {
		const value = parseInt(event.target.value, 10);
		this.settings = { ...this.settings, maxDistance: isNaN(value) ? 0 : value };
		this.persist();
		this.push();
	}

	drawStats() {
		const dom = window.editor.editorCore.stats.dom;
		if (dom !== null && this.$refs.stats !== undefined) {
			dom.setAttribute('style', 'position:absolute;opacity:0.5');
			(this.$refs.stats as any).appendChild(window.editor.editorCore.stats.dom);
		}
	}
}
</script>

<style lang="scss">
#viewport-component > .panel-body {
	position: relative;
	overflow: hidden;
}

/* Gameface: no CSS Grid, no :not()/:last-child, no dashed borders, and native checkboxes do not
   toggle — so the checkbox is a clickable span, matching BoolControl. */
/* The tab names the view, so the header gives its whole width to the tools. */
#viewport-component > .panel-header > .panel-title {
	display: none;
}
#viewport-component > .panel-header > .panel-actions {
	flex: 1 1 auto;
	min-width: 0;
}
.viewport-tools {
	display: flex;
	align-items: center;
	justify-content: flex-end;
	min-width: 0;
	font-family: Roboto, sans-serif;
	font-size: 13px;
	color: #abb3bd;
}
.standalone-tools,
.standalone-progress-slot {
	display: flex;
	align-items: center;
	min-width: 0;
}
.standalone-tools {
	flex: 1 1 auto;
}
.standalone-progress-slot {
	flex: 0 1 auto;
}
#standalone-bar {
	display: flex;
	align-items: center;
	flex: 1 1 auto;
	min-width: 0;
}
#standalone-bar select {
	flex: 0 1 auto;
	min-width: 40px;
	max-width: 160px;
	height: 22px;
	margin-right: 4px;
	padding: 0 4px;
	border: 1px solid #15181b;
	border-radius: 3px;
	background: #1e2125;
	color: #abb3bd;
	font: 13px Roboto, sans-serif;
}
.standalone-status {
	flex: 1 1 auto;
	min-width: 0;
	margin: 0 6px;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.viewport-button {
	display: flex;
	align-items: center;
	flex: 0 0 auto;
	margin-left: 4px;
	padding: 2px 8px;
	border: 0;
	border-radius: 3px;
	background: #1e2125;
	color: #abb3bd;
	font: 13px Roboto, sans-serif;
	cursor: pointer;
	white-space: nowrap;
}
.viewport-button.open {
	background: #65b5ed;
	color: #1b1e22;
}
.viewport-button.primary {
	color: #65b5ed;
}
/* Reads as "overlays are currently suppressed" without opening the menu. */
.viewport-button.off {
	color: #d08b45;
}
/* CSS triangle: glyph arrows are not in the packaged font. */
.viewport-button .caret {
	flex: 0 0 auto;
	width: 0;
	height: 0;
	margin-left: 5px;
	border-top: 5px solid #abb3bd;
	border-left: 4px solid transparent;
	border-right: 4px solid transparent;
}
.standalone-progress {
	position: relative;
	display: flex;
	flex-direction: column;
	min-width: 0;
	max-width: 220px;
	margin-left: 4px;
	padding: 1px 6px;
	border-radius: 3px;
	background: #1e2125;
	cursor: pointer;
}
.standalone-progress .summary {
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
.standalone-progress .track {
	display: block;
	height: 2px;
	margin-top: 1px;
	background: #15181b;
}
.standalone-progress .fill {
	display: block;
	height: 2px;
	background: #65b5ed;
}
.standalone-progress .details {
	position: absolute;
	top: 24px;
	right: 0;
	width: 220px;
	padding: 6px 10px;
	background: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	z-index: 50;
	cursor: default;
}
.standalone-progress .details .row {
	display: flex;
	justify-content: space-between;
	padding: 1px 0;
}
.standalone-progress .details .value {
	color: #fff;
	margin-left: 12px;
}
.standalone-progress .details .track {
	margin: 1px 0 4px;
}
.standalone-progress .details .hint {
	display: block;
	margin-top: 6px;
	padding-top: 6px;
	border-top: 1px solid #15181b;
	white-space: normal;
}
.overlay-menu {
	position: relative;
	display: inline-block;
	flex: 0 0 auto;
}
.overlay-popover {
	position: absolute;
	top: 22px;
	left: 0;
	width: 230px;
	padding: 6px 0;
	background: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
	z-index: 50;
	display: block;
}
.overlay-popover .row {
	display: flex;
	align-items: center;
	padding: 4px 10px;
	cursor: pointer;
	color: #abb3bd;
}
.overlay-popover .row.master {
	color: #fff;
	font-weight: 700;
}
/* Categories stay clickable while the master switch is off, so you can set up what you want
   before turning them back on — they just read as inactive. */
.overlay-popover .row.muted {
	opacity: 0.45;
}
.overlay-popover .row .label {
	flex: 1 1 auto;
}
.overlay-popover .row .value {
	flex: 0 0 auto;
	color: #fff;
}
.overlay-popover .slider-row {
	cursor: default;
}
.overlay-popover .box {
	position: relative;
	display: inline-block;
	width: 13px;
	height: 13px;
	margin-right: 8px;
	border-radius: 2px;
	background: #43506a;
	flex: 0 0 auto;
}
.overlay-popover .box.checked {
	background: #65b5ed;
}
.overlay-popover .box .tick {
	display: none;
}
.overlay-popover .box.checked .tick {
	display: block;
	position: absolute;
	left: 4px;
	top: 0;
	width: 4px;
	height: 8px;
	border: solid #fff;
	border-width: 0 2px 2px 0;
	transform: rotate(45deg);
}
.overlay-popover .sep {
	display: block;
	height: 1px;
	margin: 4px 0;
	background: rgba(255, 255, 255, 0.08);
}
.overlay-popover .overlay-slider {
	width: 170px;
	margin: 0 10px;
}
.viewport-button.warning {
	color: #ffce75;
}
.overlay-popover.problems {
	width: 310px;
	max-height: 260px;
	overflow-y: auto;
}
.overlay-popover.problems .row .label {
	flex: 1 1 0;
	min-width: 0;
}
.overlay-popover.problems .viewport-button {
	flex: 0 0 auto;
	max-width: 48%;
	height: auto;
	white-space: normal;
}
.overlay-popover.problems .row {
	height: auto;
	white-space: normal;
	padding: 6px;
}
</style>
