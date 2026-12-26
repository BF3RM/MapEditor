<template>
	<div class="inspection" @keydown.enter="openSelected" @keydown.esc="restore" @dblclick="doubleClick">
		<div v-show="!maximized" class="side browser" :style="{ width: left + 'px' }">
			<div v-if="!inspection.target && !shaderOnly" class="tabs">
				<button :class="{ active: inspection.kind === 'shader' }" @click="inspection.setKind('shader')">
					Shader
				</button>
				<button :class="{ active: inspection.kind === 'animation' }" @click="inspection.setKind('animation')">
					Animation
				</button>
			</div>
			<div class="contents">
				<ShaderInspectionPane v-if="inspection.kind === 'shader'" :inspection="inspection" />
				<AnimationInspectionPane v-else :inspection="inspection" />
			</div>
		</div>
		<div key="center" class="center">
			<div class="row heading">
				<button
					v-if="inspection.kind === 'animation' && inspection.animation.trail.length"
					@click="inspection.animation.back()"
				>
					Back
				</button>
				<strong class="grow">{{ heading }}</strong>
				<template v-if="inspection.kind === 'shader' && inspection.program">
					<button
						v-for="stage in inspection.shaderForm.advanced ? ['Pixel', 'Vertex'] : []"
						:key="stage"
						:class="{ active: inspection.stageName === stage }"
						:disabled="!inspection.stageOf(stage)"
						:title="
							inspection.stageOf(stage) ? '' : 'This variant has no ' + stage.toLowerCase() + ' stage.'
						"
						@click="inspection.setStage(stage)"
					>
						{{ stage }}
					</button>
				</template>
				<button :disabled="!inspection.projected" title="Find nodes (Ctrl+F)" @click="find">Find</button>
				<button :disabled="!inspection.projected" title="Lay out the graph again" @click="arrangeNodes">
					Arrange
				</button>
				<button :aria-pressed="maximized" @click="toggleMaximize">
					{{ maximized ? 'Restore' : 'Maximize' }}
				</button>
			</div>
			<div v-if="inspection.kind === 'shader' && inspection.program && inspection.recovered" class="row sections">
				<button
					v-for="option in outputOptions"
					:key="option.value"
					:class="{ active: inspection.outputFocus === option.value }"
					@click="inspection.chooseOutput(option.value)"
				>
					{{ option.label }}
				</button>
				<span class="grow" />
				<button
					:aria-pressed="inspection.foldMath"
					title="Show each chain of math between textures, parameters and outputs as one node"
					@click="inspection.foldMath = !inspection.foldMath"
				>
					Fold math
				</button>
			</div>
			<GraphEditor
				v-if="inspection.projected"
				ref="graph"
				:key="graphKey"
				:nodes="nodes"
				:edges="inspection.projected.edges"
				:selection="selection"
				:actions="graphActions"
				:can-connect="inspection.connectProblem"
				:editable="inspection.graphEditable"
				:movable="true"
				:view="savedView"
				@view="rememberView"
				@select="selectNodes"
				@undo="inspection.undoEdit"
				@redo="inspection.redoEdit"
				@edit="edit"
				@problem="inspection.message = $event"
			>
				<template #body="{ node }">
					<img
						v-if="
							inspection.projected.textures && inspection.preview(inspection.projected.textures[node.id])
						"
						class="thumbnail"
						:src="inspection.preview(inspection.projected.textures[node.id])"
						:title="inspection.projected.textures[node.id]"
						alt=""
					/>
					<div
						v-if="inspection.projected.swatches && inspection.projected.swatches[node.id]"
						class="swatch"
						:style="{ backgroundColor: inspection.projected.swatches[node.id] }"
					/>
					<span
						v-if="inspection.projected.notes[node.id]"
						class="note"
						:title="inspection.projected.notes[node.id]"
						>{{ inspection.projected.notes[node.id] }}</span
					>
				</template>
			</GraphEditor>
			<div v-else class="empty">{{ emptyText }}</div>
			<div class="hint">{{ hint }}</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import GraphEditor from './GraphEditor.vue';
import ShaderInspectionPane from './ShaderInspectionPane.vue';
import AnimationInspectionPane from './AnimationInspectionPane.vue';
import InspectionDocument from '@/script/modules/InspectionDocument';
import { blueprintLayouts, editLayout, layoutOf, loadLayouts, moveNodes } from '@/script/modules/BlueprintLayouts';
import { animationTitle } from '@/script/modules/InspectionGraph';
import { afterLayout } from '@/script/modules/Utils';
import type { GraphAction, GraphEdit, GraphNode, GraphView } from '@/script/modules/Graph';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import type { GameObject } from '@/script/types/GameObject';

