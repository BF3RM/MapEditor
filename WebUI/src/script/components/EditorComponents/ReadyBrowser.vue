<template>
	<div class="ready-browser" :class="{ compact }">
		<div class="filters">
			<div class="filter" :class="{ active: !group }" @click="group = ''">All {{ items.length }}</div>
			<div
				v-for="entry in groups"
				:key="entry.id"
				class="filter"
				:class="{ active: group === entry.id }"
				@click="group = entry.id"
			>
				{{ entry.name }} {{ entry.count }}
			</div>
			<div
				v-if="stars.length"
				class="filter"
				:class="{ active: onlyFavorites }"
				@click="onlyFavorites = !onlyFavorites"
			>
				Favorites {{ stars.length }}
			</div>
			<div class="filter only" :class="{ active: onlyMode }" @click="onlyMode = !onlyMode">
				Only for {{ modeName(ready.mode) }} ({{ available }})
			</div>
		</div>
		<div class="body">
			<!-- Gameface drops clicks on listeners of single tiles, so the list listens for all of them. -->
			<div class="tiles" :class="{ list: view === 'list' }" @mousedown="press">
				<div v-for="tile in results" :key="tile.type" class="slot">
					<div class="group">{{ tile.heading }}</div>
					<div
						class="tile"
						:class="{ selected: selected === tile.type, unavailable: tile.refusal }"
						:data-ready="tile.type"
						:title="tile.refusal || tile.text"
					>
						<div class="picture">
							<AssetThumbnail class="image" :asset="tile.asset">
								<img :src="readyIcon(tile.type)" />
							</AssetThumbnail>
							<img v-if="tile.asset" class="badge" :src="readyIcon(tile.type)" />
							<span v-if="tile.refusal" class="limited">{{ tile.refusal }}</span>
							<span v-if="stars.includes(tile.type)" class="star">★</span>
						</div>
						<div class="name">{{ tile.name }}</div>
					</div>
				</div>
				<div v-if="!results.length" class="empty">
					No matches. Try This level or All maps for objects of the game.
				</div>
			</div>
			<div v-if="picked" class="preview">
				<AssetThumbnail class="large" :asset="picked.asset">
					<img :src="readyIcon(picked.type)" />
				</AssetThumbnail>
				<strong>{{ picked.name }}</strong>
				<p>{{ picked.refusal || picked.text }}</p>
				<div>Modes <span>{{ modesOf(picked.type).modesText }}</span></div>
				<div>To try it <span>{{ picked.type === 'water' ? 'Shows at once' : 'Test Build' }}</span></div>
				<div>In this map <span>{{ used || 'None' }}</span></div>
			</div>
		</div>
		<div class="status">
			<span>{{ results.length }} {{ results.length === 1 ? 'item' : 'items' }}</span>
			<span class="hint">
				{{ ready.error || 'Drag or double-click to place. Shift places several. Escape ends.' }}
			</span>
			<template v-if="picked">
				<div class="button" @click="toggleFavorite">
					{{ stars.includes(selected) ? 'Remove favorite' : 'Favorite' }}
				</div>
				<div v-if="!picked.refusal" class="button primary" @click="place()">
					{{ selected === 'protection' ? 'Settings' : 'Place' }}
				</div>
				<div v-else-if="otherMode" class="button primary" @click="openReadyMode(otherMode)">
					Open {{ modeName(otherMode) }}
				</div>
			</template>
		</div>
		<PointerLabel v-if="label" v-bind="label" />
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { keyName } from '@/script/modules/Graph';
import { DragLabel, dragIntoLevel } from '@/script/modules/LevelDrag';
import { canJoin, definitions, groups, hasSet, readyIcon } from '@/script/modules/ReadyDefinitions';
import {
	changeReady,
	currentObjects,
	inMode,
	modeName,
	modesOf,
	openReadyMode,
	ownerAt,
	ready,
	selectedObject,
	selectReady,
	supports
} from '@/script/modules/ReadyObjects';
import { signals } from '@/script/modules/Signals';
import { afterLayout, DOUBLE_CLICK_MS, matcher } from '@/script/modules/Utils';
import type { Blueprint } from '@/script/types/Blueprint';
import type { LinearTransform } from '@/script/types/primitives/LinearTransform';
import PointerLabel from '@/script/components/widgets/PointerLabel.vue';
import AssetThumbnail from './AssetThumbnail.vue';

