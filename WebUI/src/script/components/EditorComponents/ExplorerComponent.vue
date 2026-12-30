<template>
	<div class="content-browser">
		<div class="cb-toolbar">
			<div class="cb-crumbs">
				<span
					class="cb-crumb"
					:class="{ current: source === 'game' && path.length === 0 }"
					@click="openPath(0)"
				>
					{{ sourceLabel }}
				</span>
				<template v-if="source === 'game'">
					<span
						class="cb-crumb"
						v-for="(name, i) in path"
						:key="i"
						:class="{ current: i === path.length - 1 }"
						@click="openPath(i + 1)"
					>
						<span class="cb-sep">/</span>{{ name }}
					</span>
				</template>
			</div>
			<SelectMenu class="cb-create" placeholder="Create" :options="createOptions" @input="create" />
			<div class="cb-search">
				<Search v-model="search" />
			</div>
			<div class="cb-toggle" :class="{ active: view === 'grid' }" @click="view = 'grid'">Grid</div>
			<div class="cb-toggle" :class="{ active: view === 'list' }" @click="view = 'list'">List</div>
		</div>

		<div class="cb-filters" v-if="source !== 'ready'">
			<SelectMenu
				v-if="hasCategories"
				class="cb-map"
				:value="source === 'game' ? 'current' : mapFilter"
				:options="mapOptions"
				@mousedown.native="loadMaps"
				@input="chooseMap"
			/>
			<div class="cb-chip" :class="{ active: typeFilter === '' }" @click="typeFilter = ''">
				All {{ allCount }}
			</div>
			<div
				class="cb-chip"
				v-for="t in typeCounts"
				:key="t.type"
				:class="{ active: typeFilter === t.type }"
				@click="typeFilter = t.type"
			>
				{{ typeLabel(t.type) }} {{ t.count }}
			</div>
		</div>

		<div class="cb-body">
			<div class="cb-side">
				<div class="cb-side-item" :class="{ active: source === 'ready' }" @click="openSource('ready')">
					Ready-made
				</div>
				<div class="cb-side-item" :class="{ active: source === 'game' }" @click="openSource('game')">
					This level
				</div>
				<div class="cb-side-item" :class="{ active: source === 'installed' }" @click="openSource('installed')">
					All maps
				</div>
				<div class="cb-side-item" :class="{ active: source === 'favorites' }" @click="openSource('favorites')">
					Favorites
				</div>
				<div class="cb-side-item" :class="{ active: source === 'recent' }" @click="openSource('recent')">
					Recent
				</div>
				<div class="cb-side-title">Authoring</div>
				<div class="cb-side-item" :class="{ active: source === 'materials' }" @click="openSource('materials')">
					<span class="cb-side-name">Materials</span>
					<span class="cb-side-count">{{ materialItems.length }}</span>
				</div>
				<div class="cb-side-item" :class="{ active: source === 'shaders' }" @click="openSource('shaders')">
					<span class="cb-side-name">Shaders</span>
					<span class="cb-side-count">{{ shaderItems.length }}</span>
				</div>
				<div class="cb-side-item" :class="{ active: source === 'prefabs' }" @click="openSource('prefabs')">
					<span class="cb-side-name">Prefabs</span>
					<span class="cb-side-count">{{ prefabItems.length }}</span>
				</div>
				<div class="cb-side-title">Gameplay</div>
				<div class="cb-side-item" v-for="(label, kind) in kindLabels" :key="kind" @click="openGameplay(kind)">
					{{ label }}
				</div>
				<template v-if="source === 'game' && folder">
					<div class="cb-side-title">Folders</div>
					<div class="cb-side-item" v-if="path.length > 0" @click="openPath(path.length - 1)">..</div>
					<div
						class="cb-side-item"
						v-for="child in folder.children"
						:key="child.name"
						@click="openFolder(child)"
					>
						<span class="cb-side-name">{{ child.name }}</span>
						<span class="cb-side-count">{{ child.total }}</span>
					</div>
				</template>
			</div>

			<div class="cb-side" v-if="hasCategories">
				<div class="cb-side-title">Categories</div>
				<div class="cb-side-item" :class="{ active: category === '' }" @click="category = ''">
					<span class="cb-side-name">{{ isCatalogSource ? 'Main assets' : 'All' }}</span>
				</div>
				<div
					class="cb-side-item"
					v-for="c in categoryCounts"
					:key="c.name"
					:class="{ active: category === c.name }"
					@click="category = c.name"
				>
					<span class="cb-side-name">{{ c.name }}</span>
					<span class="cb-side-count">{{ c.count }}</span>
				</div>
			</div>

			<ReadyBrowser v-if="source === 'ready'" :search="search" :view="view" />
			<!-- Gameface drops clicks on listeners of single tiles and rows, so the list listens for all of them. -->
			<div
				v-show="source !== 'ready'"
				class="cb-main"
				ref="scroller"
				@scroll="onScroll"
				@mousedown="onItemMouseDown"
				@mouseleave="endHover"
			>
				<div :style="{ height: windowed.top + 'px' }"></div>
				<template v-if="view === 'grid'">
					<div class="cb-grid-row" v-for="row in windowed.rows" :key="row.index">
						<div
							class="cb-tile"
							v-for="cell in row.cells"
							:key="cell.index"
							:data-idx="cell.index"
							:class="{ selected: isSelected(cell.item), unavailable: isUnavailable(cell.item) }"
							:title="popupSource(cell.item) ? null : itemTitle(cell.item)"
						>
							<asset-thumbnail class="cb-tile-picture" :asset="cell.item" :in-view="row.inView">
								<img
									class="cb-tile-icon"
									v-if="hasTypeIcon(cell.item)"
									:src="iconSrc(cell.item.typeName)"
								/>
								<div class="cb-tile-icon" v-else></div>
							</asset-thumbnail>
							<div class="cb-tile-name">
								<span v-for="(part, i) in nameParts(cell.item.fileName)" :key="i">{{ part }}</span>
							</div>
							<div class="cb-tile-type">
								<img class="cb-get" v-if="canGet(cell.item)" src="@/icons/editor/new/download.svg" />
								<span>{{ typeLabel(cell.item.typeName) }}</span>
							</div>
						</div>
					</div>
				</template>
				<template v-else>
					<div class="cb-list-row" v-for="row in windowed.rows" :key="row.index">
						<div
							class="cb-row"
							v-for="cell in row.cells"
							:key="cell.index"
							:data-idx="cell.index"
							:class="{ selected: isSelected(cell.item), unavailable: isUnavailable(cell.item) }"
						>
							<asset-thumbnail class="cb-row-picture" :asset="cell.item" :in-view="row.inView">
								<img
									class="cb-row-icon"
									v-if="hasTypeIcon(cell.item)"
									:src="iconSrc(cell.item.typeName)"
								/>
								<div class="cb-row-icon" v-else></div>
							</asset-thumbnail>
							<span class="cb-row-name">{{ cell.item.fileName }}</span>
							<span class="cb-row-path" :title="popupSource(cell.item) ? null : itemTitle(cell.item)">{{
								cell.item.name
							}}</span>
							<img class="cb-get" v-if="canGet(cell.item)" src="@/icons/editor/new/download.svg" />
							<span class="cb-row-type">{{ typeLabel(cell.item.typeName) }}</span>
						</div>
					</div>
				</template>
				<div :style="{ height: windowed.bottom + 'px' }"></div>
				<div class="cb-empty" v-if="results.length === 0">{{ emptyText }}</div>
				<div class="cb-all-maps" v-if="allMapsTotal > 0" @click="openSource('installed')">
					{{ allMapsTotal }} in all maps
				</div>
			</div>

			<div class="cb-preview" v-if="hasPreview">
				<div v-if="!previewSource" class="cb-empty">{{ selectedText }}</div>
				<template v-else-if="selected.typeName === 'EffectBlueprint'">
					<EffectPreview
						ref="effect"
						class="cb-preview-view"
						:key="previewSource.instance"
						:effect="previewSource"
						:play-key="previewSource.instance"
						:visible="true"
					/>
					<div class="cb-button" @click="$refs.effect.play()">Play again</div>
				</template>
				<DocumentPreview v-else class="cb-preview-view" :blueprint="previewSource" />
			</div>
			<ObjectPopup v-if="hovered" v-bind="hovered" />
		</div>

		<div v-if="source !== 'ready'" class="cb-status">
			<span class="cb-count">{{ countText }}</span>
			<template v-if="selected">
				<img class="cb-row-icon" v-if="hasTypeIcon(selected)" :src="iconSrc(selected.typeName)" />
				<span class="cb-status-path">{{ selected.name }}</span>
				<span class="cb-references" :title="references">{{ references }}</span>
				<template v-if="selectedBlueprint">
					<div class="cb-button" @click="toggleFavorite">
						{{ selectedIsFavorite ? 'Unfavorite' : 'Favorite' }}
					</div>
					<div v-if="selectedKind" class="cb-button primary" @click="open(selected)">
						Open in {{ kindLabels[selectedKind] }}
					</div>
					<div
						v-if="selectedBlueprint.typeName === 'EffectBlueprint'"
						class="cb-button"
						@click="openEffect(selectedBlueprint)"
					>
						Open effect
					</div>
				</template>
				<template v-else-if="canGet(selected)">
					<span class="cb-unloaded">{{ selectedText }}</span>
					<template v-if="dependencyOf(selected)">
						<div class="cb-button" @click="removeDependency(selected)">Remove from project</div>
						<div class="cb-button primary" v-if="needsReload(selected)" @click="saveAndReload">
							Save and Reload
						</div>
					</template>
				</template>
				<span class="cb-unloaded" v-else-if="isInstalled(selected)">{{ CANNOT_BE_PLACED }}</span>
				<template v-else-if="selected.entry">
					<div class="cb-button" @click="openShaderOf(selected.entry)">Open shader</div>
					<div class="cb-button primary" @click="open(selected)">Open material</div>
				</template>
				<div class="cb-button primary" v-else-if="selected.surface" @click="open(selected)">Open shader</div>
				<template v-else>
					<div class="cb-button" @click="openPrefab(selected)">Open prefab</div>
					<div class="cb-button primary" @click="open(selected)">Place</div>
				</template>
				<!-- One element at one place while the object loads, so that the click of an author is not lost. -->
				<div
					v-if="canPlaceSelected"
					key="place"
					class="cb-button"
					:class="{ primary: !selectedKind }"
					@click="placeSelected"
				>
					Place
				</div>
			</template>
			<span class="cb-hint" v-else-if="results.length > 0">{{ hint }}</span>
			<template v-if="isCatalogSource">
				<div class="cb-button" :class="{ disabled: !hasPreviousPage }" @click="previousPage">Previous</div>
				<div class="cb-button" :class="{ disabled: !hasNextPage }" @click="nextPage">Next</div>
			</template>
			<div class="cb-button" v-if="isSurfaceSource" @click="scan">
				{{ library.scanning ? 'Scanning level' : 'Scan level' }}
			</div>
		</div>
		<PointerLabel v-if="dragLabel" v-bind="dragLabel" />
	</div>
