<template>
	<div>
		<div class="sentence">{{ sentence }}</div>
		<div v-if="tie" class="muted small">A built mod of this project works only on this map, because {{ tie }}.</div>
		<VehicleHandlingRow v-for="item in main" :key="item.id" :document="document" :item="item" />
		<div class="section">{{ source ? 'Changed from the ' + source.name : 'Changed' }}</div>
		<div v-if="!changes.length" class="muted small">Nothing yet.</div>
		<div v-for="change in changes" :key="change.id" class="item" :title="'Was ' + change.was" @click="open(change)">
			<span class="grow cut">{{ placeOf(change) }}{{ change.label }}: {{ change.value }}</span>
			<span class="link restore" :title="'Go back to ' + change.was" @click.stop="change.restore">Restore</span>
		</div>
		<div v-if="changes.length > 1" class="line">
			<div class="button" title="Go back to the original in everything" @click="restoreAll">Restore all</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { gameplay } from '@/script/modules/Gameplay';
import { changesIn } from '@/script/modules/GameplayRecords';
import { openVehiclePage, restoreVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { airSettings, placeSettings } from '@/script/modules/VehicleFields';
import { handlingOf, handlingSetting } from '@/script/modules/VehicleHandling';
import { vehiclePlaces } from '@/script/modules/VehiclePlaces';
import { vehicleChanges } from './VehicleChanges';
import { damageSource, readDamageSource } from './VehicleDamage';
import type { VehicleChange } from './VehicleChanges';
import VehicleHandlingRow from './VehicleHandlingRow.vue';
import { describe, placeName } from './VehiclePages';

// The first page of a vehicle: what it is, its most used settings and what the author changed.
@Component({ components: { VehicleHandlingRow } })
export default class VehicleSummary extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	get sentence() {
		return describe(this.document);
	}

	// What makes the project one for this map.
	get tie() {
		if ((vehiclePlaces.places || []).some(({ isAdded }) => isAdded)) return 'it has new places of vehicles';
		const isPlaced = gameplay.changes.some(({ scope }) => scope === 'placement');
		return isPlaced ? 'places of vehicles have changed' : '';
	}

	get source() {
		return this.document.asset.row.source;
	}

	get main() {
		const settings = handlingOf(this.document.asset.row)?.settings || [];
		return settings.filter((item) => handlingSetting(item)?.isMain);
	}

	get changes() {
		return vehicleChanges(this.document);
	}

	// The list names the hits that it takes.
	created() {
		if (!damageSource.attackers) readDamageSource().catch(() => undefined);
	}

	placeOf(change: VehicleChange) {
		return change.page === 'vehicle' ? '' : placeName(this.document.model!, change) + ', ';
	}

	open({ page, seat, focus, gun }: VehicleChange) {
		openVehiclePage(this.document, page, seat, focus, gun);
	}

	restoreAll() {
		const { model, asset } = this.document;
		restoreVehicle(
			this.document,
			[
				...changesIn(...model!.records.map(({ owner }) => owner)),
				...[...placeSettings(asset.row), ...airSettings(model!, asset.row)].flatMap(({ targets }) => targets)
			],
			'all of ' + asset.row.name
		);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.sentence {
	margin-bottom: 8px;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
	line-height: 18px;
}
.restore {
	flex: 0 0 auto;
	margin-left: 8px;
}
</style>