const FAVORITES_KEY = 'readyFavorites';
// The panel is lower than this in its usual place, and then the tiles are rows without a picture.
const COMPACT_HEIGHT = 220;

const items = Object.entries(definitions).map(([type, definition]) => ({ type, ...definition }));

// The ready-made objects in the Assets panel, to drag into the level. ExplorerComponent has the search field.
@Component({ components: { AssetThumbnail, PointerLabel } })
export default class ReadyBrowser extends Vue {
	@Prop() search!: string;
	@Prop() view!: string;
	ready = ready;
	items = items;
	modeName = modeName;
	modesOf = modesOf;
	openReadyMode = openReadyMode;
	readyIcon = readyIcon;
	group = '';
	onlyMode = false;
	onlyFavorites = false;
	stars: string[] = JSON.parse(window.localStorage.getItem(FAVORITES_KEY) || '[]');
	selected = '';
	lastPress = 0;
	// Whether the last press was in the Assets panel, which then gets Enter.
	hasFocus = false;
	compact = true;
	label: DragLabel | null = null;
	// The blueprint manager is not reactive, so this counts its changes.
	blueprintChanges = 0;
	connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.blueprintsRegistered.connect(() => this.blueprintChanges++);
		window.addEventListener('resize', this.measure);
		window.addEventListener('keydown', this.onKey, true);
		window.addEventListener('mousedown', this.onPress, true);
		this.measure();
	}

	beforeDestroy() {
		this.connection?.disconnect();
		window.removeEventListener('resize', this.measure);
		window.removeEventListener('keydown', this.onKey, true);
		window.removeEventListener('mousedown', this.onPress, true);
	}

	updated() {
		this.measure();
	}

	measure() {
		afterLayout(() => {
			const height = this.$el.clientHeight;
			if (height) this.compact = height < COMPACT_HEIGHT;
		});
	}

	get groups() {
		return groups.map((group) => ({
			...group,
			count: items.filter((item) => item.group === group.id).length
		}));
	}

	get available() {
		return items.filter((item) => supports(item.type, ready.mode)).length;
	}

	get results() {
		const matches = matcher(this.search);
		const shown = items.filter((item) => {
			if (this.group && this.group !== item.group) return false;
			if (this.onlyFavorites && !this.stars.includes(item.type)) return false;
			if (this.onlyMode && !supports(item.type, ready.mode)) return false;

			const choices = item.rows.flatMap((row) => Object.values(row.options || {}));
			return matches([item.name, item.find, ...choices].join(' '));
		});

		return shown.map((item, index) => ({
			...item,
			// Only the first tile of a group has its name above it.
			heading: shown[index - 1]?.group === item.group ? '' : groups.find(({ id }) => id === item.group)!.name,
			asset: this.assets[item.type],
			refusal: this.refusal(item.type)
		}));
	}

	refusal(type: string) {
		// Without a score rule in this mode, only a flag or base can have it.
		if (type === 'protection' && !supports('score', ready.mode) && !this.selectedSet) {
			return 'Select a flag or base';
		}
		if (!supports(type, ready.mode)) return 'Only ' + modesOf(type).modesText;
		if (type === 'ctf' && currentObjects().filter((item) => item.type === 'ctf').length > 1) {
			return 'Both teams have a flag';
		}
		if (type === 'station' && !ready.nextStation) return 'All stations in use';
		return type === 'flag' && !ready.nextLetter ? 'Flags A to G in use' : '';
	}

	get selectedSet() {
		const item = selectedObject();
		return item && inMode(item) && hasSet(item.type) ? item : undefined;
	}

	get assets() {
		const assets: Record<string, Blueprint | null> = {};
		if (!this.blueprintChanges && !window.editor?.blueprintManager) return assets;

		for (const { type } of items) {
			const path = ready.pictures[type];
			if (path) assets[type] = window.editor.blueprintManager.findByName(path);
		}
		return assets;
	}

	get picked() {
		return this.results.find((item) => item.type === this.selected);
	}

	get used() {
		return currentObjects().filter((item) => item.type === this.selected).length;
	}

	// The mode that a button offers when the open one cannot have the object.
	get otherMode() {
		return supports(this.selected, ready.mode) ? '' : ready.modes.find((mode) => supports(this.selected, mode));
	}

	@Watch('results', { immediate: true })
	onResults() {
		if (!this.picked) this.selected = this.results[0]?.type || '';
	}

	toggleFavorite() {
		const { selected, stars } = this;
		this.stars = stars.includes(selected) ? stars.filter((type) => type !== selected) : [...stars, selected];
		window.localStorage.setItem(FAVORITES_KEY, JSON.stringify(this.stars));
		if (!this.stars.length) this.onlyFavorites = false;
	}

	onPress(e: MouseEvent) {
		const panel = this.$el.parentElement!.parentElement!;
		this.hasFocus = panel.contains(e.target as Node);
	}

	onKey(e: KeyboardEvent) {
		if (!this.hasFocus || keyName(e) !== 'enter' || e.repeat || e.altKey || e.ctrlKey) return;
		// The panel has no size while another tab is in front.
		if (!this.picked || !this.$el.clientWidth) return;
		e.stopPropagation();
		this.place();
	}

	press(e: MouseEvent) {
		if (e.button !== 0) return;
		let target = e.target as HTMLElement | null;
		while (target && !target.getAttribute('data-ready')) target = target.parentElement;
		const type = target?.getAttribute('data-ready');
		if (!type) return;

		const isDouble = type === this.selected && Date.now() - this.lastPress < DOUBLE_CLICK_MS;
		this.selected = type;
		this.lastPress = isDouble ? 0 : Date.now();
		if (isDouble) {
			this.place();
			return;
		}

		if (type === 'protection') return;

		const { name, asset, refusal } = this.picked!;
		const source = {
			name,
			refusal,
			load: async () => ({
				blueprint: asset?.getCtrRef(),
				variation: asset?.getDefaultVariation() || 0,
				labelAt: (transform: LinearTransform) => {
					const owner = this.ownerAt(transform);
					return owner ? name + ' for ' + owner.name : name;
				},
				repeats: true,
				place: this.place
			})
		};
		dragIntoLevel(e, source, (label) => (this.label = label));
	}

	// The flag or base that the picked object would belong to there.
	ownerAt({ trans }: LinearTransform) {
		return canJoin(this.selected) ? ownerAt(trans.x, trans.z) : undefined;
	}

	place(transform = window.editor.editorCore.getRaycastTransform()) {
		const type = this.selected;
		if (this.refusal(type)) return;

		// A setting of the selected flag or base, or else of the score rule.
		if (type === 'protection') {
			const owner = this.selectedSet || currentObjects().find((item) => item.type === 'score');
			if (owner) {
				selectReady(owner.id);
				ready.protection = owner.id;
			} else {
				changeReady('place', { type: 'score', protection: true });
			}
			return;
		}

		// A mode has only one of these.
		if (type === 'score' || type === 'water') {
			const existing = currentObjects().find((object) => object.type === type);
			if (existing) return selectReady(existing.id);
		}

		// The server knows the height that fits the level.
		if (type === 'water') return changeReady('place', { type });

		const { x, y, z } = transform.trans;
		const rot = this.direction(type, transform);
		changeReady('place', { type, x, y, z, rot, parent: this.ownerAt(transform)?.id });
	}

	// Degrees. A gun and a ladder look at the camera, a spawn and a vehicle where the camera looks.
	direction(type: string, { trans }: LinearTransform) {
		if (!canJoin(type) && type !== 'ladder') return 0;
		const { x, z } = window.editor.threeManager.camera.position;
		const toCamera = (Math.atan2(x - trans.x, z - trans.z) * 180) / Math.PI;
		return type === 'spawn' || type === 'vehicle' ? toCamera + 180 : toCamera;
	}
}
</script>

