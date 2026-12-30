<template>
	<Picker
		:label="label"
		:hint="hint"
		:current="current"
		:value="value"
		:options="options"
		:note="folderNotes[folder]"
		:folder="folder"
		@open="readAuthorFiles(folder).catch(() => undefined)"
		@input="pick"
		@file="$emit('file', $event)"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Picker from '../Picker.vue';
import type { PickerOption } from '../Picker.vue';
import { FILE, authorFiles, folderNotes, readAuthorFiles } from './AuthorFiles';
import type { AuthorFolder } from './AuthorFiles';

// A choice between other options and the author's files of one folder. Emits file with a name or an UploadedFile, or
// input with the key of another option.
@Component({ components: { Picker } })
export default class AuthorFilePicker extends Vue {
	@Prop({ required: true }) label!: string;
	@Prop({ required: true }) folder!: AuthorFolder;
	@Prop({ required: true }) current!: string;
	@Prop({ default: '' }) value!: string;
	@Prop({ default: '' }) hint!: string;
	// Listed before and after the files.
	@Prop({ default: () => [] }) before!: PickerOption[];
	@Prop({ default: () => [] }) after!: PickerOption[];

	readAuthorFiles = readAuthorFiles;
	folderNotes = folderNotes;

	get files() {
		return authorFiles[this.folder];
	}

	get options() {
		if (!this.files) return null;
		const files = this.files.map((name) => ({ key: FILE + name, label: name, detail: 'your file' }));
		return [...this.before, ...files, ...this.after];
	}

	pick(key: string) {
		if (key.startsWith(FILE)) this.$emit('file', key.slice(FILE.length));
		else this.$emit('input', key);
	}

	created() {
		if (!this.files) readAuthorFiles(this.folder).catch(() => undefined);
	}
}
</script>