</template>

<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import { IAssetRecipe, signals } from '@/script/modules/Signals';
import { Blueprint, BlueprintSource, gameplayKind } from '@/script/types/Blueprint';
import { openGameplay, showGameplay, kindLabels } from '@/script/modules/Gameplay';
import { GameObject } from '@/script/types/GameObject';
import { afterLayout, DOUBLE_CLICK_MS, getPaths, hasLowerCase, hasUpperCase, plural } from '@/script/modules/Utils';
import { library, MaterialEntry, openMaterial, openShader, scanLevel } from '@/script/modules/SurfaceLibrary';
import {
	assetCtrRef,
	assetSource,
	effectiveOf,
	instancesOf,
	placeAsset,
	requestAssets,
	store
} from '@/script/modules/BlueprintAssets';
import { DragLabel, dragIntoLevel, DragSource, Placeable } from '@/script/modules/LevelDrag';
import {
	IDependencyResult,
	IProjectDependency,
	ListDependenciesMessage,
	RemoveDependencyMessage
} from '@/script/messages/DependencyMessages';
import PointerLabel from '@/script/components/widgets/PointerLabel.vue';
import Search from '@/script/components/widgets/Search.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import AssetThumbnail from './AssetThumbnail.vue';
import ObjectPopup from './ObjectPopup.vue';
import DocumentPreview from './DocumentPreview.vue';
import EffectPreview from './Gameplay/EffectPreview.vue';
import ReadyBrowser from './ReadyBrowser.vue';
import {
	CatalogCategory,
	CatalogFacet,
	CatalogItem,
	hasMesh,
	isPlaceableType,
	ObjectItem,
	objectItem,
	searchCatalog,
	typeLabel
} from '@/script/modules/AssetCatalog';
import { createBlueprint } from '@/script/modules/BlueprintManager';
import { asList, inEngine, on } from '@/script/modules/VEXT';
import { isLevelPart } from '@/script/modules/LevelGraph';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { close as closeAssetSession, connect as connectAssetSession, inspect } from '@/script/modules/AssetSession';
import type { CreatedKind } from '@/script/modules/Creations';

interface Folder {
	name: string;
	children: Folder[];
	byName: { [lowerName: string]: Folder };
	items: Blueprint[];
	total: number;
}

// Blueprints and the authoring entries share the fields the grid, list and search read.
interface MaterialItem {
	id: string;
	name: string;
	fileName: string;
	typeName: 'Material';
	entry: MaterialEntry;
}

interface ShaderItem {
	id: string;
	name: string;
	fileName: string;
	typeName: 'Shader';
	surface: string;
}

interface PrefabItem {
	id: string;
	name: string;
	fileName: string;
	typeName: 'Prefab';
	recipe: IAssetRecipe;
}

// An installed asset from the catalog. blueprint is the level blueprint with the same partition, if it can be placed. shown
// is the blueprint of an object that was only loaded to be seen.
interface InstalledItem {
	id: string;
	name: string;
	fileName: string;
	typeName: string;
	catalog: CatalogItem;
	blueprint: Blueprint | null;
	shown: Blueprint | null;
}

type Item = Blueprint | MaterialItem | ShaderItem | PrefabItem | InstalledItem;

interface Cell {
	index: number;
	item: Item;
}

// The object that a popup shows: one that the level has, or one that it does not have.
interface PopupSource {
	blueprint: BlueprintSource | null;
	item: ObjectItem | null;
}

// What the popup takes.
interface Hovered extends PopupSource {
	anchor: DOMRect;
	picture: string;
	title: string;
}

// title is that of the running level, when it is a map of the author.
interface SavedMaps {
	projects: { id: number; title: string }[];
	title?: string;
}

type Source = 'ready' | 'game' | 'installed' | 'favorites' | 'recent' | 'materials' | 'shaders' | 'prefabs';

const TILE_WIDTH = 112;
const TILE_HEIGHT = 170;
const LIST_HEIGHT = 24;
const ALL_MAPS_HEIGHT = 32;
const OVERSCAN_ROWS = 3;
const RECENT_LIMIT = 30;
const CATALOG_PAGE_SIZE = 200;
const CATALOG_SEARCH_DELAY_MS = 250;
const CATALOG_INDEXING_POLL_MS = 2000;
// How long an object stays selected before the game loads it for the preview. Not before a double click has ended.
const PREVIEW_DELAY_MS = DOUBLE_CLICK_MS;
// How long the pointer stays on an object before the popup opens. An open popup changes to the next object sooner.
const POPUP_DELAY_MS = 350;
const POPUP_CHANGE_MS = 80;
const RELOAD_STATE_KEY = 'veContentBrowserReload';
const CANNOT_BE_PLACED = "This asset can't be placed";

function newFolder(name: string): Folder {
	return { name, children: [], byName: {}, items: [], total: 0 };
}

function finishFolder(folder: Folder): number {
	folder.children.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
	let total = folder.items.length;
	for (const child of folder.children) {
		total += finishFolder(child);
	}
	folder.total = total;
	return total;
}

function collect(folder: Folder, out: Blueprint[]) {
	for (const item of folder.items) {
		out.push(item);
	}
	for (const child of folder.children) {
		collect(child, out);
	}
}

