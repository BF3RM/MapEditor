<template>
	<div id="glHolder" ref="holder" :class="{ 'is-moving': drag || sizing }">
		<div
			v-for="(pane, i) in layout.panes"
			:key="'tabs' + i"
			class="dock-strip"
			:style="style(pane.rect, 'strip')"
			@dblclick="maximize(pane.stack)"
		>
			<div class="dock-tabs" @wheel.prevent="scrollTabs">
				<div
					v-for="item in pane.stack.tabs"
					:key="item.id"
					class="dock-tab"
					:class="{ current: pane.stack.active === item.id, pinned: item.pinned }"
					:title="label(item)"
					@mousedown.prevent="start($event, item, pane.stack)"
				>
					<span class="dock-label">{{ tabText(item) }}</span>
					<i class="dock-tab-room" />
					<div class="dock-tab-buttons">
						<span
							v-if="
								item.pinned ||
								(pane.stack.active === item.id &&
									(item.panel !== 'details' ||
										selection ||
										activeGameplay ||
										activeAsset ||
										activeBlueprint ||
										prototypeFocused))
							"
							class="dock-pin"
							:title="item.pinned ? 'Unpin tab' : 'Pin tab'"
							@mousedown.stop
							@dblclick.stop
							@click.stop="pin(item, pane.stack)"
							><i
						/></span>
						<span
							v-if="item.id !== 'level'"
							class="dock-close"
							title="Close tab"
							aria-label="Close tab"
							@mousedown.stop
							@dblclick.stop
							@click.stop="close(item)"
							><i
						/></span>
					</div>
				</div>
			</div>
			<span
				v-if="pane.stack.tabs.some(isDetails)"
				class="dock-add"
				title="New Details tab"
				@dblclick.stop
				@click="open('new-details')"
				>+</span
			>
			<span
				v-if="canPopOut && pane.stack.active !== 'level'"
				class="dock-popout"
				:title="popOutTitle(pane.stack)"
				:aria-label="popOutTitle(pane.stack)"
				@dblclick.stop
				@click="popOutActive(pane.stack, pane.rect)"
				><i
			/></span>
			<span
				class="dock-max"
				:class="{ restore: maximized }"
				:title="maximized ? 'Restore' : 'Maximize'"
				@dblclick.stop
				@click="maximize(pane.stack)"
				><i
			/></span>
		</div>
		<div
			v-for="entry in floating"
			v-show="entry.rect"
			:key="'window:' + entry.tab.id"
			class="dock-strip dock-window"
			:style="style(entry.rect || bounds, 'strip')"
			@mousedown="focus(entry.tab)"
		>
			<div class="dock-tab current" :class="{ pinned: entry.tab.pinned }" :title="label(entry.tab)">
				<span class="dock-label">{{ label(entry.tab) }}</span>
				<span
					v-if="isDetails(entry.tab)"
					class="dock-pin"
					:title="entry.tab.pinned ? 'Unpin tab' : 'Pin tab'"
					@click.stop="pin(entry.tab)"
					><i
				/></span>
			</div>
			<span class="dock-return" title="Return to the main window" @click="returnTab(entry.tab)">Dock</span>
		</div>
		<div
			v-for="view in views"
			:key="view.tab.id"
			v-show="view.visible"
			@mousedown.capture="focus(view.tab)"
			:class="['dock-view', view.tab.panel === 'level' ? 'fx-viewport' : 'dock-tool']"
			:style="style(view.rect, 'body')"
		>
			<div class="dock-empty" v-if="view.tab.target && !view.target">Object unavailable in this level</div>
			<level v-else-if="view.tab.panel === 'level'" :visible="view.visible" />
			<DetailsPanel
				v-else-if="view.tab.panel === 'details'"
				:ref="'details:' + view.tab.id"
				:view="view"
				:property-focus="propertyFocus"
				@open-imports="open('imports')"
			/>
			<prefab v-else-if="view.tab.panel === 'prefab'" :prefab-name="view.tab.prefabName || ''" />
			<shader
				v-else-if="view.tab.panel === 'shader'"
				:target="view.target"
				:surface="view.tab.surface || ''"
				:entry="view.tab.entry || null"
				@ready="setShader(view.tab.id, $event)"
			/>
			<GameplayDocument
				v-else-if="view.tab.panel === 'weapon' || view.tab.panel === 'ammo' || view.tab.panel === 'vehicle'"
				:kind="view.tab.panel"
				v-bind="view.tab.gameplay || {}"
				:initial-section="view.tab.gameplay && view.tab.gameplay.section"
				@inspect="showProperties(view.tab, $event)"
				:visible="view.visible"
				:focused="view.tab.id === focusedTab"
			/>
			<EffectDocument
				v-else-if="view.tab.panel === 'effect'"
				:target="view.tab.gameplay"
				:visible="view.visible"
			/>
			<TerrainDocument v-else-if="view.tab.panel === 'terrain'" :shown="view.visible" :visible="terrainVisible" />
			<LightDocument v-else-if="view.tab.panel === 'light'" :visible="view.visible" />
			<MapDocument v-else-if="view.tab.panel === 'map'" :visible="view.visible" />
			<AssetWorkbench
				v-else-if="view.tab.panel === 'imports'"
				:visible="view.visible"
				@inspect="view.visible && showProperties(view.tab)"
				@rename-state="view.visible && renameState(view.tab)"
			/>
			<shader
				v-else-if="view.tab.panel === 'inspection'"
				:shader-only="false"
				@ready="setShader(view.tab.id, $event)"
			/>
			<blueprint
				v-else-if="view.tab.panel === 'blueprint'"
				:target="view.target"
				:vehicle="view.tab.vehicle"
				@ready="setBlueprint(view.tab.id, $event)"
				@inspect="view.visible && showProperties(view.tab)"
			/>
			<history v-else-if="view.tab.panel === 'history'" :visible="view.visible" />
			<VehiclePrototype v-else-if="view.tab.panel === 'vehiclePrototype'" />
			<component v-else :is="view.tab.panel === 'output' ? 'OutputLog' : view.tab.panel" />
		</div>
		<div
			v-for="(bar, i) in layout.bars"
			:key="'split' + i"
			class="fx-divider"
			:class="{ across: bar.split.vertical }"
			:style="style(bar.rect)"
			@mousedown.prevent="sizing = bar"
		></div>
		<div v-if="drop" class="dock-drop" :style="style(drop.rect)"></div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { SignalConnection } from 'typed-signals';
