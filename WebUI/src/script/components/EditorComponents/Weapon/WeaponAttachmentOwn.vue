<template>
	<div>
		<div v-if="hasOwnFiring" class="line">Its own firing settings and ammunition</div>
		<div v-for="item in fire" :key="item.modifier" class="line">
			<div class="label">{{ item.label }}</div>
			<SelectMenu
				class="grow"
				:class="{ off: busy }"
				:value="item.value"
				:options="item.options"
				@input="setFire(item, $event)"
			/>
			<div v-if="item.value !== 'weapon'" class="button open" @click="openFire(item.page)">Edit</div>
		</div>
		<div class="line">
			<div class="label">Held like</div>
			<SelectMenu class="grow" :class="{ off: busy }" :value="hold" :options="holdOptions" @input="setHold" />
			<div v-if="holdAction" class="button open" @click="openMotions">Motions</div>
		</div>
		<div v-if="holdAction" class="muted">
			Every attachment of this weapon that is held like this has the same motions.
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { close, connect } from '@/script/modules/AssetSession';
import { noRecord } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { referenceAt } from '@/script/modules/GameplayRecords';
import type { Attachment } from '@/script/modules/WeaponData';
import { attachmentId } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { fireFields, isFlash, loadedEffects, stockEffect } from '../Gameplay/Effects';
import { holdOf, holds, isAmmunition, modifierOf } from './AttachmentChanges';
import { resolveEffective, runAttachmentOp } from './WeaponAttachments';
import { soundsAndEffects } from './WeaponEffects';
import { gameMotions, playMotion, readMotions } from './WeaponMotions';

type FireValue = 'weapon' | 'own' | 'none';

interface FireChange {
	label: string;
	modifier: string;
	page: 'sounds' | 'effects';
	value: FireValue;
	options: SelectOption[];
}

const EFFECTS = 'WeaponFiringEffectsModifier';

// The values of holds in the order of the list. The game gives the others to launchers that are in use.
const offeredHolds = [2, 1, 3, 5];

// What an attachment can have of its own that other parts of the document edit: the sound and the effects of a shot, and
// the motions.
@Component({ components: { SelectMenu } })
export default class WeaponAttachmentOwn extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) attachment!: Attachment;

	busy = false;

	get hasOwnFiring() {
		return isAmmunition(this.attachment);
	}

	get fire(): FireChange[] {
		return [
			{
				label: 'Firing sound',
				modifier: 'WeaponSoundModifier',
				page: 'sounds',
				value: modifierOf(this.attachment, 'WeaponSoundModifier') ? 'own' : 'weapon',
				options: [
					{ value: 'weapon', label: 'As the weapon' },
					{ value: 'own', label: 'Own sound' }
				]
			},
			{
				label: 'Muzzle flash',
				modifier: EFFECTS,
				page: 'effects',
				value: this.flash,
				options: [
					{ value: 'weapon', label: 'As the weapon' },
					{ value: 'none', label: 'No flash' },
					{ value: 'own', label: 'Own effects' }
				]
			}
		];
	}

	get flash(): FireValue {
		const owner = modifierOf(this.attachment, EFFECTS);
		if (!owner) return 'weapon';
		const effects = loadedEffects();
		return fireFields(owner).some((field) => isFlash(owner, field, effects)) ? 'own' : 'none';
	}

	get hold() {
		return holdOf(this.attachment);
	}

	// The first motion that the weapon has for a hold.
	actionFor(hold: number) {
		const { motions } = holds[hold] || {};
		return gameMotions(this.document)?.actions.find(
			({ id, firstPerson }) => !!motions && id.startsWith(motions + ':') && firstPerson.length
		);
	}

	get holdAction() {
		return this.actionFor(this.hold);
	}

	// The holds that this weapon has motions for.
	get holdOptions(): SelectOption[] {
		const offered = offeredHolds.filter((value) => value === this.hold || this.actionFor(value));
		if (this.hold && !offered.includes(this.hold)) offered.push(this.hold);
		return [
			{ value: 0, label: 'As the weapon' },
			...offered.map((value) => ({ value, label: holds[value].label }))
		];
	}

	mounted() {
		connect();
		this.read();
	}

	beforeDestroy() {
		close();
	}

	@Watch('document')
	read() {
		if (!gameMotions(this.document)) readMotions(this.document);
	}

	// Without values the attachment leaves it to the weapon. With an empty table it starts with what the weapon has.
	async change(name: string, modifier: string, values?: Record<string, unknown>) {
		this.busy = true;
		try {
			await runAttachmentOp(this.document, this.attachment, name, 'changeAttachment', { modifier, values });
		} catch {
			// The document shows the refusal.
		} finally {
			this.busy = false;
		}
	}

	async setFire(item: FireChange, value: FireValue) {
		if (value === item.value) return;
		if (value === 'weapon') return this.change(item.label, item.modifier);
		const isFlashChange = value === 'none' || item.value === 'none';
		return this.change(item.label, item.modifier, isFlashChange ? await this.flashValues(value) : {});
	}

	// Takes the muzzle flash out of the effects of a shot, or puts it back. The other effects stay.
	async flashValues(value: FireValue): Promise<Record<string, RecordRef>> {
		const { modifiers, records } = await resolveEffective(this.document.model!, [this.attachment]);
		const weapon = records.primary.owner!;
		const owner = modifiers[EFFECTS]?.owner || weapon;
		const values: Record<string, RecordRef> = {};
		if (value === 'none') {
			const effects = loadedEffects();
			for (const field of fireFields(owner)) if (isFlash(owner, field, effects)) values[field] = noRecord;
			return values;
		}
		for (const field of fireFields(owner)) {
			const effect = stockEffect(owner, field) || referenceAt(weapon, field);
			if (effect && !referenceAt(owner, field)) values[field] = effect;
		}
		return values;
	}

	setHold(value: number) {
		if (value !== this.hold)
			this.change('Hold', 'WeaponAnimTypeModifier', value ? { WeaponAnimType: value } : undefined);
	}

	openFire(page: FireChange['page']) {
		soundsAndEffects.page = page;
		soundsAndEffects.attachment = attachmentId(this.attachment);
		this.document.part = 'sounds';
	}

	openMotions() {
		playMotion(this.document, this.holdAction!, 'firstPerson');
		this.document.part = 'motions';
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
@include label;
.open {
	margin-left: 8px;
}
.off {
	opacity: 0.45;
	pointer-events: none;
}
</style>
