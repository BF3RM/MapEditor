<template>
	<!-- Gameface: plain divs and <input type="text"> only. Range inputs and element-ui widgets do not work. -->
	<div class="terrain-document" @mouseup="refocus">
		<div class="terrain-head">
			<div class="field">
				<div class="label">Brush</div>
				<div class="value">
					<span v-if="painting" class="painting">Painting</span>
					<span v-else-if="checking" class="muted">Checking terrain...</span>
					<span v-else>{{ strokeCount }} {{ strokeCount === 1 ? 'stroke' : 'strokes' }}</span>
				</div>
				<div class="action" :class="{ on: active }" @click="toggleActive">{{ active ? 'On' : 'Off' }}</div>
			</div>
			<div v-if="warning" class="warning" :class="{ flash: flashing }">
				<div>{{ warning }}</div>
				<div v-if="serverFrozen" class="warning-actions">
					<span v-if="boot">Armed: "{{ boot.projectName }}" loads with the next server start.</span>
					<div
						v-if="project !== null && (!boot || boot.id !== project)"
						class="action"
						@click="armBoot(project)"
					>
						Load this project at the next server start
					</div>
					<span v-if="project === null">Save the project first (File &gt; Save as).</span>
					<div v-if="boot" class="action" @click="armBoot(-1)">Disarm</div>
				</div>
			</div>
		</div>

		<div class="terrain-body">
			<div class="section-title">Sculpt</div>
			<div class="ops">
				<div
					v-for="(item, index) in ops"
					:key="item.op"
					class="op"
					:class="['op-' + item.op, { active: op === item.op }]"
					v-tooltip="item.hint + ' (' + (index + 1) + ')'"
					@click="setOp(item.op)"
				>
					{{ item.label }}
				</div>
			</div>
			<div class="field">
				<div class="label">Radius</div>
				<Slider
					v-tooltip="'[ and ]'"
					:value="radiusPercent"
					:max="100"
					:step="0.1"
					@input="slide('radius', $event)"
					@done="refocus()"
				/>
				<input
					class="number"
					type="text"
					:value="radiusText"
					@keyup.enter="$event.target.blur()"
					@blur="commitNumber('radius', $event)"
				/>
				<span class="unit">m</span>
			</div>
			<div v-if="op !== 'material'" class="field">
				<div class="label">Strength</div>
				<Slider
					v-tooltip="'Shift+[ and Shift+]'"
					:value="strengthPercent"
					:max="100"
					:step="0.1"
					@input="slide(strengthField, $event)"
					@done="refocus()"
				/>
				<input
					class="number"
					type="text"
					:value="strengthText"
					@keyup.enter="$event.target.blur()"
					@blur="commitNumber(strengthField, $event)"
				/>
				<span class="unit">{{ usesCoverage ? '%' : 'm/s' }}</span>
			</div>
			<div v-if="op === 'flatten'" class="field">
				<div class="label">Flatten to</div>
				<div class="choice" :class="{ active: target === null }" @click="setTarget(null)">First press</div>
				<div class="choice" :class="{ active: target !== null }" @click="useTargetElevation">Elevation</div>
				<template v-if="target !== null">
					<input
						class="number"
						type="text"
						:value="target.toFixed(2)"
						@keyup.enter="$event.target.blur()"
						@blur="commitTarget"
					/>
					<span class="unit">m</span>
				</template>
			</div>
			<div class="hint">LMB paint, Shift inverts raise and lower, 1-4 tool, Esc exit</div>

			<div class="section-title">
				Visual Layers
				<div class="action small" @click="readInfo">Refresh</div>
			</div>
			<div v-if="infoError" class="error">{{ infoError }}</div>
			<div v-else-if="!info" class="hint">Reading the level terrain...</div>
			<div v-else-if="!info.terrain" class="hint">This level has no terrain.</div>
			<template v-else>
				<div class="field">
					<div class="label">Terrain</div>
					<div class="value" :title="info.terrain.asset">{{ info.terrain.asset }}</div>
				</div>
				<div v-if="!layers.length" class="hint">No visual layers were read from this terrain.</div>
				<div
					v-for="layer in layers"
					:key="layer.index"
					class="row"
					:class="{ active: paintLayer === layer.index }"
					@click="selectLayer(paintLayer === layer.index ? null : layer.index)"
				>
					<span class="row-name">{{ layerName(layer.index) }}</span>
					<span v-if="layerArea(layer)" class="row-detail">{{ layerArea(layer) }}</span>
					<span
						v-if="layer.scatter && layer.scatter.length"
						class="row-detail"
						:title="layer.scatter.join('\n')"
					>
						{{ layer.scatter.length }} scatter {{ layer.scatter.length === 1 ? 'mesh' : 'meshes' }}
					</span>
				</div>
				<div v-if="layers.length" class="field">
					<div
						class="action"
						:class="{ disabled: !canPaintLayer, on: op === 'paint' }"
						@click="setOp('paint')"
					>
						Paint selected layer
					</div>
				</div>
				<div v-if="info.paint !== true" class="hint">
					{{ reason('paint', 'Layer painting is not available on this level.') }}
				</div>

				<div v-if="op === 'paint' && paintLayer === 0" class="caution">
					This layer is the ground under all others. Erase the others to show it.
				</div>

				<div class="section-title">
					{{ paintLayer === null ? 'Layer Textures' : 'Textures of ' + layerName(paintLayer) }}
				</div>
				<template v-for="item in shownTextures">
					<div
						v-if="item === firstOther"
						:key="'more' + item.texture"
						class="more"
						@click="moreTextures = !moreTextures"
					>
						<span class="caret" :class="{ open: moreTextures }"></span>
						More textures
					</div>
					<div v-if="item.use === 'Texture' || moreTextures" :key="item.texture" class="layer-textures">
						<Picker
							:label="item.use"
							:current="textureTitle(item.shown)"
							:value="item.shown.toLowerCase()"
							:options="textureOptions(item.shown)"
							:note="textureNote(item.texture)"
							@open="readTextureChoices"
							@input="changeTexture(item, $event)"
						/>
						<template v-for="entry in item.entries">
							<div :key="entry.scale" class="field">
								<div class="label">One repeat</div>
								<input
									class="number"
									type="text"
									:value="textureSize(entry)"
									@keyup.enter="$event.target.blur()"
									@blur="commitTextureSize(entry, $event)"
								/>
								<span class="unit">m</span>
								<div class="action small" @click="openShader(entry.surface)">Open shader</div>
							</div>
							<div v-if="alsoChanges(item, entry)" :key="'also' + entry.scale" class="hint">
								Also changes {{ alsoChanges(item, entry) }}.
							</div>
						</template>
					</div>
				</template>
				<div v-if="layerTextures.pending" class="hint">Working on the textures...</div>
				<div v-else-if="layerTextures.error" class="error">{{ layerTextures.error }}</div>
				<div v-else-if="paintLayer === null" class="hint">Select a layer to see its textures.</div>
				<div v-else-if="!shownTextures.length" class="hint">This layer repeats no textures of its own.</div>

				<div class="section-title">Color</div>
				<div v-if="info.color === true" class="field">
					<div class="label">Color</div>
					<ColorPicker :value="colorValue" hex-only @change="setColor" />
					<div class="action" :class="{ on: op === 'color' }" @click="setOp('color')">Paint color</div>
				</div>
				<div v-else class="hint">
					{{ reason('color', 'Color painting is not available on this level.') }}
				</div>
				<div v-if="op === 'color'" class="hint">Shift erases painted color.</div>

				<div class="section-title">Physical Materials</div>
				<div v-if="!materials.length" class="hint">No physical materials were read from this terrain.</div>
				<div
					v-for="(index, place) in materials"
					:key="index"
					class="row"
					:class="{ active: material === index }"
					@click="selectMaterial(index)"
				>
					<span class="row-color" :style="{ backgroundColor: materialColor(place) }"></span>
					<span class="row-name">{{ materialName(index) }}</span>
					<span v-if="index === info.materials.background" class="row-detail">Background</span>
				</div>
				<div v-if="materials.length" class="field">
					<div
						class="action"
						:class="{ disabled: !canPaintMaterial, on: op === 'material' }"
						@click="setOp('material')"
					>
						Paint selected material
					</div>
				</div>
				<div v-if="info.material !== true" class="hint">
					{{ reason('material', 'Physical material painting is not available on this level.') }}
				</div>
				<div v-if="op === 'paint' && layerHidden" class="caution">
					The selected layer does not show here. This map has no shader that draws it together with the layers
					that are here.
				</div>
				<div v-else-if="op === 'paint'" class="hint">Shift erases a layer.</div>
				<div v-if="op === 'material'" class="hint">
					The look of the ground stays the same. Footsteps, bullet impacts and craters change at once. An
					outline in the color of the material shows where it is painted.
				</div>
			</template>

			<div class="section-title">Heightmap</div>
			<template v-if="info && info.terrain">
				<div v-if="!preview" class="field">
					<div class="label">Export</div>
					<div class="value">
						<span v-if="exported" :title="exported.path">
							{{ exported.width }} x {{ exported.height }}, {{ range(exported) }} to {{ exported.path }}
						</span>
						<span v-else-if="!canExport" class="muted">{{
							reason('export', 'Export is not available.')
						}}</span>
					</div>
					<div class="action" :class="{ disabled: !canExport || busy }" @click="exportHeightmap">Export</div>
				</div>
				<div v-if="!preview" class="field">
					<div class="label">Import file</div>
					<InputPlaceholder :value="importPath" text="name.r16">
						<input
							class="path"
							type="text"
							:value="importPath"
							@input="setImportPath($event.target.value)"
						/>
					</InputPlaceholder>
					<div class="action" :class="{ disabled: !canImport || busy || !importPath }" @click="previewImport">
						Preview
					</div>
				</div>
				<div v-if="!canImport" class="hint">{{ reason('import', 'Import is not available.') }}</div>
				<div v-else-if="!preview" class="hint">
					Raw 16-bit .r16 files, with the .json sidecar from an export, in {{ HEIGHTMAP_FOLDER }} on the
					server.
				</div>
				<div v-if="preview" class="import-preview">
					<div>
						{{ importPath }} - {{ preview.width }} x {{ preview.height }} samples, {{ range(preview) }}
					</div>
					<div v-if="preview.changedSamples !== undefined">{{ preview.changedSamples }} samples change</div>
					<div v-if="preview.coverage === 'mismatch'" class="caution">
						The file does not cover the terrain bounds exactly.
					</div>
					<div v-if="preview.outOfRange" class="caution">
						{{ preview.outOfRange }} samples are out of the native height range.
					</div>
					<div v-for="(text, index) in preview.warnings || []" :key="index" class="caution">{{ text }}</div>
					<div class="field">
						<div class="action" :class="{ disabled: busy || !preview.source }" @click="applyImport">
							Apply import
						</div>
						<div class="action" @click="preview = null">Cancel</div>
					</div>
				</div>
			</template>
			<div v-else class="hint">Needs a level with terrain.</div>
			<div v-if="busy" class="hint">Working...</div>
			<div v-if="requestError" class="error">{{ requestError }}</div>
			<div v-if="imported" class="hint">{{ imported }}</div>

			<div class="section-title">Strokes</div>
			<div v-if="!strokes.length" class="hint">No strokes yet.</div>
			<div
				v-for="stroke in strokes"
				:key="stroke.id"
				class="row"
				:class="{ active: selectedStroke === stroke.id }"
				@click="selectStroke(stroke.id)"
			>
				<span class="row-name">{{ strokeName(stroke) }}</span>
				<span class="row-detail">{{ strokeSize(stroke) }}</span>
				<div v-if="selectedStroke === stroke.id" class="action small" @click.stop="deleteStroke">Delete</div>
			</div>
			<div v-if="strokes.length < strokeCount" class="field">
				<div class="action" @click="showMoreStrokes">Show more</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Color } from 'three';
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';
import {
	TERRAIN_LIMITS,
	TERRAIN_OPS,
	TerrainOp,
	terrainRequest,
	ITerrainReply,
	materialColor,
	usesCoverage
} from '@/script/modules/TerrainBrush';
import { ITerrainStroke, OP_NAMES, TerrainStrokeCommand } from '@/script/commands/TerrainStrokeCommand';
import {
	ILayerTextures,
	LayerTextureChange,
	LayerTextureCommand,
	layerTextures,
	readGroundTextures,
	requestLayerTextures,
	textureTitle,
	textureUse
} from '@/script/modules/LayerTextures';
import type { CatalogItem } from '@/script/modules/AssetCatalog';
import { liveShaders } from '@/script/modules/AssetSession';
import { texturePreview } from '@/script/modules/ShaderTextures';
import { openShader } from '@/script/modules/SurfaceLibrary';
import { RequestBootProjectMessage } from '@/script/messages/MessagesIndex';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import { FILE, authorFiles, folderNotes, readAuthorFiles } from './Weapon/AuthorFiles';
import Picker from './Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from './Weapon/WeaponAmmunitionPicker.vue';
import Slider from '@/script/components/widgets/Slider.vue';