@Component({
	components: {
		PointerLabel,
		Search,
		SelectMenu,
		AssetThumbnail,
		ObjectPopup,
		DocumentPreview,
		EffectPreview,
		ReadyBrowser
	}
})
export default class ExplorerComponent extends Vue {
	// Assigned frozen: Vue does not observe the tree or the blueprints in it.
	root: Folder | null = null;
	path: string[] = [];
	source: Source = 'ready';
	search = '';
	// This level and All maps only. Empty lists every blueprint, or for All maps the high-level categories.
	category = '';
	typeFilter = '';
	view: 'grid' | 'list' = 'grid';
	selected: Item | null = null;
	recent: Blueprint[] = [];
	favorites: Blueprint[] = [];
	dependencies: IProjectDependency[] = [];
	// The last refused add or remove of this player.
	dependencyRefusal: IDependencyResult | null = null;
	library = library;
	createOptions = [
		{ value: 'weapon', label: 'Weapon' },
		{ value: 'vehicle', label: 'Vehicle' }
	];
	// Bumped when objects are spawned or deleted, so the reference counts are computed again.
	levelRevision = 0;
	// Assigned frozen. Loaded blueprints by lowercase partition guid, to match catalog items.
	blueprintsByPartition: { [partitionGuid: string]: Blueprint } = {};
	// All maps only. A level of the game, the project of a saved map, or empty for all of them.
	mapFilter: string | number = '';
	// The names of the game's levels.
	mapNames: Record<string, string> = {};
	savedMaps: SavedMaps = { projects: [] };
	// The installed assets of the saved maps that were chosen, by project.
	savedPartitions: Record<number, string[]> = {};
	catalogItems: CatalogItem[] = [];
	catalogCategories: CatalogFacet[] = [];
	catalogTypes: CatalogFacet[] = [];
	// Rime's categories in browser order, from the last catalog reply.
	categoryTypes: CatalogCategory[] = [];
	catalogTotal = 0;
	catalogOffset = 0;
	catalogLoading = false;
	catalogError = '';
	catalogIndexing = false;
	catalogIndexError = '';
	// How many results the search in This level has in all maps. 0 until the catalog answers.
	allMapsTotal = 0;

	scrollTop = 0;
	viewWidth = 0;
	viewHeight = 0;

	// The objects that the game loaded only to be seen, what it does now for an object, and why it could not show or place
	// one, by lowercase partition guid.
	shown: { [partitionGuid: string]: Blueprint | null } = {};
	progress: { [partitionGuid: string]: string } = {};
	dragLabel: DragLabel | null = null;
	failures: { [partitionGuid: string]: string } = {};

	// What the popup shows, or null while it is closed.
	hovered: Hovered | null = null;

	private previewTimer = 0;
	private hoverTimer = 0;
	private hoverIndex = -1;
	private connections: { disconnect(): void }[] = [];
	private iconCache: { [type: string]: string } = {};
	private pressed: { item: Item; time: number } | null = null;
	private catalogTimer = 0;
	private catalogQuery = 0;
	private allMapsQuery = 0;
	private catalogConnected = false;

	mounted() {
		this.connections = [
			signals.blueprintsRegistered.connect(this.onBlueprintsRegistered.bind(this)),
			signals.favoritesChanged.connect(this.onFavoritesChanged.bind(this)),
			signals.setDependencies.connect(this.onSetDependencies.bind(this)),
			signals.dependencyResult.connect(this.onDependencyResult.bind(this)),
			signals.spawnedGameObject.connect(this.onLevelChanged.bind(this)),
			signals.deletedGameObject.connect(this.onLevelChanged.bind(this)),
			signals.reveal.connect(this.onReveal.bind(this)),
			// The popup is outside the editor view, which the game view hides.
			signals.setActiveView.connect(this.endHover),
			{ disconnect: on('LargeObject', this.onLargeObject.bind(this)) }
		];
		this.onFavoritesChanged();
		window.vext.SendMessage(new ListDependenciesMessage());
		this.restoreReloadState();

		// The browser can open after the blueprints arrived.
		const blueprints = window.editor.blueprintManager.GetBlueprintsSorted();
		if (blueprints.length > 0) {
			this.onBlueprintsRegistered(blueprints);
		}

		window.addEventListener('resize', this.resized);
		// Cohtml sends no mouseleave after the element under the pointer was replaced, as when its picture arrives.
		document.addEventListener('mousemove', this.onMouseMove);
		this.$nextTick(this.measure);
	}

	beforeDestroy() {
		for (const connection of this.connections) {
			connection.disconnect();
		}
		window.removeEventListener('resize', this.resized);
		document.removeEventListener('mousemove', this.onMouseMove);
		window.clearTimeout(this.catalogTimer);
		window.clearTimeout(this.previewTimer);
		window.clearTimeout(this.hoverTimer);
		if (this.catalogConnected) {
			closeAssetSession();
		}
	}

	updated() {
		this.measure();
	}

	private onBlueprintsRegistered(blueprints: Blueprint[]) {
		const root = newFolder('');
		const byPartition: { [partitionGuid: string]: Blueprint } = {};

		for (const blueprint of blueprints) {
			byPartition[String(blueprint.partitionGuid).toLowerCase()] = blueprint;
			let folder = root;

			for (const part of getPaths(blueprint.name)) {
				const key = part.toLowerCase();
				let child = folder.byName[key];

				if (child === undefined) {
					child = newFolder(part);
					folder.byName[key] = child;
					folder.children.push(child);
				} else if (hasUpperCase(part) && !hasUpperCase(child.name) && hasLowerCase(child.name)) {
					// Some paths are referenced in lowercase. Prefer the spelling with capitals.
					child.name = part;
				}

				folder = child;
			}

			folder.items.push(blueprint);
		}

		finishFolder(root);
		this.root = Object.freeze(root);
		this.blueprintsByPartition = Object.freeze(byPartition);

		// The loaded blueprints are sorted into Rime's categories.
		if (!this.categoryTypes.some((category) => category.types.length > 0)) {
			this.loadCategoryTypes();
		}
	}

	private onFavoritesChanged() {
		this.favorites = Object.freeze(window.editor.favorites.values()) as Blueprint[];
	}

	private onSetDependencies(dependencies: IProjectDependency[]) {
		this.dependencies = Object.freeze(dependencies) as IProjectDependency[];
	}

	private onDependencyResult(result: IDependencyResult) {
		this.dependencyRefusal = result.ok ? null : result;
		if (result.op === 'reload' && !result.ok) {
			window.localStorage.removeItem(RELOAD_STATE_KEY);
		}
	}

	private onLevelChanged() {
		this.levelRevision++;
	}

	get materialItems(): MaterialItem[] {
		const items = this.library.materials.map(
			(entry): MaterialItem => ({
				id: 'material:' + entry.id,
				name: entry.path,
				fileName: entry.name,
				typeName: 'Material',
				entry
			})
		);
		return Object.freeze(items) as MaterialItem[];
	}

	get shaderItems(): ShaderItem[] {
		const items = this.library.shaders.map(
			(surface): ShaderItem => ({
				id: 'shader:' + surface,
				name: surface,
				fileName: surface.substring(surface.lastIndexOf('/') + 1),
				typeName: 'Shader',
				surface
			})
		);
		return Object.freeze(items) as ShaderItem[];
	}

	get prefabItems(): PrefabItem[] {
		const items = Object.values(store.recipes)
			.map(
				(recipe): PrefabItem => ({
					id: 'prefab:' + recipe.name,
					name: recipe.name,
					fileName: recipe.name,
					typeName: 'Prefab',
					recipe
				})
			)
			.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
		return Object.freeze(items) as PrefabItem[];
	}

	get installedItems(): InstalledItem[] {
		const items = this.catalogItems.map(
			(catalog): InstalledItem => ({
				id: 'installed:' + catalog.source + ':' + catalog.id,
				name: catalog.name,
				fileName: catalog.name.substring(catalog.name.lastIndexOf('/') + 1),
				typeName: catalog.type,
				catalog,
				blueprint: this.blueprintsByPartition[catalog.id.toLowerCase()] || null,
				shown: this.shown[catalog.id.toLowerCase()] || null
			})
		);
		return Object.freeze(items) as InstalledItem[];
	}

	get isCatalogSource(): boolean {
		return this.source === 'installed';
	}

	get mapOptions() {
		const { projects, title } = this.savedMaps;
		const installed = Object.entries(this.mapNames).map(([value, label]) => ({ value, label }));
		const saved = projects.map((project) => ({ value: project.id, label: project.title }));
		const byLabel = (a: { label: string }, b: { label: string }) => a.label.localeCompare(b.label);

		return [
			{ value: 'current', label: title ? 'This map · ' + title : 'This map' },
			{ value: '', label: 'All maps' },
			...saved.sort(byLabel),
			...installed.sort(byLabel)
		];
	}

