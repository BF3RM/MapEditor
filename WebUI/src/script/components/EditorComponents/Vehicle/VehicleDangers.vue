<template>
	<div>
		<template v-if="effects.length">
			<div class="section">Smoke and fire</div>
			<div class="muted small">
				The light smoke starts below 85 percent of the health and the heavy fire below 25 percent. This is the
				same for every vehicle. The fire starts at "Burns below".
			</div>
			<VehicleSettingRow
				v-for="setting in effects"
				:key="setting.label"
				:document="document"
				:setting="setting"
			/>
		</template>
		<template v-if="parts">
			<div class="section">Parts that break off</div>
			<VehicleSettingRow :document="document" :setting="parts" />
		</template>
		<div class="section">Missiles and mines</div>
		<VehicleSettingRow v-for="setting in dangers" :key="setting.label" :document="document" :setting="setting" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { fieldState, noRecord } from '@/script/modules/Gameplay';
import { targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import type { Setting } from '@/script/modules/Settings';
import { asList } from '@/script/modules/VEXT';
import type { VehicleDocumentState, VehicleEdit } from '@/script/modules/VehicleDocumentState';
import { fieldSetting } from '@/script/modules/VehicleFields';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import { canFly, recordsOf } from '@/script/modules/VehicleModel';
import { damageSource } from './VehicleDamage';
import type { FireStage, ToughVehicle } from './VehicleDamage';
import VehicleSettingRow from './VehicleSettingRow.vue';

const stages: Record<FireStage, string> = { smoke: 'Light smoke', fire: 'Fire', heavyFire: 'Heavy fire' };

// Missiles compare the signature of a vehicle with a number of their own. These are the numbers of the game's vehicles.
const seen = 10;
const hidden = -1;

// The part of the model of a state that shows nothing.
const noPart = 0xffffffff;
// The game gives this much more to the parts that never break.
const unbreakable = 1000;

const instanceOf = (value: unknown) => (value as RefValue | null)?.instance;

// What a low health shows, and what missiles and mines make of the vehicle.
@Component({ components: { VehicleSettingRow } })
export default class VehicleDangers extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	get owner() {
		return this.document.model!.data;
	}

	state(field: string, owner: Owner = this.owner) {
		return fieldState(targetOf(owner, field), valueAt(owner.instance, field));
	}

	effectsOf(vehicle: ToughVehicle, stage: FireStage) {
		return asList<ToughVehicle['effects'][FireStage][number]>(vehicle.effects[stage]);
	}

	// Every effect of the loaded vehicles, named after the first vehicle that has it.
	get choices() {
		const choices = new Map<string, { effect: RefValue; label: string }>();
		for (const stage of Object.keys(stages) as FireStage[]) {
			for (const vehicle of damageSource.vehicles) {
				for (const { effect } of this.effectsOf(vehicle, stage)) {
					if (choices.has(effect.instance)) continue;
					choices.set(effect.instance, { effect, label: `${stages[stage]}, ${vehicle.name}` });
				}
			}
		}
		return Array.from(choices.values());
	}

	get effects(): VehicleSetting[] {
		const { instance } = targetOf(this.owner, '');
		const vehicle = damageSource.vehicles.find(({ data }) => data.instance === instance);
		if (!vehicle) return [];
		return (Object.keys(stages) as FireStage[]).flatMap((stage) => {
			const targets = this.effectsOf(vehicle, stage).map(({ target }) => target.instance);
			const owners = this.document
				.model!.records.map(({ owner }) => owner)
				.filter((owner) => targets.includes(targetOf(owner, '').instance));
			return owners.length ? [this.effectSetting(stages[stage], owners)] : [];
		});
	}

	// Some vehicles start two effects at once. Another choice stands for both.
	effectSetting(label: string, owners: Owner[]): VehicleSetting {
		const { value, stock } = this.state('Effect', owners[0]);
		const indexOf = (effect: unknown) =>
			this.choices.findIndex((choice) => choice.effect.instance === instanceOf(effect));
		const original = indexOf(stock);
		return {
			label,
			options: [
				{ value: original, label: 'Original' },
				{ value: -1, label: 'None' },
				...this.choices
					.map(({ label }, i) => ({ value: i, label }))
					.filter((option) => option.value !== original)
			],
			value: indexOf(value),
			stock: original,
			targets: owners.map((owner) => targetOf(owner, 'Effect')),
			edits: (next) =>
				owners.map((owner, i) => ({
					owner,
					field: 'Effect',
					value: next < 0 || i ? noRecord : this.choices[next].effect
				}))
		};
	}

	// The doors, windows and panels. Each has a state for whole and one or more for broken, which start at a lower health
	// of the part.
	get parts(): VehicleSetting | null {
		const { records } = this.document.model!;
		const states = recordsOf(records, 'PartComponentData')
			.map((part) => records.filter(({ parent, field }) => parent === part && field.startsWith('HealthStates[')))
			.filter(([whole, broken]) => broken && valueAt(whole.owner.instance, 'PartIndex') !== noPart)
			.flatMap((all) => all.map(({ owner }) => owner));
		if (!states.length) return null;
		const { value, stock } = this.state('Health', states[0]);
		return {
			label: 'They withstand',
			unit: 'x normal',
			step: 0.1,
			min: 0.1,
			max: unbreakable,
			special: { value: unbreakable, label: 'Everything' },
			hint: 'The doors, windows and panels.',
			value: Number(value) / Number(stock),
			stock: 1,
			targets: states.map((state) => targetOf(state, 'Health')),
			edits: (next) =>
				states.map((state) => ({
					owner: state,
					field: 'Health',
					value: Number(this.state('Health', state).stock) * next
				}))
		};
	}

	get dangers(): VehicleSetting[] {
		const { kind } = this.document.model!;
		const isLockable = fieldSetting({
			label: 'Missiles can lock on',
			kind: 'bool',
			owner: this.owner,
			field: 'IsLockable',
			hint: 'All vehicles where this is on can also be marked with a laser.'
		});
		const settings = [isLockable];
		if (isLockable.value) {
			settings.push(
				this.lockSetting('VehicleLockableInfo.HeatSignature', 0.5, {
					label: 'Heat-seeking missiles',
					hint: 'The missiles against aircraft, such as the Stinger.'
				}),
				this.lockSetting('VehicleLockableInfo.RadarSignature', 8, {
					label: 'Radar missiles',
					hint: 'The missiles against ground vehicles, such as the Javelin.'
				}),
				fieldSetting({
					label: 'A lock takes',
					unit: 'x normal',
					step: 0.1,
					min: 0.1,
					max: 20,
					owner: this.owner,
					field: 'LockingTimeMultiplier'
				})
			);
			if (canFly(kind)) settings.push(this.hideSetting());
		}
		if (kind === 'wheels' || kind === 'tracks') settings.push(this.mineSetting());
		return settings;
	}

	// A signature as yes or no. Missiles lock on when it is above the limit.
	lockSetting(field: string, limit: number, setting: Setting): VehicleSetting {
		const { value, stock } = this.state(field);
		const isSeen = (signature: unknown) => Number(signature) > limit;
		return {
			...setting,
			kind: 'bool',
			value: isSeen(value),
			stock: isSeen(stock),
			targets: [targetOf(this.owner, field)],
			edits: (next) => [{ owner: this.owner, field, value: next ? seen : hidden }]
		};
	}

	hideSetting(): VehicleSetting {
		const height = this.state('VehicleLockableInfo.LowAltitudeHeight');
		const isUsed = this.state('UseLowAltitudeHeatSignature');
		const fields = {
			UseLowAltitudeHeatSignature: (next: number) => next > 0,
			'VehicleLockableInfo.LowAltitudeHeight': (next: number) => next,
			// The missiles of soldiers still see this much.
			'VehicleLockableInfo.LowAltitudeHeatSignature': () => 1,
			// Counted from the zero of the map. Above it the vehicle never hides.
			HighAltitudeLockHeight: () => 9999
		};
		return {
			label: 'Hides below',
			unit: 'm',
			step: 5,
			min: 0,
			max: 1000,
			special: { value: 0, label: 'Never' },
			hint: 'Lower than this only the heat-seeking missiles of soldiers lock on, and not those of vehicles.',
			value: isUsed.value ? height.value : 0,
			stock: isUsed.stock ? height.stock : 0,
			targets: Object.keys(fields).map((field) => targetOf(this.owner, field)),
			edits: (next) =>
				Object.entries(fields).map(
					([field, valueFor]): VehicleEdit => ({ owner: this.owner, field, value: valueFor(next) })
				)
		};
	}

	mineSetting(): VehicleSetting {
		const field = 'MinSpeedForMineActivation';
		const { value, stock } = this.state(field);
		return {
			label: 'Mines go off above',
			unit: 'km/h',
			step: 5,
			min: 0,
			max: 360,
			special: { value: 360, label: 'Never' },
			hint: 'A vehicle that drives slower goes over the mines of the enemy.',
			value: Number(value) * 3.6,
			stock: Number(stock) * 3.6,
			targets: [targetOf(this.owner, field)],
			edits: (next) => [{ owner: this.owner, field, value: next / 3.6 }]
		};
	}
}
</script>
<style lang="scss" scoped>
@use '../controls';

.small {
	margin: 4px 0;
	line-height: 17px;
}
.section {
	margin: 10px 0 2px;
	font-weight: 700;
}
</style>
