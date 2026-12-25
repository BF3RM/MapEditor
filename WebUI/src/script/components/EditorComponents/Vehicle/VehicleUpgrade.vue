<template>
	<div>
		<div class="line">
			<div class="link grow" @click="$emit('close')">All upgrades</div>
			<div
				v-if="upgrade.choice !== 'always'"
				class="button"
				:class="{ on: isInPlay(document, upgrade) }"
				title="You have it when you press Play here"
				@click="useInPlay(document, upgrade)"
			>
				Use in Play
			</div>
		</div>
		<div class="line">
			<div class="label">Name</div>
			<TextInput
				v-if="upgrade.isNew"
				class="text-input grow"
				:value="upgrade.name"
				@commit="setMenu({ name: $event })"
			/>
			<div v-else class="grow">{{ upgrade.name }}</div>
		</div>
		<div class="line">
			<div class="label">Group</div>
			<div class="grow">{{ group.name }}</div>
		</div>
		<div class="line">
			<div class="label">Players</div>
			<SelectMenu class="grow" :value="upgrade.choice" :options="choices" @input="setChoice" />
		</div>

		<div class="section">What it changes</div>
		<div v-if="!values.length && !texts" class="muted small">
			{{ upgrade.isNew ? 'Nothing yet.' : 'It has no number that can change here.' }}
		</div>
		<div v-else-if="!values.length" class="muted small">{{ texts }}</div>
		<SettingRow
			v-for="item in values"
			:key="item.key"
			v-bind="item.setting"
			:value="item.shown"
			:was="item.stock"
			:changed="item.stock !== undefined && item.stock !== item.shown"
			@commit="setValue(item, item.stored($event))"
			@restore="setValue(item, item.stored(item.stock))"
		>
			<div v-if="item.stock === undefined" class="origin">
				<span class="link" @click="setValue(item)">Remove</span>
			</div>
		</SettingRow>
		<div v-if="values.length" class="muted small">100% is the vehicle without the upgrade.</div>
		<SelectMenu
			v-if="addable.length"
			class="add"
			placeholder="Add a change..."
			:options="addable"
			@input="addChange"
		/>

		<template v-for="{ owner } in seats">
			<div :key="guidOf(owner)" class="line">
				<div class="link" @click="openSeat(owner)">Open its seat</div>
			</div>
		</template>
		<template v-for="{ owner } in guns">
			<div :key="guidOf(owner)">
				<div class="section">{{ gunName(model, owner) }}</div>
				<template v-if="isDevice(owner)">
					<VehicleSettingRow
						v-for="setting in deviceSettings(model, owner)"
						:key="setting.label"
						:document="document"
						:setting="setting"
					/>
				</template>
				<VehicleGun v-else :document="document" :gun="owner" />
			</div>
		</template>
		<VehicleSettingRow v-for="setting in jammer" :key="setting.label" :document="document" :setting="setting" />

		<template v-if="upgrade.isNew">
			<div class="section">In the menu of the game</div>
			<div class="line">
				<div class="label">Description</div>
				<TextInput
					class="text-input grow"
					:value="upgrade.menu.description || ''"
					placeholder="Same as the original"
					@commit="setMenu({ description: $event })"
				/>
			</div>
			<FilePicker
				label="Picture"
				folder="images"
				:current="pictureName"
				:value="upgrade.menu.image ? '' : upgrade.menu.picture ? upgrade.menu.picture.instance : 'source'"
				:before="[{ key: 'source', label: 'Same as the original' }]"
				:after="pictures"
				@input="setMenu({ picture: unlockOf($event), image: undefined })"
				@file="setMenu({ picture: undefined, image: $event })"
			/>
			<div v-if="upgrade.menu.image" class="muted small">Only the built mod shows this file.</div>
			<div class="line">
				<div class="button" @click="remove">Remove upgrade</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import TextInput from '@/script/components/widgets/TextInput.vue';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { openVehiclePage } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { gunName } from '@/script/modules/VehicleGuns';