	get hasPreviousPage(): boolean {
		return this.catalogOffset > 0 && !this.catalogLoading;
	}

	get hasNextPage(): boolean {
		return this.catalogOffset + this.catalogItems.length < this.catalogTotal && !this.catalogLoading;
	}

	get hasCategories(): boolean {
		return this.source === 'game' || this.isCatalogSource;
	}

	get isSurfaceSource(): boolean {
		return this.source === 'materials' || this.source === 'shaders';
	}

	get folder(): Folder | null {
		let folder = this.root;

		for (const name of this.path) {
			if (!folder) {
				return null;
			}
			folder = folder.byName[name.toLowerCase()];
		}

		return folder || null;
	}

	get sourceLabel(): string {
		return {
			ready: 'Ready-made',
			game: 'This level',
			installed: this.mapOptions.find((option) => option.value === this.mapFilter)?.label || 'All maps',
			favorites: 'Favorites',
			recent: 'Recent',
			materials: 'Materials',
			shaders: 'Shaders',
			prefabs: 'Prefabs'
		}[this.source];
	}

	get scopeItems(): Item[] {
		if (this.source === 'ready') {
			return [];
		}

		if (this.source === 'favorites') {
			return this.favorites;
		}

		if (this.source === 'recent') {
			return this.recent;
		}

		if (this.source === 'materials') {
			return this.materialItems;
		}

		if (this.source === 'shaders') {
			return this.shaderItems;
		}

		if (this.source === 'prefabs') {
			return this.prefabItems;
		}

		if (this.source === 'installed') {
			return this.installedItems;
		}

		const out: Blueprint[] = [];
		if (this.folder) {
			collect(this.folder, out);
		}
		return Object.freeze(out) as Blueprint[];
	}

	get searched(): Item[] {
		const terms = this.search
			.toLowerCase()
			.split(/\s+/)
			.filter((term) => term.length > 0);

		// The catalog is searched on the server.
		if (terms.length === 0 || this.isCatalogSource) {
			return this.scopeItems;
		}

		const out = this.scopeItems.filter((item) => {
			let text = item.name + ' ' + item.fileName;
			if ('entry' in item) {
				text += ' ' + item.entry.surface;
			}
			text = text.toLowerCase();
			return terms.every((term) => text.indexOf(term) !== -1);
		});
		return Object.freeze(out) as Item[];
	}

	get categoryOfType(): { [type: string]: string } {
		const out: { [type: string]: string } = {};
		for (const category of this.categoryTypes) {
			for (const type of category.types) {
				out[type] = category.name;
			}
		}
		return Object.freeze(out);
	}

	// The category of a loaded blueprint, the one Rime gives its partition.
	blueprintCategory(type: string): string {
		return this.categoryOfType[type] || 'Other';
	}

	// The categories of the search matches in browser order. The catalog counts them on the server.
	get categoryCounts(): CatalogFacet[] {
		const counts: { [category: string]: number } = {};

		if (this.isCatalogSource) {
			for (const facet of this.catalogCategories) {
				counts[facet.name] = facet.count;
			}
		} else {
			for (const item of this.searched) {
				const category = this.blueprintCategory(item.typeName);
				counts[category] = (counts[category] || 0) + 1;
			}
		}

		if (this.category !== '' && counts[this.category] === undefined) {
			counts[this.category] = 0;
		}

		const order = this.categoryTypes.map((category) => category.name);
		const rank = (name: string) => (order.indexOf(name) === -1 ? order.length : order.indexOf(name));
		return Object.keys(counts)
			.sort((a, b) => rank(a) - rank(b) || a.localeCompare(b))
			.map((name) => ({ name, count: counts[name] }));
	}

	// The search matches in the selected category. The catalog filters by category on the server.
	get categorized(): Item[] {
		if (this.source !== 'game' || this.category === '') {
			return this.searched;
		}

		const out = this.searched.filter((item) => this.blueprintCategory(item.typeName) === this.category);
		return Object.freeze(out) as Item[];
	}

	get allCount(): number {
		if (!this.isCatalogSource) {
			return this.categorized.length;
		}
		return this.catalogTypes.reduce((sum, facet) => sum + facet.count, 0);
	}

	get typeCounts(): { type: string; count: number }[] {
		const counts: { [type: string]: number } = {};

		if (this.isCatalogSource) {
			for (const facet of this.catalogTypes) {
				counts[facet.name] = facet.count;
			}
		} else {
			for (const item of this.categorized) {
				counts[item.typeName] = (counts[item.typeName] || 0) + 1;
			}
		}

		// The catalog keeps the active type while a new search is on its way.
		if (this.isCatalogSource && this.typeFilter !== '' && counts[this.typeFilter] === undefined) {
			counts[this.typeFilter] = 0;
		}

		return Object.keys(counts)
			.sort()
			.map((type) => ({ type, count: counts[type] }));
	}

	get results(): Item[] {
		if (this.typeFilter === '') {
			return this.categorized;
		}

		const out = this.categorized.filter((item) => item.typeName === this.typeFilter);
		return Object.freeze(out) as Item[];
	}

	get columns(): number {
		if (this.view === 'list') {
			return 1;
		}
		return Math.max(1, Math.floor((this.viewWidth - 8) / TILE_WIDTH));
	}

	get rowHeight(): number {
		return this.view === 'list' ? LIST_HEIGHT : TILE_HEIGHT;
	}

	// Only the rows in view are rendered. Spacers keep the scroll height of the full result.
	get windowed(): { top: number; bottom: number; rows: { index: number; inView: boolean; cells: Cell[] }[] } {
		const columns = this.columns;
		const rowHeight = this.rowHeight;
		const rowCount = Math.ceil(this.results.length / columns);
		const first = Math.max(0, Math.floor(this.scrollTop / rowHeight) - OVERSCAN_ROWS);
		const last = Math.min(rowCount, Math.ceil((this.scrollTop + this.viewHeight) / rowHeight) + OVERSCAN_ROWS);
		const rows: { index: number; inView: boolean; cells: Cell[] }[] = [];

		for (let row = first; row < last; row++) {
			const cells: Cell[] = [];
			const end = Math.min(this.results.length, (row + 1) * columns);

			for (let index = row * columns; index < end; index++) {
				cells.push({ index, item: this.results[index] });
			}

			const inView = (row + 1) * rowHeight > this.scrollTop && row * rowHeight < this.scrollTop + this.viewHeight;
			rows.push({ index: row, inView, cells });
		}

		return {
			top: first * rowHeight,
			bottom: Math.max(0, rowCount - Math.max(first, last)) * rowHeight,
			rows
		};
	}

	// The loaded blueprint behind the selection, which can be placed and favorited.
	kindLabels = kindLabels;
	openGameplay = openGameplay;
	CANNOT_BE_PLACED = CANNOT_BE_PLACED;

	get selectedKind() {
		return this.selectedBlueprint && gameplayKind(this.selectedBlueprint.typeName);
	}

	get selectedBlueprint(): Blueprint | null {
		const item = this.selected;
		if (item instanceof Blueprint) {
			return item;
		}
		return item && 'catalog' in item ? item.blueprint : null;
	}

	get selectedIsFavorite(): boolean {
		return this.selectedBlueprint !== null && this.favorites.indexOf(this.selectedBlueprint) !== -1;
	}

	get emptyText(): string {
		if (this.source === 'game' && !this.root) {
			return 'Loading the assets of this level...';
		}
		if (this.isCatalogSource) {
			if (this.catalogError !== '') {
				return "Couldn't load the assets of all maps: " + this.catalogError;
			}
			if (this.catalogIndexing && this.catalogTotal === 0) {
				return 'Reading all maps for the first time...';
			}
			if (this.catalogLoading) {
				return 'Searching all maps';
			}
			if (this.category === '' && this.typeFilter === '' && this.categoryCounts.length > 0) {
				const names = this.categoryCounts.map((c) => c.name).join(', ');
				return 'No matches here. There are matches in ' + names;
			}
			if (!this.mapFilter && this.search.trim() === '' && this.category === '' && this.typeFilter === '') {
				return 'No assets are installed';
			}
		}
		if (this.scopeItems.length > 0) {
			return 'No matching assets';
		}
		if (this.isSurfaceSource && this.library.scanning) {
			return 'Scanning the level...';
		}
		return {
			ready: '',
			game: 'No matching assets',
			installed: 'No matching assets',
			favorites: 'No favorites',
			recent: 'Nothing placed yet',
			materials: 'No materials yet. Scan the level or select an object',
			shaders: 'No shaders yet. Scan the level or select an object',
			prefabs: 'No saved prefabs'
		}[this.source];
	}

