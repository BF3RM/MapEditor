<template>
	<div ref="root" class="gameplay-preview" tabindex="-1" @mousedown.capture="focus" @keydown="key">
		<div class="preview-bar">
			<SelectMenu v-model="mode" class="mode" :options="modes" />
			<template v-if="viewOptions.length > 1 && !animation && !inputs">
				<div
					v-for="option in viewOptions"
					:key="option.value"
					class="action"
					:class="{ on: view === option.value }"
					@click="view = option.value"
				>
					{{ option.label }}
				</div>
			</template>
			<div class="gap"></div>
			<ToolButtons v-if="shownHandle" class="tools" :tools="tools" :active="shownTool" @pick="tool = $event" />
			<div class="action" title="Zoom out" @click="zoomBy(-1)">-</div>
			<div class="action" title="Zoom in" @click="zoomBy(1)">+</div>
			<div class="action" @click="frame">Frame</div>
		</div>
		<PreviewView
			ref="view"
			v-model="camera"
			:view-id="viewId"
			:message="message"
			:pan-zoom="camera.zoom"
			@resize="resize"
		>
			<PreviewMoveHandle
				v-if="shownHandle && cameraView"
				:handle="shownHandle"
				:rotates="shownTool === 'rotate'"
				:camera="cameraView"
				:width="width"
				:height="height"
				:eye="eye"
			/>
			<div v-if="view === 'heldAiming' && held" class="shot-cross">
				<div class="across"></div>
				<div class="down"></div>
			</div>
		</PreviewView>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import PreviewView from '@/script/components/EditorComponents/PreviewView.vue';
import PreviewMoveHandle from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import type { MoveHandle } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import ToolButtons from '@/script/components/EditorComponents/ToolButtons.vue';
import EnginePreview, { defaultCamera, PreviewReply } from '@/script/components/EditorComponents/EnginePreview';
import type { PreviewAttachment, PreviewCameraView } from '@/script/components/EditorComponents/EnginePreview';
import { GameplayAsset, RecordRef } from '@/script/modules/Gameplay';
import type { PreviewAnimation, PreviewInputs } from '@/script/modules/GameplayAnimationState';
import { keyName } from '@/script/modules/Graph';
import { asList, on } from '@/script/modules/VEXT';
import type { Eye } from './Weapon/WeaponSight';

const times = new Map<string, (seconds: number) => void>();

// Lua sends the time of the playing clip by preview id.
on('GameplayPreviewTime', (update: { id: string; seconds: number }) => {
	times.get(update.id)?.(update.seconds);
});

const eyes = new Map<string, (eye: Eye) => void>();

// Lua sends where the aiming soldier's eye rests, in the space of the weapon.
on('GameplayPreviewEye', ({ id, ...eye }: Eye & { id: string }) => {
	eyes.get(id)?.(eye);
});

const viewLabels: Record<string, string> = { third: 'Third person', first: 'First person' };
// A weapon shows its two models, and the level's soldier holding it.
const weaponViewLabels: Record<string, string> = {
	first: 'Model',
	third: "Other players' model",
	heldFirst: 'First person',
	heldAiming: 'Through the sight',
	heldThird: 'Third person'
};