// Graph views of this client run, by graph. Kept outside Vue so panning does not re-render the panel.
const views: Record<string, GraphView> = {};

// A game inspection document: the shader or animation pane beside the graph of what it shows.
@Component({ components: { GraphEditor, ShaderInspectionPane, AnimationInspectionPane } })
export default class GameInspection extends Vue {
	@Prop({ required: true }) left!: number;
	// With a target, the view inspects only that object's materials and opens its first slot.
	@Prop({ default: null }) target!: GameObject | null;
	@Prop({ default: false }) shaderOnly!: boolean;
	// The surface shader to open, and the library material it was opened from.
	@Prop({ default: '' }) surface!: string;
	@Prop({ default: null }) entry!: MaterialEntry | null;

	inspection = new InspectionDocument({
		propsData: { target: this.target, surface: this.surface, entry: this.entry }
	});
	maximized = false;

	created() {
		loadLayouts();
		this.inspection.$on('frame', (ids: string[]) =>
			this.$nextTick(() => (this.$refs.graph as GraphEditor | undefined)?.frameNodes(ids))
		);
	}

	beforeDestroy() {
		this.inspection.$destroy();
	}

	@Watch('target')
	setTarget(target: GameObject | null) {
		this.inspection.target = target;
	}
	@Watch('surface')
	setSurface(surface: string) {
		this.inspection.surface = surface;
	}
	@Watch('entry')
	setEntry(entry: MaterialEntry | null) {
		this.inspection.entry = entry;
	}

	graphActions(): GraphAction[] {
		if (!this.inspection.graphEditable) return [];
		return [
			{
				key: 'operation',
				label: 'New operation',
				category: 'Shader',
				disabled: "You can't add or remove operations. Drag an output onto a pin to relink it."
			}
		];
	}

	get outputOptions() {
		return [
			{ value: '', label: 'Material' },
			...(this.inspection.overview?.channels || []).map((c) => ({ value: c.id, label: c.name })),
			{ value: 'all', label: 'All operations' }
		];
	}
	get graphKey() {
		if (this.inspection.kind === 'shader')
			return [
				'shader',
				this.inspection.program?.id,
				this.inspection.variantId,
				this.inspection.stageName,
				this.inspection.shaderProjection?.focus,
				this.inspection.foldMath
			].join(':');
		return 'animation:' + this.inspection.animation.report?.request.subject + ':' + this.inspection.animation.focus;
	}
	get nodes(): GraphNode[] {
		const { positions } = layoutOf(this.graphKey);
		return this.inspection.projected!.nodes.map((node) => ({ ...node, ...positions[node.id] }));
	}
	edit(edit: GraphEdit) {
		if (edit.kind === 'move') moveNodes(this.graphKey, edit.positions, this.nodes);
		else this.inspection.graphEdit(edit);
	}
	// Automatic layout again.
	arrangeNodes() {
		const ids = Object.keys(layoutOf(this.graphKey).positions);
		editLayout(
			this.graphKey,
			'Arrange the graph',
			ids.map((id) => ({ kind: 'node', id }))
		);
	}
	// The shader and animation sides keep their own selection.
	get selection() {
		return this.inspection.kind === 'shader' ? this.inspection.selection : this.inspection.animation.selection;
	}
	selectNodes(ids: string[]) {
		if (this.inspection.kind === 'shader') this.inspection.selectNodes(ids);
		else this.inspection.animation.selection = ids;
	}
	get savedView() {
		return views[this.graphKey] || null;
	}
	get heading() {
		if (this.inspection.kind === 'shader') {
			if (!this.inspection.variant) return 'Game shader';
			const surface = this.inspection.surfaceName
				? this.inspection.shortName(this.inspection.surfaceName)
				: String(this.inspection.shaderReport!.request.surfaceKey || 'Game shader');
			const title = surface + ' - ' + this.inspection.passLabel(this.inspection.variant);
			if (!this.inspection.shaderForm.advanced) return title;
			return (
				title +
				' / ' +
				this.inspection.variantLabel(this.inspection.variant) +
				' / ' +
				this.inspection.stageName
			);
		}
		const animation = this.inspection.animation;
		if (!animation.report) return 'Game animation';
		const focus = animation.nodes[animation.focus];
		return [animation.report.request.subject, focus ? animationTitle(focus) : 'References'].join(' / ');
	}
	get emptyText() {
		if (this.inspection.kind === 'shader') {
			if (!this.inspection.shaderReport) return 'Look at a surface shader of this level.';
			if (!this.inspection.variants.length) return 'This level has no Dx11 program for this shader.';
			if (!this.inspection.variant) return 'Choose a pass.';
			return '';
		}
		return 'Look at the animations of a weapon, vehicle or other object of this level.';
	}
	get hint() {
		if (blueprintLayouts.error) return blueprintLayouts.error;
		if (this.inspection.message) return this.inspection.message;
		if (this.inspection.kind === 'shader' && this.inspection.overview && !this.inspection.outputFocus) {
			return this.inspection.graphEditable
				? 'Drag an output onto a pin to relink it. Select a node for its values in Details. Double-click it for its operations.'
				: 'Select a node for its details. Double-click it for its operations.';
		}
		if (this.inspection.kind === 'shader' && this.inspection.program && !this.inspection.recovered)
			return 'Only pixel programs can be shown as a graph.';
		if (this.inspection.kind === 'shader' && this.inspection.editableNodes.length && this.inspection.projected) {
			return 'Drag an output onto a pin to relink it, or select an operation to edit it in Details. Find "editable" lists what can change.';
		}
		if (this.inspection.projected)
			return 'Read-only. Double-click a group to expand it, or a record to open it. Ctrl+F finds nodes.';
		return '';
	}