import { signals } from '@/script/modules/Signals';
import { keyName } from '@/script/modules/Graph';
import { GameObject } from '@/script/types/GameObject';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import {
	arrange,
	defaults,
	insert,
	Neighbors,
	removeTab,
	restoreLayout,
	restorePopped,
	saveLayout,
	savePopped,
	stacks,
	tab,
	panels,
	Panel,
	Popped,
	Rect,
	Stack,
	Tab,
	Zone
} from '@/script/modules/DockLayout';
import {
	closeDesktopWindow,
	desktopWindows,
	focusDesktopWindow,
	onDesktopWindowClosed,
	openDesktopWindow
} from '@/script/modules/DesktopWindows';
import DetailsPanel, { DetailsView } from './DetailsPanel.vue';
import level from './EditorComponents/ViewportComponent.vue';
import outliner from './EditorComponents/HierarchyComponent.vue';
import browser from './EditorComponents/ExplorerComponent.vue';
import history from './EditorComponents/HistoryComponent.vue';
import overrides from './EditorComponents/OverridesComponent.vue';
import output from './EditorComponents/ConsoleComponent.vue';
import prefab from './WindowComponents/PrefabsComponent.vue';
import shader from './EditorComponents/ShaderDocument.vue';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import AssetWorkbench from './EditorComponents/AssetWorkbench.vue';
import { session, build } from '@/script/modules/AssetSession';
import { assetDocument } from '@/script/modules/AssetDocument';
import TerrainDocument from './EditorComponents/TerrainDocument.vue';
import LightDocument from './EditorComponents/LightDocument.vue';
import MapDocument from './EditorComponents/Map/MapDocument.vue';
import EffectDocument from './EditorComponents/Effect/EffectDocument.vue';
import GameplayDocument from './EditorComponents/GameplayDocument.vue';
import { gameplay, targetName } from '@/script/modules/Gameplay';
import { assetNameOf } from '@/script/modules/BlueprintAssets';
import type { GameplayTarget } from '@/script/modules/Gameplay';
import blueprint from './EditorComponents/BlueprintEditor.vue';
import type InspectionDocument from '@/script/modules/InspectionDocument';
import type { AnimationInspection } from '@/script/modules/RimeRequests';
import { inEngine } from '@/script/modules/VEXT';
import { VIEW } from '@/script/types/Enums';

function opensBesideLevel(panel: Panel) {
	return panels[panel].place === 'beside';
}

interface Drag {
	item: Tab;
	stack: Stack;
	x: number;
	y: number;
}
interface Drop {
	stack: Stack;
	zone: Zone;
	rect: Rect;
	before: string;
}

@Component({
	components: {
		EffectDocument,
		GameplayDocument,
		TerrainDocument,
		LightDocument,
		MapDocument,
		AssetWorkbench,
		DetailsPanel,
		level,
		outliner,
		browser,
		history,
		overrides,
		OutputLog: output,
		prefab,
		shader,
		blueprint,
		// The game build leaves the prototype out.
		...(process.env.NODE_ENV !== 'production' && {
			VehiclePrototype: () => import('@/prototype/vehicle/VehiclePrototype.vue')
		})
	}
})
export default class DockHost extends Vue {
	root = restoreLayout();
	popped: Popped[] = restorePopped(this.root);
	maximized: Stack | null = null;
	drag: Drag | null = null;
	drop: Drop | null = null;
	sizing: ReturnType<typeof arrange>['bars'][number] | null = null;
	connections: SignalConnection[] = [];
	disconnectWindows: (() => void) | null = null;
	selection = '';
	generation = 0;
	nextDetails = 1;
	focusedTab = '';
	propertyFocus = '';
	// Where each closed tab was, by tab id, so that it opens there again.
	closed: Record<string, Neighbors> = {};
	// Open blueprint editors by tab id. The unpinned Details shows the focused one.
	blueprints: Record<string, blueprint> = {};
	// Open shader documents by tab id, the same way.
	shaders: Record<string, InspectionDocument> = {};
	// False until the page has the objects of the level.
	entered = false;
	// A Test Build runs. It takes the placed objects out of the level until the author returns.
	testing = false;

	focus(item: Tab) {
		if (this.isDetails(item)) return;
		if (item.id !== this.focusedTab) this.propertyFocus = '';
		this.focusedTab = item.id;
	}

