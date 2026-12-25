<template>
	<div>
		<div class="line">
			<div class="label">Name</div>
			<TextInput class="text-input grow" :value="seat.name" @commit="nameSeat(row, seat, $event)" />
		</div>
		<VehicleSettingRow v-for="setting in settings" :key="setting.label" :document="document" :setting="setting" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import TextInput from '@/script/components/widgets/TextInput.vue';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { VehicleSeat } from '@/script/modules/VehicleModel';
import { nameSeat } from '@/script/modules/VehicleSeatEdits';
import { whoSettings } from '@/script/modules/VehicleSeatSettings';
import VehicleSettingRow from './VehicleSettingRow.vue';

// Who sits in a seat.
@Component({ components: { TextInput, VehicleSettingRow } })
export default class VehicleSeatWho extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) seat!: VehicleSeat;

	nameSeat = nameSeat;

	get row() {
		return this.document.asset.row;
	}

	get settings() {
		return whoSettings(this.row, this.seat);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import './details';

@include label;
</style>
