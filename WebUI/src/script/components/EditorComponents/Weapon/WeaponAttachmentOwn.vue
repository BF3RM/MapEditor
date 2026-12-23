<template>
	<div>
		<div v-if="hasOwnFiring" class="line">Its own firing settings and ammunition</div>
		<div v-for="item in fire" :key="item.modifier" class="line">
			<div class="label">{{ item.label }}</div>
			<SelectMenu
				class="grow"
				:class="{ off: busy }"
				:value="item.isOwn"
				:options="item.options"
				@input="setOwn(item, $event)"
			/>
			<div v-if="item.isOwn" class="button open" @click="openFire(item.page)">Edit</div>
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
import type { Attachment } from '@/script/modules/WeaponData';
import { attachmentId } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { holdOf, holds, isAmmunition, modifierOf } from './AttachmentChanges';
import { runAttachmentOp } from './WeaponAttachments';
import { soundsAndEffects } from './WeaponEffects';
import { gameMotions, playMotion, readMotions } from './WeaponMotions';

interface FireChange {
	label: string;
	modifier: string;
	page: 'sounds' | 'effects';
	isOwn: boolean;
	options: SelectOption[];
}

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
		const change = (label: string, own: string, modifier: string, page: FireChange['page']) => ({
			label,
			modifier,
			page,
			isOwn: !!modifierOf(this.attachment, modifier),
			options: [
				{ value: false, label: 'As the weapon' },
				{ value: true, label: own }
			]
		});
		return [
			change('Firing sound', 'Own sound', 'WeaponSoundModifier', 'sounds'),
			change('Muzzle flash', 'Own effects', 'WeaponFiringEffectsModifier', 'effects')
		];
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

	setOwn({ label, modifier, isOwn }: FireChange, value: boolean) {
		if (value !== isOwn) this.change(label, modifier, value ? {} : undefined);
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
@use './rows' as *;
@import './controls';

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