// Radius and strength are logarithmic: a 3 m brush and a 150 m brush both need fine control.
const RANGES = {
	radius: { min: TERRAIN_LIMITS.minRadius, max: 100 },
	strength: { min: 0.1, max: 20 }
};

const STROKES_SHOWN = 50;

type Field = 'radius' | 'strength' | 'coverage';

interface ILayer {
	index: number;
	/** A new map names its layers. */
	name?: string;
	/** The texture that shows what the layer is. */
	texture?: string;
	scatter?: string[];
	/** The square metres that the layer covers without the strokes of the project. */
	area?: number;
}

/** A texture of the selected layer, with its sizes. */
interface ITextureRow {
	texture: string;
	/** What the ground shows now in its place. */
	shown: string;
	use: string;
	entries: ILayerTextures[];
}

@Component({ components: { ColorPicker, InputPlaceholder, Picker, Slider } })
export default class TerrainDocument extends Vue {
	@Prop({ default: false }) shown!: boolean;
	/** The page and the level view are both shown, so the brush can paint. */
	@Prop({ default: false }) visible!: boolean;

	active = false;
	op: TerrainOp = 'raise';
	radius = 12;
	strength = 2;
	coverage = 40;
	target: number | null = null;
	paintLayer: number | null = null;
	color = '';
	material: number | null = null;
	painting = false;
	strokeCount = 0;
	/** The newest strokes first. */
	strokes: ITerrainStroke[] = [];
	strokesShown = STROKES_SHOWN;
	selectedStroke: string | null = null;
	clientLive: boolean | null = null;
	serverLive: boolean | null = null;
	clientFrozen = false;
	serverFrozen = false;
	layerHidden = false;
	levelLoads = 0;
	serverLevelLoads = 0;
	projectCount: number | null = null;
	boot: { id: number; projectName: string } | null = null;
	project: number | null = null;
	flashing = false;
	ops = TERRAIN_OPS;
	materialColor = materialColor;
	testing = false;
	HEIGHTMAP_FOLDER = 'Admin/Authoring/terrain/';