	get hint(): string {
		if (this.source === 'materials') {
			return 'Double-click to open a material';
		}
		if (this.source === 'shaders') {
			return 'Double-click to open a shader';
		}
		if (this.source === 'prefabs') {
			return 'Double-click a prefab or drag it into the level to place it';
		}
		if (this.isCatalogSource) {
			return 'Double-click an object or drag it into the level to place it';
		}
		return 'Double-click to open or place. You can also drag objects into the level';
	}

	get countText(): string {
		if (this.isCatalogSource) {
			let text = `${this.catalogTotal} items`;
			if (this.catalogItems.length > 0) {
				const first = this.catalogOffset + 1;
				const last = this.catalogOffset + this.catalogItems.length;
				text = `${first}-${last} of ${text}`;
			}
			if (this.catalogIndexing) {
				text += ', still reading, there may be more';
			}
			if (this.catalogIndexError !== '') {
				text += ', last update failed: ' + this.catalogIndexError;
			}
			return text;
		}

		const total = this.scopeItems.length;
		const shown = this.results.length;
		return shown === total ? `${total} items` : `${shown} of ${total} items`;
	}

	// Where the selected asset is used, from the level objects and the surface library.
	get references(): string {
		// Read for the dependency: the level objects themselves are not observed.
		// eslint-disable-next-line @typescript-eslint/no-unused-expressions
		this.levelRevision;

		const item = this.selected;
		if (!item) {
			return '';
		}

		if (item instanceof Blueprint) {
			return this.placements(item);
		}

		if ('catalog' in item) {
			const { source } = item.catalog;
			const placed = item.blueprint && this.placements(item.blueprint);
			const texts = [this.itemMaps(item.catalog), placed].filter(Boolean);
			return texts.join(' · ') || 'From ' + source.substring(source.lastIndexOf('/') + 1);
		}

		if ('entry' in item) {
			const go = window.editor.getGameObjectByGuidStr(item.entry.objectGuid);
			const owner = go ? go.name || go.blueprintCtrRef.name : 'an object that was removed';
			return `${owner} - ${item.entry.surface}`;
		}

		if ('surface' in item) {
			const count = this.library.materials.filter((entry) => entry.surface === item.surface).length;
			return 'Used by ' + plural(count, 'material');
		}

		const { name, version } = item.recipe;
		const parts = effectiveOf(item.recipe).members.length;
		return `v${version}, ${plural(parts, 'part')}, ${plural(instancesOf(name).length, 'use')}`;
	}

	placements(blueprint: Blueprint): string {
		const count = this.levelObjects().filter((go) =>
			go.blueprintCtrRef.instanceGuid.equals(blueprint.instanceGuid)
		).length;
		return count === 0 ? 'Not placed in the level' : plural(count, 'placement') + ' in the level';
	}

	@Watch('path')
	@Watch('source')
	@Watch('search')
	@Watch('category')
	@Watch('typeFilter')
	@Watch('view')
	onScopeChanged() {
		this.scrollTo(0);
	}

	@Watch('source')
	onSourceChanged() {
		window.clearTimeout(this.catalogTimer);
		this.countAllMaps();
	}

	// Types belong to a category.
	@Watch('category')
	onCategoryChanged() {
		this.typeFilter = '';
	}

	// Typing waits for a pause before the catalog is searched.
	@Watch('search')
	@Watch('category')
	@Watch('typeFilter')
	onCatalogQueryChanged() {
		window.clearTimeout(this.catalogTimer);
		this.countAllMaps();
		if (this.isCatalogSource) {
			this.catalogTimer = window.setTimeout(() => this.queryCatalog(0), CATALOG_SEARCH_DELAY_MS);
		}
	}

	private countAllMaps() {
		const count = ++this.allMapsQuery;
		this.allMapsTotal = 0;
		if (this.source !== 'game' || this.search.trim() === '') {
			return;
		}

		this.catalogTimer = window.setTimeout(async () => {
			this.connectCatalog();
			try {
				const page = await searchCatalog({
					search: this.search.trim(),
					offset: 0,
					limit: 0,
					category: this.category,
					type: this.typeFilter
				});
				if (count === this.allMapsQuery) {
					this.allMapsTotal = page.total;
				}
			} catch (error) {
				console.warn('The catalog is unavailable: ' + (error as Error).message);
			}
		}, CATALOG_SEARCH_DELAY_MS);
	}

	private connectCatalog() {
		if (!this.catalogConnected) {
			connectAssetSession();
			this.catalogConnected = true;
		}
	}

	async loadCategoryTypes() {
		this.connectCatalog();
		try {
			const page = await searchCatalog({ search: '', offset: 0, limit: 0, category: '', type: '' });
			this.categoryTypes = Object.freeze(page.categoryTypes || []) as CatalogCategory[];
		} catch (error) {
			console.warn('The catalog categories are unavailable: ' + (error as Error).message);
		}
	}

	async loadMaps() {
		this.connectCatalog();
		try {
			const [{ maps }, saved] = await Promise.all([
				window.vext.request<{ maps: Record<string, string> }>('GameNames', { identifiers: [] }),
				inspect({ kind: 'saved-maps' }) as Promise<SavedMaps>
			]);
			// The level that new maps run in.
			delete maps.EDITORMAP;
			this.mapNames = maps;
			this.savedMaps = { ...saved, projects: asList(saved.projects) };
			this.savedPartitions = {};
		} catch (error) {
			console.warn('The map names are unavailable: ' + (error as Error).message);
		}
	}

	chooseMap(value: string | number) {
		if (value === 'current') {
			this.openSource('game');
		} else {
			this.openSource('installed', value);
		}
	}

	async queryCatalog(offset: number) {
		window.clearTimeout(this.catalogTimer);
		this.connectCatalog();

		const query = ++this.catalogQuery;
		this.catalogLoading = true;
		this.catalogError = '';

		try {
			const map = this.mapFilter;
			let partitions: string[] | undefined;
			if (typeof map === 'number') {
				partitions = this.savedPartitions[map] || (await this.readSavedMap(map));
				if (query !== this.catalogQuery) {
					return;
				}
			}

			const page = await searchCatalog({
				map: typeof map === 'string' ? map : undefined,
				partitions,
				search: this.search.trim(),
				offset,
				limit: CATALOG_PAGE_SIZE,
				category: this.category,
				type: this.typeFilter
			});
			if (query !== this.catalogQuery) {
				return;
			}
			this.catalogItems = Object.freeze(page.items) as CatalogItem[];
			this.catalogCategories = Object.freeze(page.categories || []) as CatalogFacet[];
			this.catalogTypes = Object.freeze(page.types || []) as CatalogFacet[];
			this.categoryTypes = Object.freeze(page.categoryTypes || []) as CatalogCategory[];
			this.catalogTotal = page.total;
			this.catalogOffset = offset;
			this.catalogIndexing = page.indexing === true;
			this.catalogIndexError = page.error || '';

			if (this.catalogIndexing && this.isCatalogSource) {
				this.catalogTimer = window.setTimeout(() => this.queryCatalog(offset), CATALOG_INDEXING_POLL_MS);
			}
		} catch (error) {
			if (query !== this.catalogQuery) {
				return;
			}
			this.catalogItems = [];
			this.catalogCategories = [];
			this.catalogTypes = [];
			this.catalogTotal = 0;
			this.catalogOffset = 0;
			this.catalogIndexing = false;
			this.catalogIndexError = '';
			this.catalogError = (error as Error).message;
		} finally {
			if (query === this.catalogQuery) {
				this.catalogLoading = false;
			}
		}
	}

	private async readSavedMap(project: number) {
		const reply = (await inspect({ kind: 'saved-map', project })) as { partitions: string[] };
		const partitions = asList<string>(reply.partitions);
		this.savedPartitions[project] = partitions;
		return partitions;
	}

	previousPage() {
		if (this.hasPreviousPage) {
			this.queryCatalog(Math.max(0, this.catalogOffset - CATALOG_PAGE_SIZE));
			this.scrollTo(0);
		}
	}

