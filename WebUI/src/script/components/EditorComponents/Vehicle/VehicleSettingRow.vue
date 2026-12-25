<template>
	<SettingRow
		v-bind="setting"
		:was="setting.stock"
		:changed="isChanged(setting)"
		:focused="focused"
		:tooltip="tooltip"
		@commit="commit"
		@restore="restore"
	>
		<div v-if="setting.note" class="muted small">{{ setting.note }}</div>
		<slot></slot>
	</SettingRow>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { changeFor } from '@/script/modules/Gameplay';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { isChanged, restoreSetting } from '@/script/modules/VehicleFields';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import SettingRow from '../Gameplay/SettingRow.vue';

// One setting of a vehicle. One edit is one History entry, also when it writes several fields.
@Component({ components: { SettingRow } })
export default class VehicleSettingRow extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) setting!: VehicleSetting;

	isChanged = isChanged;

	get focused() {
		return this.setting.label === this.document.focus;
	}

	get tooltip() {
		const { hint, targets } = this.setting;
		const fields = targets.map(({ field }) => field).filter((field, i, all) => all.indexOf(field) === i);
		return [hint, ...fields].filter(Boolean).join('\n');
	}

	commit(value: unknown) {
		const { setting } = this;
		if (value === setting.stock && setting.targets.some(changeFor)) this.restore();
		else if (setting.commit) setting.commit(value);
		else if (value !== setting.stock) editVehicle(this.document, setting.edits(value), setting.label);
	}

	restore() {
		restoreSetting(this.document, this.setting);
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