	moreTextures = false;
	layerTextures = layerTextures;
	textureTitle = textureTitle;
	openShader = openShader;

	info: ITerrainReply | null = null;
	infoError = '';
	busy = false;
	requestError = '';
	exported: ITerrainReply | null = null;
	importPath = '';
	preview: ITerrainReply | null = null;
	imported = '';

	private flashTimer: any = null;
	private texturesTimer: any = null;
	private boundChanged = this.onBrushChanged.bind(this);
	private boundStrokes = this.onStrokes.bind(this);
	private boundLevel = this.onLevelLoaded.bind(this);

	mounted() {
		this.sync();
		this.onStrokes();
		signals.terrainBrushChanged.connect(this.boundChanged);
		signals.terrainLayerChanged.connect(this.boundStrokes);
		signals.levelLoaded.connect(this.boundLevel);
	}

	beforeDestroy() {
		window.editor.terrainBrush.setActive(false);
		signals.terrainBrushChanged.disconnect(this.boundChanged);
		signals.terrainLayerChanged.disconnect(this.boundStrokes);
		signals.levelLoaded.disconnect(this.boundLevel);
	}

	@Watch('visible', { immediate: true })
	onVisible(visible: boolean) {
		window.editor.terrainBrush.setActive(visible);
	}

	@Watch('shown', { immediate: true })
	onShown(shown: boolean) {
		if (shown && !this.info) {
			this.readInfo();
		}
		if (shown) this.readTextures();
	}

