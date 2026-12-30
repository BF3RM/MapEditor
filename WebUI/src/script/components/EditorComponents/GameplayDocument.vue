<template>
	<div class="gameplay-document">
		<div v-if="gameplay.missingFiles && !inspector" class="missing-files">{{ gameplay.missingFiles }}</div>
		<template v-if="isList">
			<div class="gameplay-head">
				<div class="kind-tabs">
					<div
						v-for="(label, value) in kindLabels"
						:key="value"
						class="kind-tab"
						:class="{ current: value === kind }"
						@click="openGameplay(value)"
					>
						{{ label }}
					</div>
				</div>
				<div class="field">
					<Search v-model="filter" class="filter" placeholder="Search by name or path" />
					<div class="action" @click="readList">Refresh</div>
					<div v-if="creation" class="action" @click="create">New {{ creation.noun }}</div>
					<div class="check" :class="{ on: modifiedOnly }" @click="modifiedOnly = !modifiedOnly">
						<span class="box"></span>Modified only
					</div>
				</div>
			</div>
			<div class="gameplay-body" tabindex="0" @keydown="listKey">
				<div v-if="listError" class="error">{{ listError }}</div>
				<div v-else-if="!rows" class="hint">Loading {{ kindLabels[kind].toLowerCase() }}...</div>
				<div v-else-if="!rows.length" class="hint">
					This level has no {{ kindLabels[kind].toLowerCase() }}. Load a level that has some.
				</div>
				<div v-else-if="!filtered.length" class="hint">No {{ kindLabels[kind].toLowerCase() }} match.</div>
				<VehicleStart
					v-else-if="kind === 'vehicle'"
					:rows="filtered"
					:modified="modifiedPaths"
					:selected="selectedRow"
					@open="openRow"
				/>
				<template v-else>
					<div
						v-for="row in shown"
						:key="rowKey(row)"
						class="row"
						:class="{ selected: row === selectedRow }"
						:title="row.type + '\n' + row.path"
						@click="openRow(row)"
					>
						<span
							class="dot"
							:class="{ on: modifiedPaths.has(row.kind + ':' + row.path.toLowerCase()) }"
						></span>
						<div class="names">
							<span class="name">{{ row.name }}</span>
							<span v-if="row.assetName && row.assetName !== row.name" class="asset-name">{{
								row.assetName
							}}</span>
						</div>
						<span class="category">{{ categoryOf(row) }}</span>
						<span class="path">{{ row.path }}</span>
						<span class="open-label">Open</span>
					</div>
					<div v-if="shown.length < filtered.length" class="hint">
						Showing {{ shown.length }} of {{ filtered.length }}. Type more to narrow the list.
					</div>
				</template>
				<div v-if="coverage" class="hint">{{ coverage }}</div>
			</div>
		</template>
		<div v-else-if="isRemoved" class="hint">This was removed. Redo brings it back.</div>
		<div v-else-if="missing" class="hint">This project has no {{ missing }} in this level.</div>
		<WeaponDocumentDetails v-else-if="showsWeapon && inspector" :asset="asset" :visible="visible" />
		<WeaponDocument
			v-else-if="showsWeapon"
			:asset="asset"
			:visible="visible"
			:focused="focused"
			@records="editor.records = true"
			@inspect="$emit('inspect', $event)"
		/>
		<VehicleDocumentDetails
			v-else-if="showsVehicle && inspector"
			:asset="asset"
			:focus="focus"
			:visible="visible"
		/>
		<VehicleDocument
			v-else-if="showsVehicle"
			:asset="asset"
			:visible="visible"
			:focused="focused"
			@inspect="$emit('inspect', $event)"
		/>
		<template v-else-if="inspector">
			<div class="gameplay-head">
				<div class="field">
					<div class="value title" :title="path">{{ asset ? asset.row.name : path }}</div>
					<div
						v-if="animation && animation.section === 'animation' && fieldFocus"
						class="action"
						@click="fieldFocus = ''"
					>
						Animation
					</div>
					<div class="action" @click="openDocument">Open</div>
				</div>
				<div v-if="placementName" class="hint">{{ placementName }}</div>
			</div>
			<div v-if="assetError" class="error">{{ assetError }}</div>
			<div v-else-if="!asset" class="hint">Loading properties...</div>
			<div v-else class="gameplay-body" :key="asset.row.instance">
				<gameplay-animation
					v-if="animation && animation.section === 'animation'"
					v-show="showsAnimation"
					:asset="asset"
					:visible="visible && showsAnimation"
					:focus="focus"
					:entry="entry"
					:action="action"
					@focus="fieldFocus = $event"
				/>
				<VehicleDocumentDetails
					v-if="kind === 'vehicle'"
					v-show="!showsAnimation"
					class="embedded"
					:asset="asset"
					:focus="fieldFocus || focus"
					:visible="visible"
				/>
				<weapon-details
					v-else
					v-show="!showsAnimation"
					:asset="asset"
					:visible="visible && !showsAnimation"
					:focus="fieldFocus || focus"
				/>
			</div>
		</template>
		<template v-else>
			<div class="gameplay-head">
				<div class="field">
					<div class="action" title="Show the list" @click="openList">{{ kindLabels[kind] }}</div>
					<div class="value title" :title="path">{{ asset ? asset.row.name : path || instance }}</div>
					<div v-if="editor" class="action" @click="editor.records = false">
						{{ kind === 'weapon' ? 'Weapon editor' : 'Vehicle editor' }}
					</div>
					<div class="action" @click="$emit('inspect')">Details</div>
				</div>
				<div v-if="asset" class="field">
					<div v-if="ammunition" class="action" @click="openLink(ammunition)">
						Ammunition: {{ ammunition.name }}
					</div>
					<div class="label">Path</div>
					<div class="value" :title="asset.row.type">{{ asset.row.path }}</div>
					<div class="action" @click="reveal(asset.row.path)">Show in Content Browser</div>
				</div>
				<div v-if="placementName" class="field">
					<div class="label">Placement</div>
					<div class="value">{{ placementName }}</div>
				</div>
			</div>
			<div v-if="assetError" class="error">{{ assetError }}</div>
			<div v-else-if="!asset" class="hint">Loading {{ path || instance }}...</div>
			<template v-else>
				<div class="sections">
					<div
						v-for="item in sections"
						:key="item.id"
						class="section-tab"
						:class="{ current: item.id === section }"
						@click="section = item.id"
					>
						{{ item.label }}
					</div>
				</div>
				<BulletFlight v-if="section === 'flight'" :projectile="projectile" :launcher="primaryFire" />
				<div v-else-if="curve && section === 'damage'" class="damage">
					<div class="title">
						<span
							class="explained"
							title="By distance in meters from where the shot starts. Without armor, penetration and hit location."
							>Damage per projectile</span
						>
					</div>
					<canvas ref="chart" width="960" height="360"></canvas>
				</div>
				<gameplay-preview
					v-else-if="hasModel"
					class="gameplay-preview"
					:class="{ expanded: section === 'preview' || section === 'animation' }"
					:asset="asset"
					:visible="visible"
					:animation="previewAnimation"
					@time="animation.playedTime = $event"
				/>
				<clip-timeline v-if="previewAnimation" :animation="animation" />
				<div v-else-if="section === 'animation'" class="hint">Pick a clip in Details to play it here.</div>
				<div
					v-if="
						section !== 'preview' && section !== 'damage' && section !== 'flight' && section !== 'animation'
					"
					class="gameplay-body"
				>
					<div v-if="section === 'references'" class="links">
						<div
							v-for="link in asset.links"
							:key="link.role + link.partition + link.instance"
							class="link"
							:title="link.role + ': ' + link.path"
							@click="openLink(link)"
						>
							<span class="role">{{ link.role }}</span> {{ link.name }}
						</div>
					</div>
					<template v-else>
						<div v-if="!changes.length" class="hint">No changes yet.</div>
						<div v-else class="changes">
							<div class="change head">
								<span class="change-field">Field</span>
								<span>Original</span>
								<span>New</span>
								<span>Scope</span>
								<span>State</span>
								<span class="reset"></span>
							</div>
							<div
								v-for="change in changes"
								:key="change.id"
								class="change"
								:title="change.partition + ' / ' + change.instance + ' / ' + change.field"
								@click="showField(change)"
							>
								<span class="change-field">{{ change.field }}</span>
								<span>{{ format(change.stock) }}</span>
								<span>{{ format(change.value) }}</span>
								<span>{{ scopeLabels[change.scope] || change.scope }}</span>
								<span v-if="change.live" :title="change.note || ''">Live</span>
								<span v-else :title="change.note || ''">Draft</span>
								<span class="reset" @click.stop="resetChange(change)">Restore</span>
							</div>
						</div>
					</template>
				</div>
			</template>
		</template>
		<div v-if="path && errorOf(path)" class="error footer">
			<div class="error-text">{{ errorOf(path) }}</div>
			<div class="error-close" @click="clearError(path)">Close</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import WeaponDetails from './WeaponDetails.vue';