<style lang="scss" scoped>
.ready-browser,
.preview {
	display: flex;
	flex-direction: column;
	min-width: 0;
	flex: 1 1 auto;
}
.filters,
.body,
.tiles,
.status,
.filter,
.button,
.picture,
.large,
.name {
	display: flex;
	align-items: center;
}
.filters,
.status {
	background: #292d32;
	flex: 0 0 28px;
	padding: 0 4px;
	overflow-x: auto;
}

.button,
.filter {
	background: #1e2125;
	color: #abb3bd;
	border: 1px solid #15181b;
	border-radius: 2px;
	padding: 2px 6px;
	margin-right: 4px;
	white-space: nowrap;
	cursor: pointer;
	flex-shrink: 0;
}
.filter:hover,
.button:hover {
	color: #fff;
}
.active {
	border-color: #65b5ed;
	color: #fff;
}
.primary {
	background: #65b5ed;
	color: #1b1e22;
}
.only {
	margin-left: auto;
}

.body {
	flex: 1 1 auto;
	min-height: 0;
	align-items: stretch;
}
.tiles {
	flex: 1 1 auto;
	align-items: flex-start;
	align-content: flex-start;
	flex-wrap: wrap;
	overflow-y: auto;
	padding: 4px;
}

.slot {
	flex: 0 0 100px;
	margin: 0 4px 4px 0;
}
.group {
	height: 18px;
	color: #abb3bd;
	white-space: nowrap;
	font-size: 11px;
}

