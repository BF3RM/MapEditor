<template>
	<div>
		<div v-if="press" class="sentence">{{ press }}</div>
		<template v-if="records.projectile">
			<Picker
				label="Fires"
				:current="roundName || '...'"
				:title="round ? round.path : ''"
				:value="roundKey"
				:options="roundOptions"
				@open="readAmmunition"
				@input="assign"
			/>
			<div v-if="sharing" class="muted small">{{ sharing }}</div>
			<VehicleRoundLook :document="document" :projectile="records.projectile" />
			<NewAmmunition :item="item" :primary="records.primary" :roundName="roundName" shooter="gun" />
		</template>
		<VehicleSettingRow v-for="row in settings" :key="row.id" :document="document" :setting="row.setting">
			<div v-if="row.note" class="origin">{{ row.note }}</div>
		</VehicleSettingRow>
		<VehicleKick :document="document" :gun="gun" />
		<div v-for="warning in warnings" :key="warning" class="note">{{ warning }}</div>
		<div v-if="groups.length" class="link small" @click="isOpen = !isOpen">
			{{ isOpen ? 'Fewer settings of this gun' : 'More settings of this gun' }}
		</div>
		<template v-if="isOpen">
			<div v-for="group in groups" :key="group.title">
				<div class="section">{{ group.title }}</div>
				<Picker
					v-if="group.title === 'Explosion'"
					label="Explosion"
					:current="explosionName"
					:value="explosionKey"
					:options="explosionOptions"
					@open="readAmmunition"
					@input="setExplosion"
				/>
				<VehicleSettingRow
					v-for="row in group.settings"
					:key="row.id"
					:document="document"
					:setting="row.setting"
				>
					<div v-if="row.note" class="origin">{{ row.note }}</div>
				</VehicleSettingRow>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import {
	ammunition,
	assignRound,
	explosionLabel,
	fileLabel,
	readAmmunition,
	roundLabel,
	roundOf
} from '@/script/modules/Ammunition';
import { itemArgs, noRecord, recordKey, recordOf, usesOf } from '@/script/modules/Gameplay';
import type { GameplayLink } from '@/script/modules/Gameplay';
import { referenceAt, referenceTo } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { describePress } from '@/script/modules/GunFields';
import { shortList } from '@/script/modules/Utils';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunGroups, gunRecords, gunSettings, gunValues, gunWarnings } from '@/script/modules/VehicleGuns';
import { recordOptions, roundOptions } from '../Gameplay/AmmunitionOptions';
import NewAmmunition from '../Gameplay/NewAmmunition.vue';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import VehicleKick from './VehicleKick.vue';
import VehicleRoundLook from './VehicleRoundLook.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The settings of one gun of a seat.
@Component({ components: { NewAmmunition, Picker, VehicleKick, VehicleRoundLook, VehicleSettingRow } })
export default class VehicleGun extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	// Its WeaponComponentData.
	@Prop({ required: true }) gun!: Owner;

	readAmmunition = readAmmunition;
	isOpen = false;
	uses: readonly GameplayLink[] | null = null;

	get records() {
		return gunRecords(this.document.model!, this.gun);
	}

	get press() {
		return this.records.projectile ? describePress(gunValues(this.records)) : '';
	}

	get settings() {
		return gunSettings(this.records);
	}

	get groups() {
		return gunGroups(this.records);
	}

	get warnings() {
		return gunWarnings(this.records);
	}

	// For the server.
	get item() {
		return itemArgs(this.document.asset.row);
	}

	get round() {
		return roundOf(this.records.projectile!) || null;
	}

	get roundName() {
		return this.round ? roundLabel(this.round) : '';
	}

	get roundKey() {
		return this.round ? recordKey(this.round) : '';
	}

	// The vehicle has its own changed copy of the round.
	get isOwnCopy() {
		const { data, instance } = this.round!;
		return (data || instance).toLowerCase() !== recordOf(this.usedRecord).instance;
	}

	get roundOptions() {
		return roundOptions(roundLabel);
	}

	assign(value: string) {
		if (value === this.roundKey && !this.isOwnCopy) return;
		const round = ammunition.rounds!.find((row) => recordKey(row) === value)!;
		assignRound(this.item, this.records.primary!, round);
	}

	get explosionOptions() {
		return recordOptions(ammunition.explosions, fileLabel);
	}

	get explosionKey() {
		return recordKey(referenceAt(this.records.projectile!, 'Explosion') || noRecord);
	}

	get explosionName() {
		return explosionLabel(this.records.projectile!);
	}

	setExplosion(value: string) {
		if (value === this.explosionKey) return;
		const edit = { owner: this.records.projectile!, field: 'Explosion', value: recordOf(value) };
		editVehicle(this.document, [edit], 'Explosion');
	}

	get usedRecord() {
		const { projectile } = this.records;
		return projectile ? recordKey(referenceTo(projectile)) : '';
	}

	@Watch('usedRecord', { immediate: true })
	async readUses() {
		const record = this.usedRecord;
		this.uses = null;
		if (!record) return;
		if (!this.round) readAmmunition().catch(() => undefined);
		const { partition, instance } = recordOf(record);
		const { uses } = await usesOf(partition, instance);
		if (record === this.usedRecord) this.uses = Object.freeze(uses);
	}

	get sharing() {
		if (!this.round || !this.uses) return '';
		const own = this.document.asset.row.path;
		const others = this.uses.filter((use) => use.path !== own).map((use) => use.name);
		if (this.isOwnCopy) return 'Changed for this vehicle only.';
		if (!others.length) return 'Only this vehicle uses it.';
		return `Also used by ${shortList(others)}. Changes here affect only this vehicle.`;
	}

	// A change in the list can lead to a setting in here.
	@Watch('document.focus', { immediate: true })
	focusChanged(focus: string) {
		if (!focus) return;
		if (this.groups.some(({ settings }) => settings.some(({ setting }) => setting.label === focus))) {
			this.isOpen = true;
		}
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import './details';

.sentence {
	margin: 4px 0;
	line-height: 18px;
}
@include origin;
</style>