import Search from '@/script/components/widgets/Search.vue';
import BulletFlight from './BulletFlight.vue';
import GameplayPreview from './GameplayPreview.vue';
import GameplayAnimation from './GameplayAnimation.vue';
import ClipTimeline from './ClipTimeline.vue';
import WeaponDocument from './Weapon/WeaponDocument.vue';
import WeaponDocumentDetails from './Weapon/WeaponDocumentDetails.vue';
import VehicleDocument from './Vehicle/VehicleDocument.vue';
import VehicleDocumentDetails from './Vehicle/VehicleDocumentDetails.vue';
import VehicleStart from './Vehicle/VehicleStart.vue';
import { vehicleDocument } from '@/script/modules/VehicleDocumentState';
import { className } from '@/script/modules/VehicleModel';
import { weaponDocument } from '@/script/modules/WeaponDocumentState';
import { assetAnimation, previewAnimation } from '@/script/modules/GameplayAnimationState';
import type { AssetAnimation } from '@/script/modules/GameplayAnimationState';
import { resolveAmmo } from '@/script/modules/WeaponData';
import { creations } from '@/script/modules/Creations';
import type { CreatedKind } from '@/script/modules/Creations';
import { drawChart } from '@/script/modules/Chart';
import { keyName } from '@/script/modules/Graph';
import {
	changesFor,
	clearError,
	errorOf,
	fieldKey,
	gameplay,
	kindLabels,
	loadAsset,
	loadCatalog,
	loadChanges,
	openGameplay,
	resetChange,
	rowKey,
	rowTarget,
	showError,
	showGameplay,
	targetName
} from '@/script/modules/Gameplay';
import type {
	GameplayAsset,
	GameplayChange,
	GameplayKind,
	GameplayLink,
	GameplayRow,
	GameplayScope
} from '@/script/modules/Gameplay';
import { currentValue } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { signals } from '@/script/modules/Signals';
import { errorText, matcher } from '@/script/modules/Utils';
import { Guid } from '@/script/types/Guid';

