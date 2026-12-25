<template>
	<div>
		<div v-for="(gun, i) in guns" :key="guidOf(gun.owner)">
			<div v-if="guns.length > 1" class="item" :class="{ on: i === document.gun }" @click="document.gun = i">
				<span class="cut">{{ gunName(document.model, gun.owner) }}</span>
				<span v-if="hasUpgrade(gun)" class="muted upgrade">with upgrade</span>
				<span class="muted cut summary">{{ gunSummary(document.model, gun.owner) }}</span>
			</div>
			<strong v-else class="line">{{ gunName(document.model, gun.owner) }}</strong>
			<VehicleGun v-if="i === document.gun" :document="document" :gun="gun.owner" />
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunName, gunSummary } from '@/script/modules/VehicleGuns';
import { hasUpgrade } from '@/script/modules/VehicleModel';
import VehicleGun from './VehicleGun.vue';

// The guns of the open seat, one of them with its settings.
@Component({ components: { VehicleGun } })
export default class VehicleGuns extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	guidOf = guidOf;
	gunName = gunName;
	gunSummary = gunSummary;
	hasUpgrade = hasUpgrade;

	get guns() {
		return this.document.model!.seats[this.document.seat].guns;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.item.on {
	background-color: #2f4b63;
}
.upgrade {
	margin-left: 8px;
	font-size: 11px;
}
.summary {
	flex: 1 1 auto;
	margin-left: 10px;
	text-align: right;
}
</style>
