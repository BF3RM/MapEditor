<template>
	<div v-if="!row.unlock" class="muted">No class can use this weapon in this level.</div>
	<div v-else>
		<template v-if="isProject">
			<div class="section">In the deployment screen</div>
			<div class="line">
				<div class="label">Name</div>
				<TextInput
					class="text-input grow"
					:value="menu.name || row.name"
					@commit="setMenu({ name: $event === row.name ? '' : $event })"
				/>
			</div>
			<div v-if="hasDescription" class="line">
				<div class="label">Description</div>
				<TextInput
					class="text-input grow"
					:value="menu.description || ''"
					:placeholder="'Same as ' + sourceName"
					@commit="setMenu({ description: $event })"
				/>
			</div>
			<FilePicker
				label="Picture"
				folder="images"
				:current="pictureName"
				:value="menu.image ? '' : menu.picture ? menu.picture.instance : 'source'"
				:before="[{ key: 'source', label: 'Same as ' + sourceName }]"
				:after="pictures"
				@input="setPicture"
				@file="setMenu({ picture: undefined, image: $event })"
			/>
			<div v-if="menu.image" class="muted">
				The built mod shows this file, best with 256 x 64 pixels. Here you see the picture of {{ sourceName }}.
			</div>
		</template>

		<div class="section">Loadouts</div>
		<div v-if="error" class="note">{{ error }}</div>
		<div v-else-if="loaded && !assigned.length" class="muted">
			In no loadout of this mode. Players cannot choose it in the deployment screen.
		</div>
		<div v-for="item in assigned" :key="item.id" class="line">
			<div class="grow">{{ item.label }}</div>
			<div class="button" @click="unassign(item)">Remove</div>
		</div>

		<div v-if="loaded && !adding" class="line">
			<div class="button" @click="startAdding">Add to Loadout</div>
		</div>
		<template v-if="loaded && adding">
			<div class="line">
				<div class="label">Class</div>
				<SelectMenu class="grow" :value="kitName" :options="kitOptions" @input="pickKit" />
			</div>
			<div class="line">
				<div class="label">Slot</div>
				<SelectMenu class="grow" :value="slotIndex" :options="slotOptions" @input="pickSlot" />
			</div>
			<div class="line">
				<div class="label">Choice</div>
				<SelectMenu class="grow" :value="replaced" :options="replaceOptions" @input="replaced = $event" />
			</div>
			<div v-if="mustReplace" class="muted">The game's menu has no list for this slot.</div>
			<div class="muted">{{ affected }}</div>
			<div v-if="shiftsGadgets" class="note">
				Players who saved a gadget for this class can get another one, because the game saves its position in
				the list.
			</div>
			<div class="line">
				<div class="button primary" :class="{ off: isAssigned }" @click="assign">
					{{ replaced ? 'Replace' : 'Add' }}
				</div>
				<div class="button cancel" @click="adding = false">Cancel</div>
				<div v-if="isAssigned" class="muted">It is already in this slot.</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import TextInput from '@/script/components/widgets/TextInput.vue';
