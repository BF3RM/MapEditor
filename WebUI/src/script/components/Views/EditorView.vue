<template>
	<div @mouseup="onMouseUp">
		<EditorToolbar :four-views="views.length > 0" @assets="toggleAssets" @four-views="toggleViews" />
		<TerrainToolbar />
		<div id="ViewportContainer"></div>
		<img
			v-if="renderTarget.id && showAssets && assetLayout.preview"
			class="asset-preview"
			:class="{ docked: assetLayout.expanded }"
			draggable="false"
			@mousedown.stop="dragPreview"
			@wheel.stop.prevent="zoomPreview"
			@contextmenu.prevent
			:src="'fb://render-target/' + renderTarget.id"
			:style="renderTarget.style"
			alt=""
		/>
		<GoldenLayoutHolder @resize="resizeViewport" />
		<div v-if="views.length" class="four-views" :style="viewRect">
			<div v-for="(id, index) in views" :key="id" class="view">
				<img :src="'fb://render-target/' + id" :alt="labels[index]" />
				<span>{{ labels[index] }}</span>
			</div>
		</div>
		<AssetWorkbench
			ref="workbench"
			v-if="assetsOpen"
			v-show="showAssets"
			@hide="showAssets = false"
			@close="closeAssets"
			@layout="assetLayout = $event"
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
		return {
			assetsOpen: false,
			showAssets: false,
			renderTarget,
			assetLayout: { expanded: false, preview: true },
			views: [] as number[],
			viewRect: {},
			labels: ['Level', 'Top · Lit', 'Left · Wireframe', 'Right · Shaded wireframe']
		};
	},
	watch: {
		showAssets() {
			renderTarget.panelOpen = this.showAssets;
			// Gameface runs animation callbacks before layout. Let v-show take effect for one frame.
			requestAnimationFrame(() => requestAnimationFrame(resizePreview));
		}
	},
	methods: {
		resizeViewport() {
			if (this.views.length) this.openViews();
			else resizePreview();
		},
		openViews() {
			const rect = document.querySelector('.fx-viewport .panel-body')!.getBoundingClientRect();
			this.viewRect = {
				left: rect.left + 'px',
				top: rect.top + 'px',
				width: rect.width + 'px',
				height: rect.height + 'px'
			};
			const size = [Math.round(rect.width / 2), Math.round(rect.height / 2)];
			(window as any).WebUI.Call('DispatchEventLocal', 'MapEditor:FourViews', JSON.stringify(size));
		},
		toggleViews() {
			if (this.views.length) {
				(window as any).WebUI.Call('DispatchEventLocal', 'MapEditor:FourViews', 'close');
			} else {
				this.showAssets = false;
				this.openViews();
			}
		},
		toggleAssets() {
			if (this.views.length) this.toggleViews();
			this.assetsOpen = true;
			this.showAssets = !this.showAssets;
		},
		closeAssets() {
			this.assetsOpen = this.showAssets = false;
			this.assetLayout = { expanded: false, preview: true };
		},
		dragPreview(e: MouseEvent) {
			(this.$refs.workbench as AssetWorkbench).dragPreview(e);
		},
		zoomPreview(e: WheelEvent) {
			(this.$refs.workbench as AssetWorkbench).zoomPreview(e);
		},
		onMouseUp(e: any) {
			window.editor.threeManager.onDragStop(e);
		}
	},
	beforeDestroy() {
		if (this.views.length) this.toggleViews();
		window.removeEventListener('resize', this.resizeViewport);
		delete (window as any).__setFourViews;
		delete (window as any).__showAssetPreview;
	},
	mounted() {
		(window as any).__showAssetPreview = () => {
			if (!this.showAssets) this.toggleAssets();
			const workbench = this.$refs.workbench as AssetWorkbench;
			if (workbench) workbench.inspect();
		};
		(window as any).__setFourViews = (ids: number[]) => {
			this.views = ids;
		};
		window.addEventListener('resize', this.resizeViewport);
		// NOTE (Gameface port): removed the golden-layout hack that set
		// id="viewport-container" on viewport.parentElement.parentElement. In the
		// flexbox layout that element is `.fx-top`, and the global rule
		// `#viewport-container * { background: none !important }` was wiping the
		// background off every panel inside fx-top (i.e. the Hierarchy panel).
	}
});
</script>

<style scoped>
.four-views {
	position: absolute;
	display: flex;
	flex-wrap: wrap;
	background: #101620;
}
.view {
	position: relative;
	width: 50%;
	height: 50%;
	box-sizing: border-box;
	border: 1px solid #101620;
}
.view img {
	width: 100%;
	height: 100%;
}
.view span {
	position: absolute;
	top: 0;
	left: 0;
	padding: 4px 8px;
	background: rgba(16, 22, 32, 0.88);
	color: #d7e3ef;
	font-size: 12px;
}
.asset-preview {
	position: absolute;
	z-index: 20;
	pointer-events: auto;
	cursor: grab;
}
.asset-preview:active {
	cursor: grabbing;
}
/* In the graph workspace the preview sits in the workspace's left column, above the panel background. */
.asset-preview.docked {
	z-index: 51;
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
