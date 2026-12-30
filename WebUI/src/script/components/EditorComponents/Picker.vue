<template>
	<div class="picker">
		<div class="line" :class="{ 'file-choice': folder }">
			<div v-if="!folder || label" class="label">
				<span :class="{ explained: hint }" :title="hint">{{ label }}</span>
			</div>
			<div class="current grow" :class="{ open }" :title="title || current" @click="toggle">{{ current }}</div>
			<OpenFile v-if="folder" :kind="folder" @problem="fileProblem = $event" @file="$emit('file', $event)" />
		</div>
		<div v-if="fileProblem" class="file-problem">{{ fileProblem }}</div>
		<div v-if="open" class="choices">
			<InputPlaceholder class="search" :value="search" text="Search">
				<input
					ref="search"
					v-model="search"
					class="text-input"
					@keydown.enter="found.length && pick(found[0])"
				/>
			</InputPlaceholder>
			<div v-if="note" class="muted about">{{ note }}</div>
			<div class="list">
				<div v-if="!options" class="muted">Reading the list...</div>
				<div
					v-for="option in shown"
					:key="option.key"
					class="choice"
					:class="{ on: option.key === value }"
					:title="option.title"
					@click="pick(option)"
				>
					<img v-if="option.picture" class="picture" :src="option.picture" />
					<div class="grow">{{ option.label }}</div>
					<span class="muted">{{ option.detail }}</span>
				</div>
				<div v-if="options && !found.length" class="muted">Nothing matches "{{ search }}".</div>
				<div v-if="found.length > shown.length" class="muted">
					{{ found.length - shown.length }} more. Search to find them.
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import OpenFile from './OpenFile.vue';
import type { AuthorFolder } from './Weapon/AuthorFiles';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import { afterLayout, matcher } from '@/script/modules/Utils';

export interface PickerOption {
	key: string;
	label: string;
	detail?: string;
	title?: string;
	picture?: string | null;
}

const listLimit = 60;

// Closes the open list. Only one is open at a time.
let closeOpen: (() => void) | null = null;

// A choice from a long list, with a search.
@Component({ components: { InputPlaceholder, OpenFile } })
export default class Picker extends Vue {
	@Prop({ required: true }) label!: string;
	@Prop({ required: true }) current!: string;
	// Shown over the current choice instead of its name.
	@Prop({ default: '' }) title!: string;
	@Prop({ default: '' }) value!: string;
	// Shown over the label.
	@Prop({ default: '' }) hint!: string;
	// null while the list is read.
	@Prop({ default: null }) options!: PickerOption[] | null;
	// Shown above the list.
	@Prop({ default: '' }) note!: string;
	// With it the author can also open a file from their own computer. Emits file with an UploadedFile.
	@Prop({ default: '' }) folder!: AuthorFolder | '';

	open = false;
	search = '';
	fileProblem = '';

	get found() {
		const matches = matcher(this.search);
		return (this.options || []).filter((option) => matches(option.label + ' ' + (option.title || '')));
	}

	get shown() {
		return this.found.slice(0, listLimit);
	}

	toggle() {
		if (this.open) return this.close();
		closeOpen?.();
		closeOpen = this.close;
		document.addEventListener('keydown', this.onKey, true);
		this.open = true;
		this.search = '';
		this.$emit('open');
		this.$nextTick(() => (this.$refs.search as HTMLInputElement).focus());
		this.showList();
	}

	// The list opens inside a panel that scrolls, where it can end below the edge. Gameface has no scrollIntoView.
	@Watch('options')
	showList() {
		afterLayout(this.scrollToList);
	}

	scrollToList() {
		if (!this.open) return;
		let panel = this.$el.parentElement;
		while (panel && panel.scrollHeight <= panel.clientHeight) panel = panel.parentElement;
		if (!panel) return;
		const below = this.$el.getBoundingClientRect().bottom - panel.getBoundingClientRect().bottom;
		if (below > 0) panel.scrollTop += below;
	}

	close() {
		if (!this.open) return;
		this.open = false;
		closeOpen = null;
		document.removeEventListener('keydown', this.onKey, true);
	}

	// The search can lose the focus.
	onKey(event: KeyboardEvent) {
		if (event.key !== 'Escape' && event.keyCode !== 27) return;
		event.stopPropagation();
		this.close();
	}

	beforeDestroy() {
		this.close();
	}

	pick(option: PickerOption) {
		this.close();
		this.$emit('input', option.key);
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

@include line;
@include label;
.file-choice {
	flex-wrap: wrap;
	margin-bottom: 4px;
}
.file-choice .label {
	width: 100%;
	margin-bottom: 3px;
}
.file-choice .current {
	flex-basis: 0;
}
.file-choice .open-file {
	margin-left: 5px;
}
.current {
	height: 22px;
	padding: 0 8px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	color: #e4e9ef;
	line-height: 20px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
	cursor: pointer;
}
.current:hover,
.current.open {
	border-color: #65b5ed;
}
.file-problem {
	margin: 4px 0;
	color: #ffbaaa;
	white-space: normal;
}
.choices {
	margin: 2px 0 8px;
	padding: 6px;
	background-color: #22262a;
	border-radius: 3px;
}
.choices .search {
	flex: none;
}
.choices .text-input {
	width: 100%;
	box-sizing: border-box;
}
.about {
	margin-top: 6px;
	line-height: 17px;
}
.list {
	max-height: 220px;
	margin-top: 6px;
	overflow-y: auto;
}
.choice {
	display: flex;
	align-items: center;
	min-height: 22px;
	padding: 0 6px;
	cursor: pointer;
}
.choice:hover {
	background-color: #2d3339;
}
.choice.on {
	color: #65b5ed;
}
.choice .muted {
	flex: 0 0 auto;
	padding-left: 10px;
}
.picture {
	flex: none;
	width: 32px;
	height: 32px;
	margin: 2px 8px 2px 0;
}
.choice .grow {
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
</style>
