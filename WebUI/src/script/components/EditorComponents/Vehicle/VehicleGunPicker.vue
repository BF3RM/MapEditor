<template>
	<div>
		<div class="line">
			<div class="button" :class="{ on: isOpen }" @click="toggle">{{ label }}</div>
		</div>
		<div v-if="isOpen" class="offers">
			<Picker
				label="From"
				:current="source ? source.name : '...'"
				:value="source ? rowKey(source) : ''"
				:options="vehicles"
				@input="choose"
			/>
			<div v-if="asksUse" class="line">
				<div class="label">Fires</div>
				<SelectMenu v-model="use" class="grow" :options="uses" />
			</div>
			<div v-if="!guns" class="muted">Reading the guns...</div>
			<div v-else-if="!guns.length" class="muted">This vehicle has no guns.</div>
			<div v-for="gun in guns" :key="gun.key" class="item" @click="take(gun)">
				<span class="cut">{{ gun.name }}</span>
				<span class="muted cut summary">{{ gun.summary }}</span>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { loadCatalog, rowKey } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunName, gunSummary } from '@/script/modules/VehicleGuns';
import { readVehicle } from '@/script/modules/VehicleModel';
import type { VehicleRecord } from '@/script/modules/VehicleModel';
import type { GunUse } from '@/script/modules/VehicleSeatEdits';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';

interface OfferedGun {
	key: string;
	name: string;
	summary: string;
	record: VehicleRecord;
}

// Takes a gun of any vehicle of the level.
@Component({ components: { Picker, SelectMenu } })
export default class VehicleGunPicker extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) label!: string;
	// The seat has another gun, so the author says how the player uses both.
	@Prop({ default: false }) asksUse!: boolean;

	rowKey = rowKey;
	isOpen = false;
	rows: GameplayRow[] = [];
	source: GameplayRow | null = null;
	guns: readonly OfferedGun[] | null = null;
	use: GunUse = 'choice';
	uses = [
		{ value: 'choice', label: 'With the number keys' },
		{ value: 'together', label: 'Together with the first gun' }
	];

	get vehicles(): PickerOption[] | null {
		return this.rows.length ? this.rows.map((row) => ({ key: rowKey(row), label: row.name })) : null;
	}

	async toggle() {
		this.isOpen = !this.isOpen;
		if (!this.isOpen || this.rows.length) return;
		this.read(this.document.asset.row);
		const { rows } = await loadCatalog('vehicle');
		this.rows = rows.sort((a, b) => a.name.localeCompare(b.name));
	}

	choose(key: string) {
		this.read(this.rows.find((row) => rowKey(row) === key)!);
	}

	async read(row: GameplayRow) {
		this.source = row;
		this.guns = null;
		const { asset, model: own } = this.document;
		const model = row === asset.row ? own! : await readVehicle({ row, links: [], placement: '' });
		if (this.source !== row) return;
		const guns = model.seats.flatMap((seat) =>
			seat.guns.map((record) => {
				const name = gunName(model, record.owner);
				return {
					key: guidOf(record.owner),
					name,
					summary: [seat.name, gunSummary(model, record.owner)].filter(Boolean).join(', '),
					record
				};
			})
		);
		this.guns = Object.freeze(guns);
	}

	take(gun: OfferedGun) {
		this.isOpen = false;
		this.$emit('take', gun.record, this.use);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import './details';

@include label;
@include summary;

.offers {
	margin: 4px 0 8px;
	padding: 6px 8px;
	background-color: #22262a;
	border-radius: 3px;
}
</style>
