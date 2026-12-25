<template>
	<div v-if="records.primary && records.projectile" class="gun">
		<div class="tabs">
			<div
				v-for="item in views"
				:key="item.id"
				class="button"
				:class="{ on: open === item.id }"
				@click="view = item.id"
			>
				{{ item.label }}
			</div>
		</div>
		<AmmunitionChart
			v-if="open === 'flight'"
			class="view"
			:projectile="records.projectile"
			:gun="gun"
			:value="value"
			:height="2"
			shooter="a vehicle that stands"
			:nameOf="roundLabel"
		/>
		<GunTimeline
			v-else
			class="view"
			:values="values"
			:isReload="open === 'reload'"
			shooter="gun"
			:lockOf="lockOf"
			:edit="edit"
			@press="focus"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { roundLabel } from '@/script/modules/Ammunition';
import { currentValue } from '@/script/modules/GameplayRecords';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { doesHarm, gunRecords, gunSetting, gunValues } from '@/script/modules/VehicleGuns';
import AmmunitionChart from '../Gameplay/AmmunitionChart.vue';
import GunTimeline from '../Gameplay/GunTimeline.vue';

const times = [
	{ id: 'firing', label: 'Firing' },
	{ id: 'reload', label: 'Reload' }
];

// Below the picture: the flight and damage of the round of the open gun, and its times.
@Component({ components: { AmmunitionChart, GunTimeline } })
export default class VehicleGunLower extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	roundLabel = roundLabel;
	view = 'flight';

	get gun() {
		const { model, seat, gun } = this.document;
		return model!.seats[seat].guns[gun].owner;
	}

	get records() {
		return gunRecords(this.document.model!, this.gun);
	}

	// The round of a horn does nothing.
	get views() {
		return doesHarm(this.records) ? [{ id: 'flight', label: 'Flight and damage' }, ...times] : times;
	}

	get open() {
		return this.views.some(({ id }) => id === this.view) ? this.view : this.views[0].id;
	}

	get values() {
		return gunValues(this.records);
	}

	value(field: string) {
		return currentValue(this.records.primary!, field);
	}

	lockOf(id: string) {
		return id === 'threshold' ? 'The gun fires again only at the end of the reload.' : '';
	}

	focus(id: string) {
		this.document.focus = gunSetting(this.records, id).label;
	}

	edit(id: string, value: number) {
		const setting = gunSetting(this.records, id);
		return editVehicle(this.document, setting.edits(value), setting.label);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.gun {
	display: flex;
	flex-direction: column;
	height: 100%;
}
.tabs {
	flex: 0 0 auto;
	display: flex;
	padding: 6px 12px 0;
}
.tabs .button {
	height: 20px;
	margin-right: 6px;
}
.view {
	flex: 1 1 auto;
	min-height: 0;
}
</style>