	nextPage() {
		if (this.hasNextPage) {
			this.queryCatalog(this.catalogOffset + CATALOG_PAGE_SIZE);
			this.scrollTo(0);
		}
	}

	@Watch('results')
	onResultsChanged() {
		const selected = this.selected;
		if (selected) {
			this.selected = this.results.find((item) => item.id === selected.id) || null;
		}
		this.endHover();
	}

	@Watch('categorized')
	onCategorizedChanged() {
		if (this.isCatalogSource) {
			return;
		}
		if (this.typeFilter !== '' && !this.categorized.some((item) => item.typeName === this.typeFilter)) {
			this.typeFilter = '';
		}
	}

	// A panel that comes to the front has its size only after a layout.
	resized() {
		afterLayout(this.measure);
	}

	measure() {
		const scroller = this.$refs.scroller as HTMLElement;
		if (!scroller || !scroller.clientHeight) {
			return;
		}
		if (scroller.clientWidth !== this.viewWidth) {
			this.viewWidth = scroller.clientWidth;
		}
		if (scroller.clientHeight !== this.viewHeight) {
			this.viewHeight = scroller.clientHeight;
		}

		// Gameface shows a shorter list from another place without a scroll event.
		const rows = Math.ceil(this.results.length / this.columns) * this.rowHeight;
		const height = rows + (this.allMapsTotal > 0 ? ALL_MAPS_HEIGHT : 0);
		const top = Math.min(scroller.scrollTop, Math.max(0, height - scroller.clientHeight));
		if (scroller.scrollTop !== top) {
			scroller.scrollTop = top;
		}
		this.scrollTop = top;
	}

	onScroll() {
		this.endHover();
		this.measure();
	}

	scrollTo(top: number) {
		const scroller = this.$refs.scroller as HTMLElement;
		scroller.scrollTop = top;
		this.scrollTop = scroller.scrollTop;
	}

	create(kind: CreatedKind) {
		signals.createItem.emit(kind);
	}

	openSource(source: Source, map: string | number = '') {
		if (source !== this.source) {
			this.view = source === 'materials' || source === 'shaders' ? 'list' : 'grid';
		}
		this.source = source;

		if (source === 'prefabs') {
			requestAssets();
		} else if (source === 'installed') {
			this.mapFilter = map;
			this.scrollTo(0);
			if (!map) this.loadMaps();
			this.queryCatalog(0);
		} else if (this.isSurfaceSource && this.library.materials.length === 0) {
			this.scan();
		}
	}

	scan() {
		scanLevel();
	}

	openPath(length: number) {
		this.source = 'game';
		this.path = this.path.slice(0, length);
	}

	openFolder(child: Folder) {
		this.path = this.path.concat(child.name);
	}

	// The tile or row under the pointer, or null.
	private itemElement(e: MouseEvent): HTMLElement | null {
		let target = e.target as HTMLElement | null;
		while (target && target.getAttribute('data-idx') === null) {
			target = target.parentElement;
		}
		return target;
	}

	private onMouseMove(e: MouseEvent) {
		if (e.buttons) {
			return;
		}

		const element = (this.$refs.scroller as HTMLElement).contains(e.target as Node) ? this.itemElement(e) : null;
		const index = element ? parseInt(element.getAttribute('data-idx') as string, 10) : -1;
		if (index === this.hoverIndex) {
			return;
		}

		window.clearTimeout(this.hoverTimer);
		this.hoverIndex = index;
		this.hoverTimer = window.setTimeout(() => this.hover(element), this.hovered ? POPUP_CHANGE_MS : POPUP_DELAY_MS);
	}

	// Null for an item without a popup.
	popupSource(item: Item): PopupSource | null {
		const blueprint = item instanceof Blueprint ? item : 'catalog' in item ? item.blueprint : null;
		const prefab = 'recipe' in item ? assetSource(item.recipe) : null;
		const source = blueprint && hasMesh(blueprint.typeName) ? blueprint.getSource() : prefab;
		const object = !source && 'catalog' in item ? objectItem(item.catalog) : null;
		return inEngine && (source || object) ? { blueprint: source, item: object } : null;
	}

	private hover(element: HTMLElement | null) {
		const item = this.results[this.hoverIndex];
		const source = element && item ? this.popupSource(item) : null;
		if (!element || !source) {
			this.hovered = null;
			return;
		}

		// The slot of an asset-thumbnail without a picture is no image.
		const thumbnail = element.firstElementChild as HTMLElement;
		const picture = thumbnail.tagName === 'IMG' ? (thumbnail as HTMLImageElement).src : '';
		const anchor = thumbnail.getBoundingClientRect();
		this.hovered = { ...source, anchor, picture, title: this.itemTitle(item) };
	}

	endHover() {
		window.clearTimeout(this.hoverTimer);
		this.hoverIndex = -1;
		this.hovered = null;
	}

	onItemMouseDown(e: MouseEvent) {
		if (e.button !== 0) {
			return;
		}

		// The preview opens beside the grid after the first press and moves the tiles, so the second one can be on another.
		if (e.detail % 2 === 0) {
			// The first press can also be on a menu that was over the grid.
			if (this.pressed && Date.now() - this.pressed.time < DOUBLE_CLICK_MS) this.open(this.pressed.item);
			return;
		}
		this.pressed = null;

		window.clearTimeout(this.hoverTimer);
		this.hovered = null;
		const target = this.itemElement(e);
		if (!target) {
			return;
		}

		const index = parseInt(target.getAttribute('data-idx') as string, 10);
		const item = this.results[index];
		if (!item) {
			return;
		}

		this.pressed = { item, time: Date.now() };
		this.selected = item;
		dragIntoLevel(e, this.dragSource(item), (label) => (this.dragLabel = label));
	}

	// The drag of the selected item.
	private dragSource(item: Item): DragSource {
		let refusal = '';
		if (!('recipe' in item) && !this.canPlaceSelected) {
			refusal = this.canGet(item) ? this.dependencyText(item) : CANNOT_BE_PLACED;
		}
		return {
			name: item.fileName,
			refusal,
			load: () => this.loadPlaceable(item),
			dropLoading: (transform) => this.placeWhenLoaded(item as InstalledItem, transform)
		};
	}

	private async loadPlaceable(item: Item): Promise<Placeable | null> {
		if ('recipe' in item) {
			return {
				blueprint: assetCtrRef(item.recipe),
				variation: 0,
				place: (transform) => placeAsset(item.recipe, transform)
			};
		}

		const blueprint =
			item instanceof Blueprint
				? item
				: (item as InstalledItem).blueprint || (await this.getBlueprint(item as InstalledItem));
		return (
			blueprint && {
				blueprint: blueprint.getCtrRef(),
				variation: blueprint.getDefaultVariation(),
				place: (transform) => this.place(blueprint, transform)
			}
		);
	}

	open(item: Item) {
		if (item instanceof Blueprint || 'catalog' in item) {
			const blueprint = item instanceof Blueprint ? item : item.blueprint;
			if (!blueprint) {
				if (this.canGet(item) && !this.dependencyOf(item)) this.placeInstalled(item);
				return;
			}
			const kind = gameplayKind(blueprint.typeName);
			if (!kind) return this.place(blueprint);
			showGameplay({
				kind,
				path: blueprint.name.toLowerCase(),
				partition: blueprint.partitionGuid.toString(),
				instance: blueprint.instanceGuid.toString()
			});
		} else if ('entry' in item) {
			openMaterial(item.entry);
		} else if ('surface' in item) {
			openShader(item.surface);
		} else {
			placeAsset(item.recipe);
		}
	}

	openPrefab(item: PrefabItem) {
		signals.openPrefab.emit(item.name);
	}

	openEffect({ name, partitionGuid, instanceGuid }: Blueprint) {
		showGameplay({
			kind: 'effect',
			path: name.toLowerCase(),
			partition: partitionGuid.toString(),
			instance: instanceGuid.toString()
		});
	}

	openShaderOf(entry: MaterialEntry) {
		openShader(entry.surface, entry);
	}

	// A name of the game has no spaces. Its parts can go on in the next line of a tile.
	nameParts(name: string): string[] {
		return name.match(/[^_]{0,11}_|[^_]{1,12}/g) || [];
	}

	hasTypeIcon(item: Item): boolean {
		return item instanceof Blueprint || 'catalog' in item || 'recipe' in item;
	}

	isInstalled(item: Item): boolean {
		return 'catalog' in item;
	}

