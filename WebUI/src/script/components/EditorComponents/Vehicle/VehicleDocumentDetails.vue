<template>
	<div class="vehicle-page">
		<div class="head">
			<strong class="title" :title="title">{{ title }}</strong>
			<Search v-model="document.search" class="search" title="Search all settings of this vehicle" />
		</div>
		<div v-if="document.error" class="note">Could not read this vehicle: {{ document.error }}</div>
		<div v-else-if="!document.model" class="muted">Reading the vehicle ...</div>
		<template v-else-if="document.search.trim() || document.records">
			<div v-for="group in named" :key="group.id">
				<div class="section link" @click="openVehiclePage(document, group.page, group.seat, '', group.gun)">
					{{ group.title }}
				</div>
				<VehicleSettingRow
					v-for="setting in group.settings"
					:key="setting.label"
					:document="document"
					:setting="setting"
				/>
			</div>
			<div v-if="named.length && records.length" class="section">Single values</div>
			<VehicleRecords :document="document" :groups="records" :opened="!!document.search.trim()" />
			<div v-if="!named.length && !records.length" class="muted">Nothing matches "{{ document.search }}".</div>
			<div v-if="isCut" class="muted small">There are more. Type more of the name.</div>
		</template>
		<template v-else>
			<div v-if="pageChanges.length > 1" class="line muted small">
				{{ pageChanges.length }} changes on this page.
				<span class="link restore-page" @click="restorePage">Restore all</span>
			</div>
			<component
				:is="page"
				:key="document.page + '-' + document.visits"
				:document="document"
				:visible="visible"
			/>
			<VehicleMore v-if="document.page === 'damage'" :document="document" />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import Search from '@/script/components/widgets/Search.vue';
import { gameplay } from '@/script/modules/Gameplay';
import type { GameplayAsset } from '@/script/modules/Gameplay';
import { referenceEdits } from '@/script/modules/GameplayRecords';
import {
	openVehiclePage,
	refreshVehicle,
	restoreVehicle,
	vehicleDocument
} from '@/script/modules/VehicleDocumentState';
import type { VehiclePageId } from '@/script/modules/VehicleDocumentState';
import { placedSettings, searchSettings } from '@/script/modules/VehicleSettings';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import { refreshHandling } from '@/script/modules/VehicleHandling';
import { refreshPlaces } from '@/script/modules/VehiclePlaces';
import { refreshUpgrades } from '@/script/modules/VehicleUpgrades';
import { refreshWrecks } from '@/script/modules/VehicleWrecks';
import { recordGroups, searchGroups } from '@/script/modules/VehicleRecordFields';
import { afterLayout } from '@/script/modules/Utils';
import { vehicleChanges } from './VehicleChanges';
import VehicleDamage from './VehicleDamage.vue';
import VehicleHandling from './VehicleHandling.vue';
import VehicleModelPage from './VehicleModelPage.vue';
import { refreshModel } from './VehicleModels';
import VehicleMore from './VehicleMore.vue';
import { pageLabels, placeName } from './VehiclePages';
import VehicleRecords from './VehicleRecords.vue';
import VehicleSeats from './VehicleSeats.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';
import VehicleSounds from './VehicleSounds.vue';
import VehicleSpawning from './VehicleSpawning.vue';
import VehicleSummary from './VehicleSummary.vue';
import VehicleUpgrades from './VehicleUpgrades.vue';

const foundLimit = 60;

const pages = {
	vehicle: VehicleSummary,
	model: VehicleModelPage,
	handling: VehicleHandling,
	seats: VehicleSeats,
	damage: VehicleDamage,
	sounds: VehicleSounds,
	upgrades: VehicleUpgrades,
	spawning: VehicleSpawning
};

interface SettingGroup {
	id: string;
	title: string;
	page: VehiclePageId;
	seat: number;
	gun?: number;
	settings: VehicleSetting[];
}

// Details of the vehicle document's open page, or what a search finds in all pages.
@Component({ components: { Search, VehicleMore, VehicleRecords, VehicleSettingRow } })
export default class VehicleDocumentDetails extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: false }) visible!: boolean;
	// The key of a field to show, from the list of changes.
	@Prop({ default: '' }) focus!: string;

	openVehiclePage = openVehiclePage;

	get document() {
		return vehicleDocument(this.asset);
	}

	get page() {
		return pages[this.document.page];
	}

	get title() {
		const { model, page, seat, records } = this.document;
		if (records) return 'All records';
		if (page === 'vehicle') return this.asset.row.name;
		return (page === 'seats' && model?.seats[seat]?.name) || pageLabels[page];
	}

	get named(): SettingGroup[] {
		const { model, search } = this.document;
		if (!search.trim()) return [];
		const groups: SettingGroup[] = [];
		for (const place of searchSettings(placedSettings(model!, this.asset.row), search)) {
			const { page, seat = -1, gun, setting } = place;
			const id = [page, seat, gun].join();
			const group = groups.find((item) => item.id === id);
			if (group) group.settings.push(setting);
			else groups.push({ id, title: placeName(model!, place), page, seat, gun, settings: [setting] });
		}
		return groups;
	}

	get allRecords() {
		const { model, search } = this.document;
		const groups = recordGroups(model!);
		return search.trim() ? searchGroups(groups, search) : groups;
	}

	get records() {
		return this.document.search.trim() ? this.allRecords.slice(0, foundLimit) : this.allRecords;
	}

	get isCut() {
		return this.records.length < this.allRecords.length;
	}

	// The first page and that of the model have their own button.
	get pageChanges() {
		const { document } = this;
		const { page, seat } = document;
		if (!document.model || page === 'vehicle' || page === 'model') return [];
		return vehicleChanges(document).filter(
			(change) => change.page === page && (page !== 'seats' || seat < 0 || change.seat === seat)
		);
	}

	get references() {
		return referenceEdits();
	}

	get changes() {
		return gameplay.changes;
	}

	restorePage() {
		const targets = this.pageChanges.flatMap((change) => change.targets);
		restoreVehicle(this.document, targets, 'all of ' + this.title);
	}

	@Watch('focus', { immediate: true })
	focusChanged() {
		if (this.focus) this.document.focus = this.focus;
	}

	@Watch('document.focus', { immediate: true })
	showFocused() {
		if (!this.document.focus) return;
		afterLayout(() => {
			const row = this.$el.querySelector('.focused');
			if (!row) return;
			const below = row.getBoundingClientRect().bottom - this.$el.getBoundingClientRect().bottom;
			if (below > 0) this.$el.scrollTop += below + row.clientHeight;
		});
	}

	@Watch('document', { immediate: true })
	@Watch('references')
	refresh() {
		refreshVehicle(this.document);
	}

	@Watch('asset.row.instance', { immediate: true })
	@Watch('changes')
	readNumbers() {
		refreshHandling(this.asset.row);
		refreshModel(this.asset.row);
		refreshPlaces();
		refreshUpgrades(this.asset.row);
		refreshWrecks(this.asset.row);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.vehicle-page {
	flex: 1 1 auto;
	min-height: 0;
	padding: 8px 10px;
	overflow-y: auto;
	font-size: 13px;
	color: #d4d8dd;
}
.head {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
	color: #f2f6fb;
	font-size: 14px;
}
.title {
	flex: 1 1 auto;
	min-width: 0;
	margin-right: 10px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.restore-page {
	margin-left: 8px;
}
.search {
	flex: 0 0 180px;
}
</style>
