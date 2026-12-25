<template>
	<div>
		<div v-for="(gun, i) in guns" :key="guidOf(gun.owner)">
			<div v-if="guns.length > 1" class="item" :class="{ on: i === document.gun }" @click="document.gun = i">
				<span class="cut">{{ gunName(document.model, gun.owner) }}</span>
				<span v-if="keyOfGun(gun)" class="muted upgrade">key {{ keyOfGun(gun) }}</span>
				<span v-if="hasUpgrade(gun)" class="muted upgrade">with upgrade</span>
				<span class="muted cut summary">{{ gunSummary(document.model, gun.owner) }}</span>
			</div>
			<strong v-else class="line">{{ gunName(document.model, gun.owner) }}</strong>
			<template v-if="i === document.gun">
				<VehicleGun :document="document" :gun="gun.owner" />
				<VehicleNeed v-if="!seat.needsUpgrade" :document="document" :part="gun" />
				<VehicleSettingRow
					v-for="setting in mountSettings(document.model, row, gun)"
					:key="setting.label"
					:document="document"
					:setting="setting"
				/>
				<VehicleGunPicker
					:key="'other ' + guidOf(gun.owner)"
					:document="document"
					label="Another gun ..."
					@take="replaceGun(row, gun, $event)"
				/>
				<div class="line">
					<div class="link" @click="removeGun(row, gun)">Remove this gun</div>
				</div>
			</template>
		</div>
		<VehicleGunPicker
			:document="document"
			:label="guns.length ? 'Add a second gun ...' : 'Add a gun ...'"
			:asks-use="guns.length > 0"
			@take="add"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunName, gunSummary } from '@/script/modules/VehicleGuns';
import { hasUpgrade } from '@/script/modules/VehicleModel';
import type { VehicleRecord } from '@/script/modules/VehicleModel';
import { addGun, removeGun, replaceGun } from '@/script/modules/VehicleSeatEdits';
import type { GunUse } from '@/script/modules/VehicleSeatEdits';
import { keyOfGun, mountSettings } from '@/script/modules/VehicleSeatSettings';
import VehicleGun from './VehicleGun.vue';
import VehicleGunPicker from './VehicleGunPicker.vue';
import VehicleNeed from './VehicleNeed.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The guns of the open seat, one of them with its settings.
@Component({ components: { VehicleGun, VehicleGunPicker, VehicleNeed, VehicleSettingRow } })
export default class VehicleGuns extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	guidOf = guidOf;
	gunName = gunName;
	gunSummary = gunSummary;
	hasUpgrade = hasUpgrade;
	keyOfGun = keyOfGun;
	mountSettings = mountSettings;
	removeGun = removeGun;
	replaceGun = replaceGun;

	get row() {
		return this.document.asset.row;
	}

	get seat() {
		return this.document.model!.seats[this.document.seat];
	}

	get guns() {
		return this.seat.guns;
	}

	add(gun: VehicleRecord, use: GunUse) {
		addGun(this.row, this.seat, gun, use);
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