const listLimit = 300;

@Component({
	components: {
		Search,
		WeaponDetails,
		GameplayPreview,
		GameplayAnimation,
		ClipTimeline,
		BulletFlight,
		WeaponDocument,
		WeaponDocumentDetails,
		VehicleDocument,
		VehicleDocumentDetails,
		VehicleStart
	}
})
export default class GameplayDocument extends Vue {
	@Prop() launcher?: GameplayLink;
	@Prop({ required: true }) kind!: GameplayKind;
	@Prop({ default: '' }) path!: string;
	@Prop() name?: string;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;
	// Set when the root is not the partition's blueprint, such as projectile data inside a weapon partition.
	@Prop({ default: '' }) partition!: string;
	@Prop({ default: '' }) instance!: string;
	// The guid of the unlock of a weapon's variant with an attachment, such as M9 SUPP.
	@Prop({ default: '' }) variant!: string;
	@Prop({ default: '' }) placement!: string;
	// 'details', 'animation' or 'changes'. Empty keeps the current section.
	@Prop({ default: '' }) initialSection!: string;
	// Passed to the Animation section: the authored seat index and an action such as 'reload'.
	@Prop({ default: -1 }) entry!: number;
	@Prop({ default: '' }) action!: string;

	gameplay = gameplay;
	kindLabels = kindLabels;
	rowKey = rowKey;
	scopeLabels: Record<GameplayScope, string> = {
		shared: 'Every use',
		private: 'This asset only',
		placement: 'This placement',
		weapon: 'This weapon only',
		vehicle: 'This vehicle only',
		note: 'Saved with this weapon'
	};

