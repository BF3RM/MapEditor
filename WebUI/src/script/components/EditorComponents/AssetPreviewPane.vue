<template>
	<div class="asset-preview">
		<div class="preview-bar">
			<SelectMenu v-model="doc.view" class="menu" :options="viewOptions" @input="doc.show()" />
			<SelectMenu
				v-if="doc.view === 'inspect'"
				v-model="doc.shading"
				class="menu"
				:options="shadingOptions"
				@input="doc.show()"
			/>
		</div>
		<div class="preview-bar">
			<button
				v-if="doc.view === 'inspect'"
				:class="{ active: doc.ortho }"
				:aria-pressed="doc.ortho"
				title="Orthographic projection"
				@click="
					doc.ortho = !doc.ortho;
					doc.show();
				"
			>
				Ortho
			</button>
			<button
				:class="{ active: doc.mesh }"
				:aria-pressed="doc.mesh"
				@click="
					doc.mesh = !doc.mesh;
					doc.show();
				"
			>
				Mesh
			</button>
			<button
				:class="{ active: doc.collision }"
				:aria-pressed="doc.collision"
				@click="
					doc.collision = !doc.collision;
					doc.show();
				"
			>
				Collision
			</button>
			<div class="grow"></div>
			<template v-if="doc.view === 'inspect'">
				<button title="Zoom out" @click="zoomBy(-1)">-</button>
				<button title="Zoom in" @click="zoomBy(1)">+</button>
				<button title="Reset orbit, tilt, zoom and pan" @click="doc.fit()">Fit</button>
			</template>
		</div>
		<div ref="previewSlot" class="asset-preview-slot">
			<img v-if="renderTarget.id" :src="'fb://render-target/' + renderTarget.id" draggable="false" alt="" />
			<span v-else class="absent">{{ previewText }}</span>
		</div>
		<div v-if="renderTarget.id" class="row">
			<span class="grow" title="Picks and ragdoll run only on this client. Nothing is saved or shared.">
				{{ pickText }}
			</span>
			<template v-if="session.physics.ragdoll">
				<button v-if="!session.ragdoll" title="Local only" @click="ragdollPreview(true)">Ragdoll</button>
				<button v-else class="active" title="Local only" @click="ragdollPreview(false)">Reset ragdoll</button>
			</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { session, resizePreview, pickPreview, ragdollPreview } from '@/script/modules/AssetSession';
import { renderTarget } from '@/script/modules/AssetPreview';
import { assetDocument } from '@/script/modules/AssetDocument';
import { trackDrag } from '@/script/modules/Drag';
import { inEngine } from '@/script/modules/VEXT';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';

// The engine preview of the asset open in Blender imports, with its view options. Dragging orbits or pans it, the
// wheel zooms and a click picks its collision.
@Component({ components: { SelectMenu } })
export default class AssetPreviewPane extends Vue {
	// While the workbench splitter is dragged, the slot is measured once when the drag ends.
	@Prop({ default: false }) resizing!: boolean;

	doc = assetDocument;
	session = session;
	renderTarget = renderTarget;
	ragdollPreview = ragdollPreview;
	viewOptions = [
		{ value: 'inspect', label: 'Inspect' },
		{ value: 'map', label: 'Map' },
		{ value: 'firstPerson', label: 'First person' }
	];
	shadingOptions = [
		{ value: 'lit', label: 'Lit' },
		{ value: 'shaded', label: 'Simple shaded' },
		{ value: 'wireframe', label: 'Wireframe' },
		{ value: 'shadedWireframe', label: 'Shaded wireframe' },
		{ value: 'normals', label: 'Normals' }
	];
	stopDrag: (() => void) | null = null;
	slotObserver: ResizeObserver | null = null;

	get previewText() {
		if (!inEngine) return 'No engine preview. The render target exists only in VeniceEditor in game.';
		if (this.doc.view === 'map') return 'Map view shows the asset in the level viewport.';
		return 'Waiting for the engine preview';
	}
	get pickText() {
		const pick = session.pick;
		if (!pick) return 'Click the model to pick its collision.';
		if (!pick.kind) return 'Pick: no hit';
		const distance = (pick.distance || 0).toFixed(2) + ' m';
		return pick.kind === 'bone' ? `Pick: bone ${pick.name}, ${distance}` : `Pick: world collision, ${distance}`;
	}