	/** The edited surfaces arrive one after the other. */
	@Watch('liveSurfaces')
	readTextures() {
		clearTimeout(this.texturesTimer);
		if (this.shown) this.texturesTimer = setTimeout(requestLayerTextures, 500);
	}

	get liveSurfaces() {
		return liveShaders.surfaces;
	}

	/** Layer and material indices belong to the previous level's terrain. */
	private onLevelLoaded() {
		this.info = null;
		this.exported = null;
		this.preview = null;
		this.imported = '';
		this.selectLayer(null);
		this.selectMaterial(null);
		layerTextures.entries = [];
		layerTextures.loaded = null;
		layerTextures.catalog = null;
		if (this.shown) {
			this.readInfo();
			this.readTextures();
		}
	}

	get layers(): ILayer[] {
		return this.info && Array.isArray(this.info.layers) ? this.info.layers : [];
	}

	/** The textures of the selected layer, the ones with color first. */
	get shownTextures(): ITextureRow[] {
		const items: ITextureRow[] = [];
		for (const entry of layerTextures.entries.filter((item) => item.layers.includes(this.paintLayer!))) {
			entry.textures.forEach((texture, i) => {
				const item = items.find((other) => other.texture === texture);
				if (item) item.entries.push(entry);
				else items.push({ texture, shown: entry.shown[i], use: textureUse(texture), entries: [entry] });
			});
		}
		return [...items.filter((item) => item.use === 'Texture'), ...items.filter((item) => item.use !== 'Texture')];
	}

	get firstOther(): ITextureRow | undefined {
		return this.shownTextures.find((item) => item.use !== 'Texture');
	}

	layerName(index: number): string {
		const layer = this.layers.find((item) => item.index === index);
		return layer?.name || (layer?.texture ? textureTitle(layer.texture) : 'Layer ' + index);
	}

	/** What tells layers with the same name apart. */
	layerArea({ index, area }: ILayer): string {
		if (index === 0) return 'under the others';
		if (area === undefined) return '';
		return area < 100000 ? Math.round(area) + ' m²' : (area / 1000000).toFixed(1) + ' km²';
	}

