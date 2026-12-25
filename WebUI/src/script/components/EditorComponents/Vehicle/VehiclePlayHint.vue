<template>
	<div v-if="play.state === 'game'" class="hint">
		<div v-if="play.info && play.info.original"><strong>The original</strong></div>
		<div>Shift+F1 to edit, Esc to stop</div>
		<div class="muted">
			Home goes back to the start, B changes to the original and back<template v-if="seats > 1"
				>, F1 to F{{ Math.min(seats, 8) }} change the seat</template
			>
		</div>
		<div v-if="play.refusal" class="refusal">{{ play.refusal }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { vehiclePlay } from '@/script/modules/VehiclePlay';

// Shown over the game while the author drives a vehicle, when the editor's panels are hidden.
@Component
export default class VehiclePlayHint extends Vue {
	Math = Math;
	play = vehiclePlay;

	get seats() {
		return vehiclePlay.info?.seats || 0;
	}
}
</script>
<style lang="scss" scoped>
.hint {
	position: absolute;
	top: 16px;
	left: 16px;
	padding: 6px 10px;
	background-color: rgba(20, 23, 26, 0.7);
	border-radius: 3px;
	color: #d4d8dd;
	font-size: 13px;
	line-height: 19px;
}
.refusal {
	color: #ffd38a;
}
.muted {
	color: #8d96a0;
}
</style>
