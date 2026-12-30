<template>
	<div>
		<div ref="popup" v-over-level class="object-popup" :style="place">
			<div class="object-popup-view">
				<img v-if="viewId" :src="'fb://render-target/' + viewId" draggable="false" alt="" />
				<img v-else-if="picture" :src="picture" draggable="false" alt="" />
				<span v-else>{{ message || 'Loading preview...' }}</span>
			</div>
			<div class="object-popup-title">
				<div v-for="line in title.split('\n')" :key="line">{{ line }}</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop } from 'vue-property-decorator';
import EnginePreview, { defaultCamera } from '@/script/components/EditorComponents/EnginePreview';
import { desktopBounds } from '@/script/modules/DesktopWindows';
import type { BlueprintSource } from '@/script/types/Blueprint';
import type { ObjectItem } from '@/script/modules/AssetCatalog';

const SIZE = 256;
const GAP = 6;
// The camera of ext/Client/AssetThumbnail.lua, so the object starts to turn from its picture.
const YAW = 35;

// A larger preview of the object under the pointer, which turns by itself. It never takes the pointer.
@Component
export default class ObjectPopup extends EnginePreview {
	$refs!: { popup: HTMLElement };

	// The thumbnail that the popup belongs to.
	@Prop({ required: true }) anchor!: DOMRect;
	// Shown until the object is there. Empty when the thumbnail has none.
	@Prop({ required: true }) picture!: string;
	@Prop({ required: true }) title!: string;
	@Prop({ default: null }) blueprint!: BlueprintSource | null;
	// An object that the level does not have.
	@Prop({ default: null }) item!: ObjectItem | null;

	popupHeight = SIZE;
	width = SIZE;
	height = SIZE;
	camera = { ...defaultCamera, yaw: YAW };

	get event() {
		return 'DocumentPreview';
	}

	get active() {
		return this.blueprint !== null || this.item !== null;
	}

	get request() {
		return {
			blueprint: this.blueprint || undefined,
			item: this.item || undefined,
			width: this.width,
			height: this.height,
			...this.camera,
			mode: this.mode,
			turn: true
		};
	}

	// Above the thumbnail, or below it when the window has no room there.
	get place(): Record<string, string> {
		const { left, top, bottom, width } = this.anchor;
		const area = desktopBounds(left, top);
		const x = Math.max(area.x, Math.min(left + width / 2 - SIZE / 2, area.x + area.width - SIZE));
		if (top - GAP - this.popupHeight >= area.y) {
			return { left: x + 'px', bottom: window.innerHeight - top + GAP + 'px' };
		}

		return { left: x + 'px', top: Math.min(bottom + GAP, area.y + area.height - this.popupHeight) + 'px' };
	}

	created() {
		this.schedule();
	}

	// Gameface clips fixed elements to the panel. The root stays, because Vue needs it there to place its neighbors.
	mounted() {
		document.body.appendChild(this.$refs.popup);
		this.popupHeight = this.$refs.popup.getBoundingClientRect().height;
	}

	beforeDestroy() {
		this.$refs.popup.remove();
	}
}
</script>

<style lang="scss" scoped>
.object-popup {
	position: fixed;
	width: 256px;
	overflow: hidden;
	background-color: #17191c;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 5px 18px rgba(0, 0, 0, 0.45);
	color: #dfe4ea;
	font-size: 12px;
	pointer-events: none;
	z-index: 1000;
}

.object-popup-view {
	display: flex;
	align-items: center;
	justify-content: center;
	height: 256px;
	color: #abb3bd;

	img {
		width: 256px;
		height: 256px;
	}
}

.object-popup-title {
	line-height: 15px;
	padding: 3px 8px;
	box-sizing: border-box;
	overflow: hidden;
	overflow-wrap: anywhere;
	background-color: #292d32;
}
</style>
