<template>
	<div @mouseup="onMouseUp">
		<EditorToolbar :four-views="views.length > 0" @assets="openImports" @four-views="toggleViews" />
		<div id="ViewportContainer"></div>
		<DockHost ref="dock" />
		<div v-if="views.length" class="four-views" :style="viewRect">
			<div v-for="(id, index) in views" :key="id" class="view">
				<img :src="'fb://render-target/' + id" :alt="labels[index]" />
				<span>{{ labels[index] }}</span>
			</div>
		</div>
		<ObjectMenu />
		<!-- Overlays (File menu windows). Each WindowComponent is v-show-hidden until
		     opened, so the fullscreen backdrop only exists while a window is visible;
		     the wrapper is pointer-events:none so it never blocks the editor when all
		     are closed. Mounting them also registers the File menu entries. -->
		<div class="overlays">
			<MapComponent />
			<DuplicateInRowComponent />
			<ProjectSettingsComponent />
			<ImportProjectComponent />
			<HotkeysComponent />
			<AssetsComponent />
			<VehiclePartsComponent />
			<CreateWeapon />
			<SharedEditPrompt />
		</div>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import EditorToolbar from '../EditorComponents/EditorToolbar.vue';
import DockHost from '@/script/components/DockHost.vue';
import { asList, on } from '@/script/modules/VEXT';
import { afterLayout } from '@/script/modules/Utils';
import MapComponent from '@/script/components/WindowComponents/MapComponent.vue';
import DuplicateInRowComponent from '@/script/components/WindowComponents/DuplicateInRowComponent.vue';
import ProjectSettingsComponent from '@/script/components/WindowComponents/ProjectSettingsComponent.vue';
import ImportProjectComponent from '@/script/components/WindowComponents/ImportProjectComponent.vue';
import HotkeysComponent from '@/script/components/WindowComponents/HotkeysComponent.vue';
import AssetsComponent from '@/script/components/WindowComponents/AssetsComponent.vue';
import VehiclePartsComponent from '@/script/components/WindowComponents/VehiclePartsComponent.vue';
import CreateWeapon from '@/script/components/EditorComponents/Weapon/CreateWeapon.vue';
import ObjectMenu from '@/script/components/EditorComponents/ObjectMenu.vue';
import SharedEditPrompt from '@/script/components/EditorComponents/SharedEditPrompt.vue';

export default defineComponent({
	name: 'EditorView',
	components: {
		DockHost,
		EditorToolbar,
		MapComponent,
		DuplicateInRowComponent,
		ProjectSettingsComponent,
		ImportProjectComponent,
		HotkeysComponent,
		AssetsComponent,
		VehiclePartsComponent,
		CreateWeapon,
		ObjectMenu,
		SharedEditPrompt
	},
	data() {
		return {
			views: [] as number[],
			handlers: [] as (() => void)[],
			viewRect: {},
			labels: ['Level', 'Top - Lit', 'Left - Wireframe', 'Right - Shaded wireframe']
		};
	},
	methods: {
		resizeViewport() {
			afterLayout(this.fitViews);
		},
		fitViews() {
			if (this.views.length) {
				const level = document.querySelector('.fx-viewport') as HTMLElement;
				if (level && level.offsetWidth) this.openViews();
				else this.toggleViews();
			}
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
			window.vext.SendEvent('FourViews', size);
		},
		toggleViews() {
			if (this.views.length) {
				window.vext.SendEvent('FourViews', 'close');
			} else {
				(this.$refs.dock as DockHost).open('level');
				// A level tab that was behind a document has no size yet.
				afterLayout(this.openViews);
			}
		},
		openImports() {
			if (this.views.length) this.toggleViews();
			(this.$refs.dock as DockHost).open('imports');
		},
		onMouseUp(e: any) {
			window.editor.threeManager.onDragStop(e);
		}
	},
	beforeDestroy() {
		if (this.views.length) this.toggleViews();
		window.removeEventListener('resize', this.resizeViewport);
		this.handlers.forEach((off) => off());
	},
	mounted() {
		this.handlers = [
			on('ShowAssetPreview', () => {
				this.openImports();
				this.$nextTick(() => (this.$refs.dock as DockHost).inspectImport());
			}),
			on('FourViews', (ids: number[]) => {
				this.views = asList(ids);
				window.editor.threeManager.fourViews = this.views.length > 0;
			})
		];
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
.overlays {
	position: absolute;
	top: 0;
	left: 0;
	height: 100%;
	width: 100%;
	pointer-events: none;
}
</style>
