<template>
	<ShotEffects
		v-if="records.primary"
		:holder="holder"
		:shot="records.primary"
		:primary="records.primary"
		:projectile="records.projectile"
		:explosion="records.explosion"
		:viewLabels="viewLabels"
		:visible="visible"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { Owner } from '@/script/modules/GameplayRecords';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunRecords } from '@/script/modules/VehicleGuns';
import { muzzleOf } from '@/script/modules/VehicleShape';
import type { EffectHolder } from '../Gameplay/Effects';
import ShotEffects from '../Gameplay/ShotEffects.vue';

// The effects of one gun of a vehicle and of what it fires.
@Component({ components: { ShotEffects } })
export default class VehicleGunEffects extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	// Its WeaponComponentData.
	@Prop({ required: true }) gun!: Owner;
	@Prop({ default: false }) visible!: boolean;

	viewLabels = { first: 'In the view from inside', third: 'In the view from outside, and for others' };

	get records() {
		return gunRecords(this.document.model!, this.gun);
	}

	get holder(): EffectHolder {
		const { document } = this;
		return {
			row: document.asset.row,
			edit: (owner, field, value) => editVehicle(document, [{ owner, field, value }], 'the effect'),
			showHandle: (handle) => (document.handle = handle),
			muzzle: muzzleOf(document.model!, this.gun)
		};
	}
}
</script>
