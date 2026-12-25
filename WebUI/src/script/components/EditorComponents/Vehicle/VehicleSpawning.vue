<template>
	<div>
		<div v-if="error" class="note">Could not read the places: {{ error }}</div>
		<div v-else-if="!places" class="muted small">Reading the places of this map ...</div>
		<template v-else>
			<div v-if="!used.length" class="note">Nobody gets this vehicle yet. Choose a place for it.</div>
			<div class="section first">Where it stands on this map</div>
			<div v-if="!places.length" class="muted small">This map has no place for vehicles in this game mode.</div>
			<template v-for="place in places">
				<div :key="keyOf(place)" class="item" :title="titleOf(place)" @click="toggle(place)">
					<div class="box" :class="{ on: isHere(place) }"></div>
					<span class="cut">{{ place.label }}</span>
					<span class="grow muted cut now">{{
						isHere(place) || place.label.startsWith(place.name) ? '' : place.name
					}}</span>
					<template v-if="place.isAdded">
						<span
							class="link show"
							title="Move it to the middle of the level view"
							@click.stop="movePlace(row, place)"
							>Move to the camera</span
						>
						<span class="link show" @click.stop="removePlace(row, place)">Remove</span>
					</template>
					<span class="link show" title="Look at the place in the level" @click.stop="show(place)">Show</span>
				</div>
				<div v-if="place.at.length > 1" :key="keyOf(place) + ' spots'" class="muted shared">
					Stands at {{ place.at.length }} spots, which change together
				</div>
			</template>
			<div v-if="places.length" class="line">
				<div
					class="button"
					title="Makes a new place on this map, in the middle of the level view"
					@click="addPlace(row)"
				>
					Add one at the camera
				</div>
			</div>
			<template v-if="used.length">
				<div class="section">How it comes</div>
				<VehicleSettingRow
					v-for="setting in settings"
					:key="setting.label"
					:document="document"
					:setting="setting"
				/>
				<div v-if="used.length > 1" class="muted small">A change is for all {{ used.length }} places.</div>
			</template>
		</template>
		<div class="section">In the game</div>
		<div v-if="row.source" class="line">
			<div class="label">Name</div>
			<TextInput class="text-input grow" :value="gameName" @commit="rename" />
		</div>
		<VehicleSettingRow :document="document" :setting="icon" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import TextInput from '@/script/components/widgets/TextInput.vue';
import { recordKey } from '@/script/modules/Gameplay';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { iconSetting, placeSettings } from '@/script/modules/VehicleFields';
import {
	addPlace,
	gameName,
	isAt,
	movePlace,
	placesOf,
	placeVehicle,
	removePlace,
	setGameName,
	showPlace,
	vehiclePlaces
} from '@/script/modules/VehiclePlaces';
import type { VehiclePlace } from '@/script/modules/VehiclePlaces';
import VehicleSettingRow from './VehicleSettingRow.vue';

// Where the vehicle spawns.
@Component({ components: { TextInput, VehicleSettingRow } })
export default class VehicleSpawning extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	addPlace = addPlace;
	movePlace = movePlace;
	removePlace = removePlace;
	keyOf = recordKey;
	show = showPlace;

	get row() {
		return this.document.asset.row;
	}

	get settings() {
		return placeSettings(this.row);
	}

	get icon() {
		return iconSetting(this.document.model!);
	}

	get gameName() {
		return gameName(this.row) || this.row.name;
	}

	get error() {
		return vehiclePlaces.error;
	}

	get places() {
		return vehiclePlaces.places;
	}

	get used() {
		return placesOf(this.row);
	}

	isHere(place: VehiclePlace) {
		return isAt(place, this.row);
	}

	isMoved(place: VehiclePlace) {
		return !isAt(place, place.stock);
	}

	titleOf({ at }: VehiclePlace) {
		return at.map((spot) => 'At ' + spot.map((value) => Math.round(value)).join(', ')).join('\n');
	}

	rename(name: string) {
		setGameName(this.row, name === this.row.name ? '' : name);
	}

	// Without the tick the place gets its original vehicle back.
	toggle(place: VehiclePlace) {
		if (!this.isHere(place)) placeVehicle(this.row, this.row, [place], this.row.name);
		else if (this.isMoved(place)) placeVehicle(this.row, place.stock, [place], place.stockName);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.first {
	margin-top: 0;
}
.now {
	margin-left: 10px;
	text-align: right;
}
.label {
	flex: 0 0 90px;
}
.show {
	flex: 0 0 auto;
	margin-left: 10px;
}
.shared {
	margin: 0 0 4px 24px;
	font-size: 12px;
}
</style>
