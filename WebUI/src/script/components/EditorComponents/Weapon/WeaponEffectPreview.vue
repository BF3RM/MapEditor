<template>
	<EffectView
		ref="view"
		class="effect-preview"
		:effect="effect"
		:surface="surface"
		:visible="visible"
		@opened="playFirst"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { RecordRef } from '@/script/modules/Gameplay';
import EffectView from '../Effect/EffectView.vue';
import { playEffect } from './WeaponEffects';

// A small preview below an effect that does not play on the weapon itself. It plays the effect when it opens.
@Component({ components: { EffectView } })
export default class WeaponEffectPreview extends Vue {
	@Prop({ required: true }) effect!: RecordRef;
	@Prop({ required: true }) playKey!: string;
	@Prop({ default: false }) moving!: boolean;
	// See EffectView.
	@Prop({ default: undefined }) surface?: number;
	@Prop({ default: false }) visible!: boolean;

	private played = false;

	playFirst() {
		if (!this.played) this.play();
	}

	play() {
		this.played = true;
		const view = (this.$refs.view as EffectView).id;
		playEffect(this.playKey, { effect: this.effect, where: 'room', view, moving: this.moving });
	}
}
</script>
<style lang="scss" scoped>
.effect-preview {
	height: 190px;
	margin: 2px 0 8px;
}
</style>