	find() {
		(this.$refs.graph as GraphEditor | undefined)?.openFind();
	}
	// A large program opens on its outputs at a readable zoom. Home frames all of it.
	@Watch('graphKey')
	frameOutputs() {
		// A revealed node frames itself.
		if (views[this.graphKey] || this.inspection.kind !== 'shader' || this.inspection.selection.length) return;
		// A section fits whole. The whole program is too small to read, so frame its outputs at a readable size.
		this.$nextTick(() => {
			const graph = this.$refs.graph as GraphEditor | undefined;
			const nodes = this.inspection.projected?.nodes || [];
			const section = this.inspection.outputFocus.startsWith('channel:');
			if (graph) graph.frameNodes(section ? [] : nodes.filter((n) => !n.outputs.length).map((n) => n.id));
		});
	}
	rememberView(view: GraphView) {
		views[this.graphKey] = view;
	}
	focus() {
		(this.$refs.graph as GraphEditor | undefined)?.focus();
	}
	toggleMaximize() {
		this.maximized = !this.maximized;
		afterLayout(() => this.resized());
	}
	restore() {
		if (this.maximized) this.toggleMaximize();
	}
	resized() {
		(this.$refs.graph as GraphEditor | undefined)?.resized();
	}
	openSelected(e: KeyboardEvent) {
		if ((e.target as HTMLElement).tagName === 'INPUT' || (e.target as HTMLElement).tagName === 'TEXTAREA') return;
		this.inspection.openNode(this.selection[this.selection.length - 1] || '');
	}
	doubleClick(e: MouseEvent) {
		const node = (e.target as HTMLElement).closest('.graph [data-node]') as HTMLElement | null;
		if (node) this.inspection.openNode(node.dataset.node!);
	}
}
</script>
<style lang="scss" scoped>
@use '@/style/inspection.scss' as *;

.inspection {
	@include inspection-controls;

	position: relative;
	flex: 1;
	min-height: 0;
	display: flex;
	overflow: hidden;
	color: #d4d8dd;
	font-family: Roboto, sans-serif;
	font-size: 13px;
	line-height: 18px;

	.tabs {
		background-color: #1e2125;
	}
	.tabs button {
		flex: 1;
		margin: 0;
		background-color: transparent;
		border-radius: 0;
		border-bottom: 2px solid transparent;
		padding: 4px;
	}
	.tabs button.active {
		border-color: transparent;
		border-bottom-color: #65b5ed;
		background-color: #292d32;
	}
	.side {
		flex-shrink: 0;
		display: flex;
		flex-direction: column;
		min-height: 0;
		background-color: #292d32;
	}
	.browser {
		border-right: 4px solid #15181b;
	}
	.contents {
		flex: 1;
		min-height: 0;
		overflow: auto;
	}
	.center {
		flex: 1;
		min-width: 0;
		display: flex;
		flex-direction: column;
	}
	.center .graph {
		flex: 1;
		height: auto;
		min-height: 0;
		border-top: none;
	}
	.heading {
		background-color: #1b1e22;
		border-bottom: 1px solid #15181b;
	}
	.sections {
		flex-wrap: wrap;
		background-color: #1b1e22;
		border-bottom: 1px solid #15181b;
	}
	.empty {
		flex: 1;
		display: flex;
		align-items: center;
		justify-content: center;
		padding: 8px;
		color: #abb3bd;
		background-color: #1b1e22;
	}
	.hint {
		padding: 3px 10px;
		background-color: #1b1e22;
	}
	.thumbnail {
		display: block;
		width: 80px;
		height: 80px;
		object-fit: contain;
		background-color: #15181b;
	}
	.swatch {
		width: 80px;
		height: 24px;
		border: 1px solid #15181b;
		border-radius: 3px;
	}
}
</style>
