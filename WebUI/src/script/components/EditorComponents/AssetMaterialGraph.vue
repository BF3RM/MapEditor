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
		@select="select"
		@edit="doc.edit($event)"
		@undo="undo"
		@redo="redo"
		@problem="doc.message = $event"
	>
		<template #body="{ node }">
			<div v-if="hasInlineEditor(doc.expressions[node.id])" class="inline" @mousedown.stop="select([node.id])">
				<template v-if="doc.expressions[node.id].value && doc.expressions[node.id].op !== 'Color'">
					<input
						v-for="(value, i) in doc.expressions[node.id].value"
						:key="i"
						type="number"
						step="0.05"
						:aria-label="channelLabel(doc.expressions[node.id], i)"
						:title="channelLabel(doc.expressions[node.id], i)"
						:value="Number(value.toPrecision(6))"
						:disabled="!doc.canEdit"
						@change="doc.setChannel(doc.expressions[node.id], i, $event)"
						@keydown.enter="$event.target.blur()"
					/>
				</template>
				<ColorPicker
					v-if="doc.expressions[node.id].value && doc.expressions[node.id].value.length >= 3"
					:value="doc.expressions[node.id].value"
					:disabled="!doc.canEdit"
					@change="doc.setColor(doc.expressions[node.id], $event)"
				/>
				<input
					v-if="doc.expressions[node.id].components !== undefined"
					class="components"
					aria-label="Components"
					title="Components, such as a, rgb or zyx"
					:value="doc.expressions[node.id].components"
					:disabled="!doc.canEdit"
					@change="doc.setComponents(doc.expressions[node.id], $event)"
					@keydown.enter="$event.target.blur()"
				/>
				<span v-if="doc.expressions[node.id].texture !== undefined" class="code">
					{{ textureLabel(doc.expressions[node.id].texture) }}
				</span>
				<span
					v-if="doc.expressions[node.id].code !== undefined"
					class="code"
					:title="doc.expressions[node.id].code"
					>{{ doc.expressions[node.id].code.trim().split('\n')[0] || 'No code' }}</span
				>
			</div>
		</template>
	</GraphEditor>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { session } from '@/script/modules/AssetSession';
import {
	ExpressionNode,
	MaterialGraph,
	unavailable,
	isSupported,
	operationLabel,
	pinLabel,
	displayType,
	nodePins,
	creatableOperations,
	compatibleInput,
	compatibleOutput,
	connectionProblem
} from '@/script/modules/AssetGraph';
import { assetDocument, channelLabel, preferences, savePreferences } from '@/script/modules/AssetDocument';
import type { GraphAction, GraphEdge, GraphNode, GraphView, PinRef } from '@/script/modules/Graph';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import GraphEditor from './GraphEditor.vue';

// The material graph of the selected slot, with inline editors for constants, swizzles, textures and code.
@Component({ components: { GraphEditor, ColorPicker } })
export default class AssetMaterialGraph extends Vue {
	doc = assetDocument;
	session = session;
	channelLabel = channelLabel;

	get graph(): MaterialGraph {
		return this.doc.graph!;
	}
	get savedView() {
		return preferences.views[this.doc.viewKey] || null;
	}
	get graphNodes(): GraphNode[] {
		const graph = this.graph;
		const diagnostic = this.doc.diagnostic;
		return graph.nodes.map((node) => {
			const pins = nodePins(graph, node);
			const pin = (p: { key: string; type: string }) => ({
				key: p.key,
				label: pinLabel(p.key),
				type: displayType(p.type)
			});
			const position = graph.layout.nodes[node.id] || [0, 0];
			let badge: string | undefined;
			if (diagnostic?.node === node.id) badge = 'Error';
			else if (!isSupported(node)) badge = 'Not supported';
			return {
				id: node.id,
				title: operationLabel(node.op),
				x: position[0],
				y: position[1],
				inputs: pins.inputs.map(pin),
				outputs: pins.outputs.map(pin),
				badge,
				keywords: node.op + ' ' + (node.texture || '') + ' ' + (node.components || '')
			};
		});
	}
	get graphEdges(): GraphEdge[] {
		return this.graph.links.map((link) => ({
			id: link.id,
			from: link.from,
			output: link.output,
			to: link.to,
			input: link.input
		}));
	}

	graphActions(pin?: PinRef): GraphAction[] {
		const node = pin && this.doc.expressions[pin.node];
		let list = creatableOperations();
		if (pin && node) {
			list = list.filter((operation) =>
				pin.direction === 'out'
					? compatibleInput(operation, node, pin.pin)
					: compatibleOutput(operation, node, pin.pin)
			);
		}
		const actions: GraphAction[] = list.map((operation) => ({
			key: operation.op,
			label: operationLabel(operation.op),
			category: operation.category,
			keywords: operation.keywords
		}));
		for (const item of unavailable) {
			if (item.input) continue;
			actions.push({
				key: item.op,
				label: operationLabel(item.op),
				category: 'Unavailable',
				disabled: item.reason
			});
		}
		return actions;
	}
	graphConnection(output: PinRef, input: PinRef) {
		return connectionProblem(this.graph, output.node, output.pin, input.node, input.pin);
	}
	hasInlineEditor(node: ExpressionNode) {
		const editable = node.value || node.components !== undefined || node.texture !== undefined;
		return isSupported(node) && (editable || node.code !== undefined);
	}
	textureLabel(texture: string) {
		return this.doc.textures.includes(texture) ? texture : texture + ' (missing)';
	}
	rememberView(view: GraphView) {
		preferences.views[this.doc.viewKey] = view;
		savePreferences();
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
input {
	box-sizing: border-box;
	color: #dfe3e8;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
}
input:focus {
	border-color: #65b5ed;
}
input[disabled] {
	color: #6b737c;
	cursor: default;
	pointer-events: none;
}
.inline {
	display: flex;
	align-items: center;
	padding: 2px 0;

	input {
		width: 38px;
		margin: 1px;
		font-size: 11px;
	}
	input::-webkit-inner-spin-button {
		-webkit-appearance: none;
	}
	input.components {
		width: 44px;
	}
	.code {
		display: block;
		max-width: 110px;
		margin: 0 2px;
		font-family: monospace;
		font-size: 11px;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
}
</style>
