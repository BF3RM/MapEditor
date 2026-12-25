<template>
	<div v-if="named.length || hasMore">
		<div class="section link" @click="isOpen = !isOpen">{{ isOpen ? 'Fewer settings' : 'More settings' }}</div>
		<template v-if="isOpen">
			<VehicleSettingRow v-for="setting in named" :key="setting.label" :document="document" :setting="setting" />
			<VehicleRecords :document="document" :groups="groups" />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { keysOfSetting } from '@/script/modules/VehicleFields';
import { placedSettings } from '@/script/modules/VehicleSettings';
import { moreGroups } from '@/script/modules/VehicleRecordFields';
import VehicleRecords from './VehicleRecords.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The settings of the open page that few authors need.
@Component({ components: { VehicleRecords, VehicleSettingRow } })
export default class VehicleMore extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	isOpen = false;

	get settings() {
		const { page, seat } = this.document;
		return placedSettings(this.document.model!, this.document.asset.row).filter(
			(item) => item.page === page && (item.seat ?? -1) === (page === 'seats' ? seat : -1)
		);
	}

	get named() {
		return this.settings.filter(({ more }) => more).map(({ setting }) => setting);
	}

	get hidden() {
		return this.settings.flatMap(({ setting }) => keysOfSetting(setting));
	}

	get groups() {
		const { model, page, seat } = this.document;
		return moreGroups(model!, page, page === 'seats' ? seat : -1, this.hidden);
	}

	get hasMore() {
		return this.groups.length > 0;
	}

	// A change in the list can lead to a setting in here.
	@Watch('document.focus', { immediate: true })
	focusChanged(focus: string) {
		if (!focus) return;
		const isNamed = this.settings.some(({ more, setting }) => more && setting.label === focus);
		if (isNamed || this.groups.some(({ fields }) => fields.some(({ key }) => key === focus))) this.isOpen = true;
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
