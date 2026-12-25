<template>
	<VehicleSettingRow :document="document" :setting="setting"><slot></slot></VehicleSettingRow>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { fieldSetting } from '@/script/modules/VehicleFields';
import type { VehicleField } from '@/script/modules/VehicleFields';
import VehicleSettingRow from './VehicleSettingRow.vue';

// A setting of a vehicle that is one field of one record.
@Component({ components: { VehicleSettingRow } })
export default class VehicleFieldRow extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) field!: VehicleField;

	get setting() {
		return fieldSetting(this.field);
	}
}
</script>