import {
	addableChanges,
	describeUpgrade,
	deviceSettings,
	isDevice,
	isInPlay,
	jammerSettings,
	partsOf,
	runUpgradeOp,
	useInPlay,
	upgradesOf,
	valuesOf
} from '@/script/modules/VehicleUpgrades';
import type { Upgrade, UpgradeChoice, UpgradeMenu, UpgradeValue } from '@/script/modules/VehicleUpgrades';
import SettingRow from '../Gameplay/SettingRow.vue';
import FilePicker from '../Weapon/AuthorFilePicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import VehicleGun from './VehicleGun.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

// One upgrade: who has it, what it does and how the menu shows it.
@Component({ components: { FilePicker, SelectMenu, SettingRow, TextInput, VehicleGun, VehicleSettingRow } })
export default class VehicleUpgrade extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) upgrade!: Upgrade;

	deviceSettings = deviceSettings;
	guidOf = guidOf;
	gunName = gunName;
	isInPlay = isInPlay;
	useInPlay = useInPlay;

	get model() {
		return this.document.model!;
	}

	get groups() {
		return upgradesOf(this.document.asset.row)!.groups;
	}

	get group() {
		return this.groups[this.upgrade.group - 1];
	}

	get choices(): SelectOption[] {
		const options: { value: UpgradeChoice; label: string }[] = [
			{ value: 'on', label: 'Can choose it' },
			{ value: 'always', label: 'All have it without choosing' },
			{ value: 'off', label: 'Cannot have it' }
		];
		return options;
	}

	get values() {
		return valuesOf(this.model, this.upgrade);
	}

	get texts() {
		return describeUpgrade(this.model, this.upgrade);
	}

	get addable() {
		const all = this.groups.flatMap(({ upgrades }) => upgrades);
		return addableChanges(this.model, all, this.upgrade);
	}

	get guns() {
		return partsOf(this.model, this.upgrade, 'gun');
	}

	get seats() {
		return partsOf(this.model, this.upgrade, 'seat');
	}

	get jammer() {
		return jammerSettings(this.model, this.upgrade);
	}

	// The upgrades of the game have pictures.
	get pictures(): PickerOption[] {
		return this.groups
			.flatMap(({ upgrades }) => upgrades)
			.filter(({ isNew, isNothing }) => !isNew && !isNothing)
			.map(({ unlock, name }) => ({ key: unlock.instance, label: name }));
	}

	get pictureName() {
		const { picture, image } = this.upgrade.menu;
		if (image) return typeof image === 'string' ? image : image.name;
		return this.pictures.find(({ key }) => key === picture?.instance)?.label || 'Same as the original';
	}

	isDevice(gun: Owner) {
		return isDevice(this.model, gun);
	}

	unlockOf(instance: string) {
		return this.groups.flatMap(({ upgrades }) => upgrades).find(({ unlock }) => unlock.instance === instance)
			?.unlock;
	}

	run(name: string, op: string, args: Record<string, unknown> = {}) {
		return runUpgradeOp(this.document, name, op, { unlock: this.upgrade.unlock, ...args });
	}

	setChoice(choice: UpgradeChoice) {
		const names: Record<UpgradeChoice, string> = {
			on: 'Allow ',
			off: 'Forbid ',
			always: 'Give everybody '
		};
		if (choice !== this.upgrade.choice) this.run(names[choice] + this.upgrade.name, 'chooseUpgrade', { choice });
	}

	// Without a value the number goes away.
	setValue({ index, unlock }: UpgradeValue, value?: number) {
		this.run('Change ' + this.upgrade.name, 'changeUpgrade', { unlock, index, value });
	}

	addChange(id: string) {
		const { target, field } = this.addable.find(({ value }) => value === id)!;
		this.run('Change ' + this.upgrade.name, 'changeUpgrade', { target, field, value: 1 });
	}

	setMenu(change: UpgradeMenu) {
		return this.run('Edit the menu text of ' + this.upgrade.name, 'upgradeMenu', {
			...this.upgrade.menu,
			...change
		});
	}

	openSeat(owner: Owner) {
		const seat = this.model.seats.findIndex(({ record }) => record.owner === owner);
		openVehiclePage(this.document, 'seats', seat);
	}

	async remove() {
		if (await this.run('Remove ' + this.upgrade.name, 'removeUpgrade')) this.$emit('close');
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import './details';
@include origin;

.label {
	flex: 0 0 90px;
}
.add {
	margin-top: 6px;
}
</style>
