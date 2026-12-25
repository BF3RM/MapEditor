<template>
	<div v-if="pose">
		<div class="section">How does the soldier sit?</div>
		<template v-if="text">
			<div class="cut" :title="text">{{ text }}</div>
			<div class="link small" @click="removeSeatPose(row, seat)">Use the pose of the game</div>
		</template>
		<div v-else class="muted small">
			With a pose of the game. Make an own pose in Blender: Vehicle panel, Soldier in a Seat.
		</div>
		<div v-if="problem" class="note">{{ problem }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { recordKey } from '@/script/modules/Gameplay';
import type { GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import { removeSeatPose, seatPoseOf, seatPoses } from '@/script/modules/SeatPoses';

// The own pose from Blender of the soldier in a seat. Nothing for a seat in which nobody sees him.
@Component
export default class VehicleSeatPose extends Vue {
	@Prop({ required: true }) row!: GameplayRow;
	@Prop({ required: true }) seat!: RecordRef;

	removeSeatPose = removeSeatPose;

	get pose() {
		return seatPoseOf(this.seat);
	}

	get text() {
		const own = this.pose!.pose;
		if (!own) return '';
		const { name, frames } = own.third;
		// The first and the last frame of a motion are the same.
		return frames > 1 ? `Own motion: ${name}, ${((frames - 1) / 30).toFixed(1)} seconds` : `Own pose: ${name}`;
	}

	get problem() {
		return seatPoses.errors[recordKey(this.seat)] || this.pose!.problem;
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