import { gameplay, loadCatalog, request, runOp, showWaiting, weaponArgs } from '@/script/modules/Gameplay';
import type { GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import { errorText } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import FilePicker from './AuthorFilePicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { sameRecord } from './WeaponModels';

interface Choice extends RecordRef {
	name: string;
}

interface Slot {
	index: number;
	label: string;
	part: RecordRef;
	// The game's menu has a list for it. In the other slots the player gets the first choice.
	inMenu: boolean;
	choices: Choice[];
}

interface Kit {
	name: string;
	// A built mod changes this class on every level.
	everyLevel: boolean;
	teams: number[];
	slots: Slot[];
}

interface Loadouts {
	level: string;
	mode: string;
	kits: Kit[];
}

interface Assigned {
	id: string;
	label: string;
	part: RecordRef;
}

interface MenuText {
	name?: string;
	description?: string;
	// The unlock of the weapon whose pictures it shows.
	picture?: RecordRef;
	// The author's file, or its name to take it in.
	image?: { name: string; handle: string } | string;
}

// The menu shows this list of a class before its other gadgets.
const firstGadgets = 4;

// The menu shows a description for these and hides it for all other weapons. They have a UIKitItemDescription.
const described =
	/^weapons\/(m67|gadgets\/(ammobag|c4|claymore|defibrillator|eodbot|m15|m224|mav|medicbag|radiobeacon|repairtool|soflam|t-ugs))\//;

// USAssault and USAssault_xp4 as US Assault.
function words(name: string) {
	return name
		.replace(/_xp4$/i, '')
		.replace(/([a-z])([A-Z])/g, '$1 $2')
		.replace(/([A-Z])([A-Z][a-z])/g, '$1 $2');
}

@Component({ components: { FilePicker, SelectMenu, TextInput } })
export default class WeaponLoadout extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	loadouts: Loadouts = { level: '', mode: '', kits: [] };
	weapons: GameplayRow[] = [];
	loaded = false;
	error = '';
	adding = false;
	kitName = '';
	slotIndex = 0;
	// The instance guid of the choice it takes the place of, or '' to add one.
	replaced = '';

	get row() {
		return this.document.asset.row;
	}

	get isProject() {
		return this.row.origin === 'project';
	}

	get sourceName() {
		return this.row.source ? this.row.source.name : '';
	}

	// A copy, also one of another new weapon, is in the partition of the game's weapon.
	get hasDescription() {
		return this.weapons.some(
			(weapon) =>
				weapon.origin !== 'project' && weapon.partition === this.row.partition && described.test(weapon.path)
		);
	}

	get menu(): MenuText {
		const unlock = this.row.unlock!;
		const isOwn = (item: RecordRef & { field: string }) => item.field === '@menu' && sameRecord(item, unlock);
		const edit = gameplay.waiting.filter(isOwn).pop() || gameplay.changes.find(isOwn);
		return edit ? (edit.value as MenuText) : {};
	}

	get pictures(): PickerOption[] {
		return this.weapons
			.filter((weapon) => weapon.origin !== 'project' && weapon.unlock)
			.map((weapon) => ({ key: weapon.unlock!.instance, label: weapon.name }))
			.sort((a, b) => a.label.localeCompare(b.label));
	}

	get pictureName() {
		const { picture, image } = this.menu;
		if (image) return typeof image === 'string' ? image : image.name;
		const weapon = picture && this.pictures.find((item) => item.key === picture.instance);
		return weapon ? weapon.label : 'Same as ' + this.sourceName;
	}

	get assigned(): Assigned[] {
		const unlock = this.row.unlock!;
		const found: Assigned[] = [];
		for (const kit of this.loadouts.kits) {
			for (const slot of kit.slots) {
				if (!slot.choices.some((choice) => sameRecord(choice, unlock))) continue;
				found.push({ id: slot.part.instance, label: words(kit.name) + ', ' + slot.label, part: slot.part });
			}
		}
		return found;
	}

	get kit() {
		return this.loadouts.kits.find((kit) => kit.name === this.kitName);
	}

	get slot() {
		return this.kit && this.kit.slots.find((slot) => slot.index === this.slotIndex);
	}

	get isAssigned() {
		return !!this.slot && this.slot.choices.some((choice) => sameRecord(choice, this.row.unlock!));
	}

	get kitOptions(): SelectOption[] {
		return this.loadouts.kits.map((kit) => ({ value: kit.name, label: words(kit.name) }));
	}

	get slotOptions(): SelectOption[] {
		return this.kit ? this.kit.slots.map((slot) => ({ value: slot.index, label: slot.label })) : [];
	}

	get mustReplace() {
		return !!this.slot && this.slot.choices.length > 0 && !this.slot.inMenu;
	}

	get replaceOptions(): SelectOption[] {
		const choices = this.slot ? this.slot.choices : [];
		const options = choices.map((choice) => ({ value: choice.instance, label: 'Replace ' + choice.name }));
		return this.mustReplace ? options : [{ value: '', label: 'Add as another choice' }, ...options];
	}

	get affected() {
		if (!this.kit) return '';
		const teams = this.kit.teams.length > 1 ? 'teams ' + this.kit.teams.join(', ') : 'team ' + this.kit.teams[0];
		if (!this.kit.everyLevel) return 'Changes this class for ' + teams + ' in this mode only.';
		return (
			'Changes this class for ' +
			teams +
			'. The finished mod does it on every level and in every mode except Gun Master and Scavenger.'
		);
	}

	get shiftsGadgets() {
		return this.slotIndex === firstGadgets;
	}

	async load() {
		try {
			const [result, catalog] = await Promise.all([
				request<Loadouts>('loadouts'),
				this.isProject && !this.weapons.length ? loadCatalog('weapon') : null
			]);
			const kits = asList<Kit>(result.kits).map((kit) => ({
				...kit,
				slots: asList<Slot>(kit.slots).map((slot) => ({ ...slot, choices: asList<Choice>(slot.choices) }))
			}));
			this.loadouts = { ...result, kits };
			if (catalog) this.weapons = catalog.rows;
			this.loaded = true;
			this.error = '';
		} catch (error) {
			this.error = 'Could not read the loadouts: ' + errorText(error);
		}
	}

	mounted() {
		this.refresh();
	}

	get listEdits() {
		return gameplay.changes
			.filter((change) => change.field === 'SelectableUnlocks')
			.map((change) => change.id + JSON.stringify(change.value))
			.join();
	}

	@Watch('visible')
	@Watch('listEdits')
	refresh() {
		if (this.visible && this.row.unlock) this.load();
	}

	// Starts at the class and slot of the weapon it was made from.
	startAdding() {
		const { source, unlock } = this.row;
		const original = source && this.weapons.find((weapon) => sameRecord(weapon, source));
		const searched = (original && original.unlock) || unlock!;
		const holds = (slot: Slot) => slot.choices.some((choice) => sameRecord(choice, searched));
		const kit = this.loadouts.kits.find((item) => item.slots.some(holds)) || this.loadouts.kits[0];
		const slot = kit && (kit.slots.find(holds) || kit.slots[0]);
		this.kitName = kit ? kit.name : '';
		this.slotIndex = slot ? slot.index : 0;
		this.resetChoice();
		this.adding = true;
	}

	pickKit(name: string) {
		this.kitName = name;
		this.resetChoice();
	}

	pickSlot(index: number) {
		this.slotIndex = index;
		this.resetChoice();
	}

	resetChoice() {
		this.replaced = this.mustReplace ? this.slot!.choices[0].instance : '';
	}

	run(name: string, op: string, args: Record<string, unknown>) {
		return runOp(name, op, { ...weaponArgs(this.row), scope: 'shared', ...args }).then(
			() => true,
			() => false
		);
	}

	async assign() {
		if (!this.slot || this.isAssigned) return;
		const replace = this.slot.choices.find((choice) => choice.instance === this.replaced);
		const name = 'Add ' + this.row.name + ' to ' + words(this.kitName);
		const done = await this.run(name, 'assignWeapon', {
			part: this.slot.part,
			replace: replace && { partition: replace.partition, instance: replace.instance }
		});
		if (done) this.adding = false;
	}

	unassign(item: Assigned) {
		this.run('Remove ' + this.row.name + ' from ' + item.label, 'unassignWeapon', { part: item.part });
	}

	setMenu(text: MenuText) {
		const next = { ...this.menu, ...text };
		const changed = (Object.keys(text) as (keyof MenuText)[]).some(
			(key) => (this.menu[key] || '') !== (text[key] || '')
		);
		if (!changed) return;
		showWaiting([{ ...this.row.unlock!, field: '@menu', value: next, scope: 'weapon' }], () =>
			this.run('Edit the menu text of ' + this.row.name, 'weaponMenu', { ...next })
		);
	}

	setPicture(key: string) {
		const weapon = this.weapons.find((item) => item.unlock && item.unlock.instance === key);
		this.setMenu({ picture: weapon && weapon.unlock, image: undefined });
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.section {
	margin: 12px 0 4px;
	font-weight: 700;
}
.line {
	display: flex;
	align-items: center;
	min-height: 30px;
}
.label {
	flex: 0 0 34%;
	color: #abb3bd;
}
.cancel {
	margin: 0 8px 0 6px;
}
</style>
