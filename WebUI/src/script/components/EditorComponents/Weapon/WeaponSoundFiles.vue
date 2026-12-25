<template>
	<div>
		<div v-for="(file, i) in rows" :key="i" class="line">
			<FilePicker
				class="grow"
				folder="sounds"
				:label="i ? '' : label"
				:current="file ? file.name : files.length ? 'Choose a file' : none"
				:before="optionsFor(i)"
				:after="i ? [] : after"
				@input="choose(i, $event)"
				@file="setFile(i, $event)"
			/>
			<div v-if="event" class="button listen" :class="{ hidden: i || !sound }" @click="play">Listen</div>
		</div>
		<div v-if="about" class="muted text">{{ about }}</div>
		<div v-if="files.length && !adding" class="link" @click="adding = true">Add another file</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { RecordRef } from '@/script/modules/Gameplay';
import { showError } from '@/script/modules/Gameplay';
import FilePicker from './AuthorFilePicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { listen, takeChangedFiles } from './WeaponSounds';
import type { SoundFile } from './WeaponSounds';

const remove = { key: 'remove', label: 'Remove this file' };

// The author's recordings for one event. Emits files with the new list, or input with the key of another option.
@Component({ components: { FilePicker } })
export default class WeaponSoundFiles extends Vue {
	@Prop({ required: true }) label!: string;
	@Prop({ required: true }) files!: SoundFile[];
	// Shown without a file.
	@Prop({ required: true }) none!: string;
	// The options besides files.
	@Prop({ required: true }) options!: PickerOption[];
	// The options below the author's files.
	@Prop({ default: () => [] }) after!: PickerOption[];
	@Prop({ default: null }) sound!: RecordRef | null;
	// What starts the sound. Without it there is no Listen.
	@Prop({ default: '' }) event!: string;
	@Prop({ default: '' }) detail!: string;

	adding = false;

	// null stands for the picker of a new file.
	get rows(): (SoundFile | null)[] {
		return this.files.length && !this.adding ? this.files : [...this.files, null];
	}

	get about() {
		const several = this.files.length > 1 ? 'The game plays another file each time.' : '';
		return [this.detail, several].filter(Boolean).join(' ');
	}

	optionsFor(row: number) {
		return [...(row ? [] : this.options), ...(this.rows.length > 1 ? [remove] : [])];
	}

	choose(row: number, key: string) {
		if (key === remove.key) return this.setFile(row);
		this.adding = false;
		this.$emit('input', key);
	}

	// Without a name the file goes.
	setFile(row: number, name?: string) {
		this.adding = false;
		if (!name && row === this.files.length) return;
		const files = [...this.files];
		files.splice(row, 1, ...(name ? [{ name }] : []));
		this.$emit('files', files);
	}

	async play() {
		try {
			await takeChangedFiles();
			// this.sound is then the new one.
			await this.$nextTick();
			await listen(this.sound!, { events: [{ name: this.event, time: 0 }], parameters: {} }, 0);
		} catch (error) {
			showError(error);
		}
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include text;
@include link;
@include link-hover;
.line {
	display: flex;
	align-items: flex-start;
	min-height: 28px;
}
.link {
	margin: 2px 0 6px;
}
.listen {
	margin-left: 8px;
}
.listen.hidden {
	visibility: hidden;
}
</style>
