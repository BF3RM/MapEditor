<template>
	<div v-if="!vehicle" class="details muted">Open a vehicle to see its settings.</div>
	<div v-else class="details">
		<div class="head">
			<strong :title="title">{{ title }}</strong>
			<input v-model="search" class="text-input search" placeholder="Search all settings" />
		</div>

		<div v-if="search">
			<div v-for="group in found" :key="group.where">
				<div class="section link" @click="open(group.rows[0])">{{ group.where }}</div>
				<ValueRow v-for="row in group.rows" :key="row.id" :row="row" />
			</div>
			<div v-if="!found.length" class="muted">No setting matches "{{ search }}".</div>
		</div>

		<div v-else>
			<template v-if="part === 'vehicle'">
				<div class="sentence">{{ describe() }}</div>
				<ValueRow v-for="row in tuned" :key="row.id" :row="row" />
				<div class="section">Changed from the {{ source.name }}</div>
				<div v-if="!changeCount" class="muted small">Nothing yet.</div>
				<div v-for="item in structure" :key="item.text" class="item" @click="openPart(item.part)">
					<span class="cut">{{ item.text }}</span>
				</div>
				<div v-for="row in changed" :key="'changed ' + row.id" class="item" @click="open(row)">
					<span class="grow cut">{{ row.where }}: {{ row.field.label }} {{ shown(row) }}</span>
					<span class="link" :title="'Go back to ' + row.target.original" @click.stop="row.target.reset"
						>Restore</span
					>
				</div>
			</template>

			<div v-for="note in notes" :key="note.text" class="note">
				{{ note.text }}
				<div v-if="note.fix" class="line">
					<div class="button" @click="note.fix.apply">{{ note.fix.label }}</div>
				</div>
			</div>

			<VehicleModel v-if="part === 'model'" />
			<VehicleSeats v-else-if="part === 'seats'" />
			<VehicleDamage v-else-if="part === 'damage'" />
			<VehicleUpgrades v-else-if="part === 'upgrades'" />
			<VehicleSounds v-else-if="part === 'sounds'" />
			<VehicleSpawning v-else-if="part === 'spawning'" />

			<template v-if="part !== 'vehicle' && part !== 'seats'">
				<ValueRow v-for="row in basic" :key="row.id" :row="row" />
				<template v-if="part === 'handling'">
					<TakeFrom kind="handling" :label="(flies ? 'Flies' : 'Drives') + ' like the ...'" />
					<VehicleWheels v-if="source.move === 'wheels'" />
				</template>
				<div v-if="advanced.length" class="section link" @click="showAdvanced = !showAdvanced">
					{{ showAdvanced ? 'Fewer settings' : 'More settings' }}
				</div>
				<template v-if="showAdvanced">
					<ValueRow v-for="row in advanced" :key="row.id" :row="row" />
				</template>
			</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import TakeFrom from './TakeFrom.vue';
import ValueRow from './ValueRow.vue';
import VehicleDamage from './VehicleDamage.vue';
import VehicleModel from './VehicleModel.vue';
import VehicleSeats from './VehicleSeats.vue';
import VehicleSounds from './VehicleSounds.vue';
import VehicleSpawning from './VehicleSpawning.vue';
import VehicleUpgrades from './VehicleUpgrades.vue';
import VehicleWheels from './VehicleWheels.vue';
import { partNames } from './data';
import {
	changedRows,
	currentSeat,
	describe,
	notesFor,
	openPart,
	openRow,
	prototype,
	searchRows,
	sourceOf,
	structureChanges,
	vehicleRows
} from './state';
import type { Row } from './state';

@Component({
	components: {
		TakeFrom,
		ValueRow,
		VehicleDamage,
		VehicleModel,
		VehicleSeats,
		VehicleSounds,
		VehicleSpawning,
		VehicleUpgrades,
		VehicleWheels
	}
})
export default class VehiclePrototypeDetails extends Vue {
	describe = describe;
	openPart = openPart;
	search = '';
	showAdvanced = false;

	get vehicle() {
		return prototype.vehicle;
	}

	get source() {
		return sourceOf();
	}

	get flies() {
		return this.source.move === 'helicopter' || this.source.move === 'jet';
	}

	get part() {
		return prototype.part;
	}

	get title() {
		if (this.part === 'vehicle') return this.vehicle!.name;
		return currentSeat()?.name || partNames[this.part];
	}

	get tuned() {
		return vehicleRows().filter((row) => row.field.tune);
	}

	get rows() {
		return vehicleRows(this.part);
	}

	get basic() {
		return this.rows.filter((row) => !row.field.advanced);
	}

	get advanced() {
		return this.rows.filter((row) => row.field.advanced);
	}

	get notes() {
		return this.part === 'vehicle' || this.part === 'seats'
			? []
			: notesFor(this.part).filter((note) => this.part !== 'model' || note.fix);
	}

	get changed() {
		return changedRows();
	}

	get structure() {
		return structureChanges();
	}

	get changeCount() {
		return this.changed.length + this.structure.length;
	}

	get found() {
		const rows = searchRows(this.search);
		const places = rows.map((row) => row.where).filter((where, i, all) => all.indexOf(where) === i);
		return places.map((where) => ({ where, rows: rows.filter((row) => row.where === where) }));
	}

	@Watch('part')
	@Watch('title')
	onPart() {
		this.$el.scrollTop = 0;
		this.search = '';
		this.showAdvanced = false;
	}

	shown({ field, target }: Row) {
		if (field.toggle) return target.value ? 'on' : 'off';
		const option = field.options?.find((item) => item.value === target.value);
		return option?.label || target.value + ' ' + (field.unit || '');
	}

	open(row: Row) {
		openRow(row);
		this.search = '';
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.details {
	height: 100%;
	padding: 8px 10px;
	box-sizing: border-box;
	overflow-y: auto;
	font-size: 13px;
	color: #d4d8dd;
	user-select: none;
}
.head {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
	color: #f2f6fb;
	font-size: 14px;
}
.head strong {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.search {
	flex: 0 0 150px;
	margin-left: 8px;
}
.sentence {
	margin-bottom: 8px;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
	line-height: 18px;
}
</style>