	isUnloaded(item: Item): boolean {
		return 'catalog' in item && item.blueprint === null;
	}

	// An object that the level does not have. The game can load it while the level runs (ProjectObjects), or else with the
	// next level load (ProjectDependencies).
	canGet(item: Item): item is InstalledItem {
		return this.isUnloaded(item) && isPlaceableType(item.typeName);
	}

	isUnavailable(item: Item): boolean {
		return this.isUnloaded(item) && !this.canGet(item);
	}

	// The maps that have the asset, the chosen one first.
	itemMaps({ maps, sharedMaps }: CatalogItem): string {
		const chosen = this.mapFilter;
		const names = (levels: string[]) =>
			[...levels]
				.sort((a, b) => Number(b === chosen) - Number(a === chosen))
				.map((level) => this.mapNames[level])
				.filter(Boolean);
		const own = names(maps);
		const shared = names(sharedMaps);
		const project = this.savedMaps.projects.find(({ id }) => id === chosen);
		if (project) own.unshift(project.title);

		const labels = [];
		if (own.length) labels.push('Maps: ' + own.join(', '));
		if (shared.length) labels.push('Shared: ' + shared.join(', '));
		if (typeof chosen === 'string' && sharedMaps.includes(chosen)) labels.reverse();
		return labels.join(' · ');
	}

	itemTitle(item: Item): string {
		const title = this.canGet(item) ? item.name + '\n' + this.dependencyText(item) : item.name;
		const maps = 'catalog' in item && this.itemMaps(item.catalog);
		return maps ? title + '\n' + maps : title;
	}

	dependencyOf(item: InstalledItem): IProjectDependency | null {
		return this.dependencies.find((dependency) => dependency.id === item.catalog.id.toLowerCase()) || null;
	}

	dependencyText(item: InstalledItem): string {
		const refusal = this.dependencyRefusal;
		if (refusal && refusal.id === item.catalog.id.toLowerCase()) {
			return refusal.reason || 'The server refused';
		}

		const dependency = this.dependencyOf(item);
		if (!dependency) {
			return this.failures[item.catalog.id.toLowerCase()] || 'From another map. You can place it here';
		}
		if (dependency.state === 'missing') {
			return "This object's game files are missing: " + (dependency.reason || "they aren't installed");
		}
		// A loaded dependency whose blueprint is not registered yet is still waiting for the level load.
		return 'Save and reload to place this object';
	}

	needsReload(item: InstalledItem): boolean {
		const dependency = this.dependencyOf(item);
		return dependency !== null && dependency.state !== 'missing';
	}

	// The Content Browser opens on the same source and search after the reload. The page is rebuilt then, but
	// Gameface keeps localStorage for the client run.
	saveAndReload() {
		signals.saveAndReloadRequested.emit(() => {
			window.localStorage.setItem(RELOAD_STATE_KEY, JSON.stringify({ source: this.source, search: this.search }));
		});
	}

	private restoreReloadState() {
		const raw = window.localStorage.getItem(RELOAD_STATE_KEY);
		if (!raw) {
			return;
		}
		window.localStorage.removeItem(RELOAD_STATE_KEY);
		const state = JSON.parse(raw) as { source: Source; search: string };
		this.search = state.search;
		this.openSource(state.source);
	}

	get hasPreview(): boolean {
		return inEngine && (this.selectedBlueprint !== null || (this.selected !== null && this.canGet(this.selected)));
	}

	get previewSource(): BlueprintSource | null {
		const item = this.selected;
		const blueprint = this.selectedBlueprint || (item && 'shown' in item ? item.shown : null);
		return blueprint && blueprint.getSource();
	}

	// What the game does now for the selected object, or why it is not in the level.
	get selectedText(): string {
		const item = this.selected as InstalledItem;
		return this.progress[item.catalog.id.toLowerCase()] || this.dependencyText(item);
	}

	@Watch('selected')
	onSelected(item: Item | null, last: Item | null) {
		if (item && last && item.id === last.id) {
			return;
		}
		window.clearTimeout(this.previewTimer);
		if (item && this.hasPreview && this.previewSource === null && !this.dependencyOf(item as InstalledItem)) {
			this.previewTimer = window.setTimeout(() => this.getObject(item as InstalledItem, false), PREVIEW_DELAY_MS);
		}
	}

	private onLargeObject({ id, bytes }: { id: string; bytes: number }) {
		if (this.progress[id]) {
			this.$set(this.progress, id, `Loading a large object (${Math.round(bytes / 1048576)} MB)...`);
		}
	}

	// The game loads an object that the level does not have on the server and on every client, to show it here or to place
	// it. Returns whether it could.
	private async getObject(item: InstalledItem, place: boolean): Promise<boolean> {
		const id = item.catalog.id.toLowerCase();
		this.$set(this.progress, id, 'Loading the object...');
		this.$delete(this.failures, id);
		try {
			const { blueprint } = await window.vext.request('GetObject', { item: item.catalog, place }, 0);
			this.$set(this.shown, id, blueprint ? Object.freeze(createBlueprint(blueprint)) : null);
			return true;
		} catch (error) {
			this.$set(this.failures, id, (error as Error).message);
			return false;
		} finally {
			this.$delete(this.progress, id);
		}
	}

	// Gets an object of another map ready to be placed. Null when it cannot be, and the status bar then says why.
	private async getBlueprint(item: InstalledItem): Promise<Blueprint | null> {
		window.clearTimeout(this.previewTimer);
		if (!(await this.getObject(item, true))) {
			return null;
		}
		const id = item.catalog.id.toLowerCase();
		const blueprint = this.blueprintsByPartition[id];
		if (!blueprint) {
			this.$set(this.failures, id, "This object can't be placed in this level");
		}
		return blueprint || null;
	}

	// The game places the object there if this page starts again before the object has loaded.
	private placeWhenLoaded(item: InstalledItem, transform: LinearTransform) {
		window.vext.SendEvent('PlaceWhenLoaded', { id: item.catalog.id, transform });
	}

	async placeInstalled(item: InstalledItem) {
		const loading = this.getBlueprint(item);
		this.placeWhenLoaded(item, window.editor.editorCore.getRaycastTransform());
		const blueprint = await loading;
		if (blueprint) {
			this.place(blueprint);
		}
	}

	get canPlaceSelected(): boolean {
		const blueprint = this.selectedBlueprint;
		if (blueprint) {
			return (!this.selectedKind || this.selectedKind === 'vehicle') && !isLevelPart(blueprint.typeName);
		}
		return this.selected !== null && this.canGet(this.selected) && !this.dependencyOf(this.selected);
	}

	placeSelected() {
		if (this.selectedBlueprint) {
			this.place(this.selectedBlueprint);
		} else {
			this.placeInstalled(this.selected as InstalledItem);
		}
	}

	removeDependency(item: InstalledItem) {
		this.dependencyRefusal = null;
		window.vext.SendMessage(new RemoveDependencyMessage(item.catalog.id.toLowerCase()));
	}

	isSelected(item: Item): boolean {
		return this.selected !== null && this.selected.id === item.id;
	}

	levelObjects(): GameObject[] {
		return window.editor.gameObjects.values();
	}

	// In the middle of the view without a transform.
	place(blueprint: Blueprint, transform?: LinearTransform) {
		if (isLevelPart(blueprint.typeName) || window.editor.SpawnBlueprint(blueprint, transform) === false) {
			return;
		}
		const recent = this.recent.filter((item) => item.id !== blueprint.id);
		recent.unshift(blueprint);
		this.recent = Object.freeze(recent.slice(0, RECENT_LIMIT)) as Blueprint[];
	}

	toggleFavorite() {
		const blueprint = this.selectedBlueprint;
		if (!blueprint) {
			return;
		}
		if (this.selectedIsFavorite) {
			window.editor.RemoveFavorite(blueprint);
		} else {
			window.editor.AddFavorite(blueprint);
		}
	}

