<template>
	<div v-if="!place">
		<div class="section">Sounds</div>
		<div v-for="(item, i) in places" :key="item.id" class="item" @click="open = i">
			<span class="grow cut">{{ item.label }}</span>
			<span class="muted cut summary">{{ summaryOf(item) }}</span>
		</div>
		<div v-if="!places.length" class="muted small">This vehicle has no engine and no gun.</div>
		<VehicleEffects :document="document" :visible="visible" />
	</div>
	<div v-else>
		<div class="line">
			<div class="link" @click="open = -1">All sounds and effects</div>
		</div>
		<strong class="line">{{ place.label }}</strong>
		<SoundParts
			:key="open"
			:row="document.asset.row"
			:owner="place.owner"
			:field="place.field"
			:options="options"
			:nameOf="nameOf"
			:sharing="sharing"
			:from="place.use === 'engine' ? 'from this engine' : 'from this gun'"
			:names="names"
			:listener="place.listener"
			:shot="shot"
			:shotTitle="place.use === 'horn' ? 'Sound' : 'Firing'"
			:shotLabel="place.use === 'horn' ? 'Horn' : 'Shot'"
			:actions="actions"
		>
			<PassingSound v-if="projectile" :projectile="projectile" @choose="setPassingSound" />
		</SoundParts>
		<VehicleGunEffects
			v-if="place.use === 'gun'"
			:key="'effects ' + open"
			:document="document"
			:gun="place.gun"
			:visible="visible"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { recordKey } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { referenceAt } from '@/script/modules/GameplayRecords';
import { shortList } from '@/script/modules/Utils';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunRecords } from '@/script/modules/VehicleGuns';
import PassingSound from '../Gameplay/PassingSound.vue';
import SoundParts from '../Gameplay/SoundParts.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { plainName, readSoundChoices, sounds, weaponLayers } from '../Weapon/WeaponSounds';
import VehicleEffects from './VehicleEffects.vue';
import VehicleGunEffects from './VehicleGunEffects.vue';
import { engineActions, engineLayers, gunAction, hornLayers, soundPlaces } from './VehicleSounds';
import type { VehicleSoundPlace } from './VehicleSounds';

// A sound of the game, and the names of what has it.
interface Choice {
	name: string;
	users: string[];
}

// The sounds of the engine, the horn and the guns with the effects and lights, or one sound with what it plays.
@Component({ components: { PassingSound, SoundParts, VehicleEffects, VehicleGunEffects } })
export default class VehicleSounds extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ default: false }) visible!: boolean;

	// The index in places, because a changed gun has a new record.
	open = -1;

	get places() {
		return soundPlaces(this.document.model!);
	}

	get place() {
		return this.places[this.open] || null;
	}

	get names() {
		return { engine: engineLayers, horn: hornLayers, gun: weaponLayers }[this.place.use];
	}

	get actions() {
		return this.place.use === 'engine' ? engineActions(this.document) : [];
	}

	get shot() {
		return this.place.gun && gunAction(this.document.model!, this.place.gun);
	}

	get projectile() {
		const { use, gun } = this.place;
		return use === 'gun' ? gunRecords(this.document.model!, gun!).projectile : null;
	}

	setPassingSound(value: RecordRef) {
		editVehicle(
			this.document,
			[{ owner: this.projectile!, field: 'FlyBySound', value }],
			'the sound of a passing round'
		);
	}

	choicesOf(list: readonly { name: string; sound: RecordRef; vehicle: { name: string } }[] | null) {
		const choices = new Map<string, Choice>();
		for (const { name, sound, vehicle } of list || []) {
			const key = recordKey(sound);
			const choice = choices.get(key) || { name, users: [] };
			if (!choice.users.includes(vehicle.name)) choice.users.push(vehicle.name);
			choices.set(key, choice);
		}
		return choices;
	}

	get engines() {
		return this.choicesOf(sounds.engines);
	}

	get guns() {
		return this.choicesOf(sounds.guns);
	}

	get choices() {
		return this.place.use === 'engine' ? this.engines : this.guns;
	}

	labelOf(use: VehicleSoundPlace['use'], { name, users }: Choice) {
		if (use === 'engine') return shortList(users);
		return plainName(name).replace(/^(Weapon )?(Vehicle |Stationary )?/, '');
	}

	get options(): PickerOption[] | null {
		if (!sounds.engines) return null;
		const { use } = this.place;
		const isHorn = ({ title }: { title: string }) => (/horn/i.test(title) ? 0 : 1);
		const options = Array.from(this.choices, ([key, choice]) => ({
			key,
			label: this.labelOf(use, choice),
			detail: use === 'engine' ? '' : shortList(choice.users),
			title: choice.name
		})).filter(({ title }) => !/^sound\/authored\//i.test(title));
		return use === 'horn' ? options.sort((a, b) => isHorn(a) - isHorn(b)) : options;
	}

	nameOf(key: string) {
		const choice = this.choices.get(key);
		return choice ? this.labelOf(this.place.use, choice) : '';
	}

	keyOf({ owner, field }: VehicleSoundPlace) {
		const sound = referenceAt(owner, field);
		return sound ? recordKey(sound) : '';
	}

	summaryOf(place: VehicleSoundPlace) {
		const key = this.keyOf(place);
		if (!key) return 'No sound';
		const choice = (place.use === 'engine' ? this.engines : this.guns).get(key);
		if (!choice) return sounds.engines ? 'changed' : '';
		return /^sound\/authored\//i.test(choice.name) ? 'changed' : this.labelOf(place.use, choice);
	}

	get sharing() {
		const choice = this.choices.get(this.keyOf(this.place));
		if (!choice) return '';
		const others = choice.users.filter((name) => name !== this.document.asset.row.name);
		if (!others.length) return 'Only this vehicle uses these sounds.';
		return `Also used by ${shortList(others)}. Changes here affect only this vehicle.`;
	}

	created() {
		if (!sounds.engines) readSoundChoices().catch(() => undefined);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.summary {
	padding-left: 10px;
}
</style>