	// Frozen, so Vue does not observe the rows.
	rows: readonly GameplayRow[] | null = null;
	coverage = '';
	listError = '';
	filter = '';
	modifiedOnly = false;
	selectedRow: GameplayRow | null = null;

	asset: GameplayAsset | null = null;
	assetError = '';
	// The name of an item that is not in the open project.
	missing = '';
	@Prop({ default: false }) inspector!: boolean;
	@Prop({ default: '' }) focus!: string;
	section = 'preview';
	projectile: Owner | null = null;
	// Shared with the Details window of the asset, which picks the clip the Animation section plays.
	animation: AssetAnimation | null = null;
	// In Details, the field an Animation marker's Edit shows in place of the animation panel.
	fieldFocus = '';
	placementName = '';
	placed = false;
	connection: { disconnect(): void } | null = null;

	// A list tab has neither a path nor a root instance.
	get isList() {
		return !this.path && !this.instance;
	}

	// The state of the weapon or vehicle editor, which covers this view until the author asks for all records.
	get editor() {
		if (!this.asset || this.kind === 'ammo') return null;
		return this.kind === 'weapon' ? weaponDocument(this.asset) : vehicleDocument(this.asset);
	}

	get projects() {
		return gameplay.projects;
	}

	get isRemoved() {
		if (!this.asset) return false;
		const { instance, sharedUnlock } = this.asset.row;
		return [instance, sharedUnlock?.instance].some((guid) => guid && gameplay.removed.includes(guid.toLowerCase()));
	}

	get creation() {
		return creations[this.kind as CreatedKind];
	}

	get showsWeapon() {
		return this.kind === 'weapon' && !!this.editor && !this.editor.records;
	}

	get showsVehicle() {
		return this.kind === 'vehicle' && !!this.editor && !this.editor.records;
	}

	get modifiedPaths() {
		return new Set(gameplay.changes.map((change) => change.kind + ':' + change.path.toLowerCase()));
	}

	get filtered() {
		const matches = matcher(this.filter);
		return (this.rows || []).filter((row) => {
			if (this.modifiedOnly && !this.modifiedPaths.has(row.kind + ':' + row.path.toLowerCase())) return false;
			const sort = row.kind === 'vehicle' ? className(row) : row.category;
			return matches([row.name, row.assetName, sort, row.path].join(' '));
		});
	}

	get shown() {
		return this.filtered.slice(0, listLimit);
	}

	get curve() {
		const data = this.projectile;
		if (!data) return null;
		const fields = ['StartDamage', 'EndDamage', 'DamageFalloffStartDistance', 'DamageFalloffEndDistance'];
		const values = fields.map((field) => Number(currentValue(data, field)));
		return values.every(Number.isFinite) ? values : null;
	}

	get hasModel() {
		return !this.curve || !!currentValue(this.projectile!, 'Mesh');
	}

	get primaryFire() {
		return this.kind === 'weapon' ? this.asset?.links.find((link) => link.role === 'Primary fire') : this.launcher;
	}

	get sections() {
		const sections = [];
		if (this.hasModel) sections.push({ id: 'preview', label: 'Preview' });
		if (this.curve) sections.push({ id: 'damage', label: 'Damage' });
		const bullet =
			this.kind === 'ammo'
				? this.projectile?.instance.typeName
				: this.asset?.links.find((link) => link.role === 'Projectile data')?.type;
		if (bullet === 'BulletEntityData') sections.push({ id: 'flight', label: 'Flight' });
		if (this.kind !== 'ammo') sections.push({ id: 'animation', label: 'Animation' });
		if (this.asset?.links.length) sections.push({ id: 'references', label: 'References' });
		const count = this.changes.length;
		sections.push({ id: 'changes', label: count ? 'Changes (' + count + ')' : 'Changes' });
		return sections;
	}