// Shows the loaded model of a weapon, projectile or vehicle in its own engine render target.
@Component({ components: { SelectMenu, PreviewMoveHandle, PreviewView, ToolButtons } })
export default class GameplayPreview extends EnginePreview {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: true }) visible!: boolean;
	@Prop({ default: null }) animation!: PreviewAnimation | null;
	@Prop({ default: null }) inputs!: PreviewInputs | null;
	// The angle of the arms and the weapon while aiming, in degrees. null when the weapon cannot aim.
	@Prop({ default: null }) aimedFov!: number | null;
	@Prop({ default: () => [] }) attachments!: PreviewAttachment[];
	// The unlocks of the previewed attachments, which can change how the soldier holds the weapon.
	@Prop({ default: () => [] }) unlocks!: RecordRef[];
	// Something on the asset that the author can drag.
	@Prop({ default: null }) handle!: MoveHandle | null;
	// The line that the player looks along while aiming.
	@Prop({ default: null }) eye!: Eye | null;

	views: string[] = [];
	view = '';
	tool = 'translate';
	cameraView: PreviewCameraView | null = null;
	// Lua fits the weapon and its attachments in the view each time this changes.
	frames = 0;

	get event() {
		return 'GameplayPreview';
	}

	get viewOptions() {
		if (this.asset.row.kind !== 'weapon')
			return this.views.map((value) => ({ value, label: viewLabels[value] || value }));
		return Object.keys(weaponViewLabels)
			.filter((value) => this.views.includes(this.meshView(value)))
			.filter((value) => value !== 'heldAiming' || this.aimedFov)
			.map((value) => ({ value, label: weaponViewLabels[value] }));
	}

	get active() {
		return this.visible && !!this.asset?.row && this.width > 0 && this.height > 0;
	}

	get request() {
		const row = this.asset.row;
		return {
			partition: row.partition,
			instance: row.instance,
			view: (this.animation || this.inputs)?.view || this.meshView(this.view),
			held: this.held,
			animation: this.animation,
			inputs: this.sentInputs,
			attachments: this.attachments,
			unlocks: this.unlocks,
			width: this.width,
			height: this.height,
			...this.camera,
			frame: this.frames,
			mode: this.mode
		};
	}

	get held() {
		return !this.animation && (!!this.inputs || this.view.startsWith('held'));
	}

	get shownHandle() {
		return this.held ? null : this.handle;
	}

	get tools() {
		return this.handle?.movesOnly ? ['translate'] : ['translate', 'rotate'];
	}

	// The author's choice stays for the next handle.
	get shownTool() {
		return this.tools.includes(this.tool) ? this.tool : 'translate';
	}

	get sentInputs() {
		const inputs = this.inputs || (this.held && this.view === 'heldAiming' ? { aiming: true } : null);
		return inputs && { ...inputs, aimedFov: this.aimedFov };
	}

	firstView() {
		return this.asset.row.kind === 'weapon' ? 'first' : 'third';
	}

	meshView(view: string) {
		if (view === 'heldFirst' || view === 'heldAiming') return 'first';
		return view === 'heldThird' ? 'third' : view;
	}

	receive(reply: PreviewReply & { views: string[]; camera?: PreviewCameraView }) {
		this.viewId = reply.viewId;
		this.message = reply.message;
		this.views = asList(reply.views);
		this.cameraView = reply.camera || null;
		// Lua falls back to the first available view when the requested one has no model.
		if (!this.animation && !this.inputs && this.views.length > 0 && !this.views.includes(this.meshView(this.view)))
			this.view = this.views[0];
	}

	created() {
		this.view = this.firstView();
	}

	mounted() {
		this.frame();
		times.set(this.id, (seconds) => this.$emit('time', seconds));
		eyes.set(this.id, (eye) => this.$emit('eye', eye));
	}

	beforeDestroy() {
		times.delete(this.id);
		eyes.delete(this.id);
	}

	@Watch('view')
	viewChanged(view: string) {
		this.$emit('view', this.meshView(view));
	}

	@Watch('asset')
	assetChanged() {
		this.views = [];
		this.view = this.firstView();
		this.frame();
	}

	frame() {
		this.frames++;
		this.camera = { ...defaultCamera };
		if (this.asset.row.kind === 'weapon') {
			this.camera.yaw = 90;
			this.camera.pitch = 4;
		}
	}

	// Shows the aiming soldier with new attachments. The eye so far counts for another hold of the weapon.
	aim() {
		this.$emit('eye', null);
		this.view = 'heldAiming';
	}

	focus() {
		(this.$refs.root as HTMLElement).focus();
	}

	// The keys of the level view. They leave the tool of the level alone.
	key(e: KeyboardEvent) {
		if (!this.shownHandle || e.ctrlKey || e.shiftKey || (e.target as HTMLElement).tagName === 'INPUT') return;
		const other = this.tool === 'rotate' ? 'translate' : 'rotate';
		const tool = { w: 'translate', e: 'rotate', ' ': other }[keyName(e)];
		if (!tool) return;
		e.preventDefault();
		e.stopPropagation();
		if (!this.handle?.movesOnly) this.tool = tool;
	}

	zoomBy(steps: number) {
		(this.$refs.view as PreviewView).zoomBy(steps);
	}
}
</script>
<style lang="scss" scoped>
.gameplay-preview {
	display: flex;
	flex-direction: column;
	min-height: 0;
	outline: none;
}
.preview-bar {
	flex: 0 0 auto;
	display: flex;
	flex-direction: row;
	align-items: center;
	padding: 4px 0;
}
.mode {
	flex: 0 1 180px;
	min-width: 0;
}
.gap {
	flex: 1 1 auto;
}
// Two pixels higher than the other buttons on each side, without a higher bar.
.tools {
	flex: 0 0 auto;
	margin: -2px 0 -2px 6px;
}
.shot-cross {
	position: absolute;
	left: 50%;
	top: 50%;
	pointer-events: none;
}
.shot-cross div {
	position: absolute;
	background-color: rgba(101, 181, 237, 0.7);
}
.across {
	left: -30px;
	width: 60px;
	height: 1px;
}
.down {
	top: -30px;
	width: 1px;
	height: 60px;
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
.action.on,
.action:hover {
	border-color: #65b5ed;
}
</style>