	get activeTab() {
		const floating = this.poppedTab(this.focusedTab);
		if (floating) return floating.tab;
		const group = this.find(this.focusedTab);
		if (!group || group.active !== this.focusedTab || (this.maximized && group !== this.maximized))
			return undefined;
		return group.tabs.find((item) => item.id === this.focusedTab);
	}

	get activeGameplay() {
		return this.activeTab?.gameplay;
	}

	get activeBlueprint() {
		const item = this.activeTab;
		return (item && item.panel === 'blueprint' && this.blueprints[item.id]) || null;
	}

	get activeShader() {
		const item = this.activeTab;
		return (item && (item.panel === 'shader' || item.panel === 'inspection') && this.shaders[item.id]) || null;
	}

	setShader(id: string, inspection: InspectionDocument | null) {
		if (inspection) this.$set(this.shaders, id, inspection);
		else this.$delete(this.shaders, id);
	}

	setBlueprint(id: string, editor: blueprint | null) {
		if (editor) this.$set(this.blueprints, id, editor);
		else this.$delete(this.blueprints, id);
	}

	get importsFocused() {
		return this.activeTab?.panel === 'imports';
	}

	get prototypeFocused() {
		return this.activeTab?.panel === 'vehiclePrototype';
	}

	get activeAsset() {
		return (this.importsFocused && session.asset?.id) || '';
	}

	get exportUnavailable() {
		if (!this.importsFocused || !session.asset) return 'Open an imported asset in Blender imports';
		if (session.guest) return 'Export the project to get a weapon model';
		if (!session.owner) return 'Only the asset owner can export';
		const incomplete = assetDocument.incomplete;
		if (incomplete) return 'Connect Surface Diffuse for ' + incomplete.name;
		return '';
	}

	// Shows Details for a document in another stack, so the document stays visible and focused.
	showProperties(item: Tab, field = '') {
		this.focus(item);
		this.propertyFocus = field;
		this.maximized = null;
		const floating = this.popped.find((p) => this.isDetails(p.tab) && !p.tab.pinned);
		if (floating) return floating.tab.id;
		const home = this.find(item.id);
		const group = stacks(this.root).find((s) => s !== home && s.tabs.some((t) => this.isDetails(t) && !t.pinned));
		if (group) {
			group.active = group.tabs.find((t) => this.isDetails(t) && !t.pinned)!.id;
			this.changed();
			return group.active;
		}
		const details = this.newDetails();
		const side = this.placed('side', home);
		this.root = insert(this.root, side || home || this.root, details, side ? 'center' : 'right', '', 0.23);
		this.changed();
		return details.id;
	}

	renameState(item: Tab) {
		const id = this.showProperties(item);
		this.$nextTick(() => {
			const details = this.$refs['details:' + id] as DetailsPanel[] | undefined;
			if (details && details.length) details[0].focusName();
		});
	}

	newDetails() {
		const item = tab('details');
		do {
			item.id = 'details-' + this.nextDetails++;
		} while (this.find(item.id) || this.poppedTab(item.id));
		return item;
	}

	get bounds() {
		return { x: 0, y: 0, w: desktopWindows.width, h: desktopWindows.height - 40 };
	}

	get layout() {
		return arrange(this.maximized || this.root, this.bounds);
	}

	get canPopOut() {
		return desktopWindows.available;
	}

	// Popped tabs at their native window rect, or null while the window is not open yet.
	get floating() {
		return this.popped.map(({ tab }) => {
			const found = desktopWindows.windows.find((w) => w.id === tab.id);
			const rect = found ? { x: found.x, y: found.y - 40, w: found.width, h: found.height } : null;
			return { tab, rect };
		});
	}

	poppedTab(id: string) {
		return this.popped.find((p) => p.tab.id === id);
	}

	get documentTargets() {
		const targets = new Set<string>();
		for (const group of stacks(this.root)) {
			for (const item of group.tabs) {
				if (item.target) targets.add(item.target);
			}
		}
		for (const { tab } of this.popped) {
			if (tab.target) targets.add(tab.target);
		}
		return targets;
	}

	get views(): (DetailsView & { rect: Rect })[] {
		const docked = stacks(this.root).flatMap((group) => {
			const pane = this.layout.panes.find((p) => p.stack === group);
			return group.tabs.map((item) => ({
				item,
				visible: !!pane && group.active === item.id,
				rect: pane ? pane.rect : this.bounds
			}));
		});
		const floating = this.floating.map(({ tab, rect }) => ({
			item: tab,
			visible: !!rect,
			rect: rect || this.bounds
		}));
		return docked.concat(floating).map(({ item, visible, rect }) => {
			const loose = this.isDetails(item) && !item.pinned;
			const imports = loose ? this.importsFocused : !!item.asset;
			const asset = loose ? this.activeAsset : item.asset;
			return {
				tab: item,
				visible,
				rect,
				gameplay: loose ? this.activeGameplay : item.gameplay,
				blueprint: loose ? this.activeBlueprint : null,
				shader: loose ? this.activeShader : null,
				prototype: loose && this.prototypeFocused,
				imports,
				asset: imports && !!asset && session.asset?.id === asset,
				target: this.resolve(item)
			};
		});
	}

	get terrainVisible() {
		return (
			this.views.some((v) => v.visible && v.tab.panel === 'terrain') &&
			this.views.some((v) => v.visible && v.tab.panel === 'level')
		);
	}