.tile {
	background: #292d32;
	border: 1px solid #15181b;
	padding: 3px;
	cursor: pointer;
	position: relative;
}
.tile:hover {
	background: #30353b;
}
.tile.selected {
	border-color: #65b5ed;
}
.unavailable {
	opacity: 0.55;
}
.picture,
.large {
	background: #41474e;
	justify-content: center;
	position: relative;
}
.picture {
	height: 86px;
}
.image {
	height: 82px;
	width: 82px;
	display: flex;
	align-items: center;
	justify-content: center;
}
.image img {
	height: 60px;
	width: 60px;
}
.badge {
	position: absolute;
	bottom: 1px;
	left: 1px;
	width: 19px;
	height: 19px;
}
.star {
	position: absolute;
	right: 3px;
	top: 2px;
	color: #ffcd53;
}
.limited {
	position: absolute;
	left: 0;
	right: 0;
	top: 0;
	background: #191c20;
	color: #ffe4b2;
	text-align: center;
	font-size: 11px;
}
.name {
	height: 32px;
	justify-content: center;
	text-align: center;
	font-size: 12px;
}

.list .slot {
	flex-basis: 100%;
}
.list .tile {
	display: flex;
	align-items: center;
}
.list .picture,
.list .image,
.list .image img {
	width: 26px;
	height: 26px;
}
.list .name {
	margin-left: 8px;
}
.list .limited {
	left: 155px;
	right: auto;
	width: 160px;
}

.preview {
	flex: 0 0 210px;
	background: #292d32;
	padding: 8px;
	overflow-y: auto;
}
.large {
	height: 95px;
	width: 100%;
	flex-shrink: 0;
	margin-bottom: 6px;
}
.large img {
	width: 80px;
	height: 80px;
}
.preview div,
.preview p {
	margin: 4px 0;
	color: #abb3bd;
}
.preview span {
	color: #e3e6ea;
	padding-left: 6px;
}

.hint {
	flex: 1 1 auto;
	overflow: hidden;
	white-space: nowrap;
	margin: 0 8px;
}
.empty {
	padding: 8px;
	color: #abb3bd;
}

.compact .filter {
	font-size: 11px;
	padding: 2px 4px;
}
.compact .slot {
	flex-basis: 130px;
}
.compact .group {
	display: none;
}
.compact .tile {
	display: flex;
	align-items: center;
	padding: 2px;
}
.compact .picture,
.compact .image,
.compact .image img {
	height: 26px;
	width: 26px;
	flex-shrink: 0;
}
.compact .name {
	flex: 1 1 auto;
	height: 25px;
	padding-left: 4px;
	font-size: 11px;
}
.compact .preview {
	flex-basis: 228px;
	padding: 6px;
}
.compact .large {
	display: none;
}
.compact .preview div,
.compact .preview p {
	margin: 2px 0;
	font-size: 12px;
}
.compact .list .slot {
	flex-basis: 100%;
}
.compact .limited {
	display: none;
}
.compact .badge {
	width: 13px;
	height: 13px;
}
</style>