	/** The other textures and layers that change size with the texture. */
	alsoChanges(item: ITextureRow, entry: ILayerTextures): string {
		const textures = entry.textures.filter((texture) => texture !== item.texture).map(textureTitle);
		const layers = entry.layers.filter((index) => index !== this.paintLayer).map(this.layerName);
		return [...textures, ...layers].join(', ');
	}

	readTextureChoices() {
		readGroundTextures();
		readAuthorFiles('ground').catch(() => undefined);
	}

	/** The textures that the level loads, then the ground textures of the other maps. */
	get pickerOptions(): PickerOption[] {
		const loaded = (layerTextures.loaded || []).map((name) => ({
			key: name.toLowerCase(),
			label: textureTitle(name),
			title: name,
			picture: texturePreview(name)
		}));
		const keys = new Set(loaded.map(({ key }) => key));
		const others = (layerTextures.catalog || [])
			.filter(({ name }) => !keys.has(name.toLowerCase()))
			.map(({ name, source }) => ({
				key: name.toLowerCase(),
				label: textureTitle(name),
				title: name,
				detail: source.split('/').pop()!.toUpperCase()
			}));
		return [...loaded, ...others];
	}

	/** The author's pictures, then the textures with the same use as the one that the ground shows. */
	textureOptions(shown: string): PickerOption[] | null {
		if (!layerTextures.loaded) return null;
		const pictures = (authorFiles.ground || []).map((name) => ({
			key: FILE + name,
			label: name,
			detail: 'your file'
		}));
		return [...pictures, ...this.pickerOptions.filter(({ title }) => textureUse(title!) === textureUse(shown))];
	}

	/** A texture changes at all its sizes and in all layers that show it. */
	textureNote(texture: string): string {
		const layers = new Set<number>();
		for (const entry of layerTextures.entries.filter((item) => item.textures.includes(texture))) {
			entry.layers.forEach((index) => layers.add(index));
		}
		const note = 'Changes ' + Array.from(layers, this.layerName).join(', ') + '. ' + folderNotes.ground;
		return layerTextures.catalog ? note : note + ' The server still reads the textures of other maps.';
	}

	/** The catalog item of a texture that the level does not load. */
	missingTexture(texture: string): CatalogItem | undefined {
		const isTexture = (name: string) => name.toLowerCase() === texture.toLowerCase();
		if (layerTextures.loaded!.some(isTexture)) return undefined;
		return layerTextures.catalog?.find(({ name }) => isTexture(name));
	}

	changeTexture({ texture, shown }: ITextureRow, key: string) {
		if (key === shown.toLowerCase()) return;
		const change = (replacement: string): LayerTextureChange => ({
			textures: [texture],
			replacement,
			item: this.missingTexture(replacement)
		});
		let title: string;
		let next: LayerTextureChange;
		if (key.startsWith(FILE)) {
			title = key.slice(FILE.length);
			next = { textures: [texture], picture: title, use: textureUse(texture) };
		} else {
			const name = this.pickerOptions.find((option) => option.key === key)!.title!;
			title = textureTitle(name);
			next = change(name);
		}
		window.editor.execute(
			new LayerTextureCommand('Change ' + textureTitle(shown) + ' to ' + title, next, change(shown))
		);
	}

	textureSize(entry: ILayerTextures): string {
		return String(Number(entry.size.toPrecision(4)));
	}

	commitTextureSize(entry: ILayerTextures, e: Event) {
		const input = e.target as HTMLInputElement;
		const size = parseFloat(input.value.replace(',', '.'));
		if (size > 0 && input.value !== this.textureSize(entry)) {
			const { textures, scale } = entry;
			window.editor.execute(
				new LayerTextureCommand(
					'Change size of ' + textureTitle(textures[0]),
					{ textures, scale, size },
					{ textures, scale, size: entry.size }
				)
			);
		} else {
			input.value = this.textureSize(entry);
		}
	}

	get canExport(): boolean {
		return !!this.info && !!this.info.heightmap && this.info.heightmap.export === true;
	}

	get canImport(): boolean {
		return !!this.info && !!this.info.heightmap && this.info.heightmap.import === true;
	}

	get materials(): number[] {
		const materials = this.info && this.info.materials;
		return materials && Array.isArray(materials.palette) ? [...new Set<number>(materials.palette)] : [];
	}

	get canPaintLayer(): boolean {
		return !!this.info && this.info.paint === true && !!this.paintLayer;
	}

	get canPaintMaterial(): boolean {
		return !!this.info && this.info.material === true && this.material !== null;
	}

	materialName(index: number): string {
		const names = this.info && this.info.materials && this.info.materials.names;
		return (names && names[index]) || 'Material ' + index;
	}

