<template>
	<div>
		<div class="section">Wheels</div>
		<div v-for="axle in axles" :key="axle.id" class="line">
			<div class="label">{{ axle.name }}</div>
			<div class="button" :class="{ on: axle.steers }" @click="setAxle(axle, { steers: !axle.steers })">
				Steers
			</div>
			<div class="button gap" :class="{ on: axle.drives }" @click="setAxle(axle, { drives: !axle.drives })">
				Drives
			</div>
			<div class="grow"></div>
			<div v-if="axles.length > 1" class="link" @click="removeAxle(axle)">Remove</div>
		</div>
		<div class="line wrap">
			<div class="button" :class="{ off: full }" @click="full || addAxle()">Add a pair of wheels</div>
		</div>
		<div v-if="full" class="muted small">{{ full }}</div>
		<TakeFrom kind="wheels" label="Take wheels from ..." />
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import TakeFrom from './TakeFrom.vue';
import { addAxle, noRoom, removeAxle, setAxle, vehicle } from './state';

@Component({ components: { TakeFrom } })
export default class VehicleWheels extends Vue {
	addAxle = addAxle;
	removeAxle = removeAxle;
	setAxle = setAxle;

	get full() {
		return noRoom('wheels');
	}

	get axles() {
		return vehicle().axles;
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
