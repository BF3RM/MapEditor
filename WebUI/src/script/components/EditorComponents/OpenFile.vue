<template>
	<button
		v-if="inEngine"
		type="button"
		class="open-file"
		:class="kind === 'project' ? 'btn btn-lg btn-dark' : 'button'"
		:disabled="busy || disabled"
		@click.stop="choose"
	>
		{{ busy ? 'Opening...' : 'Open file' }}
	</button>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { inEngine, on } from '@/script/modules/VEXT';

// limit is in MB.
const kinds = {
	images: { types: 'png', limit: 32 },
	material: { types: 'png', limit: 32 },
	sounds: { types: 'wav', limit: 64 },
	ground: { types: 'png,dds', limit: 64 },
	heightmap: { types: 'r16,json', limit: 120 },
	project: { types: 'json', limit: 32 }
};

interface Selection {
	message?: string;
	text?: string;
	name?: string;
}

// The button that opened the file window. Only one is open at a time.
let waiting: OpenFile | null = null;

on('FileOpened', (selection: Selection) => {
	const button = waiting;
	waiting = null;
	if (!button) return;
	button.busy = false;
	if (selection.message) button.$emit('problem', selection.message);
	else if (selection.text !== undefined) button.$emit('text', selection.text);
	else if (selection.name) button.$emit('file', selection);
});

// Lets the author choose a file on their own computer. Emits file with an UploadedFile, text for a project, or problem.
@Component
export default class OpenFile extends Vue {
	@Prop({ required: true }) kind!: keyof typeof kinds;
	@Prop({ default: false }) disabled!: boolean;

	inEngine = inEngine;
	busy = false;

	choose() {
		if (waiting) return;
		waiting = this;
		this.busy = true;
		this.$emit('problem', '');
		const { types, limit } = kinds[this.kind];
		window.vext.SendEvent('FileKind', this.kind);
		(window as any).WebUI.Call('OpenFile', types, limit * 1024 * 1024, this.kind === 'heightmap');
	}

	beforeDestroy() {
		if (waiting === this) waiting = null;
	}
}
</script>
<style lang="scss" scoped>
@import './controls';
.open-file.button {
	font-size: 13px;
	padding: 0 6px;
}
.open-file:disabled {
	opacity: 0.6;
}
</style>
