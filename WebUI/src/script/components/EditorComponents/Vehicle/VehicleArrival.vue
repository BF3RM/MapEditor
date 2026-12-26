<template>
	<ArrivalBar
		v-if="arrival"
		noun="vehicle"
		:building="arrival.building"
		:is-choice="arrival.isChoice"
		:text="text"
		:hint="unused.join('\n')"
		:errors="arrival.errors"
		:remarks="arrival.remarks"
		:command="arrival.command"
		@close="close"
	>
		<div v-if="unused.length" class="button" @click="openVehiclePage(document, 'model')">Choose a use</div>
	</ArrivalBar>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { recordKey, recordOfRow } from '@/script/modules/Gameplay';
import OpenInBlender from '@/script/modules/OpenInBlender';
import { shortList } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import { openVehiclePage } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import ArrivalBar from '../Gameplay/ArrivalBar.vue';
import { isUnused, ownModel, vehicleModels } from './VehicleModels';

const openInBlender = new OpenInBlender('openVehicle', 'vehicle');

// Says what arrived from Blender for this vehicle, and tells the server which vehicle the author works on.
@Component({ components: { ArrivalBar } })
export default class VehicleArrival extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;

	openVehiclePage = openVehiclePage;

	get arrival() {
		const { arrival } = vehicleModels;
		if (arrival?.vehicle !== recordKey(this.document.asset.row)) return null;
		// The Model page itself shows what a choice there changed.
		return arrival.isChoice && arrival.command && !arrival.remarks.length ? null : arrival;
	}

	// The author can give these a use after they arrived.
	get unused() {
		const own = ownModel(this.document.asset.row);
		const names = asList(own?.model?.items)
			.filter(isUnused)
			.map(({ name }) => name);
		return this.arrival!.unused.filter((name) => !own || names.includes(name));
	}

	get text() {
		const { unused } = this;
		const { isChoice, again, command } = this.arrival!;
		if (!command) return '';
		const text = isChoice ? 'Changed the model.' : again ? 'Updated from Blender.' : 'Arrived from Blender.';
		return unused.length ? `${text} Not used yet: ${shortList(unused)}.` : text;
	}

	@Watch('document.asset.row', { immediate: true })
	@Watch('visible')
	@Watch('focused')
	markOpen() {
		openInBlender.mark(this, recordOfRow(this.document.asset.row), this.visible, this.focused);
	}

	beforeDestroy() {
		openInBlender.leave(this);
	}

	close() {
		vehicleModels.arrival = null;
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.button {
	margin-left: 6px;
}
</style>