	reason(key: string, fallback: string): string {
		const reasons = this.info && this.info.reasons;
		return (reasons && reasons[key]) || fallback;
	}

	range(reply: ITerrainReply): string {
		return Number(reply.minHeight).toFixed(2) + ' m to ' + Number(reply.maxHeight).toFixed(2) + ' m';
	}

	async readInfo() {
		this.infoError = '';
		const reply = await terrainRequest('info');
		if (reply.ok) {
			this.info = Object.freeze(reply);
			if (this.paintLayer !== null && !this.layers.some((layer) => layer.index === this.paintLayer)) {
				this.selectLayer(null);
			}
			window.editor.terrainBrush.materials = this.materials;
			if (this.material !== null && !this.materials.includes(this.material)) {
				this.selectMaterial(null);
			}
		} else {
			this.info = null;
			this.infoError = reply.message as string;
		}
	}

	private async run(kind: string, args: Record<string, any> = {}): Promise<ITerrainReply | null> {
		this.busy = true;
		this.requestError = '';
		try {
			const reply = await terrainRequest(kind, args);
			if (!reply.ok) {
				this.requestError = reply.message as string;
				return null;
			}
			return reply;
		} finally {
			this.busy = false;
		}
	}

	async exportHeightmap() {
		if (!this.canExport || this.busy) return;
		this.exported = await this.run('exportHeightmap');
		if (this.exported && this.exported.path && !this.importPath) {
			this.setImportPath(this.exported.path.split(/[\\/]/).pop());
		}
	}

	setImportPath(path: string) {
		this.importPath = path.trim();
		this.preview = null;
		this.imported = '';
	}

	async previewImport() {
		if (!this.canImport || this.busy || !this.importPath) return;
		this.imported = '';
		this.preview = await this.run('previewHeightmap', { file: this.importPath });
	}

	/** The server answers with a heightmap stroke. It goes through history like a brush stroke. */
	async applyImport() {
		if (!this.preview || !this.preview.source || this.busy) return;
		const reply = await this.run('importHeightmap', { source: this.preview.source });
		if (!reply) return;
		window.editor.execute(new TerrainStrokeCommand(reply.stroke));
		this.preview = null;
		this.imported = reply.message || 'Heightmap import added. It applies when the project is built.';
	}

	selectLayer(index: number | null) {
		window.editor.terrainBrush.setPaintLayer(index);
	}

	/** Red, green and blue in linear light, as the color picker has them. */
	get colorValue(): number[] {
		return new Color(this.color).convertSRGBToLinear().toArray();
	}

	setColor(value: number[]) {
		const color = new Color().fromArray(value).convertLinearToSRGB();
		window.editor.terrainBrush.setColor('#' + color.getHexString());
	}

	selectMaterial(index: number | null) {
		window.editor.terrainBrush.setMaterial(index);
	}

	toggleActive() {
		window.editor.terrainBrush.toggle();
	}

	armBoot(projectId: number) {
		window.vext.SendMessage(new RequestBootProjectMessage(projectId));
	}

	private onStrokes() {
		const strokes = Array.from(window.editor.terrainBrush.strokes.values());
		this.strokeCount = strokes.length;
		this.strokes = strokes.slice(-this.strokesShown).reverse();
	}

	showMoreStrokes() {
		this.strokesShown += STROKES_SHOWN;
		this.onStrokes();
	}

	strokeName(stroke: ITerrainStroke): string {
		const name = OP_NAMES[stroke.op] || stroke.op;
		if (stroke.op === 'paint') {
			return name + ': ' + this.layerName(stroke.layer as number);
		}
		if (stroke.op === 'color') return name + ': ' + stroke.color;
		return stroke.op === 'material' ? name + ': ' + this.materialName(stroke.material as number) : name;
	}

	strokeSize(stroke: ITerrainStroke): string {
		if (!stroke.dabs) return '';
		return Number(stroke.dabs.split(',', 3)[2]).toFixed(1) + ' m';
	}

	selectStroke(id: string) {
		window.editor.terrainBrush.selectStroke(id);
	}

	deleteStroke() {
		window.editor.terrainBrush.deleteSelectedStroke();
	}

	private sync() {
		const brush = window.editor.terrainBrush;
		this.active = brush.active;
		this.op = brush.op;
		this.radius = brush.radius;
		this.strength = brush.strength;
		this.coverage = brush.coverage;
		this.target = brush.target;
		this.paintLayer = brush.paintLayer;
		this.color = brush.color;
		this.material = brush.material;
		this.painting = brush.isPainting;
		this.testing = brush.testing;
		this.selectedStroke = brush.selectedStroke;
		const status = brush.status;
		this.clientLive = status.clientLive;
		this.serverLive = status.serverLive;
		this.clientFrozen = status.clientFrozen;
		this.serverFrozen = status.serverFrozen;
		this.layerHidden = status.layerHidden;
		this.levelLoads = status.levelLoads;
		this.serverLevelLoads = status.serverLevelLoads;
		this.projectCount = status.projectCount;
		this.boot = status.boot;
		this.project = status.project;
	}

