<template>
	<div class="play-bar">
		<div v-if="refusal || error" class="refusal">{{ refusal || error }}</div>
		<div v-if="error" class="button" @click="play.error = ''">Close</div>
		<template v-if="isEditing">
			<slot></slot>
			<div class="button" title="Esc" @click="$emit('stop')">Stop</div>
		</template>
		<div
			class="button primary"
			:class="{ off: refusal || play.busy || play.state === 'starting' }"
			:title="playing ? 'Shift+F1' : 'Alt+P'"
			@click="start"
		>
			{{ isEditing ? 'Back to the game' : 'Play' }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { showError } from '@/script/modules/Gameplay';
import type { WeaponPlayState } from '@/script/modules/WeaponPlay';
import { takeChangedFiles } from '../Weapon/WeaponSounds';

// Play in the toolbar of a document. The slot has the buttons for the time while the author edits.
@Component
export default class PlayBar extends Vue {
	@Prop({ required: true }) play!: { state: WeaponPlayState; busy: boolean; error: string; failed: unknown };
	@Prop({ required: true }) document!: unknown;
	// It is this document that plays.
	@Prop({ required: true }) playing!: boolean;
	// Why Play is not possible.
	@Prop({ default: '' }) refusal!: string;
	@Prop({ default: false }) visible!: boolean;

	get isEditing() {
		return this.playing && this.play.state === 'editing';
	}

	get error() {
		return this.play.failed === this.document ? this.play.error : '';
	}

	async start() {
		if (this.refusal || this.play.state === 'starting') return;
		await takeChangedFiles().catch(showError);
		this.$emit('start');
	}

	keyDown(event: KeyboardEvent) {
		if (this.visible && event.altKey && event.code === 'KeyP') {
			event.preventDefault();
			this.start();
		}
	}

	mounted() {
		window.addEventListener('keydown', this.keyDown);
	}

	beforeDestroy() {
		window.removeEventListener('keydown', this.keyDown);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.play-bar {
	display: flex;
	align-items: center;
}
.play-bar ::v-deep > * {
	margin-left: 8px;
}
.refusal {
	color: #ecd9b4;
}
</style>
