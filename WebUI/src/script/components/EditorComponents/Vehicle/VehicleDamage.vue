<template>
	<div v-if="!source.attackers" class="muted">{{ problem || 'Reading the weapons of the level...' }}</div>
	<div v-else>
		<div class="line">
			<div class="grow"><span class="explained" :title="hitsHint">Hits until it</span></div>
			<div class="button" :class="{ on: shown.until === 'burns' }" @click="shown.until = 'burns'">Burns</div>
			<div class="button gap" :class="{ on: shown.until === 'wreck' }" @click="shown.until = 'wreck'">
				Is a wreck
			</div>
		</div>
		<div class="line muted">
			<div class="round" />
			<div class="cells">
				<div v-for="side in sides" :key="side" class="cell">{{ sided ? columns[side] : 'Hits' }}</div>
			</div>
		</div>
		<div
			v-for="row in rows"
			:key="row.id"
			class="line weapon"
			:class="{ on: row.isChosen }"
			:title="row.title"
			@click="shown.attacker = row.id"
		>
			<div class="round">{{ row.name }}</div>
			<div class="cells">
				<div v-for="cell in row.cells" :key="cell.side" class="cell" @click="shown.side = cell.side">
					<div class="step" :class="{ none: !cell.fewer }" @click="apply(cell.fewer)">-</div>
					<div class="count" :class="{ own: cell.changed }" :title="cell.title">{{ cell.count }}</div>
					<div class="step" :class="{ none: !cell.more }" @click="apply(cell.more)">+</div>
				</div>
			</div>
		</div>
		<div v-if="others.length" class="line link" @click="showAll = !showAll">
			{{ showAll ? 'Fewer weapons' : plural(others.length, 'weapon') + ' that need more hits' }}
		</div>
		<div class="muted small">
			If you change the hits{{ sided ? ' from the front' : '' }}, the health changes too.
		</div>
		<template v-if="harmless.length">
			<div class="line link" @click="showHarmless = !showHarmless">
				{{ plural(harmless.length, 'weapon') + ' without damage to it' }}
			</div>
			<div v-if="showHarmless" class="muted small">{{ nameList(harmless) }}.</div>
		</template>

		<SettingRow
			label="Health"
			:value="health"
			:was="stockHealth"
			:changed="health !== stockHealth"
			:step="10"
			:min="1"
			:max="100000"
			slider
			hint="It still burns below the same percentage."
			@commit="save('Health', healthEdits(vehicle, $event))"
			@restore="restore('Health', healthEdits(vehicle, health))"
		/>
		<SettingRow
			label="Burns below"
			unit="health"
			:value="burns"
			:was="stockBurns"
			:changed="burns !== stockBurns"
			:step="10"
			:min="0"
			:max="health - 1"
			slider
			:special="{ value: 0, label: 'Never' }"
			hint="Below this it burns and loses health until someone repairs it."
			@commit="save('Burns below', burnsAtEdits(vehicle, $event, health))"
			@restore="restore('Burns below', burnsAtEdits(vehicle, burns, health))"
		/>
		<VehicleSettingList :document="document" :settings="fire" />

		<div class="section">Armor</div>
		<Picker label="Armor" :current="armorName" :value="String(armor)" :options="armorOptions" @input="setArmor" />
		<SettingRow
			label="Sides count"
			kind="bool"
			:value="sided"
			:was="stockSided"
			:changed="sided !== stockSided"
			hint="Hits do different damage from the front, side and back, like on a tank."
			@commit="save('Sides count', sidesCountEdits(owner, $event))"
			@restore="restore('Sides count', sidesCountEdits(owner, sided))"
		/>
		<template v-if="sided">
			<SettingRow
				v-for="item in factors"
				:key="item.side"
				:label="item.label"
				unit="x"
				:value="item.value"
				:was="item.stock"
				:changed="item.value !== item.stock"
				:step="0.05"
				:min="0"
				:max="20"
				hint="Multiplies the damage of a straight hit. Explosions do the same damage from all sides."
				@commit="save(item.label, sideEdits(owner, item.side, $event))"
				@restore="restore(item.label, sideEdits(owner, item.side, 1))"
			/>
		</template>

		<VehicleSettingRow :document="document" :setting="strength" />

		<div class="section">Repairs itself</div>
		<VehicleSettingList :document="document" :settings="repair" />

		<div class="section">Other damage</div>
		<VehicleSettingList :document="document" :settings="accidents" />
		<div class="muted small">{{ crashText }}</div>

		<Picker
			label="As tough as"
			current="Choose a vehicle..."
			:options="vehicleOptions"
			note="Copies health, armor, fire and repair from another vehicle."
			@input="takeFrom"
		/>
		<VehicleDangers :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SettingRow from '@/script/components/EditorComponents/Gameplay/SettingRow.vue';
