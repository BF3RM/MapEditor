<template>
	<div>
		<div class="section">Wheels</div>
		<div v-for="(pair, i) in pairs" :key="pair.wheels[0].instance">
			<div class="line">
				<div class="label">{{ nameOf(i) }}</div>
				<div
					class="button"
					:class="{ on: pair.steers }"
					@click="setWheels(row, pair, { steers: !pair.steers })"
				>
					Steers
				</div>
				<div
					class="button gap"
					:class="{ on: pair.drives }"
					@click="setWheels(row, pair, { drives: !pair.drives })"
				>
					Drives
				</div>
				<div class="grow"></div>
				<div v-if="pairs.length > 1" class="link" @click="removeWheels(row, pair)">Remove</div>
			</div>
			<SettingRow
				label="Forward"
				unit="m"
				:step="0.05"
				hint="From the middle of the vehicle. Less than 0 is behind it."
				:value="Math.round(pair.forward * 100) / 100"
				@commit="setWheels(row, pair, { forward: $event })"
			/>
			<div v-if="!pair.isDrawn" class="muted small">
				You cannot see these wheels in the game yet. Send a model with wheels at this place from Blender.
			</div>
		</div>
		<div class="line">
			<div class="button" @click="addWheels(row)">Add a pair of wheels</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { addWheels, removeWheels, setWheels } from '@/script/modules/VehicleHandling';
import type { WheelPair } from '@/script/modules/VehicleHandling';
import SettingRow from '../Gameplay/SettingRow.vue';

const middle = ['Second', 'Third', 'Fourth', 'Fifth'];

// The pairs of wheels: where they are, and which ones steer and drive.
@Component({ components: { SettingRow } })
export default class VehicleWheels extends Vue {
	@Prop({ required: true }) row!: GameplayRow;
	@Prop({ required: true }) pairs!: WheelPair[];

	addWheels = addWheels;
	removeWheels = removeWheels;
	setWheels = setWheels;

	nameOf(i: number) {
		if (i === 0) return 'Front';
		return i === this.pairs.length - 1 ? 'Rear' : middle[i - 1] || 'Number ' + (i + 1);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 1 40%;
}
.gap {
	margin-left: 6px;
}
</style>
