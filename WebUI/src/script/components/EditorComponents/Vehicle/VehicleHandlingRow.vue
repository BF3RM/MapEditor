<template>
	<SettingRow
		v-bind="setting"
		:value="roundHandling(item.value)"
		:was="roundHandling(item.stock)"
		:changed="isHandlingChanged(item)"
		:focused="document.focus === item.id"
		:tooltip="setting.hint || ''"
		@commit="set($event)"
		@restore="set(false)"
	>
		<div v-if="isMissed(item)" class="origin">
			<span>The test drive reached {{ handlingText(item, item.measured) }}</span>
		</div>
		<div v-if="missed" class="origin">
			<span>This is the closest that it can get to {{ handlingText(item, missed.wish) }}</span>
		</div>
	</SettingRow>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import {
	handlingSetting,
	handlingText,
	isHandlingChanged,
	isMissed,
	missedOf,
	roundHandling,
	setHandling
} from '@/script/modules/VehicleHandling';
import type { HandlingValue } from '@/script/modules/VehicleHandling';
import SettingRow from '../Gameplay/SettingRow.vue';

// A number that the vehicle reaches, such as its top speed.
@Component({ components: { SettingRow } })
export default class VehicleHandlingRow extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) item!: HandlingValue;

	handlingText = handlingText;
	isHandlingChanged = isHandlingChanged;
	isMissed = isMissed;
	roundHandling = roundHandling;

	get setting() {
		return handlingSetting(this.item)!;
	}

	get missed() {
		return missedOf(this.document.asset.row, this.item);
	}

	set(value: number | false) {
		setHandling(this.document.asset.row, { [this.item.id]: value }, this.setting.label);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include origin;
</style>