import Picker from '@/script/components/EditorComponents/Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '@/script/components/EditorComponents/Weapon/WeaponAmmunitionPicker.vue';
import { gameplay, recordKey } from '@/script/modules/Gameplay';
import { guidOf, targetOf } from '@/script/modules/GameplayRecords';
import { errorText, nameList, plural } from '@/script/modules/Utils';
import { editVehicle, restoreVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState, VehicleEdit } from '@/script/modules/VehicleDocumentState';
import { fieldSetting } from '@/script/modules/VehicleFields';
import {
	armorOf,
	armors,
	attackerNames,
	burnsAt,
	burnsAtEdits,
	chosenGroup,
	crashDamage,
	damageSource,
	harmfulGroups,
	hasSides,
	healthEdits,
	healthOf,
	hitEdits,
	hits,
	readDamageSource,
	shownHit,
	sideEdits,
	sideFactor,
	sidesCountEdits,
	toughnessEdits,
	valuesOf
} from './VehicleDamage';
import type { Attacker, Side } from './VehicleDamage';
import VehicleDangers from './VehicleDangers.vue';
import VehicleSettingList from './VehicleSettingList.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

// More than this many hits are of no use to a player, so these weapons are listed on demand.
const usefulHits = 20;

// How much the vehicle takes. The table is calculated from the settings below it, and + and - change these.
@Component({ components: { Picker, SettingRow, VehicleDangers, VehicleSettingList, VehicleSettingRow } })
export default class VehicleDamage extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	source = damageSource;
	shown = shownHit;
	columns: Record<Side, string> = { front: 'Front', side: 'Side', back: 'Back', top: 'Top' };
	plural = plural;
	nameList = nameList;
	healthEdits = healthEdits;
	burnsAtEdits = burnsAtEdits;
	sideEdits = sideEdits;
	sidesCountEdits = sidesCountEdits;
	showAll = false;
	showHarmless = false;
	problem = '';
	timer = 0;

	created() {
		this.read();
	}

	beforeDestroy() {
		window.clearTimeout(this.timer);
	}

	read() {
		readDamageSource().catch((error) => (this.problem = errorText(error)));
	}

	get changes() {
		return gameplay.changes;
	}

	// The change can be the round of a weapon or another vehicle. Many changes after each other make one read.
	@Watch('changes')
	changesArrived() {
		window.clearTimeout(this.timer);
		this.timer = window.setTimeout(this.read, 500);
	}

	get vehicle() {
		return this.document.model!;
	}

	get owner() {
		return this.vehicle.data;
	}

	get values() {
		return valuesOf(this.owner);
	}

	get stock() {
		return valuesOf(this.owner, 'stock');
	}

	get health() {
		return healthOf(this.values);
	}

	get stockHealth() {
		return healthOf(this.stock);
	}

	get burns() {
		return burnsAt(this.values);
	}

	get stockBurns() {
		return burnsAt(this.stock);
	}

	get sided() {
		return hasSides(this.values);
	}

	get stockSided() {
		return hasSides(this.stock);
	}

	get hitsHint() {
		return (
			'For straight hits up close. Rockets include their explosion.' +
			(this.sided
				? ' If you change the hits from the front, the other sides change too. A hit on a turret counts like one from the top.'
				: '')
		);
	}

	get sides(): Side[] {
		return this.sided ? ['front', 'side', 'back', 'top'] : ['front'];
	}

	get factors() {
		return (['front', 'side', 'back'] as const).map((side) => ({
			side,
			label: { front: 'From the front', side: 'From the side', back: 'From the back' }[side],
			value: sideFactor(this.values, side),
			stock: sideFactor(this.stock, side)
		}));
	}

	hitsOf(attacker: Attacker, side: Side, values = this.values) {
		return hits(attacker, this.owner, side, this.shown.until, values);
	}

	get groups() {
		return harmfulGroups(this.owner, this.values);
	}

	get others() {
		return this.groups.filter(([attacker]) => this.hitsOf(attacker, 'front') > usefulHits);
	}

	get harmless() {
		const harmful = new Set(this.groups.flat());
		return attackerNames(this.source.attackers!.filter((attacker) => !harmful.has(attacker)));
	}

	get chosen() {
		return chosenGroup(this.owner, this.groups)[0];
	}

	get rows() {
		return this.groups
			.filter(([attacker]) => this.showAll || this.hitsOf(attacker, 'front') <= usefulHits)
			.map((attackers) => {
				const names = attackerNames(attackers);
				return {
					id: attackers[0].id,
					isChosen: attackers[0] === this.chosen,
					name: names[0] + (names.length > 1 ? ' +' + (names.length - 1) : ''),
					title: nameList(names),
					cells: this.sides.map((side) => this.cell(attackers[0], side))
				};
			});
	}

	cell(attacker: Attacker, side: Side) {
		const count = this.hitsOf(attacker, side);
		const before = this.hitsOf(attacker, side, this.stock);
		const change = (by: number) =>
			side === 'top' ? null : hitEdits(attacker, this.vehicle, side, this.shown.until, count + by);
		return {
			side,
			count,
			changed: count !== before,
			title: count === before ? '' : 'Was ' + before,
			fewer: change(-1),
			more: change(1)
		};
	}

	get armor() {
		return armorOf(this.values);
	}

	get armorOptions(): PickerOption[] {
		return armors().map(({ armor, label, like }) => ({
			key: String(armor),
			label,
			detail: like[0],
			title: nameList(like)
		}));
	}

	get armorName() {
		return this.armorOptions.find(({ key }) => key === String(this.armor))?.label || 'Its own';
	}

	setArmor(key: string) {
		const { material } = armors().find(({ armor }) => String(armor) === key)!;
		this.save('Armor', [{ owner: this.owner, field: 'MaterialPair', value: material }]);
	}

	get vehicleOptions(): PickerOption[] {
		const own = guidOf(this.owner);
		return this.source.vehicles
			.filter(({ data }) => data.instance !== own)
			.map((vehicle) => ({
				key: recordKey(vehicle),
				label: vehicle.name,
				detail: vehicle.values['FrontHealthZone.MaxHealth'] + ' health'
			}));
	}

	takeFrom(key: string) {
		const vehicle = this.source.vehicles.find((item) => recordKey(item) === key)!;
		this.save('As tough as ' + vehicle.name, toughnessEdits(this.vehicle, vehicle));
	}

	get strength() {
		return fieldSetting({
			label: 'Armor strength',
			owner: this.owner,
			field: 'ArmorMultiplier',
			unit: 'x',
			step: 0.1,
			min: 0.01,
			max: 99999,
			hint: 'All damage is divided by this number.'
		});
	}

	get fire() {
		return [
			{
				label: 'Fire costs',
				hint: this.sided
					? 'On a slope, this is also multiplied by the value of the side that faces the middle of the map.'
					: undefined,
				owner: this.owner,
				field: 'DecayRate',
				unit: 'health/s',
				step: 0.5,
				min: 0,
				max: 10000
			},
			{
				label: 'Fire starts after',
				owner: this.owner,
				field: 'DecayDelay',
				unit: 's',
				step: 0.5,
				min: 0,
				max: 600
			}
		].map(fieldSetting);
	}

	get repair() {
		return [
			{
				label: 'Starts after',
				owner: this.owner,
				field: 'RegenerationDelay',
				unit: 's',
				step: 1,
				min: 0,
				max: 600,
				hint: "Seconds without a hit. It doesn't repair itself while it burns."
			},
			{
				label: 'Health each second',
				owner: this.owner,
				field: 'RegenerationRate',
				step: 1,
				min: 0,
				max: 10000,
				special: { value: 0, label: 'Never' }
			}
		].map(fieldSetting);
	}

	get accidents() {
		const never = { value: 0, label: 'Nothing' };
		return [
			{
				label: 'Upside down costs',
				owner: this.owner,
				field: 'UpsideDownDamage',
				unit: 'health/s',
				step: 10,
				min: 0,
				max: 10000,
				special: never
			},
			{
				label: 'Under water costs',
				owner: this.owner,
				field: 'WaterDamage',
				unit: 'health/s',
				step: 10,
				min: 0,
				max: 10000,
				special: never,
				hint: 'Starts when the middle of the vehicle is under water.'
			},
			{
				label: 'Hard crash above',
				owner: this.owner,
				field: 'VelocityDamageThreshold',
				unit: 'km/h',
				step: 5,
				min: 0,
				max: 1000
			},
			{
				label: 'Hard crash damage',
				owner: this.owner,
				field: 'VelocityDamageMagnifier',
				unit: 'x',
				step: 0.5,
				min: 0,
				max: 1000,
				hint: 'Multiplies the damage of a slower crash.'
			}
		].map(fieldSetting);
	}

	get crashText() {
		const costs = [50, 100, 200].map((speed) => `${Math.round(crashDamage(this.values, speed))} at ${speed} km/h`);
		return `A straight crash into the ground or a wall costs about ${costs.join(', ')} for each part that hits it.`;
	}

	save(name: string, edits: VehicleEdit[]) {
		editVehicle(this.document, edits, name);
	}

	apply(edits: VehicleEdit[]) {
		this.save('Hits', edits);
	}

	restore(name: string, edits: VehicleEdit[]) {
		restoreVehicle(
			this.document,
			edits.map(({ owner, field }) => targetOf(owner, field)),
			name
		);
	}
}
</script>
<style lang="scss" scoped>
@use '../controls';
@use '../rows' as *;

@include line;
@include link;
@include link-hover;

.gap {
	margin-left: 6px;
}
.small {
	margin: 4px 0;
	line-height: 17px;
}
.section {
	margin: 10px 0 2px;
	font-weight: 700;
}
.weapon {
	flex-wrap: wrap;
	padding-left: 6px;
	border-radius: 3px;
	cursor: pointer;
}
.weapon:hover {
	background-color: #30353b;
}
.weapon.on {
	background-color: #2f4b63;
}
.round {
	flex: 1 1 90px;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.cells {
	flex: 0 0 auto;
	display: flex;
}
.cell {
	width: 54px;
	margin-left: 12px;
	display: flex;
	align-items: center;
	justify-content: center;
}
.step {
	flex: 0 0 16px;
	height: 18px;
	background-color: #1e2125;
	border-radius: 3px;
	line-height: 17px;
	text-align: center;
	cursor: pointer;
}
.step.none {
	visibility: hidden;
}
.step:hover {
	color: #fff;
	background-color: #2566a8;
}
.count {
	flex: 0 0 22px;
	text-align: center;
}
.count.own {
	color: #65b5ed;
}
</style>
