<template>
	<div v-over-level class="ready-graph-overlay">
		<div class="toolbar">
			<span class="help">Drag between pins to connect. Select a line and press Delete to remove it.</span>
			<span v-if="ready.error" class="error">{{ ready.error }}</span>
			<div class="back" @click="ready.graphOpen = false">Show in the level</div>
		</div>
		<GraphEditor
			:nodes="graph.nodes"
			:edges="graph.edges"
			:selection="selection"
			:actions="actions"
			:can-connect="canConnect"
			:edit-problem="editProblem"
			:editable="true"
			@select="select"
			@edit="edit"
			@problem="ready.error = $event"
			@undo="undo"
			@redo="redo"
		/>
	</div>
</template>

<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import type { GraphEdge, GraphEdit, GraphNode, PinRef } from '@/script/modules/Graph';
import { layoutGraph } from '@/script/modules/GraphLayout';
import { definitions } from '@/script/modules/ReadyDefinitions';
import { currentObjects, editReady, ready, ReadyLink, ReadyObject, selectReady } from '@/script/modules/ReadyObjects';
import GraphEditor from './GraphEditor.vue';

function pins(options: Record<string, string> = {}) {
	return Object.entries(options).map(([key, label]) => ({ key, label, type: 'event', hint: label }));
}

@Component({ components: { GraphEditor } })
export default class ReadyGraph extends Vue {
	ready = ready;
	selection: string[] = [];

	@Watch('ready.selected', { immediate: true })
	showSelected() {
		if (!this.selection.includes(ready.selected)) this.selection = ready.selected ? [ready.selected] : [];
	}

	get graph() {
		const objects = currentObjects().filter(({ type }) => definitions[type].outputs || definitions[type].actions);
		const ids = new Set(objects.map((item) => item.id));
		const edges: GraphEdge[] = [];
		const nodes: GraphNode[] = [];
		// By the id of the edge.
		const links = new Map<string, { source: ReadyObject; link: ReadyLink }>();

		for (const source of objects) {
			const definition = definitions[source.type];
			nodes.push({
				id: source.id,
				title: source.name,
				x: 0,
				y: 0,
				inputs: pins(definition.actions),
				outputs: pins(definition.outputs)
			});

			for (const [index, link] of source.links.entries()) {
				if (!ids.has(link.target)) continue;

				const id = source.id + '-' + index;
				links.set(id, { source, link });
				edges.push({
					id,
					from: source.id,
					output: link.output,
					to: link.target,
					input: link.action,
					hint: 'Delay: ' + link.delay + ' s'
				});
			}
		}

		layoutGraph(nodes, edges, {});
		return { nodes, edges, links, objects };
	}

	actions() {
		return [];
	}

	editProblem() {
		return 'Place and remove objects in the level.';
	}

	canConnect(output: PinRef, input: PinRef) {
		return output.node === input.node ? 'Choose another object.' : '';
	}

	select(ids: string[]) {
		this.selection = ids;
		if (ids.length) selectReady(ids[ids.length - 1]);
	}

	edit(edit: GraphEdit) {
		const { links, objects } = this.graph;

		if (edit.kind === 'delete' && edit.nodes.length) {
			ready.error = this.editProblem();
			return;
		}

		if (edit.kind === 'connect' || edit.kind === 'reconnect') {
			const source = objects.find((item) => item.id === edit.from)!;
			const previous = edit.kind === 'reconnect' ? links.get(edit.edge) : undefined;
			const next = {
				output: edit.output,
				target: edit.to,
				action: edit.input,
				delay: previous?.link.delay || 0
			};

			if (previous && previous.source !== source) {
				editReady(previous.source, { links: previous.source.links.filter((link) => link !== previous.link) });
			}

			const remaining = source.links.filter((link) => link !== previous?.link);
			editReady(source, { links: [...remaining, next] });
		} else if (edit.kind === 'disconnect' || edit.kind === 'delete') {
			const removed = new Set(edit.edges.map((id) => links.get(id)!.link));
			for (const source of objects) {
				const keep = source.links.filter((link) => !removed.has(link));
				if (keep.length !== source.links.length) editReady(source, { links: keep });
			}
		}
	}

	undo() {
		window.editor.undo();
	}

	redo() {
		window.editor.redo();
	}
}
</script>

<style lang="scss" scoped>
.ready-graph-overlay {
	pointer-events: auto;
	position: absolute;
	left: 0;
	top: 0;
	width: 100%;
	height: 100%;
	display: flex;
	flex-direction: column;
	background: #1b1e22;
}
.toolbar {
	display: flex;
	align-items: center;
	background: #292d32;
	padding: 4px;
	color: #abb3bd;
	font: 12px Roboto, sans-serif;
}
.error {
	color: #ffce75;
}
.help {
	flex: 1 1 0;
}
.back {
	padding: 4px 8px;
	color: #65b5ed;
	cursor: pointer;
}
.graph {
	flex: 1 1 0;
	min-height: 0;
}
</style>