	private onBrushChanged(change?: any) {
		this.sync();
		if (change && change.refused) {
			this.flashing = true;
			clearTimeout(this.flashTimer);
			this.flashTimer = setTimeout(() => (this.flashing = false), 600);
		}
	}

	/** The game measures whether terrain edits take on this level for each realm. */
	get checking(): boolean {
		return !this.clientFrozen && !this.serverFrozen && (this.clientLive !== true || this.serverLive !== true);
	}

	/** Why painting is off: VU applies terrain edits only on the first level a game process loads. */
	get warning(): string {
		if (this.testing) {
			return 'The brush is off while a Test Build runs. Return to Editing to change the terrain.';
		}
		const pending =
			this.projectCount !== null
				? ' The loaded project has ' +
				  this.projectCount +
				  ' terrain stroke(s) that the server does not have. They stay saved with the project and apply when the server starts with it.'
				: '';
		if (this.serverFrozen) {
			return (
				'Terrain painting is off: the server can no longer change its terrain. VU applies terrain edits only on the first level a server process loads, and this one has loaded ' +
				this.serverLevelLoads +
				'.' +
				pending +
				' To edit terrain again, load the project at the next server start, restart the server and rejoin with a freshly started game.'
			);
		}
		if (this.clientFrozen) {
			return (
				'Terrain painting is off for you: your game can no longer change or show terrain edits. It has loaded ' +
				this.levelLoads +
				' levels. The server and the other players are not affected. Restart your game and rejoin to edit terrain.'
			);
		}
		return '';
	}

	get radiusText(): string {
		return this.radius.toFixed(this.radius < 10 ? 1 : 0);
	}

	get usesCoverage(): boolean {
		return usesCoverage(this.op);
	}

	get strengthField(): Field {
		return this.usesCoverage ? 'coverage' : 'strength';
	}

	get strengthText(): string {
		if (this.usesCoverage) return String(this.coverage);
		return this.strength.toFixed(this.strength < 1 ? 2 : 1);
	}

	get radiusPercent(): number {
		return this.toPercent('radius', this.radius);
	}

	get strengthPercent(): number {
		return this.usesCoverage ? this.coverage : this.toPercent('strength', this.strength);
	}

	private toPercent(field: 'radius' | 'strength', value: number): number {
		const r = RANGES[field];
		const t = Math.log(Math.min(r.max, Math.max(r.min, value)) / r.min) / Math.log(r.max / r.min);
		return Math.round(t * 1000) / 10;
	}

	private fromPercent(field: Field, percent: number): number {
		if (field === 'coverage') return percent;
		const r = RANGES[field];
		return r.min * Math.pow(r.max / r.min, percent / 100);
	}

	setOp(op: TerrainOp) {
		window.editor.terrainBrush.setOp(op);
	}

	setTarget(target: number | null) {
		window.editor.terrainBrush.setTarget(target);
	}

	/** Starts from the terrain's middle height so the field shows a plausible value. */
	useTargetElevation() {
		if (this.target !== null) return;
		const terrain = this.info && this.info.terrain;
		const start = terrain ? (Number(terrain.minHeight) + Number(terrain.maxHeight)) / 2 : 0;
		this.setTarget(Number.isFinite(start) ? start : 0);
	}

	commitTarget(e: Event) {
		const input = e.target as HTMLInputElement;
		const value = parseFloat(String(input.value).replace(',', '.'));
		if (Number.isFinite(value)) {
			this.setTarget(value);
		}
		input.value = this.target !== null ? this.target.toFixed(2) : '';
	}

	private apply(field: Field, value: number) {
		if (field === 'radius') {
			window.editor.terrainBrush.setRadius(value);
		} else if (field === 'coverage') {
			window.editor.terrainBrush.setCoverage(value);
		} else {
			window.editor.terrainBrush.setStrength(value);
		}
	}

