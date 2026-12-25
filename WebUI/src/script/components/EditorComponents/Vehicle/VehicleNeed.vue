<template>
	<div v-if="options.length > 1" class="line">
		<div class="label muted">Who has it</div>
		<SelectMenu class="grow" :value="value" :options="options" @input="set" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { referenceTo } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { VehicleRecord } from '@/script/modules/VehicleModel';
import { needOptions, runUpgradeOp } from '@/script/modules/VehicleUpgrades';
import type { NeedOption } from '@/script/modules/VehicleUpgrades';

// Whether a seat or a gun is there for every player, or only with or without an upgrade.
@Component({ components: { SelectMenu } })
export default class VehicleNeed extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) part!: VehicleRecord;

	get options(): NeedOption[] {
		return needOptions(this.document.asset.row, this.part);
	}

	get value() {
		return this.options.find(({ isUsed }) => isUsed)!.value;
	}

	set(value: string) {
		if (value === this.value) return;
		const { label, unlock, isInverted } = this.options.find((option) => option.value === value)!;
		runUpgradeOp(this.document, 'Who has it: ' + label, 'needUpgrade', {
			part: referenceTo(this.part.owner),
			unlock,
			isInverted
		});
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 0 90px;
}
</style>
