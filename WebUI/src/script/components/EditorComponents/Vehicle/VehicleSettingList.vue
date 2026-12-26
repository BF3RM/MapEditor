<template>
	<div>
		<VehicleSettingRow v-for="setting in settings" :key="setting.label" :document="document" :setting="setting" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import VehicleSettingRow from './VehicleSettingRow.vue';

@Component({ components: { VehicleSettingRow } })
export default class VehicleSettingList extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) settings!: VehicleSetting[];
}
</script>
