<template>
	<div class="effect-view">
		<PreviewView v-model="camera" :view-id="viewId" :message="message" :pan-zoom="camera.zoom" @resize="resize" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Watch } from 'vue-property-decorator';
import EnginePreview from '@/script/components/EditorComponents/EnginePreview';
import PreviewView from '@/script/components/EditorComponents/PreviewView.vue';
import type { RecordRef } from '@/script/modules/Gameplay';

// A place where an effect plays, in an engine render target of its own: an empty room, or a surface of the level.
@Component({ components: { PreviewView } })
export default class EffectView extends EnginePreview {
	@Prop({ required: true }) effect!: RecordRef;
	@Prop({ default: false }) visible!: boolean;
	// The physics material of the surface, or -1 for any. An empty room without it.
	@Prop({ default: undefined }) surface?: number;

	get event() {
		return 'EffectView';
	}

	get active() {
		return this.visible && this.width > 0 && this.height > 0;
	}

	get request() {
		const { effect, surface, width, height } = this;
		return { effect, surface, width, height, ...this.camera };
	}

	@Watch('viewId')
	@Watch('message')
	answered() {
		if (this.viewId || this.message) this.$emit('opened');
	}
}
</script>
<style lang="scss" scoped>
.effect-view {
	display: flex;
	flex-direction: column;
}
</style>