	get showsAnimation() {
		return this.animation?.section === 'animation' && !this.fieldFocus;
	}

	get previewAnimation() {
		return this.section === 'animation' && this.animation ? previewAnimation(this.animation) : null;
	}

	get ammunition() {
		return this.kind === 'weapon' && this.asset?.links.find((link) => link.kind === 'ammo');
	}

	get changes() {
		return this.asset ? changesFor(this.asset).filter((change) => !change.redirect) : [];
	}

	readPlacement() {
		const object = this.placement && window.editor.getGameObjectByGuidStr(this.placement);
		this.placed = !!object;
		this.placementName = object ? object.getCleanName() : this.placement && 'Not in this level';
	}

	clearError = clearError;
	errorOf = errorOf;
	resetChange = resetChange;
	openGameplay = openGameplay;

	beforeDestroy() {
		this.connection?.disconnect();
		if (!this.inspector && this.animation) this.animation.section = '';
	}

	@Watch('section')
	sectionChanged() {
		if (!this.inspector && this.animation) this.animation.section = this.section;
	}

	@Watch('animation.section')
	animationSectionChanged() {
		this.fieldFocus = '';
	}

	mounted() {
		// After a project load, the document opens before the objects of the level exist.
		this.connection = signals.spawnedGameObject.connect((result) => {
			if (this.placement && !this.placed && result.gameObjectTransferData.guid.equals(new Guid(this.placement)))
				this.readAsset();
		});
		if (this.inspector) return;
		loadChanges().catch((error) => showError(error, this.path));
	}

	@Watch('initialSection', { immediate: true })
	pickSection() {
		if (this.initialSection) this.section = this.initialSection === 'details' ? 'preview' : this.initialSection;
		this.openRecords();
	}

	// The sections a caller asks for, such as animation, belong to the records view.
	openRecords() {
		if (this.editor && !this.inspector && this.initialSection)
			this.editor.records = this.initialSection !== 'details';
	}

	@Watch('filter')
	@Watch('modifiedOnly')
	clearSelection() {
		this.selectedRow = null;
	}

	@Watch('kind', { immediate: true })
	@Watch('isList')
	@Watch('projects')
	readList() {
		this.rows = null;
		this.coverage = '';
		this.listError = '';
		this.selectedRow = null;
		if (this.isList) this.listRows();
	}

	// The list can be older than a weapon made in another window.
	@Watch('visible')
	async listRows() {
		if (!this.isList || !this.visible) return;
		const { kind } = this;
		try {
			const { rows, coverage } = await loadCatalog(kind);
			if (kind !== this.kind) return;
			this.rows = Object.freeze(rows);
			this.coverage = coverage;
			this.listError = '';
		} catch (error) {
			if (kind === this.kind) this.listError = "Couldn't list " + kindLabels[kind].toLowerCase() + ': ' + error;
		}
	}

	@Watch('path', { immediate: true })
	@Watch('instance')
	@Watch('variant')
	@Watch('placement')
	@Watch('projects')
	async readAsset() {
		const { kind, path, name, partition, instance, variant, placement } = this;
		this.asset = null;
		this.animation = null;
		this.projectile = null;
		this.assetError = '';
		this.missing = '';
		this.readPlacement();
		if (this.isList) return;
		try {
			const asset = await loadAsset({ kind, path, partition, instance, variant, placement });
			if (path !== this.path || kind !== this.kind || instance !== this.instance || placement !== this.placement)
				return;
			if (variant !== this.variant) return;
			if (!this.inspector && kind === 'ammo') {
				const ammo = await resolveAmmo(asset);
				this.projectile = Object.freeze(ammo.data);
				if (this.curve && this.section === 'preview') this.section = 'damage';
			}
			this.asset = Object.freeze(asset);
			this.animation = assetAnimation(asset);
			this.openRecords();
			this.sectionChanged();
		} catch (error) {
			if (path !== this.path || instance !== this.instance) return;
			if (/^project\//i.test(path) && /(not|n't) loaded/.test(errorText(error))) {
				this.missing = targetName({ kind, path, name, partition, instance, variant });
			} else {
				this.assetError = `Couldn't open ${path || instance}: ${errorText(error)}`;
			}
		}
	}

