<template>
	<div v-if="pose">
		<div class="section">
			<span
				class="explained"
				title="To make your own pose, use Soldier in a Seat in the Vehicle panel in Blender."
				>How does the soldier sit?</span
			>
		</div>
		<SelectMenu :value="value" :options="options" @input="set" />
		<div v-if="!pose.isSeen" class="muted small">
			Players can't see the soldier in this seat. If you add a pose, they can.
		</div>
		<div v-if="problem" class="note">{{ problem }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { recordKey } from '@/script/modules/Gameplay';
import type { GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import { readGamePoses, removeSeatPose, seatPoseOf, seatPoses, useGamePose } from '@/script/modules/SeatPoses';

// No name of a pose is like this.
const own = 'own pose';

// The pose of the soldier in a seat: the one of the vehicle, of another seat of the game or from Blender.
@Component({ components: { SelectMenu } })
export default class VehicleSeatPose extends Vue {
	@Prop({ required: true }) row!: GameplayRow;
	@Prop({ required: true }) seat!: RecordRef;

	created() {
		readGamePoses();
	}

	get pose() {
		return seatPoseOf(this.seat);
	}

	get third() {
		return this.pose!.pose?.third;
	}

	get value() {
		const making = seatPoses.making[recordKey(this.seat)];
		if (making || !this.third) return making || '';
		return this.third.isGame ? this.third.name : own;
	}

	get options(): SelectOption[] {
		const { third } = this;
		const kind = this.pose!.isOpen ? 'open' : 'closed';
		const seats = seatPoses.gameSeats[kind];
		const game = seatPoses.game[kind].map((name) => ({
			value: name,
			label: seats[name] ? `${seats[name].vehicle.name}, ${seats[name].seat}` : name
		}));
		// The level can have no vehicle with the pose any more.
		if (third?.isGame && !game.some(({ value }) => value === third.name)) {
			game.push({ value: third.name, label: third.name });
		}
		return [
			{ value: '', label: 'Original pose' },
			...(third && !third.isGame ? [{ value: own, label: this.ownText }] : []),
			...game.sort((a, b) => a.label.localeCompare(b.label))
		];
	}

	get ownText() {
		const { name, frames } = this.third!;
		// The first and the last frame of a motion are the same.
		return frames > 1 ? `Own motion: ${name}, ${((frames - 1) / 30).toFixed(1)} seconds` : `Own pose: ${name}`;
	}

	get problem() {
		return seatPoses.errors[recordKey(this.seat)] || this.pose!.problem;
	}

	set(name: string) {
		if (name === this.value) return;
		if (name) useGamePose(this.row, this.seat, name);
		else removeSeatPose(this.row, this.seat);
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
