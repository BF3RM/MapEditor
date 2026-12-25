<template>
	<div>
		<div class="line">
			<div class="label">Name on the map</div>
			<input class="text-input grow" :value="vehicle.displayName" @change="setDisplayName($event.target.value)" />
		</div>
		<div class="section">Where it stands on {{ levelName }}</div>
		<template v-for="place in prototype.places">
			<div :key="place.id" class="line place" @click="toggle(place)">
				<div class="box" :class="{ on: place.vehicle === vehicle.id }"></div>
				<span class="cut">{{ place.name }}</span>
				<span class="grow muted cut now">{{ place.vehicle === vehicle.id ? '' : nameOf(place.vehicle) }}</span>
			</div>
			<div v-if="place.shared && isChanged(place)" :key="place.id + ' shared'" class="shared">
				<span class="muted">
					{{ place.onlyHere ? 'Only on ' + levelName : 'Also changes ' + place.shared }}
				</span>
				<span class="link" @click="setOnlyHere(place.id, !place.onlyHere)">
					{{ place.onlyHere ? 'Change both maps' : 'Only on this map' }}
				</span>
			</div>
		</template>
		<div class="line">
			<div class="button" @click="addPlace">Add one at the camera</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { levelName, sources } from './data';
import type { SpawnPlace } from './data';
import { addPlace, prototype, setDisplayName, setOnlyHere, useAt, vehicle } from './state';

@Component
export default class VehicleSpawning extends Vue {
	prototype = prototype;
	levelName = levelName;
	addPlace = addPlace;
	setDisplayName = setDisplayName;
	setOnlyHere = setOnlyHere;

	get vehicle() {
		return vehicle();
	}

	nameOf(id: string) {
		return prototype.vehicles[id]?.name || sources.find((item) => item.id === id)?.name || 'Empty';
	}

	// The times below belong to the place, so they count for it as well.
	isChanged(place: SpawnPlace) {
		const own = place.vehicle === vehicle().id;
		const { comesBack, abandoned } = vehicle().values;
		return place.vehicle !== place.stock || (own && (comesBack !== undefined || abandoned !== undefined));
	}

	toggle(place: SpawnPlace) {
		const stock = place.stock === vehicle().id ? '' : place.stock;
		useAt(place.id, place.vehicle === vehicle().id ? stock : vehicle().id);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.place {
	min-height: 24px;
	cursor: pointer;
}
.box {
	flex: 0 0 10px;
	height: 10px;
	margin-right: 8px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.box.on {
	background-color: #65b5ed;
	border-color: #65b5ed;
}
.shared {
	margin: 0 0 4px 20px;
	font-size: 12px;
}
.shared .link {
	margin-left: 8px;
}
.now {
	margin-left: 10px;
	text-align: right;
}
</style>
