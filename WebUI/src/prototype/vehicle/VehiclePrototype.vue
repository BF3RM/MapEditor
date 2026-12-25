<template>
	<div class="document">
		<div v-if="!vehicle" class="start">
			<div class="column">
				<div class="head">On {{ levelName }}</div>
				<div class="muted small">Click a vehicle in the level, or choose one here.</div>
				<div v-for="place in prototype.places" :key="place.id" class="item" @click="open(place)">
					<img v-if="place.vehicle" :src="pictureOf(place.vehicle)" />
					<span class="cut">{{ place.name }}</span>
					<span class="grow muted cut right">{{ nameOf(place.vehicle) }}</span>
				</div>
			</div>
			<div class="column">
				<div class="head">Your vehicles</div>
				<div v-for="item in own" :key="item.id" class="item" @click="openVehicle(item.id)">
					<img :src="pictureOf(item.id)" />
					<span class="cut">{{ item.name }}</span>
					<span class="grow muted cut right">{{
						item.stock ? 'Stock, changed' : 'From ' + sourceOf(item).name
					}}</span>
				</div>
				<div v-if="!own.length" class="muted small">None yet.</div>
				<div class="line">
					<div class="button primary" @click="prototype.creating = true">New vehicle</div>
				</div>
			</div>
		</div>
		<template v-else>
			<div class="toolbar">
				<div class="button" title="All vehicles" @click="closeVehicle">All</div>
				<strong class="name cut" :title="vehicle.name">{{ vehicle.name }}</strong>
				<template v-if="vehicle.stock">
					<SelectMenu
						class="reach"
						value="stock"
						:options="reaches"
						title="What a change is for"
						@input="narrow"
					/>
					<div class="button near" title="Make an own vehicle from this one" @click="duplicate">
						Duplicate
					</div>
				</template>
				<span v-else class="muted cut">from {{ source.name }}</span>
				<div class="grow"></div>
				<div
					v-for="item in views"
					:key="item.value"
					class="button near"
					:class="{ on: prototype.view === item.value }"
					@click="prototype.view = item.value"
				>
					{{ item.label }}
				</div>
				<div class="button gap" :class="{ off: !prototype.undo.length }" :title="undoTitle" @click="undo">
					Undo
				</div>
				<div class="button gap" title="Save and Build Playable Mod" @click="prototype.building = true">
					Build
				</div>
				<div class="button primary near" title="Alt+P" @click="play">Play</div>
			</div>
			<div v-if="prototype.arrival" class="arrival">
				<div class="grow">
					<strong>{{ prototype.arrival.file }}</strong> {{ arrivalText }}
				</div>
				<div v-if="unused.length" class="button" @click="openAttention('model')">Choose a use</div>
				<div v-else-if="attention('seats')" class="button" @click="openAttention('seats')">
					Look at the seats
				</div>
				<div class="button" @click="undo">Undo</div>
				<div class="button" @click="prototype.arrival = null">Close</div>
			</div>
			<div class="body">
				<div class="parts">
					<div
						v-for="row in rows"
						:key="row.id"
						class="part"
						:class="{ on: row.on, top: row.part === 'vehicle', seat: row.number }"
						@click="row.open"
					>
						<span v-if="row.number" class="number">{{ row.number }}</span>
						<span v-else class="dot" :class="{ on: row.changed }"></span>
						<span class="part-name cut">{{ row.name }}</span>
						<span
							v-if="row.attention"
							class="attention"
							:title="row.attention"
							@click.stop="row.openAttention"
							>!</span
						>
						<span v-if="row.needs" class="needs" :title="'Only with the upgrade ' + row.needs"
							>with upgrade</span
						>
						<span class="part-value">{{ row.value }}</span>
					</div>
					<div v-if="count >= 200" class="count muted" title="The game allows no more in one vehicle">
						{{ count }} of {{ partLimit }} parts
					</div>
				</div>
				<div class="middle">
					<div class="viewport vehicle-viewport"><VehicleStage /></div>
					<div v-if="lower" class="lower">
						<TestDrive v-if="lower === 'drive'" :key="vehicle.id" />
						<HitSteps v-else />
					</div>
				</div>
			</div>
		</template>
		<CreateVehicle v-if="prototype.creating" />
		<BuildDialog v-if="prototype.building && vehicle" />
		<DriveView v-if="prototype.play && vehicle" />
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import BuildDialog from './BuildDialog.vue';
import CreateVehicle from './CreateVehicle.vue';
import DriveView from './DriveView.vue';
import HitSteps from './HitSteps.vue';
import TestDrive from './TestDrive.vue';
import VehicleStage from './VehicleStage.vue';
import { vehiclePicture } from './assembly';
import { levelName, partLimit, partNames, sources } from './data';
import type { Part, SpawnPlace } from './data';
import {
	attention,
	closeVehicle,
	createVehicle,
	fitQuestion,
	isChanged,
	narrow,
	openAttention,
	openPart,
	openSeat,
	openVehicle,
	partChanged,
	partCount,
	places,
	prototype,
	redo,
	rowSummary,
	seatSummary,
	shownParts,
	sourceOf,
	startPlay,
	stockVehicle,
	undo,
	unusedModels
} from './state';

