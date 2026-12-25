<template>
	<div class="row" :class="{ own: changed }">
		<div class="line">
			<Picker
				class="grow"
				:label="label"
				:current="current"
				:value="effect ? key(effect) : key(none)"
				:options="options"
				@open="readEffects"
				@input="$emit('choose', refOf($event))"
			/>
			<div v-if="isPlaying" class="button small" title="Stop this effect" @click="stop">Stop</div>
			<div v-else class="button small" :class="{ off: !effect }" @click="effect && $emit('play')">
				{{ playing.last === playKey ? 'Replay' : 'Play' }}
			</div>
		</div>
		<div v-if="changed || removable || movable || editable" class="origin">
			<span v-if="editable && effect" class="link" @click="$emit('edit')">Edit</span>
			<span v-if="changed" class="link" @click="$emit('restore')">Restore</span>
			<span v-if="removable" class="link" @click="$emit('remove')">Remove</span>
			<span v-if="movable" class="link" @click="$emit('move')">{{ open ? 'Close position' : 'Position' }}</span>
		</div>
		<slot />
		<div v-for="note in playNotes(playKey)" :key="note" class="note">{{ note }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { noRecord, recordKey, recordOf } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { effectName, effectOptions, loadedEffects, nameOf, playing, playNotes, stopEffect } from './Effects';
import type { LoadedEffect } from './Effects';

// One effect: choose another, play it, restore it.
@Component({ components: { Picker } })
export default class EffectRow extends Vue {
	@Prop({ required: true }) label!: string;
	// null for no effect.
	@Prop({ default: null }) effect!: RecordRef | null;
	@Prop({ default: 'None' }) noEffectLabel!: string;
	// The name of the effect the row started with. Effects like it come first in the list.
	@Prop({ default: '' }) near!: string;
	@Prop({ required: true }) playKey!: string;
	@Prop({ default: false }) changed!: boolean;
	@Prop({ default: false }) removable!: boolean;
	@Prop({ default: false }) movable!: boolean;
	@Prop({ default: false }) editable!: boolean;
	// The position of the effect is shown below it.
	@Prop({ default: false }) open!: boolean;

	playing = playing;
	playNotes = playNotes;
	none = noRecord;
	key = recordKey;
	refOf = recordOf;
	stop = stopEffect;
	effects: readonly LoadedEffect[] = Object.freeze(loadedEffects());
	wasOpened = false;

	readEffects() {
		this.wasOpened = true;
		this.effects = Object.freeze(loadedEffects());
	}

	get isPlaying() {
		return playing.key === this.playKey;
	}

	get name() {
		return this.effect ? nameOf(this.effects, this.effect) : '';
	}

	get current() {
		if (!this.effect) return this.noEffectLabel;
		return this.name ? effectName(this.name) : 'Not loaded in this level';
	}

	// Every row has a list, and sorting one takes long.
	get options(): PickerOption[] | null {
		if (!this.wasOpened) return null;
		return [
			{ key: recordKey(noRecord), label: 'None' },
			...effectOptions([...this.effects], this.near || this.name)
		];
	}

	beforeDestroy() {
		if (this.isPlaying) stopEffect();
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.line {
	display: flex;
	align-items: flex-start;
}
.picker ::v-deep .label {
	flex-basis: 30%;
}
.small {
	margin: 2px 0 0 6px;
}
.row.own {
	margin-left: -8px;
	padding-left: 6px;
	border-left: 2px solid #65b5ed;
}
.origin {
	display: flex;
	margin-bottom: 4px;
}
.link {
	margin-right: 12px;
	color: #65b5ed;
	cursor: pointer;
}
@include link-hover;
</style>