	@Watch('curve')
	@Watch('section')
	drawDamage() {
		this.$nextTick(() => {
			const canvas = this.$refs.chart as HTMLCanvasElement;
			if (!canvas || !this.curve) return;
			const [start, end, from, to] = this.curve;
			// damageAt holds start up to the falloff start and reaches end at the falloff end. A collapsed or
			// inverted span jumps at the start.
			const fullAt = Math.max(from, to);
			const range = Math.max(fullAt * 1.25, from + 10, 10);
			drawChart(canvas, {
				xMax: range,
				yMin: 0,
				yMax: Math.max(start, end, 1) * 1.1,
				points: [
					[0, start],
					[from, start],
					[fullAt, end],
					[range, end]
				]
			});
		});
	}

	create() {
		signals.createItem.emit(this.kind as CreatedKind);
	}

	categoryOf(row: GameplayRow) {
		if (row.isMod) return 'Mod: ' + row.name;
		return row.source ? 'From ' + row.source.name : row.category || '';
	}

	openRow(row: GameplayRow) {
		this.selectedRow = row;
		showGameplay(rowTarget(row));
	}

	openDocument() {
		const { kind, path, partition, instance, variant, placement } = this;
		showGameplay({ kind, path, partition, instance, variant, placement, launcher: this.launcher });
	}

	openList() {
		openGameplay(this.kind);
	}

	listKey(e: KeyboardEvent) {
		const rows = this.shown;
		if (!rows.length) return;
		const index = this.selectedRow ? rows.indexOf(this.selectedRow) : -1;
		const key = keyName(e);
		if (key === 'arrowdown') this.selectedRow = rows[Math.min(index + 1, rows.length - 1)];
		else if (key === 'arrowup') this.selectedRow = rows[Math.max(index - 1, 0)];
		else if (key === 'enter' && this.selectedRow) this.openRow(this.selectedRow);
		else return;
		e.preventDefault();
	}

	openLink(link: GameplayLink) {
		if (link.kind)
			showGameplay({
				kind: link.kind,
				path: link.path,
				partition: link.partition,
				instance: link.instance,
				launcher: link.kind === 'ammo' ? this.primaryFire : undefined
			});
		else this.reveal(link.path);
	}

	reveal(path: string) {
		signals.reveal.emit(path);
	}

	showField(change: GameplayChange) {
		this.showKey(fieldKey(change));
	}

	showKey(key: string) {
		this.$emit('inspect', key);
	}