interface ListRow {
	id: string;
	part: Part;
	number?: number;
	name: string;
	value: string;
	on: boolean;
	changed?: boolean;
	needs?: string;
	attention: string;
	open: () => void;
	openAttention: () => void;
}

// A clickable prototype of the vehicle editor with sample data. It runs in the browser build only.
@Component({ components: { BuildDialog, CreateVehicle, DriveView, HitSteps, SelectMenu, TestDrive, VehicleStage } })
export default class VehiclePrototype extends Vue {
	prototype = prototype;
	levelName = levelName;
	partLimit = partLimit;
	views = [
		{ value: 'outside', label: 'Outside' },
		{ value: 'seat', label: 'Seat' },
		{ value: 'behind', label: 'Behind' }
	];
	openVehicle = openVehicle;
	closeVehicle = closeVehicle;
	sourceOf = sourceOf;
	narrow = narrow;
	undo = undo;
	attention = attention;
	openAttention = openAttention;

	get vehicle() {
		return prototype.vehicle;
	}

	get source() {
		return sourceOf();
	}

	get own() {
		return Object.values(prototype.vehicles).filter((item) => !item.stock || isChanged(item));
	}

	get rows(): ListRow[] {
		const { seats, name } = this.vehicle!;
		const seatRows = seats.map((seat, i) => ({
			id: 'seat ' + seat.id,
			part: 'seats' as Part,
			number: i + 1,
			name: seat.name,
			value: seatSummary(seat),
			on: prototype.seat === seat.id,
			needs: seat.needs,
			attention: seat.unchecked ? fitQuestion : '',
			open: () => openSeat(seat.id),
			openAttention: () => openSeat(seat.id)
		}));
		const partRow = (part: Part) => ({
			id: part,
			part,
			name: part === 'vehicle' ? name : partNames[part],
			value: rowSummary(part),
			on: prototype.part === part && !prototype.seat,
			changed: part !== 'vehicle' && partChanged(part),
			attention: attention(part),
			open: () => openPart(part),
			openAttention: () => openAttention(part)
		});
		return shownParts().flatMap((part): ListRow[] =>
			part === 'seats' ? [partRow(part), ...seatRows] : [partRow(part)]
		);
	}

	get reaches() {
		const options = [{ value: 'stock', label: 'Changes the stock vehicle' }];
		const here = places();
		if (here.length) options.push({ value: 'level', label: 'Change it only on ' + levelName });
		const place = here.find((item) => item.id === prototype.place);
		if (place && here.length > 1) options.push({ value: 'place', label: 'Change only this one, ' + place.name });
		return options;
	}

	get count() {
		return partCount();
	}

	get undoTitle() {
		const last = prototype.undo[prototype.undo.length - 1];
		return (last ? last.label + ', ' : '') + 'Ctrl+Z';
	}

	get unused() {
		return unusedModels().filter((item) => prototype.arrival!.added.includes(item.id));
	}

	get arrivalText() {
		const { again, placed } = prototype.arrival!;
		let text = again ? 'was updated.' : 'arrived from Blender.';
		if (placed.length) text += ' In use: ' + placed.join(', ') + '.';
		if (this.unused.length) text += ' Not used yet: ' + this.unused.map((item) => item.name).join(', ') + '.';
		return text;
	}

	get lower() {
		if (sourceOf().move === 'fixed' && prototype.part !== 'damage') return '';
		if (prototype.part === 'vehicle' || prototype.part === 'handling') return 'drive';
		return prototype.part === 'damage' ? 'hits' : '';
	}