	// Gameface can lay out the preview slot frames after the workbench measures it, and rows above it, such as
	// Physics, come and go. Watching the slot itself keeps the preview on it. Gameface drops Vue template listeners
	// for some child events, so the slot is listened to natively.
	mounted() {
		const slot = this.$refs.previewSlot as HTMLElement;
		slot.addEventListener('mousedown', this.dragPreview);
		slot.addEventListener('wheel', this.zoomPreview, { passive: false });
		slot.addEventListener('contextmenu', this.preventDefault);
		if (typeof ResizeObserver !== 'undefined') {
			this.slotObserver = new ResizeObserver(() => {
				if (!this.resizing) resizePreview();
			});
			this.slotObserver.observe(slot);
		}
	}
	beforeDestroy() {
		this.stopDrag?.();
		this.slotObserver?.disconnect();
		const slot = this.$refs.previewSlot as HTMLElement;
		slot.removeEventListener('mousedown', this.dragPreview);
		slot.removeEventListener('wheel', this.zoomPreview);
		slot.removeEventListener('contextmenu', this.preventDefault);
	}
	preventDefault(e: Event) {
		e.preventDefault();
	}
	zoomPreview(e: WheelEvent) {
		e.preventDefault();
		e.stopPropagation();
		if (!this.renderTarget.id || !e.deltaY) return;
		this.zoomBy(-Math.sign(e.deltaY));
	}
	zoomBy(steps: number) {
		const doc = this.doc;
		if (!session.owner || doc.view !== 'inspect') return;
		const zoom = Math.round((doc.zoom + steps * 0.1) * 100) / 100;
		const next = Math.min(3, Math.max(0.5, zoom));
		if (next === doc.zoom) return;
		doc.zoom = next;
		doc.show();
	}
	// A press and release within a few pixels is a pick. Anything longer is an orbit or pan and sends nothing.
	pickOnClick(e: MouseEvent) {
		const image = e.currentTarget as HTMLElement;
		const stop = () => {
			document.removeEventListener('mouseup', release);
			window.removeEventListener('blur', stop);
		};
		const release = (up: MouseEvent) => {
			stop();
			if (Math.hypot(up.clientX - e.clientX, up.clientY - e.clientY) < 4) pickPreview(e, image);
		};
		document.addEventListener('mouseup', release);
		window.addEventListener('blur', stop);
	}
	dragPreview(e: MouseEvent) {
		e.stopPropagation();
		if (!this.renderTarget.id) return;
		if (e.button === 0) this.pickOnClick(e);
		const doc = this.doc;
		if (!session.owner || doc.view !== 'inspect' || (e.button !== 0 && e.button !== 2)) return;
		const { orbit, tilt, panX, panY, zoom } = doc;
		const image = e.currentTarget as HTMLElement;
		const degrees = 180 / image.clientWidth;
		const height = image.clientHeight * zoom;
		let frame = 0;
		let dx = 0;
		let dy = 0;
		const apply = () => {
			frame = 0;
			if (e.button === 2) {
				doc.panX = panX + dx / height;
				doc.panY = panY + dy / height;
			} else {
				const angle = orbit - dx * degrees;
				const yaw = Math.round(angle - 360 * Math.floor((angle + 180) / 360));
				const pitch = Math.round(Math.max(-90, Math.min(90, tilt + dy * degrees)));
				if (yaw === doc.orbit && pitch === doc.tilt) return;
				doc.orbit = yaw;
				doc.tilt = pitch;
			}
			doc.show();
		};
		this.stopDrag = trackDrag(
			e,
			(x, y) => {
				dx = x;
				dy = y;
				if (!frame) frame = requestAnimationFrame(apply);
			},
			() => {
				this.stopDrag = null;
				if (!frame) return;
				cancelAnimationFrame(frame);
				apply();
			}
		);
	}
}
</script>
<style lang="scss" scoped>
.asset-preview {
	flex: 1 1 auto;
	min-height: 0;
	display: flex;
	flex-direction: column;
}
.row,
.preview-bar {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-width: 0;
}
.row {
	min-height: 28px;
}
.preview-bar {
	flex: 0 0 auto;
	padding: 4px 0 0;
}
.menu {
	flex: 1 1 auto;
	min-width: 0;
}
.menu + .menu {
	margin-left: 6px;
}
.grow {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.absent {
	padding: 8px;
	text-align: center;
	color: #abb3bd;
}
button {
	flex: 0 0 auto;
	height: 24px;
	margin: 0 0 0 6px;
	padding: 0 10px;
	font-size: 12px;
	color: #dfe3e8;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.preview-bar > button:first-child,
.row > button:first-child {
	margin-left: 0;
}
button:hover,
button.active,
button:focus-visible {
	border-color: #65b5ed;
}
button.active {
	color: #fff;
}
.asset-preview-slot {
	position: relative;
	flex: 1 1 auto;
	min-height: 160px;
	margin-top: 4px;
	display: flex;
	align-items: center;
	justify-content: center;
	overflow: hidden;
	background-color: #17191c;
	border: 1px solid #15181b;
	cursor: grab;

	img {
		position: absolute;
		left: 0;
		top: 0;
		width: 100%;
		height: 100%;
	}
}
.asset-preview-slot:active {
	cursor: grabbing;
}
</style>
