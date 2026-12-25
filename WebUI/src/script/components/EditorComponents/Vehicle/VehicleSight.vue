<template>
	<div
		class="line"
		title="Another sight takes the place of all that the game shows here, such as the name of the gun, the scales and the rounds."
	>
		<div class="label muted">Sight</div>
		<SelectMenu class="grow" :value="value" :options="options" @input="set" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { changeFor } from '@/script/modules/Gameplay';
import { referenceTo, targetOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { VehicleRecord } from '@/script/modules/VehicleModel';
import { runUpgradeOp } from '@/script/modules/VehicleUpgrades';

// The sight that the game shows over the view of a seat.
@Component({ components: { SelectMenu } })
export default class VehicleSight extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) camera!: VehicleRecord;

	// As in VehicleSeats.lua.
	options: SelectOption[] = [
		{ value: '', label: 'The one of this vehicle' },
		{ value: 'dot', label: 'Dot' },
		{ value: 'brackets', label: 'Brackets' },
		{ value: 'cross', label: 'Cross' },
		{ value: 'marks', label: 'Distance marks' },
		{ value: 'none', label: 'None' }
	];

	get value() {
		const note = changeFor(targetOf(this.camera.owner, '@sight'))?.value as { name?: string } | undefined;
		return note?.name || '';
	}

	set(sight: string) {
		if (sight === this.value) return;
		const camera = referenceTo(this.camera.owner);
		runUpgradeOp(this.document, 'Sight', 'setSight', { camera, sight: sight || undefined });
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 0 90px;
}
</style>