	resolve(item: Tab) {
		if (!item.target || !this.generation) return null;
		return window.editor.getGameObjectByGuidStr(item.target) || null;
	}

	style(box: Rect, part = '') {
		const top = part === 'body' ? 32 : 0;
		return {
			left: box.x + 'px',
			top: box.y + top + 'px',
			width: box.w + 'px',
			height: (part === 'strip' ? 32 : box.h - top) + 'px'
		};
	}

	label(item: Tab) {
		// The tab follows the schematic that the editor shows.
		const schematic = this.blueprints[item.id]?.title;
		if (schematic) return schematic;

		const target = this.resolve(item);
		let name = target ? target.getCleanName() : '';
		if (item.panel === 'shader' && item.surface && !item.target) name = item.surface.split('/').pop() || '';
		if (item.panel === 'shader' && item.entry) name = item.entry.name;
		if (item.gameplay) name = targetName(item.gameplay);
		if (item.vehicle) name = targetName(item.vehicle);
		if (item.panel === 'prefab') name = item.prefabName || '';
		if (item.asset && session.asset?.id === item.asset) name = session.asset.name;
		return panels[item.panel].title + (name ? ' - ' + name : '');
	}

	// The name comes alone, because many open documents leave little room. The tooltip has the whole label.
	tabText(item: Tab) {
		const isDocument = item.gameplay && panels[item.panel].place === 'document';
		if (!isDocument) return this.label(item);
		const isRemoved = gameplay.removed.includes((item.gameplay!.instance || '').toLowerCase());
		return (targetName(item.gameplay!) || this.label(item)) + (isRemoved ? ' (removed)' : '');
	}

	isDetails(item: Tab) {
		return item.panel === 'details';
	}

	mounted() {
		this.connections = [
			signals.selectedGameObject.connect(this.refresh),
			signals.deselectedGameObject.connect(this.refresh),
			signals.levelLoaded.connect(this.refresh),
			signals.spawnedGameObject.connect((result) => {
				const id = result.gameObjectTransferData.guid.toString();
				if (this.documentTargets.has(id)) this.generation++;
			}),
			signals.deletedGameObject.connect((result: CommandActionResult) => {
				this.refresh();
				// A respawn puts the object back in the same batch of results.
				if (this.documentTargets.has(result.gameObjectTransferData.guid.toString()))
					this.$nextTick(this.changed);
			}),
			signals.setProjectTest.connect(({ canReturn }) => (this.testing = canReturn === true)),
			signals.setActiveView.connect(this.onView),
			signals.terrainBrushChanged.connect((change) => {
				if (change.active && !this.terrainVisible) this.open('terrain');
			}),
			signals.openPanel.connect((panel) => this.open(panel)),
			signals.openGameplay.connect(this.openGameplay),
			signals.openDocument.connect((panel, object) => this.open(panel, object)),
			signals.openVehicleGraph.connect(this.openVehicleGraph),
			signals.openSurface.connect(this.openSurface),
			signals.openPrefab.connect(this.openPrefab),
			signals.openAnimationRecord.connect(this.openAnimationRecord),
			signals.reveal.connect(this.reveal)
		];
		this.refresh();
		const active = this.views.find((v) => v.visible && v.tab.gameplay && !this.isDetails(v.tab));
		if (active) this.focus(active.tab);
		signals.menuRegistered.emit(['Prefabs', 'Prefab library'], () => this.open('prefab'));
		signals.menuRegistered.emit(['Assets', 'Blender imports'], () => this.open('imports'));
		signals.menuRegistered.emit(['File', 'Export Selected Asset as Mod'], build, () => this.exportUnavailable);
		signals.menuRegistered.emit(['Assets', 'Game inspection'], () => this.open('inspection'));
		signals.menuRegistered.emit(['Gameplay', 'Weapons'], () => this.open('weapon'));
		signals.menuRegistered.emit(['Gameplay', 'Ammunition'], () => this.open('ammo'));
		signals.menuRegistered.emit(['Gameplay', 'Vehicles'], () => this.open('vehicle'));
		if (!inEngine) {
			const wanted = new URLSearchParams(window.location.search).get('prototype');
			signals.menuRegistered.emit(['Gameplay', 'Vehicle prototype'], this.openPrototype);
			if (wanted === 'vehicle') this.openPrototype();
		}
		window.addEventListener('keydown', this.key, true);
		window.addEventListener('blur', this.cancel);
		document.addEventListener('mousemove', this.move);
		document.addEventListener('mouseup', this.finish);
		this.disconnectWindows = onDesktopWindowClosed(this.dock);
		this.$watch(() => desktopWindows.windows, this.windowsChanged);
		if (desktopWindows.available) {
			for (const { tab, width, height } of this.popped) openDesktopWindow(tab.id, this.label(tab), width, height);
		} else {
			for (const { tab } of this.popped.slice()) this.dock(tab.id);
		}
	}

	beforeDestroy() {
		this.connections.forEach((c) => c.disconnect());
		window.removeEventListener('keydown', this.key, true);
		window.removeEventListener('blur', this.cancel);
		document.removeEventListener('mousemove', this.move);
		document.removeEventListener('mouseup', this.finish);
		this.disconnectWindows!();
		// The saved list keeps these tabs popped, so the next editor session reopens their windows.
		for (const { tab } of this.popped) closeDesktopWindow(tab.id);
	}