	format(value: unknown) {
		if (value === null || value === undefined) return 'None';
		if (typeof value === 'number') return String(Math.round(value * 10000) / 10000);
		if (typeof value === 'object') {
			const reference = value as { partition?: string; instance?: string };
			return reference.instance ? reference.instance.slice(0, 8) : JSON.stringify(value);
		}
		return String(value);
	}
}
</script>
<style lang="scss" scoped>
.gameplay-document {
	position: relative;
	flex: 1;
	min-height: 0;
	height: 100%;
	display: flex;
	flex-direction: column;
}
.missing-files {
	flex: 0 0 auto;
	padding: 6px 10px;
	border-bottom: 1px solid #15181b;
	color: #f2b354;
}
.gameplay-head {
	flex: 0 0 auto;
	padding: 6px 10px;
	border-bottom: 1px solid #15181b;
}
.gameplay-body {
	flex: 1 1 auto;
	min-height: 0;
	overflow-y: auto;
	padding: 2px 10px 8px;
	outline: none;
}
.damage {
	padding: 18px;
}
.damage canvas {
	display: block;
	width: 100%;
	max-width: 1152px;
	margin: 14px 0;
	background-color: #1a1d21;
}
.gameplay-preview.expanded {
	flex: 1;
}
.gameplay-preview {
	flex: 0 1 36%;
	min-height: 148px;
	padding: 0 10px 6px;
	border-bottom: 1px solid #15181b;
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
.title {
	margin-left: 8px;
	font-weight: bold;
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
.action.disabled {
	color: #6b737c;
	pointer-events: none;
}
.kind-tabs,
.sections,
.links {
	display: flex;
	flex-direction: row;
	flex-wrap: wrap;
}
.kind-tab,
.section-tab {
	padding: 4px 10px;
	border-bottom: 2px solid transparent;
	color: #abb3bd;
	cursor: pointer;
}
.kind-tab.current,
.section-tab.current {
	color: #fff;
	border-bottom-color: #65b5ed;
}
.sections {
	flex: 0 0 auto;
	padding: 0 10px;
	border-bottom: 1px solid #15181b;
}
.links {
	flex: 0 0 auto;
	padding: 4px 10px;
	border-bottom: 1px solid #15181b;
}
.link {
	margin: 2px 4px 2px 0;
	padding: 2px 8px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.link:hover {
	border-color: #65b5ed;
}
.role {
	color: #abb3bd;
	font-size: 11px;
}
.filter {
	flex: 1 1 auto;
	min-width: 0;
	height: 22px;
	padding: 0 6px;
	background: #1e2125;
	border: 1px solid #15181b;
	color: #e4e9ef;
}
.check {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	margin-left: 8px;
	color: #abb3bd;
	white-space: nowrap;
	cursor: pointer;
}
.box {
	width: 10px;
	height: 10px;
	margin-right: 5px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.check.on .box {
	background: #65b5ed;
	border-color: #65b5ed;
}
.row,
.change {
	display: flex;
	flex-direction: row;
	align-items: center;
	height: 22px;
	min-width: 0;
	cursor: pointer;
}
.row:hover,
.change:hover {
	background: #343941;
}
.row.selected {
	background: #2f4b63;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin: 0 6px 0 2px;
	border-radius: 3px;
}
.dot.on {
	background: #65b5ed;
}
.names {
	display: flex;
	// Gameface keeps a flex-basis in percent when the panel gets narrower.
	flex: 0 0 auto;
	width: 34%;
	min-width: 0;
	white-space: nowrap;
}
.name,
.asset-name {
	display: block;
	overflow: hidden;
	text-overflow: ellipsis;
}
.name {
	flex: 0 0 auto;
	max-width: 100%;
}
.asset-name {
	flex: 0 1 auto;
	min-width: 0;
	margin: 0 12px 0 8px;
	color: #8d96a0;
}
.open-label {
	margin: 0 12px;
	color: #99c9ef;
}
.category {
	display: block;
	flex: 0 0 auto;
	width: 22%;
	margin-right: 12px;
	white-space: nowrap;
	color: #abb3bd;
	overflow: hidden;
	text-overflow: ellipsis;
}
.path {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	color: #8d96a0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.change > span {
	display: block;
	flex: 0 0 70px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
	padding-right: 6px;
}
.change > .change-field {
	flex: 1 1 auto;
	min-width: 0;
}
.change.head {
	color: #abb3bd;
	cursor: default;
}
.change.head:hover {
	background: none;
}
.change > .reset {
	flex: 0 0 auto;
	color: #abb3bd;
}
.change > .reset:hover {
	color: #fff;
}
.hint {
	padding: 10px;
	font-size: 12px;
	color: #abb3bd;
}
.error {
	padding: 6px 10px;
	font-size: 12px;
	color: #ffb3b3;
}
.footer {
	flex: 0 0 auto;
	display: flex;
	border-top: 1px solid #15181b;
}
.error-text {
	flex: 1 1 auto;
	min-width: 0;
}
.error-close {
	margin-left: 10px;
	color: #abb3bd;
	cursor: pointer;
}
.error-close:hover {
	color: #fff;
}
</style>
