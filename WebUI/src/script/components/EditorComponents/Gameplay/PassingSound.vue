<template>
	<div v-if="hasSound">
		<div class="section">Projectile</div>
		<Picker
			label="Passing by"
			:current="name"
			:value="sound ? key(sound) : key(nothing)"
			:options="options"
			@open="readChoices"
			@input="$emit('choose', refOf($event))"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { noRecord, recordKey, recordOf } from '@/script/modules/Gameplay';
import { fieldAt, referenceAt } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { getFilename } from '@/script/modules/Utils';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { readSoundChoices, sounds } from '../Weapon/WeaponSounds';

// The sound of the round that passes a player.
@Component({ components: { Picker } })
export default class PassingSound extends Vue {
	@Prop({ required: true }) projectile!: Owner;

	nothing = noRecord;
	key = recordKey;
	refOf = recordOf;

	readChoices() {
		readSoundChoices().catch(() => undefined);
	}

	get hasSound() {
		return !!fieldAt(this.projectile.instance, 'FlyBySound');
	}

	get sound() {
		return referenceAt(this.projectile, 'FlyBySound');
	}

	get names() {
		return new Map((sounds.rounds || []).map(({ name, sound }) => [recordKey(sound), name]));
	}

	get name() {
		if (!this.sound) return 'None';
		const name = this.names.get(recordKey(this.sound));
		return name ? getFilename(name) : '...';
	}

	get options(): PickerOption[] | null {
		if (!sounds.rounds) return null;
		const choices = Array.from(this.names, ([id, name]) => ({ key: id, label: getFilename(name), title: name }));
		return [{ key: recordKey(noRecord), label: 'None' }, ...choices];
	}
}
</script>
<style lang="scss" scoped>
.section {
	margin: 12px 0 4px;
	font-weight: 700;
}
</style>