	refresh() {
		const group = window.editor.selectionGroup;
		this.selection =
			group && group.selectedGameObjects.length === 1 ? group.selectedGameObjects[0].guid.toString() : '';
		this.generation++;
		const blank = this.find('blueprint');
		if (this.selection && blank && blank.active === 'blueprint') {
			this.close(blank.tabs.find((item) => item.id === 'blueprint')!);
			this.open('blueprint');
		}
	}

	onView(view: VIEW) {
		if (view !== VIEW.EDITOR) return;
		this.entered = true;
		this.refresh();
		this.closeGone(true);
		this.changed();
	}

	// Closes the documents whose object is gone. One in view stays until the author leaves it.
	closeGone(closesVisible = false) {
		if (!this.entered || this.testing) return;
		const gone = this.views.filter(
			({ tab, target, visible }) =>
				panels[tab.panel].place === 'document' && tab.target && !target && (closesVisible || !visible)
		);
		for (const { tab } of gone) this.root = removeTab(this.root, tab.id)!;
	}

	changed() {
		this.closeGone();
		const focusedVisible = this.views.some((v) => v.visible && v.tab.id === this.focusedTab);
		if (!focusedVisible && !this.poppedTab(this.focusedTab)) {
			const next = this.views.find((v) => v.visible && v.tab.gameplay && !this.isDetails(v.tab));
			this.focus(next ? next.tab : tab('level'));
		}
		saveLayout(this.root);
		savePopped(this.popped);
		this.$nextTick(() => {
			window.dispatchEvent(new Event('resize'));
			for (const tab of Array.from(this.$el.querySelectorAll('.dock-tab.current'))) {
				const strip = tab.parentElement!;
				const bounds = strip.getBoundingClientRect();
				const rect = tab.getBoundingClientRect();
				if (rect.left < bounds.left) strip.scrollLeft += rect.left - bounds.left;
				else if (rect.right > bounds.right) strip.scrollLeft += rect.right - bounds.right;
			}
		});
	}

	key(e: KeyboardEvent) {
		const isEscape = keyName(e) === 'escape';
		if (isEscape && this.maximized && document.querySelector('.color-picker-popover, .dragging-handle')) return;
		if (isEscape && this.drag) {
			this.cancel();
		} else if (isEscape && this.maximized) {
			this.maximized = null;
			this.changed();
		} else if (e.ctrlKey && keyName(e) === ' ') {
			const group = this.find('browser');
			if (group && group.active === 'browser' && !this.maximized) this.close(tab('browser'));
			else this.open('browser');
		} else return;
		e.preventDefault();
		e.stopImmediatePropagation();
	}

	inspectImport() {
		if (session.asset) assetDocument.inspect();
	}

	openGameplay(target: GameplayTarget) {
		const { kind, path, placement } = target;
		const item = tab(kind);
		if (path) {
			item.gameplay = target;
			item.id += ':' + (target.instance || path).toLowerCase();
			if (target.variant) item.id += ':' + target.variant;
			// All places of a vehicle share its document.
			if (placement && kind !== 'vehicle') {
				item.id += ':' + placement;
			}
		}
		this.show(item);
		if (item.gameplay) this.showProperties(item);
	}

	openVehicleGraph(vehicle: GameplayTarget) {
		const item = tab('blueprint');
		item.id += ':' + vehicle.instance!.toLowerCase();
		item.vehicle = vehicle;
		this.show(item);
	}

	openPrototype() {
		const item = tab('vehiclePrototype');
		this.show(item);
		this.showProperties(item);
	}

	openSurface(panel: 'material' | 'shader', surface: string, entry?: MaterialEntry) {
		// A material opens the shader document on its object. A shader opens on its own.
		const item = tab('shader', panel === 'material' && entry ? entry.objectGuid : '');
		item.id = 'shader:' + (this.documentKey(item) || surface);
		item.surface = surface;
		item.entry = entry;
		this.show(item);
	}

	openPrefab(name: string) {
		const item = tab('prefab');
		if (name) {
			item.id += ':' + name;
			item.prefabName = name;
		}
		this.show(item);
	}

	openAnimationRecord(report: AnimationInspection, id: string) {
		this.open('inspection');
		this.$nextTick(() => {
			const { inspection } = this.shaders;
			inspection.setKind('animation');
			inspection.animation.show(report);
			inspection.animation.open(id);
		});
	}

	// A Content Browser that opens now hears the path once it is mounted.
	reveal(path: string) {
		const mounted = !!this.find('browser') || !!this.poppedTab('browser');
		this.open('browser');
		if (!mounted) this.$nextTick(() => signals.reveal.emit(path));
	}

	// The placements of an object share the tab of its materials, and those of an asset share the tab of its blueprint.
	documentKey(item: Tab) {
		const object = this.resolve(item);
		if (!object) return item.target;
		return item.panel === 'shader' ? object.blueprintCtrRef.name : assetNameOf(object) || item.target;
	}

	find(id: string) {
		return stacks(this.root).find((group) => group.tabs.some((t) => t.id === id));
	}

	// A stack other than the level's, and other than except, that holds a panel of this place.
	placed(place: 'bottom' | 'side', except?: Stack) {
		const level = this.find('level');
		return stacks(this.root).find(
			(group) => group !== level && group !== except && group.tabs.some((t) => panels[t.panel].place === place)
		);
	}