	mounted() {
		window.addEventListener('keydown', this.key, true);
	}

	beforeDestroy() {
		window.removeEventListener('keydown', this.key, true);
	}

	nameOf(id: string) {
		return prototype.vehicles[id]?.name || sources.find((item) => item.id === id)?.name || 'Empty';
	}

	pictureOf(id: string) {
		return vehiclePicture(prototype.vehicles[id] || stockVehicle(sources.find((item) => item.id === id)));
	}

	open(place: SpawnPlace) {
		if (place.vehicle) openVehicle(place.vehicle, place.id);
	}

	duplicate() {
		createVehicle(this.vehicle!.name + ' copy', this.vehicle!.id);
	}

	key(event: KeyboardEvent) {
		if (!prototype.vehicle || prototype.play === 'game') return;
		const typing = event.target instanceof HTMLInputElement;
		const back = event.ctrlKey && event.code === 'KeyZ' && !event.shiftKey;
		const again = event.ctrlKey && (event.code === 'KeyY' || (event.code === 'KeyZ' && event.shiftKey));
		if (event.altKey && event.code === 'KeyP' && !prototype.play) this.play();
		else if (back && !typing) undo();
		else if (again && !typing) redo();
		else return;
		event.preventDefault();
		event.stopImmediatePropagation();
	}

	play() {
		startPlay();
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.document {
	position: relative;
	display: flex;
	flex-direction: column;
	width: 100%;
	height: 100%;
	background-color: #292d32;
	color: #d4d8dd;
	font-size: 13px;
	user-select: none;
}
.start {
	display: flex;
	flex-wrap: wrap;
	justify-content: center;
	height: 100%;
	padding-top: 40px;
	box-sizing: border-box;
	overflow-y: auto;
}
.column {
	width: 380px;
	margin: 0 20px 20px;
}
.column .head {
	font-size: 15px;
	font-weight: 700;
	color: #f2f6fb;
	margin-bottom: 6px;
}
.column .line {
	margin-top: 8px;
}
.item img {
	flex: 0 0 60px;
	height: 40px;
	margin-right: 10px;
}
.right {
	margin-left: 10px;
	text-align: right;
}
.toolbar {
	flex: 0 0 36px;
	display: flex;
	align-items: center;
	padding: 0 8px;
	border-bottom: 1px solid #15181b;
}
.name {
	flex: 0 1 auto;
	min-width: 60px;
	margin: 0 8px;
	font-size: 14px;
	color: #f2f6fb;
}
.reach {
	flex: 0 1 200px;
	min-width: 60px;
	color: #f2b354;
}
.near {
	margin-left: 4px;
}
.gap {
	margin-left: 12px;
}
.arrival {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	padding: 5px 8px;
	border-bottom: 1px solid #15181b;
	background-color: #22303c;
	line-height: 17px;
}
.arrival .button {
	margin-left: 6px;
}
.body {
	flex: 1 1 auto;
	display: flex;
	min-height: 0;
}
.parts {
	flex: 0 1 250px;
	min-width: 160px;
	padding: 4px 0;
	border-right: 1px solid #15181b;
	overflow-y: auto;
}
.part {
	display: flex;
	align-items: center;
	height: 28px;
	padding: 0 10px 0 6px;
	cursor: pointer;
}
.part:hover {
	background-color: #30353b;
}
.part.on {
	background-color: #2f4b63;
}
.part.top {
	margin-bottom: 4px;
	font-weight: 700;
	color: #f2f6fb;
}
.part.seat {
	height: 24px;
	padding-left: 22px;
}
.number {
	flex: 0 0 16px;
	color: #65b5ed;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 8px;
	border-radius: 3px;
}
.dot.on {
	background-color: #65b5ed;
}
.part-name {
	flex: 0 1 auto;
}
.needs {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #8d96a0;
	font-size: 11px;
}
.part-value {
	flex: 1 1 0;
	min-width: 0;
	margin-left: 10px;
	color: #8d96a0;
	text-align: right;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.count {
	margin: 10px 10px 0 20px;
	font-size: 12px;
}
.middle {
	flex: 1 1 0;
	display: flex;
	flex-direction: column;
	min-width: 0;
}
.viewport {
	position: relative;
	flex: 1 1 auto;
	min-height: 0;
}
.lower {
	flex: 0 0 172px;
	min-height: 0;
	overflow: hidden;
	border-top: 1px solid #15181b;
}
</style>
