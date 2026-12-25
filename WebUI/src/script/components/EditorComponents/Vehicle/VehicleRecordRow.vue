<template>
	<VehicleFieldRow :document="document" :field="shown">
		<div v-if="field.isUnread" class="origin"><span>Has no effect. The game never reads it.</span></div>
	</VehicleFieldRow>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { enumMembers } from '@/script/modules/GameEnums';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { RecordField } from '@/script/modules/VehicleRecordFields';
import type { SettingOption } from '@/script/modules/Settings';
import VehicleFieldRow from './VehicleFieldRow.vue';

// One value of one part. The names of an enum come from the running game.
@Component({ components: { VehicleFieldRow } })
export default class VehicleRecordRow extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) field!: RecordField;

	options: SettingOption[] | null = null;

	get shown() {
		return this.options ? { ...this.field, options: this.options } : this.field;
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
