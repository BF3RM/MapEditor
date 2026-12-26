<template>
	<PlayBar
		:play="play"
		:document="document"
		:playing="playing"
		:visible="visible"
		@start="playVehicle(document)"
		@stop="stop"
	>
		<div class="button" title="Home in the game" @click="send('home')">Back to the start</div>
		<div
			class="button"
			:class="{ on: play.info && play.info.original }"
			title="Press B in the game. You get in the original, right beside yours"
			@click="send('compare')"
		>
			Compare with the original
		</div>
		<SelectMenu class="slow" :value="slow" :options="speeds" title="Speed of the game" @input="setSlow" />
	</PlayBar>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { isDriving, playVehicle, sendVehiclePlay, stopVehiclePlay, vehiclePlay } from '@/script/modules/VehiclePlay';
import PlayBar from '../Gameplay/PlayBar.vue';

@Component({ components: { PlayBar, SelectMenu } })
export default class VehiclePlay extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ default: false }) visible!: boolean;

	play = vehiclePlay;
	playVehicle = playVehicle;
	send = sendVehiclePlay;
	stop = stopVehiclePlay;
	speeds = [
		{ value: 1, label: 'Normal speed' },
		{ value: 0.5, label: 'Half speed' },
		{ value: 0.25, label: 'Quarter speed' }
	];

	get playing() {
		return isDriving(this.document);
	}

	get slow() {
		return vehiclePlay.info?.slow || 1;
	}

	setSlow(scale: number) {
		sendVehiclePlay('slow', { scale });
	}

	// Another tab hides the document and keeps it. Without it nobody could stop the drive.
	beforeDestroy() {
		if (this.playing) stopVehiclePlay();
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.slow {
	width: 130px;
}
</style>
