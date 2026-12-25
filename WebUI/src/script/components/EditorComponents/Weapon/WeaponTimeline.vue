<template>
	<GunTimeline
		:values="document.model.primary ? weaponValues(document) : null"
		:isReload="document.part === 'reload'"
		:lockOf="lockOf"
		:edit="edit"
		@press="focus"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { fieldKey } from '@/script/modules/Gameplay';
import { targetOf } from '@/script/modules/GameplayRecords';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { readField, weaponField, weaponValues } from '@/script/modules/WeaponFields';
import GunTimeline from '../Gameplay/GunTimeline.vue';

// The timeline of the weapon with the previewed attachments.
@Component({ components: { GunTimeline } })
export default class WeaponTimeline extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	weaponValues = weaponValues;

	// An attachment that sets a value moves its marker, so the author cannot drag it.
	lockOf(id: string) {
		const supplier = readField(this.document, weaponField(id))?.supplier;
		return supplier ? 'Set by ' + supplier.label : '';
	}

	focus(id: string) {
		const reading = readField(this.document, weaponField(id))!;
		this.document.focus = fieldKey(targetOf(reading.owner, reading.field));
	}

	edit(id: string, value: number) {
		const field = weaponField(id);
		const reading = readField(this.document, field)!;
		return editWeapon(this.document, reading.owner, reading.field, value, field.label);
	}
}
</script>