	open(name: Panel | 'reset' | 'new-details', object?: GameObject) {
		this.maximized = null;
		if (name === 'reset') {
			const documents = stacks(this.root)
				.flatMap((group) => group.tabs)
				.concat(this.popped.map((p) => p.tab))
				.filter((item) => panels[item.panel].place === 'document');
			for (const { tab } of this.popped) closeDesktopWindow(tab.id);
			this.popped = [];
			this.closed = {};
			this.root = defaults();
			this.find('level')!.tabs.push(...documents);
			this.changed();
			return;
		}
		if (name === 'details' && !this.find('details') && !this.poppedTab('details')) {
			const tabs = stacks(this.root)
				.flatMap((group) => group.tabs)
				.concat(this.popped.map((p) => p.tab));
			const loose = tabs.find((t) => this.isDetails(t) && !t.pinned);
			if (loose) return this.show(loose);
		}
		const item = name === 'new-details' ? this.newDetails() : tab(name);
		if (item.panel === 'blueprint' || (item.panel === 'shader' && object)) {
			item.target = object ? object.guid.toString() : this.selection;
			if (item.target) item.id += ':' + this.documentKey(item);
		}
		const editor = this.blueprints[item.id];
		this.show(item);
		if (object && editor) this.$nextTick(() => editor.showTarget());
	}

	// An open tab shows what was opened last.
	update(current: Tab, item: Tab) {
		if (item.target) this.$set(current, 'target', item.target);
		if (item.gameplay) this.$set(current, 'gameplay', item.gameplay);
		if (item.panel === 'shader') {
			this.$set(current, 'surface', item.surface);
			this.$set(current, 'entry', item.entry);
		}
	}

	show(item: Tab) {
		this.focus(item);
		this.maximized = null;
		const floating = this.poppedTab(item.id);
		if (floating) {
			this.update(floating.tab, item);
			focusDesktopWindow(item.id);
			this.changed();
			return;
		}
		const existing = this.find(item.id);
		const level = this.find('level')!;
		const sideDocument = opensBesideLevel(item.panel);
		if (sideDocument && existing !== level) level.active = 'level';
		if (existing) {
			existing.active = item.id;
			this.update(existing.tabs.find((t) => t.id === item.id)!, item);
		} else if (this.putBack(item, this.closed[item.id] || {})) {
			delete this.closed[item.id];
		} else if (panels[item.panel].place === 'bottom') {
			const bottom = this.placed('bottom');
			this.root = insert(this.root, bottom || this.root, item, bottom ? 'center' : 'bottom', '', 0.3);
		} else if (item.panel === 'outliner') {
			this.root = insert(this.root, this.root, item, 'left', '', 0.18);
		} else if (sideDocument) {
			const side = this.find('outliner');
			this.root = insert(this.root, side || level, item, side && side !== level ? 'center' : 'left', '', 0.25);
		} else if (panels[item.panel].place === 'document') {
			insert(this.root, level, item, 'center');
		} else {
			const side = this.placed('side');
			this.root = insert(this.root, side || this.root, item, side ? 'center' : 'right', '', 0.23);
		}
		this.changed();
	}

	maximize(group: Stack) {
		this.maximized = this.maximized ? null : group;
		this.changed();
	}

	pin(item: Tab, group?: Stack) {
		item.pinned = !item.pinned;
		if (this.isDetails(item)) {
			const gameplay = item.pinned ? this.activeGameplay : undefined;
			const asset = item.pinned ? this.activeAsset : '';
			this.$set(item, 'gameplay', gameplay);
			this.$set(item, 'asset', asset || undefined);
			// Pinned beside a blueprint, Details keeps its placement rather than the level selection.
			const placement = this.activeTab?.panel === 'blueprint' ? this.activeTab.target : this.selection;
			item.target = item.pinned && !gameplay && !asset ? placement : '';
		}
		if (group) group.tabs.sort((a, b) => Number(b.pinned) - Number(a.pinned));
		this.changed();
	}

	// The tabs on both sides of a docked one.
	neighbors(item: Tab): Neighbors {
		const { tabs } = this.find(item.id)!;
		const index = tabs.findIndex((t) => t.id === item.id);
		return { before: tabs[index - 1]?.id, after: tabs[index + 1]?.id };
	}

	// Docks a tab beside one of its former neighbors. False when both are gone.
	putBack(item: Tab, { before, after }: Neighbors) {
		// Terrain never shares a stack with the level, as in move().
		const level = this.find('level');
		const home = (neighbor?: string) => {
			const group = neighbor ? this.find(neighbor) : undefined;
			return group && !(item.panel === 'terrain' && group === level) ? group : undefined;
		};
		const next = home(after);
		const previous = home(before);
		if (next) {
			insert(this.root, next, item, 'center', after);
		} else if (previous) {
			const tabs = previous.tabs;
			const following = tabs[tabs.findIndex((t) => t.id === before) + 1];
			insert(this.root, previous, item, 'center', following ? following.id : '');
		}
		return !!next || !!previous;
	}

	close(item: Tab) {
		this.closed[item.id] = this.neighbors(item);
		this.maximized = null;
		this.root = removeTab(this.root, item.id)!;
		this.changed();
	}

