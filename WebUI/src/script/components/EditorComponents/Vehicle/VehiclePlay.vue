<template>
	<div class="vehicle-play">
		<div v-if="error" class="refusal">{{ error }}</div>
		<div v-if="error" class="button" @click="play.error = ''">Close</div>
		<template v-if="playing && play.state === 'editing'">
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
			<div class="button" title="Esc" @click="stop">Stop</div>
		</template>
		<div
			class="button primary"
			:class="{ off: play.busy || play.state === 'starting' }"
			:title="playing ? 'Shift+F1' : 'Alt+P'"
			@click="start"
		>
			{{ playing && play.state === 'editing' ? 'Back to the game' : 'Play' }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { showError } from '@/script/modules/Gameplay';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { isDriving, playVehicle, sendVehiclePlay, stopVehiclePlay, vehiclePlay } from '@/script/modules/VehiclePlay';
import { takeChangedFiles } from '../Weapon/WeaponSounds';

@Component({ components: { SelectMenu } })
export default class VehiclePlay extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ default: false }) visible!: boolean;

	play = vehiclePlay;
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

	get error() {
		return vehiclePlay.failed === this.document ? vehiclePlay.error : '';
	}

	setSlow(scale: number) {
		sendVehiclePlay('slow', { scale });
	}

	async start() {
		await takeChangedFiles().catch(showError);
		playVehicle(this.document);
	}

	keyDown(event: KeyboardEvent) {
		if (this.visible && event.altKey && event.code === 'KeyP') {
			event.preventDefault();
			this.start();
		}
	}

	mounted() {
		window.addEventListener('keydown', this.keyDown);
	}

	// Another tab hides the document and keeps it. Without it nobody could stop the drive.
	beforeDestroy() {
		window.removeEventListener('keydown', this.keyDown);
		if (this.playing) stopVehiclePlay();
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.vehicle-play {
	display: flex;
	align-items: center;
}
.vehicle-play > * {
	margin-left: 8px;
}
.refusal {
	color: #ecd9b4;
}
.slow {
	width: 130px;
}
</style>