	slide(field: Field, percent: number) {
		const value = this.fromPercent(field, percent);
		// Round to what the number field shows, so the two always agree.
		const step = value < 1 ? 0.01 : value < 10 ? 0.1 : 1;
		this.apply(field, Math.round(value / step) * step);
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

	/** Hands the keyboard back to the viewport so [ ] and 1-4 work right after using the panel. */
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
.terrain-document {
	flex: 1;
	min-height: 0;
	height: 100%;
	display: flex;
	flex-direction: column;
	user-select: none;
}
.terrain-head {
	flex: 0 0 auto;
	padding: 6px 10px;
	border-bottom: 1px solid #15181b;
}
.terrain-body {
	flex: 1 1 auto;
	min-height: 0;
	overflow-y: auto;
	padding: 2px 10px 8px;
}
.layer-textures {
	margin-bottom: 6px;
}
.more {
	display: flex;
	align-items: center;
	margin: 4px 0;
	color: #abb3bd;
	cursor: pointer;
}
.more:hover {
	color: #fff;
}
/* CSS triangle: glyph arrows are not in the packaged font. */
.caret {
	width: 0;
	height: 0;
	margin: 0 6px 0 2px;
	border-left: 5px solid #8da1b6;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}
.caret.open {
	transform: rotate(90deg);
}
.layer-textures ::v-deep .picker .label {
	flex-basis: 90px;
}
.section-title {
	display: flex;
	align-items: center;
	justify-content: space-between;
	margin: 10px 0 4px;
	color: #abb3bd;
	text-transform: uppercase;
	font-size: 11px;
	font-weight: 700;
}
.field {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-height: 25px;
	min-width: 0;
	margin: 2px 0;
}
.label {
	flex: 0 0 90px;
	color: #abb3bd;
}
.value {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 24px;
	margin-left: 6px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.field > .action:first-child {
	margin-left: 0;
}
.action:hover {
	border-color: #65b5ed;
}
.action.on {
	border-color: #65b5ed;
	color: #fff;
	font-weight: 700;
}
.action.small {
	height: 18px;
	padding: 0 6px;
	text-transform: none;
	font-weight: 400;
}
.action.disabled {
	opacity: 0.45;
	pointer-events: none;
}
.ops {
	display: flex;
	margin: 2px 0 6px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	overflow: hidden;
}
.op {
	flex: 1 1 0;
	height: 26px;
	line-height: 26px;
	text-align: center;
	cursor: pointer;
	border-right: 1px solid #15181b;
}
.op:last-child {
	border-right: none;
}
.op:hover {
	background-color: #33383f;
}
.op.active {
	color: #0b0e14;
	font-weight: 700;
}
.op-raise.active {
	background-color: #59ff73;
}
.op-lower.active {
	background-color: #ff8033;
}
.op-flatten.active {
	background-color: #59bfff;
}
.op-smooth.active {
	background-color: #ffe04d;
}
.choice {
	margin-right: 6px;
	padding: 0 8px;
	height: 22px;
	line-height: 22px;
	border: 1px solid #15181b;
	border-radius: 3px;
	background-color: #1e2125;
	cursor: pointer;
}
.choice.active {
	border-color: #65b5ed;
	color: #fff;
}
.number,
.path {
	height: 22px;
	padding: 0 6px;
	border: 1px solid #15181b;
	border-radius: 3px;
	background-color: #1e2125;
	color: #fff;
	font-size: 12px;
}
.number {
	flex: 0 0 52px;
	width: 52px;
	margin-left: 8px;
	text-align: right;
}
.path {
	flex: 1 1 auto;
	min-width: 0;
}
.unit {
	flex: 0 0 26px;
	margin-left: 4px;
	color: #abb3bd;
}
.row {
	display: flex;
	align-items: center;
	height: 24px;
	padding: 0 6px;
	border: 1px solid transparent;
	border-radius: 3px;
	cursor: pointer;
}
.row:hover {
	background-color: #33383f;
}
.row.active {
	border-color: #65b5ed;
	background-color: #1e2125;
}
.row-color {
	flex: 0 0 auto;
	width: 10px;
	height: 10px;
	margin-right: 6px;
}
.row-name {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.row-detail {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #abb3bd;
	font-size: 11px;
}
.import-preview {
	margin: 4px 0;
	padding: 6px 8px;
	border: 1px solid #15181b;
	border-radius: 3px;
	background-color: #1e2125;
}
.painting {
	color: #fff;
	font-weight: 700;
}
.muted {
	color: #abb3bd;
}
.caution {
	color: #ffd27a;
}
.warning {
	margin-top: 4px;
	padding: 4px 8px;
	border-radius: 4px;
	background-color: rgba(180, 110, 20, 0.35);
	border: 1px solid rgba(255, 170, 60, 0.6);
	color: #ffd9a0;
	font-size: 11px;
	line-height: 1.35;
}
.warning.flash {
	background-color: rgba(220, 120, 20, 0.75);
}
.warning-actions {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
	margin-top: 4px;
}
.hint {
	padding: 4px 0;
	font-size: 12px;
	color: #abb3bd;
}
.error {
	padding: 4px 0;
	font-size: 12px;
	color: #ffb3b3;
}
</style>