	popOut(item: Tab, rect: Rect) {
		const width = Math.max(360, Math.round(rect.w));
		const height = Math.max(300, Math.round(rect.h));
		const neighbors = this.neighbors(item);
		this.maximized = null;
		this.root = removeTab(this.root, item.id)!;
		this.popped.push({ tab: item, width, height, ...neighbors });
		openDesktopWindow(item.id, this.label(item), width, height);
		this.focus(item);
		this.changed();
	}

	currentTab(group: Stack) {
		return group.tabs.find((item) => item.id === group.active)!;
	}

	popOutTitle(group: Stack) {
		return 'Open ' + this.label(this.currentTab(group)) + ' in a desktop window';
	}

	popOutActive(group: Stack, rect: Rect) {
		this.popOut(this.currentTab(group), rect);
	}

	returnTab(item: Tab) {
		closeDesktopWindow(item.id);
		this.dock(item.id);
	}

	// Called for the Dock button and when native closes or fails to open a window.
	dock(id: string) {
		const index = this.popped.findIndex((p) => p.tab.id === id);
		if (index < 0) return;
		const [floating] = this.popped.splice(index, 1);
		this.putBack(floating.tab, floating);
		this.show(floating.tab);
	}

	windowsChanged() {
		for (const found of desktopWindows.windows) {
			const floating = this.poppedTab(found.id);
			if (floating) {
				floating.width = found.width;
				floating.height = found.height;
			}
		}
		this.changed();
	}

	scrollTabs(e: WheelEvent) {
		const strip = e.currentTarget as HTMLElement;
		strip.scrollLeft += e.deltaX || e.deltaY;
	}

	start(e: MouseEvent, item: Tab, stack: Stack) {
		if (e.button === 1 && item.id !== 'level' && !item.pinned) return this.close(item);
		if (e.button !== 0) return;
		// The page prevents the default of this press, so a text field would keep the cursor.
		(document.activeElement as HTMLElement | null)?.blur();
		if (opensBesideLevel(item.panel) && stack !== this.find('level')) {
			this.find('level')!.active = 'level';
		}
		this.focus(item);
		stack.active = item.id;
		if (item.gameplay && !this.isDetails(item)) this.showProperties(item, this.propertyFocus);
		this.drag = { item, stack, x: e.clientX, y: e.clientY };
		this.changed();
	}

	move(e: MouseEvent) {
		if (!this.sizing && !this.drag) return;
		if (e.buttons === 0) return this.cancel();
		const x = e.clientX;
		const y = e.clientY - 40;
		if (this.sizing) {
			const { split, bounds } = this.sizing;
			const ratio = split.vertical ? (y - bounds.y) / bounds.h : (x - bounds.x) / bounds.w;
			split.ratio = Math.max(0.08, Math.min(0.92, ratio));
			return;
		}
		if (!this.drag || this.maximized || Math.abs(x - this.drag.x) + Math.abs(e.clientY - this.drag.y) < 6) return;
		this.drop = null;
		const pane = this.layout.panes.find(({ rect: r }) => x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h);
		if (!pane) return;
		const { stack, rect } = pane;
		const preview = { ...rect };
		const u = (x - rect.x) / rect.w;
		const v = (y - rect.y) / rect.h;
		let zone: Zone = 'center';
		let before = '';
		if (y < rect.y + 32) {
			const strip = this.$el.querySelectorAll('.dock-tabs')[this.layout.panes.indexOf(pane)];
			const index = Array.from(strip.children).findIndex((el) => {
				const box = el.getBoundingClientRect();
				return x < box.left + box.width / 2;
			});
			if (index >= 0) before = stack.tabs[index].id;
			if (before === this.drag.item.id) return;
		} else if (Math.min(u, 1 - u, v, 1 - v) < 0.24) {
			if (Math.min(u, 1 - u) < Math.min(v, 1 - v)) {
				zone = u < 0.5 ? 'left' : 'right';
				preview.w /= 2;
				if (zone === 'right') preview.x += preview.w;
			} else {
				zone = v < 0.5 ? 'top' : 'bottom';
				preview.h /= 2;
				if (zone === 'bottom') preview.y += preview.h;
			}
		}
		if (stack === this.drag.stack && stack.tabs.length === 1) return;
		if (zone === 'center') {
			if (this.drag.item.panel === 'terrain' && stack === this.find('level')) return;
			if (this.drag.item.panel === 'level' && stack === this.find('terrain')) return;
		}
		this.drop = { stack, zone, rect: preview, before };
	}

	cancel() {
		this.drop = null;
		this.sizing = null;
		this.drag = null;
	}

