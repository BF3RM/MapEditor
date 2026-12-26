<template>
	<VehicleSettingRow :document="document" :setting="setting">
		<div v-if="field.isUnread" class="origin"><span>The game doesn't use this value.</span></div>
	</VehicleSettingRow>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { enumMembers } from '@/script/modules/GameEnums';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { fieldSetting } from '@/script/modules/VehicleFields';
import type { RecordField } from '@/script/modules/VehicleRecordFields';
import type { SettingOption } from '@/script/modules/Settings';
import VehicleSettingRow from './VehicleSettingRow.vue';

// One value of one part. The names of an enum come from the running game.
@Component({ components: { VehicleSettingRow } })
export default class VehicleRecordRow extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) field!: RecordField;

	options: SettingOption[] | null = null;

	get setting() {
		return fieldSetting(this.options ? { ...this.field, options: this.options } : this.field);
	}

	@Watch('field.enumType', { immediate: true })
	async readOptions(type?: string) {
		if (!type) return;
		const members = await enumMembers(type);
		if (members.length) this.options = members.map(({ name, value }) => ({ value, label: name }));
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include origin;
</style>
