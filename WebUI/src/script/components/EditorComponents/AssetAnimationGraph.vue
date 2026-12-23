<template>
	<GraphEditor
		ref="graph"
		:nodes="graphNodes"
		:edges="graphEdges"
		:selection="doc.selection"
		:editable="doc.canEdit"
		:movable="session.owner"
		:actions="graphActions"
		:can-connect="graphConnection"
		:view="savedView"
		@view="rememberView"
		@rename="rename"
		@select="select"
		@edit="doc.edit($event)"
		@undo="undo"
		@redo="redo"
		@problem="doc.message = $event"
	>
		<template #body="{ node }">
			<span class="clip-name">{{ doc.clipName(doc.stateClip(node.id)) }}</span>
		</template>
	</GraphEditor>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { session } from '@/script/modules/AssetSession';
import { assetDocument, preferences, savePreferences } from '@/script/modules/AssetDocument';
import type { GraphAction, GraphEdge, GraphNode, GraphView, PinRef } from '@/script/modules/Graph';
import GraphEditor from './GraphEditor.vue';

// The animation state graph: states play clips, and transitions run when a live input crosses their value.
@Component({ components: { GraphEditor } })
export default class AssetAnimationGraph extends Vue {
	doc = assetDocument;
	session = session;

	get savedView() {
		return preferences.views[this.doc.viewKey] || null;
	}
	get graphNodes(): GraphNode[] {
		const animation = this.doc.animation;
		return animation.states.map((state) => ({
			id: state.id,
			title: state.name,
			x: state.x,
			y: state.y,
			inputs: [{ key: 'in', label: 'In', type: 'state' }],
			outputs: [{ key: 'out', label: 'Out', type: 'state' }],
			badge: animation.initial === state.id ? 'Start' : undefined,
			live: this.doc.running === state.id
		}));
	}
	get graphEdges(): GraphEdge[] {
		return this.doc.animation.transitions.map((rule, i) => ({
			id: 't' + i,
			from: rule.from,
			output: 'out',
			to: rule.to,
			input: 'in',
			label: rule.input + ' ' + rule.op + ' ' + rule.value,
			live: this.doc.lastRule === i
		}));
	}

	graphActions(): GraphAction[] {
		return (this.doc.asset?.clips || []).map((clip) => ({
			key: clip.id,
			label: clip.name,
			category: 'State',
			keywords: 'clip animation'
		}));
	}
	graphConnection(output: PinRef, input: PinRef) {
		return output.node === input.node ? 'A state cannot transition to itself.' : '';
	}
	rememberView(view: GraphView) {
		preferences.views[this.doc.viewKey] = view;
		savePreferences();
	}
	rename(id: string) {
		this.doc.selection = [id];
		this.$emit('rename-state');
	}
	select(ids: string[]) {
		this.doc.selection = ids;
		this.$emit('inspect');
	}
	undo() {
		window.editor.undo();
	}
	redo() {
		window.editor.redo();
	}
	resized() {
		(this.$refs.graph as GraphEditor).resized();
	}
	openFind() {
		(this.$refs.graph as GraphEditor).openFind();
	}
}
</script>
<style lang="scss" scoped>
.clip-name {
	display: block;
	margin: 4px;
	font-size: 11px;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}
</style>
