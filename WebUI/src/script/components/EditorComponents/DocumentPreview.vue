<template>
	<div class="document-preview">
		<div class="preview-bar">
			<SelectMenu v-model="mode" class="mode" :options="modes" />
			<div class="action" @click="frame">Frame</div>
		</div>
		<PreviewView v-model="camera" :view-id="viewId" :message="message" :pan-zoom="camera.zoom" @resize="resize" />
	</div>
</template>
<script lang="ts">
import { Component, Prop } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import PreviewView from '@/script/components/EditorComponents/PreviewView.vue';
import EnginePreview, { defaultCamera } from '@/script/components/EditorComponents/EnginePreview';
import type { BlueprintSource } from '@/script/types/Blueprint';

// Shows level objects, or a loaded blueprint, in their own engine render target. Mount it only in native sessions.
@Component({ components: { SelectMenu, PreviewView } })
export default class DocumentPreview extends EnginePreview {
	@Prop({ default: () => [] }) guids!: string[];
	@Prop({ default: null }) blueprint!: BlueprintSource | null;

	get event() {
		return 'DocumentPreview';
	}

	get active() {
		return (this.guids.length > 0 || this.blueprint !== null) && this.width > 0 && this.height > 0;
	}

	get request() {
		return {
			guids: this.guids,
			blueprint: this.blueprint || undefined,
			width: this.width,
			height: this.height,
			...this.camera,
			mode: this.mode
		};
	}

	frame() {
		this.camera = { ...defaultCamera };
	}
}
</script>
<style lang="scss" scoped>
.document-preview {
	display: flex;
	flex-direction: column;
	min-height: 0;
}
.preview-bar {
	flex: 0 0 auto;
	display: flex;
	flex-direction: row;
	align-items: center;
	padding: 4px 0;
}
.mode {
	flex: 1 1 auto;
	min-width: 0;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 24px;
	margin-left: 6px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.action:hover {
	border-color: #65b5ed;
}
</style>