	// Shows an asset path from Details: opens its folder, clears search and filter, selects it.
	onReveal(assetPath: string) {
		const blueprint = window.editor.blueprintManager.findByName(assetPath);
		const parts = blueprint ? getPaths(blueprint.name) : assetPath.split('/').filter((part) => part.length > 0);

		const path: string[] = [];
		let folder = this.root;
		for (const part of parts) {
			const child = folder ? folder.byName[part.toLowerCase()] : undefined;
			if (!child) {
				break;
			}
			path.push(child.name);
			folder = child;
		}

		this.source = 'game';
		this.search = '';
		this.category = '';
		this.typeFilter = '';
		this.path = path;
		this.selected = blueprint;

		if (!blueprint) {
			return;
		}

		// Wait for the watchers that reset the scroll, then scroll the item into view.
		this.$nextTick(() => {
			const index = this.results.indexOf(blueprint);
			if (index === -1) {
				return;
			}
			const row = Math.floor(index / this.columns);
			this.scrollTo(Math.max(0, row * this.rowHeight - this.viewHeight / 2));
		});
	}

	typeLabel(type: string): string {
		return typeLabel(type);
	}

	// Gameface port: type icons via CSS `content:url()` don't render in Gameface,
	// so each item uses an <img> with the icon for its type (Default.svg fallback).
	iconSrc(type: string): string {
		if (this.iconCache[type] === undefined) {
			try {
				// eslint-disable-next-line @typescript-eslint/no-var-requires
				this.iconCache[type] = require('@/icons/types/new/' + type + '.svg');
			} catch (e) {
				// eslint-disable-next-line @typescript-eslint/no-var-requires
				this.iconCache[type] = require('@/icons/types/new/Default.svg');
			}
		}
		return this.iconCache[type];
	}
}
</script>

<style scoped>
.content-browser {
	display: flex;
	flex-direction: column;
	width: 100%;
	height: 100%;
	min-width: 0;
	min-height: 0;
	background: #1b1e22;
	color: #e3e6ea;
	font-family: Roboto, sans-serif;
	font-size: 13px;
}

.cb-toolbar,
.cb-filters,
.cb-status {
	display: flex;
	flex-direction: row;
	align-items: center;
	flex: 0 0 auto;
	background: #292d32;
	border-bottom: 1px solid #15181b;
	padding: 0 6px;
}
.cb-toolbar {
	height: 32px;
}
.cb-map {
	flex: 0 0 168px;
	margin-right: 6px;
}
.cb-filters {
	height: 28px;
	overflow-x: auto;
	overflow-y: hidden;
}
.cb-status {
	height: 28px;
	border-bottom: none;
	border-top: 1px solid #15181b;
}

.cb-crumbs {
	display: flex;
	flex-direction: row;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
}
.cb-crumb {
	color: #abb3bd;
	cursor: pointer;
	padding: 0 2px;
	flex: 0 0 auto;
}
.cb-crumb:hover,
.cb-crumb.current {
	color: #e3e6ea;
}
.cb-sep {
	color: #abb3bd;
	padding-right: 4px;
}
.cb-create {
	flex: 0 0 80px;
	margin: 0 6px;
}

.cb-search {
	display: flex;
	flex: 0 1 260px;
	min-width: 120px;
	margin: 0 6px;
}

.cb-toggle,
.cb-chip,
.cb-button {
	flex: 0 0 auto;
	padding: 3px 8px;
	margin-left: 4px;
	color: #abb3bd;
	background: #1e2125;
	border: 1px solid #15181b;
	border-radius: 2px;
	cursor: pointer;
	white-space: nowrap;
}
.cb-toggle:hover,
.cb-chip:hover,
.cb-button:hover {
	color: #e3e6ea;
}
.cb-toggle.active,
.cb-chip.active {
	color: #e3e6ea;
	border-color: #65b5ed;
}
.cb-chip {
	padding: 1px 8px;
	margin-left: 0;
	margin-right: 4px;
}
.cb-button.disabled {
	color: #5c636b;
	cursor: default;
}
.cb-button.primary {
	color: #1b1e22;
	background: #65b5ed;
	border-color: #65b5ed;
}

.cb-body {
	display: flex;
	flex-direction: row;
	flex: 1 1 auto;
	min-height: 0;
}
.cb-side {
	flex: 0 0 190px;
	overflow-y: auto;
	overflow-x: hidden;
	background: #292d32;
	border-right: 1px solid #15181b;
	padding: 4px 0;
}
.cb-side-title {
	color: #abb3bd;
	padding: 10px 10px 4px 10px;
	border-top: 1px solid #15181b;
	margin-top: 6px;
}
.cb-side-item {
	display: flex;
	flex-direction: row;
	height: 24px;
	align-items: center;
	padding: 0 10px;
	cursor: pointer;
	white-space: nowrap;
}
.cb-side-item:hover {
	background: #1e2125;
}
.cb-side-item.active {
	color: #65b5ed;
}
.cb-side-name {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}
.cb-side-count {
	flex: 0 0 auto;
	color: #abb3bd;
	padding-left: 6px;
}

.cb-main {
	position: relative;
	flex: 1 1 auto;
	min-width: 0;
	overflow-y: auto;
	overflow-x: hidden;
	padding: 0 4px;
}
.cb-empty {
	color: #abb3bd;
	padding: 16px;
}
.cb-all-maps {
	height: 32px;
	line-height: 32px;
	padding: 0 16px;
	color: #65b5ed;
	cursor: pointer;
}
.cb-all-maps:hover {
	background: #1e2125;
}

.cb-preview {
	display: flex;
	flex-direction: column;
	flex: 0 0 280px;
	padding: 0 6px;
	background: #292d32;
	border-left: 1px solid #15181b;
}
.cb-preview .cb-preview-view {
	flex: 1 1 auto;
	height: auto;
}

.cb-grid-row {
	display: flex;
	flex-direction: row;
	height: 170px;
}
.cb-tile {
	display: flex;
	flex-direction: column;
	align-items: center;
	flex: 0 0 auto;
	width: 104px;
	height: 162px;
	margin: 4px;
	padding: 6px 4px 0 4px;
	box-sizing: border-box;
	background: #292d32;
	border: 1px solid #15181b;
	border-radius: 2px;
	cursor: pointer;
}
.cb-tile:hover {
	background: #30353b;
}
.cb-tile.unavailable,
.cb-row.unavailable {
	opacity: 0.6;
}
.cb-tile.selected,
.cb-row.selected {
	border-color: #65b5ed;
}
.cb-tile-picture {
	display: flex;
	align-items: center;
	justify-content: center;
	width: 92px;
	height: 92px;
	flex: 0 0 auto;
	margin-bottom: 4px;
}
.cb-tile-icon {
	width: 36px;
	height: 36px;
}
.cb-tile-name,
.cb-tile-type {
	width: 100%;
	text-align: center;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.cb-tile-name {
	display: flex;
	flex-direction: row;
	flex-wrap: wrap;
	justify-content: center;
	max-height: 42px;
	line-height: 14px;
	font-size: 12px;
}
.cb-tile-type {
	display: flex;
	align-items: center;
	justify-content: center;
	color: #abb3bd;
	font-size: 11px;
}
.cb-get {
	width: 12px;
	height: 12px;
	flex: 0 0 auto;
	margin-right: 4px;
}

.cb-list-row {
	display: flex;
	height: 24px;
}
.cb-row {
	display: flex;
	flex-direction: row;
	align-items: center;
	flex: 1 1 auto;
	min-width: 0;
	padding: 0 6px;
	border: 1px solid transparent;
	cursor: pointer;
	white-space: nowrap;
}
.cb-row:hover {
	background: #292d32;
}
.cb-row-icon {
	width: 16px;
	height: 16px;
	flex: 0 0 16px;
	margin-right: 6px;
}
.cb-row-picture {
	display: flex;
	align-items: center;
	justify-content: center;
	width: 22px;
	height: 22px;
	flex: 0 0 auto;
	margin-right: 6px;
}
.cb-row-picture .cb-row-icon {
	margin-right: 0;
}
.cb-row-name {
	display: block;
	flex: 0 0 30%;
	overflow: hidden;
	text-overflow: ellipsis;
}
.cb-row-path {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	color: #abb3bd;
	padding: 0 8px;
}
.cb-row-type {
	flex: 0 0 auto;
	color: #65b5ed;
}

.cb-count {
	color: #abb3bd;
	margin-right: 12px;
	flex: 0 0 auto;
}
.cb-status-path {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.cb-unloaded {
	flex: 0 0 auto;
	color: #abb3bd;
	padding: 0 8px;
}
.cb-hint {
	flex: 1 1 auto;
	color: #abb3bd;
}
.cb-references {
	display: block;
	flex: 0 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
	color: #abb3bd;
	padding: 0 8px;
}
</style>
