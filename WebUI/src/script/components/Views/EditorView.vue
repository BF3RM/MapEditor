<template>
	<div @mouseup="onMouseUp">
		<EditorToolbar @assets="toggleAssets" />
		<TerrainToolbar />
		<div id="ViewportContainer"></div>
		<img
			v-if="renderTarget.id"
			class="asset-preview"
			:src="'fb://render-target/' + renderTarget.id"
			:style="renderTarget.style"
			alt=""
		/>
		<GoldenLayoutHolder @resize="resizePreview" />
		<AssetWorkbench
			v-if="assetsOpen"
			v-show="showAssets"
			@hide="showAssets = false"
			@close="assetsOpen = showAssets = false"
		/>
		<!-- Overlays (File menu windows). Each WindowComponent is v-show-hidden until
		     opened, so the fullscreen backdrop only exists while a window is visible;
		     the wrapper is pointer-events:none so it never blocks the editor when all
		     are closed. Mounting them also registers the File menu entries. -->
		<div class="overlays">
			<ProjectSettingsComponent />
			<ImportProjectComponent />
			<HotkeysComponent />
			<PrefabsComponent />
			<AssetsComponent />
			<VehiclePartsComponent />
		</div>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import { renderTarget } from '@/script/modules/AssetPreview';
import { resizePreview } from '@/script/modules/AssetSession';
import AssetWorkbench from '../EditorComponents/AssetWorkbench.vue';
import EditorToolbar from '../EditorComponents/EditorToolbar.vue';
import TerrainToolbar from '../EditorComponents/TerrainToolbar.vue';
import GoldenLayoutHolder from '@/script/components/GoldenLayoutHolder.vue';
import ProjectSettingsComponent from '@/script/components/WindowComponents/ProjectSettingsComponent.vue';
import ImportProjectComponent from '@/script/components/WindowComponents/ImportProjectComponent.vue';
import HotkeysComponent from '@/script/components/WindowComponents/HotkeysComponent.vue';
import PrefabsComponent from '@/script/components/WindowComponents/PrefabsComponent.vue';
import AssetsComponent from '@/script/components/WindowComponents/AssetsComponent.vue';
import VehiclePartsComponent from '@/script/components/WindowComponents/VehiclePartsComponent.vue';

export default defineComponent({
	name: 'EditorView',
	components: {
		AssetWorkbench,
		GoldenLayoutHolder,
		EditorToolbar,
		TerrainToolbar,
		ProjectSettingsComponent,
		ImportProjectComponent,
		HotkeysComponent,
		PrefabsComponent,
		AssetsComponent,
		VehiclePartsComponent
	},
	data() {
		return { assetsOpen: false, showAssets: false, renderTarget };
	},
	watch: {
		showAssets() {
			// Gameface runs animation callbacks before layout. Let v-show take effect for one frame.
			requestAnimationFrame(() => requestAnimationFrame(resizePreview));
		}
	},
	methods: {
		resizePreview,
		toggleAssets() {
			this.assetsOpen = true;
			this.showAssets = !this.showAssets;
		},
		onMouseUp(e: any) {
			window.editor.threeManager.onDragStop(e);
		}
	},
	mounted() {
		// NOTE (Gameface port): removed the golden-layout hack that set
		// id="viewport-container" on viewport.parentElement.parentElement. In the
		// flexbox layout that element is `.fx-top`, and the global rule
		// `#viewport-container * { background: none !important }` was wiping the
		// background off every panel inside fx-top (i.e. the Hierarchy panel).
	}
});
</script>

<style scoped>
.asset-preview {
	position: absolute;
	pointer-events: none;
}
.overlays {
	position: absolute;
	top: 0;
	left: 0;
	height: 100vh;
	width: 100vw;
	pointer-events: none;
}
</style>
