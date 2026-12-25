<template>
	<div>
		<VehicleSettingRow v-for="setting in settings" :key="setting.label" :document="document" :setting="setting" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { gameplay } from '@/script/modules/Gameplay';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { kickSettings, readKick } from '@/script/modules/VehicleKicks';
import type { Kick } from '@/script/modules/VehicleKicks';
import VehicleSettingRow from './VehicleSettingRow.vue';

// What jumps back with each shot of a gun, how far and how fast.
@Component({ components: { VehicleSettingRow } })
export default class VehicleKick extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	// Its WeaponComponentData.
	@Prop({ required: true }) gun!: Owner;

	kick: Kick | null = null;

	get settings() {
		return this.kick ? kickSettings(this.document, this.gun, this.kick) : [];
	}

	get readWith() {
		return [guidOf(this.gun), gameplay.changes];
	}

	@Watch('readWith', { immediate: true })
	async read() {
		const { readWith } = this;
		const kick = await readKick(this.document, this.gun).catch(() => null);
		if (readWith === this.readWith) this.kick = kick;
	}
}
</script>
