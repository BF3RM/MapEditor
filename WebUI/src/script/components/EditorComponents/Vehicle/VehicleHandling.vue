<template>
	<div>
		<div v-if="error" class="note">Could not measure this vehicle: {{ error }}</div>
		<div v-else-if="!state" class="muted small">Reading how it drives ...</div>
		<template v-else>
			<SettingRow
				v-if="state.hovers"
				v-bind="hovers"
				:value="state.hovers.value"
				:was="state.hovers.stock"
				:changed="state.hovers.value !== state.hovers.stock"
				@commit="setHovering(document.asset.row, $event)"
				@restore="setHovering(document.asset.row, state.hovers.stock)"
			/>
			<VehicleHandlingRow v-for="item in shown" :key="item.id" :document="document" :item="item" />
			<SettingRow
				v-if="state.swims"
				label="Swims"
				kind="bool"
				hint="Floats and drives on water."
				:value="state.swims.value"
				:was="state.swims.stock"
				:changed="state.swims.value !== state.swims.stock"
				@commit="setSwimming(document.asset.row, $event)"
				@restore="setSwimming(document.asset.row, state.swims.stock)"
			/>
			<SettingRow
				v-if="state.protection"
				v-bind="protection"
				:value="state.protection.value"
				:was="state.protection.stock"
				:changed="state.protection.value !== state.protection.stock"
				@commit="setProtection(document.asset.row, state.protection.target, $event)"
				@restore="setProtection(document.asset.row, state.protection.target, state.protection.stock)"
			/>
			<div v-if="!shown.length" class="muted small">There are no numbers for this vehicle yet.</div>
			<div v-else-if="!state.isExact" class="note">
				These numbers can be wrong, because the weight, the wheels or the model have changed. A test drive
				measures them.
			</div>
			<Picker
				v-if="state.like.length"
				:label="flies ? 'Flies like the' : 'Drives like the'"
				current="Choose a vehicle"
				:options="likes"
				@input="driveLike"
			/>
			<VehicleWheels v-if="state.wheels.length" :row="document.asset.row" :pairs="state.wheels" />
		</template>
		<VehicleMore :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { loadCatalog, recordKey } from '@/script/modules/Gameplay';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import {
	handling,
	handlingOf,
	handlingSetting,
	setHandling,
	setHovering,
	setProtection,
	setSwimming
} from '@/script/modules/VehicleHandling';
import { canFly } from '@/script/modules/VehicleModel';
import SettingRow from '../Gameplay/SettingRow.vue';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import VehicleHandlingRow from './VehicleHandlingRow.vue';
import VehicleMore from './VehicleMore.vue';
import VehicleWheels from './VehicleWheels.vue';

// How the vehicle moves.
@Component({ components: { Picker, SettingRow, VehicleHandlingRow, VehicleMore, VehicleWheels } })
export default class VehicleHandling extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	// The names that players know, by the path of the vehicle. The game has more vehicles than the level.
	names: Record<string, string> = {};

	setHovering = setHovering;
	setProtection = setProtection;
	setSwimming = setSwimming;
	protection = {
		label: 'Safe after the start',
		unit: 's',
		step: 0.5,
		min: 0,
		max: 60,
		hint: 'It takes no damage for this time after a pilot got in. The same for all jets.'
	};
	hovers = {
		label: 'Hovers',
		kind: 'bool',
		hint: 'Stands still in the air and needs no wheels, rotor or wings. W and S fly, A and D turn, Space rises and Ctrl sinks.'
	};

	get state() {
		return handlingOf(this.document.asset.row);
	}

	get error() {
		return handling.errors[recordKey(this.document.asset.row)] || '';
	}

	get shown() {
		return this.state!.settings.filter((item) => handlingSetting(item));
	}

	get flies() {
		return canFly(this.document.model!.kind);
	}

	get likes(): PickerOption[] {
		return this.state!.like.map(({ name, values }) => ({
			key: name,
			label: this.nameOf(name),
			detail: values.topSpeed ? Math.round(values.topSpeed) + ' km/h' : ''
		}));
	}

	async mounted() {
		const { rows } = await loadCatalog('vehicle');
		this.names = Object.fromEntries(rows.map((row) => [row.path.toLowerCase(), row.name]));
	}

	nameOf(path: string) {
		return this.names[path.toLowerCase()] || path.split('/').pop()!.replace(/_/g, ' ');
	}

	driveLike(path: string) {
		const { values } = this.state!.like.find(({ name }) => name === path)!;
		setHandling(this.document.asset.row, values, 'handling like the ' + this.nameOf(path));
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
