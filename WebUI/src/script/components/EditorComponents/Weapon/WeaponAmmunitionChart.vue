<template>
	<AmmunitionChart
		:projectile="projectile"
		:gun="document.model.data"
		:value="value"
		:height="1.6"
		shooter="a standing soldier"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { currentValue } from '@/script/modules/GameplayRecords';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import AmmunitionChart from '../Gameplay/AmmunitionChart.vue';
import { effectiveValue } from './WeaponAttachments';

// The flight and damage of the round in use with the previewed attachments.
@Component({ components: { AmmunitionChart } })
export default class WeaponAmmunitionChart extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	get projectile() {
		const { effective, model } = this.document;
		return effective ? effective.records.projectile.owner : model!.projectile;
	}

	get value() {
		const { effective, model } = this.document;
		return (field: string) =>
			effective ? effectiveValue(effective, 'primary', field).value : currentValue(model!.primary!, field);
	}
}
</script>