	finish() {
		if (this.drop && this.drag) {
			const { stack, zone, before } = this.drop;
			const root = removeTab(this.root, this.drag.item.id)!;
			this.root = insert(root, stack, this.drag.item, zone, before);
			this.changed();
		} else if (this.sizing) this.changed();
		this.cancel();
	}
}
</script>
<style lang="scss">
#glHolder {
	position: absolute;
	left: 0;
	top: 40px;
	width: 100vw;
	height: calc(100vh - 40px);
	pointer-events: none;
	font: 13px Roboto, sans-serif;
	color: #e4e9ef;

	.dock-strip,
	.dock-view,
	.fx-divider,
	.dock-drop {
		position: absolute;
		box-sizing: border-box;
		pointer-events: auto;
	}
	.dock-tool,
	.dock-tool .EditorComponent.panel {
		background: #292d32;
		color: #e4e9ef;
	}
	.dock-view {
		overflow: hidden;
		min-width: 0;
		min-height: 0;
	}
	.dock-view > * {
		width: 100%;
		height: 100%;
		box-sizing: border-box;
	}
	.fx-viewport,
	.fx-viewport .EditorComponent.panel,
	.fx-viewport .panel-body {
		background: transparent;
		pointer-events: none;
	}
	.fx-viewport .panel-header {
		pointer-events: auto;
		background: #292d32;
		color: #abb3bd;
	}
	.dock-empty {
		padding: 14px;
		color: #abb3bd;
	}
	.dock-strip,
	.dock-tabs,
	.dock-tab,
	.dock-pin,
	.dock-max,
	.dock-add,
	.dock-popout,
	.dock-return,
	.dock-close {
		display: flex;
		align-items: center;
	}
	.dock-strip {
		background: #20242a;
		border-bottom: 1px solid #15181b;
		color: #b9c3cf;
	}
	.dock-tabs {
		overflow: auto;
		flex: 1;
		min-width: 0;
		height: 100%;
	}
	.dock-tabs::-webkit-scrollbar {
		height: 3px;
	}
	.dock-tab {
		height: 29px;
		position: relative;
		flex: 0 1 auto;
		min-width: 48px;
		max-width: 292px;
		padding: 0 8px;
		border-right: 1px solid #15181b;
		border-top: 2px solid transparent;
		cursor: grab;
		box-sizing: border-box;
		&:hover {
			background: #343941;
		}
		&.current {
			background: #333a42;
			color: #fff;
			border-top-color: #65b5ed;
		}
	}
	.dock-label {
		display: block;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
		max-width: 100%;
		min-width: 0;
	}
	.dock-pin,
	.dock-max,
	.dock-add,
	.dock-popout,
	.dock-close {
		justify-content: center;
		width: 19px;
		height: 22px;
		color: #abb3bd;
		cursor: pointer;
		font-size: 16px;
		flex-shrink: 0;
		&:hover {
			background: #46505b;
			color: white;
		}
	}
	.dock-pin {
		margin-left: 4px;
		i {
			display: block;
			width: 6px;
			height: 7px;
			border: 1px solid #aeb7c0;
			border-bottom-width: 2px;
			position: relative;
		}
		i::after {
			content: '';
			position: absolute;
			top: 6px;
			left: 2px;
			width: 1px;
			height: 4px;
			background: #aeb7c0;
		}
	}
	// Room for the buttons. In a narrow panel it shrinks with the label, and the buttons lie over the end of the label, so
	// the labels never move.
	.dock-tab-room {
		flex: 0 1 40px;
		min-width: 0;
	}
	.dock-tab-buttons {
		position: absolute;
		top: 0;
		right: 0;
		bottom: 0;
		display: flex;
		align-items: center;
		.dock-pin,
		.dock-close {
			display: none;
			height: 100%;
			margin: 0;
			background: #343941;
			&:hover {
				background: #46505b;
			}
		}
	}
	.dock-tab:hover .dock-tab-buttons .dock-pin,
	.dock-tab:hover .dock-tab-buttons .dock-close,
	.pinned .dock-tab-buttons .dock-pin {
		display: flex;
	}
	.pinned .dock-pin i {
		background: #65b5ed;
		border-color: #65b5ed;
	}
	// Gameface has no glyph for the multiplication sign, so the close cross is two rotated strokes.
	.dock-close {
		i {
			position: relative;
			width: 10px;
			height: 10px;
		}
		i::before,
		i::after {
			content: '';
			position: absolute;
			top: 0;
			left: 4px;
			width: 2px;
			height: 10px;
			background: #abb3bd;
			transform: rotate(45deg);
		}
		i::after {
			transform: rotate(-45deg);
		}
		&:hover i::before,
		&:hover i::after {
			background: white;
		}
	}
	// A frame with a filled corner, read as "move out to another window".
	.dock-popout {
		margin-left: 2px;
		i {
			position: relative;
			width: 9px;
			height: 8px;
			border: 1px solid #abb3bd;
		}
		i::after {
			content: '';
			position: absolute;
			top: -3px;
			right: -3px;
			width: 5px;
			height: 5px;
			background: #abb3bd;
		}
		&:hover i {
			border-color: white;
		}
		&:hover i::after {
			background: white;
		}
	}
	.dock-window .dock-tab {
		flex: 1;
		min-width: 0;
		max-width: none;
		cursor: default;
	}
	.dock-return {
		height: 22px;
		margin: 0 5px;
		padding: 0 10px;
		border: 1px solid #46505b;
		color: #e4e9ef;
		cursor: pointer;
		flex-shrink: 0;
		&:hover {
			background: #366c98;
			border-color: #65b5ed;
			color: white;
		}
	}
	.dock-max {
		margin: 0 5px;
		i {
			width: 10px;
			height: 9px;
			border: 1px solid #abb3bd;
		}
		&.restore i {
			border-top-width: 3px;
		}
	}
	.fx-divider {
		cursor: col-resize;
		background: #13171b;
	}
	.fx-divider.across {
		cursor: row-resize;
	}
	.fx-divider:hover {
		background: #366c98;
	}
	.dock-drop {
		background: rgba(71, 151, 216, 0.27);
		border: 1px solid #65b5ed;
		pointer-events: none;
		z-index: 10;
	}
	&.is-moving {
		pointer-events: auto;
	}
}
</style>
