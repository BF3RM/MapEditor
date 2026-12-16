<template>
	<div
		class="asset-overlay"
		:class="{ standalone }"
		@keydown.esc.stop="escape"
		@keydown.stop
		@keyup.stop
		@wheel.stop
		@mousedown.stop
	>
		<div class="bar">
			<strong class="grow">{{ asset ? asset.name : 'Asset authoring' }}</strong>
			<span v-if="asset">r{{ session.revision }} · {{ session.owner ? 'Owner' : 'Viewer' }}</span>
			<button @click="$emit('hide')">Hide</button>
		</div>
		<div class="status">{{ session.status || 'Waiting for Blender' }}</div>
		<div v-if="!asset" class="section">
			<strong>Preview a game asset</strong>
			<p>Choose Preview in Blender's Game Asset tab. The model and its materials will appear here.</p>
		</div>
		<template v-else>
			<div class="row">
				<span class="tag">View</span>
				<button
					v-for="(label, value) in views"
					:key="value"
					:class="{ active: view === value }"
					@click="
						view = value;
						show();
					"
				>
					{{ label }}
				</button>
				<div class="grow"></div>
				<button
					:class="{ active: mesh }"
					@click="
						mesh = !mesh;
						show();
					"
				>
					Mesh
				</button>
				<button
					:class="{ active: collision }"
					@click="
						collision = !collision;
						show();
					"
				>
					Collision
				</button>
			</div>
			<div v-if="view === 'inspect'" class="row wrap">
				<button
					:class="{ active: ortho }"
					:aria-pressed="ortho"
					title="Orthographic projection"
					@click="
						ortho = !ortho;
						show();
					"
				>
					Ortho
				</button>
				<div class="grow"></div>
				<button
					v-for="(label, value) in shadingModes"
					:key="value"
					:class="{ active: shading === value }"
					:aria-pressed="shading === value"
					@click="
						shading = value;
						show();
					"
				>
					{{ label }}
				</button>
			</div>
			<div v-if="view === 'inspect'" class="row camera">
				<label>Orbit <input v-model.number="orbit" type="range" min="-180" max="180" @input="show()" /></label>
				<label>Tilt <input v-model.number="tilt" type="range" min="-90" max="90" @input="show()" /></label>
				<label
					>Zoom <input v-model.number="zoom" type="range" min="0.5" max="3" step="0.05" @input="show()"
				/></label>
				<button @click="fit">Fit</button>
			</div>
			<div class="tabs">
				<button v-for="name in tabs" :key="name" :class="{ active: tab === name }" @click="switchTab(name)">
					{{ name }}
				</button>
			</div>
			<div class="contents">
				<template v-if="tab === 'Materials'">
					<div class="row wrap">
						<button
							v-for="m in asset.materials"
							:key="m.id"
							:class="{ selected: slot === m.id }"
							@click="chooseSlot(m.id)"
						>
							<span
								class="swatch"
								:style="{ backgroundColor: paint(draft.colors[m.id] || m.color) }"
							></span>
							{{ m.name }}
						</button>
						<span v-if="!material">No material slots on this asset.</span>
					</div>
					<template v-if="material">
						<div class="row wrap">
							<img v-if="material.texture" :src="material.texture" class="swatch" alt="Base texture" />
							<span class="grow"
								>{{ draft.scopes[slot] ? 'Editor override' : 'From Blender' }} ·
								{{ material.texture ? 'Texture × base color' : 'Solid color' }}</span
							>
							<template v-if="session.owner">
								<span>Apply to</span>
								<button
									v-for="(label, scope) in scopes"
									:key="scope"
									:class="{ active: draft.scopes[slot] === scope }"
									@click="setScope(scope)"
								>
									{{ label }}
								</button>
								<button v-if="draft.scopes[slot]" @click="resetMaterial">Reset</button>
							</template>
						</div>
						<div class="row wrap">
							<button @click="showCode = !showCode" :class="{ active: showCode }">HLSL</button>
							<template v-if="canEdit">
								<button v-for="type in operations" :key="type" @click="addNode(type)">
									+ {{ type }}
								</button>
							</template>
						</div>
					</template>
				</template>
				<template v-else-if="tab === 'Animation'">
					<div class="row wrap">
						<button
							v-for="clip in asset.clips"
							:key="clip.id"
							:class="{ active: clip.id === clipId }"
							@click="selectClip(clip.id)"
						>
							{{ clip.name }}
						</button>
						<span v-if="!clip">Send named clips from Blender to create states.</span>
					</div>
					<div v-if="clip" class="row">
						<button
							class="primary"
							@click="
								playing = !playing;
								show();
							"
						>
							{{ playing ? 'Pause' : 'Play' }}
						</button>
						<button @click="playState(animation.initial)">Restart</button>
						<input
							type="range"
							min="0"
							:max="clip.frames - 1"
							:value="session.frame"
							@input="scrub"
							aria-label="Clip frame"
							class="grow"
						/>
						<span>{{ session.frame + 1 }} / {{ clip.frames }} · {{ clip.rate }} fps</span>
						<button v-if="canEdit" @click="addState">+ State</button>
					</div>
				</template>
				<template v-if="graph || (tab === 'Animation' && clip)">
					<textarea
						v-if="showCode && graph"
						aria-label="Generated shader source"
						class="generated"
						readonly
						:value="compiled ? compiled.source : 'Connect all inputs used by the Material node.'"
					></textarea>
					<div v-else class="board">
						<div class="canvas" :style="bounds">
							<div
								v-for="(wire, i) in wires"
								:key="'wire' + i"
								class="wire"
								:class="{ live: wire.live }"
								:style="wire.style"
							></div>
							<div
								v-for="node in nodes"
								:key="node.id"
								class="node"
								tabindex="0"
								@focus="selection = node.id"
								@keydown.delete.self.prevent="removeNode"
								:class="{
									selected: selection === node.id,
									live: tab === 'Animation' && running === node.id
								}"
								:style="{ left: node.x + 'px', top: node.y + 'px' }"
								@click="selection = node.id"
							>
								<div class="head" :class="{ movable: canEdit }" @mousedown="drag(node, $event)">
									<span class="grow">{{ node.type || node.name }}</span>
									<span v-if="!graph && animation.initial === node.id">Start</span>
								</div>
								<div class="pins">
									<div>
										<button
											v-for="input in inputsFor(node)"
											:key="input"
											class="pin"
											:disabled="!canEdit"
											:class="{ connected: hasInput(node.id, input) }"
											@click.stop="link(node.id, input)"
										>
											{{ input }}
										</button>
									</div>
									<span
										v-if="node.type === 'Color'"
										class="swatch"
										:style="{ backgroundColor: paint(node.value) }"
									></span>
									<span v-if="node.type === 'Scalar'">{{
										Number(node.value[0].toPrecision(6))
									}}</span>
									<span v-if="!graph" class="clip-name">{{ clipName(node.clip) }}</span>
									<button
										v-if="node.type !== 'Material'"
										class="pin"
										:disabled="!canEdit"
										:class="{ active: source === node.id }"
										@click.stop="startLink(node.id)"
									>
										{{ graph ? (node.type === 'Scalar' ? 'Float' : 'RGBA') : 'Out' }}
									</button>
								</div>
							</div>
						</div>
					</div>
					<div class="hint">{{ hint }}</div>
					<div v-if="selectedNode" class="section">
						<div class="row">
							<strong class="grow">{{ selectedNode.type }} · {{ material.name }}</strong>
							<button v-if="canEdit && selectedNode.type !== 'Material'" @click="removeNode">
								Remove node
							</button>
						</div>
						<div class="row" v-if="selectedNode.value">
							<label v-for="(value, i) in selectedNode.value" :key="i" class="grow">
								{{ selectedNode.type === 'Color' ? 'RGBA'[i] : 'Value' }}
								<input
									type="number"
									step="0.05"
									:value="Number(value.toPrecision(6))"
									:disabled="!canEdit"
									@change="setChannel(i, $event)"
								/>
							</label>
							<span
								v-if="selectedNode.type === 'Color'"
								class="thumb"
								:style="{ backgroundColor: paint(selectedNode.value) }"
							></span>
						</div>
						<template v-if="selectedNode.type === 'Custom'">
							<p>
								Return a float4 color. Color is the connected input and UV is the mesh texture
								coordinate. Press Ctrl+Enter to apply.
							</p>
							<textarea
								aria-label="Custom shader code"
								:disabled="!canEdit"
								:value="selectedNode.code"
								@change="saveCode"
								@keydown.ctrl.enter.prevent="saveCode"
							></textarea>
						</template>
					</div>
					<div v-if="currentState" class="row wrap">
						<input
							class="grow"
							:value="currentState.name"
							:disabled="!canEdit"
							@change="renameState"
							aria-label="State name"
						/>
						<button @click="playState(currentState.id)">Run state</button>
						<template v-if="canEdit">
							<button
								@click="
									animation.initial = currentState.id;
									save();
								"
							>
								Set start
							</button>
							<button :disabled="currentState.clip === clipId" @click="assignClip">Assign clip</button>
							<button @click="removeNode">Remove</button>
						</template>
					</div>
					<template v-if="tab === 'Animation'">
						<div
							v-for="(rule, i) in animation.transitions"
							:key="'rule' + i"
							class="rule"
							:class="{ live: lastRule === i }"
						>
							<div class="row">
								<strong class="grow">{{ stateName(rule.from) }} to {{ stateName(rule.to) }}</strong>
								<button
									v-if="canEdit"
									@click="
										animation.transitions.splice(i, 1);
										lastRule = -1;
										save();
									"
								>
									Remove rule
								</button>
							</div>
							<div class="row">
								<input
									class="grow"
									:value="rule.input"
									aria-label="Input name"
									:disabled="!canEdit"
									@change="ruleField(rule, 'input', $event)"
								/>
								<button
									:disabled="!canEdit"
									@click="
										rule.op = rule.op === '>' ? '<' : '>';
										save();
									"
								>
									{{ rule.op }}
								</button>
								<input
									type="number"
									step="0.1"
									:value="rule.value"
									aria-label="Threshold"
									:disabled="!canEdit"
									@change="ruleField(rule, 'value', $event)"
								/>
								<span>Blend (s)</span>
								<input
									type="number"
									min="0"
									step="0.05"
									:value="rule.blend"
									aria-label="Blend seconds"
									:disabled="!canEdit"
									@change="ruleField(rule, 'blend', $event)"
								/>
							</div>
						</div>
						<div class="row" v-for="name in inputNames" :key="name">
							<span class="tag grow">Live input · {{ name }}</span>
							<input
								type="number"
								step="0.1"
								:value="inputs[name] || 0"
								@input="setInput(name, $event)"
								:aria-label="name"
							/>
						</div>
					</template>
				</template>
				<template v-if="tab === 'Destruction'">
					<div class="row">
						<strong class="grow"
							>{{ asset.parts.length }} parts · {{ asset.colliders.length }} colliders</strong
						>
						<button
							:class="{ active: supports }"
							@click="
								supports = !supports;
								show();
							"
						>
							Supports
						</button>
					</div>
					<div class="row wrap">
						<button
							v-for="piece in asset.parts"
							:key="piece.id"
							:class="{ selected: piece.id === part }"
							@click="
								part = piece.id;
								show();
							"
						>
							{{ piece.name }} · {{ fixed(piece) ? 'Fixed' : 'Free' }}
						</button>
					</div>
					<template v-if="piece">
						<div class="row">
							<button v-if="session.owner" @click="toggleFixed">
								{{ fixed(piece) ? 'Release support' : 'Fix support' }}
							</button>
							<button class="primary" :disabled="fixed(piece)" @click="show('break')">
								Break selected
							</button>
							<button @click="show('reset')">Reset</button>
							<button @click="show('replay')">Replay</button>
						</div>
						<div class="section">
							<strong>Connections from {{ piece.name }}</strong>
							<div class="row wrap">
								<button
									v-for="other in neighbours"
									:key="other.id"
									:disabled="!session.owner"
									:class="{ active: connected(other.id) }"
									@click="toggleConnection(other.id)"
								>
									{{ connected(other.id) ? 'Disconnect' : 'Connect' }} {{ other.name }}
								</button>
							</div>
						</div>
					</template>
				</template>
			</div>
			<div class="bar">
				<button @click="cancel">Cancel preview</button>
				<span v-if="incomplete" class="grow">Connect all inputs for {{ incomplete.name }}.</span>
				<span v-else class="grow tag build-target">MP_Subway</span>
				<button v-if="session.owner" class="primary" :disabled="!!incomplete" @click="build">
					Build local mod
				</button>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import { session, connect, publish, preview, build, close } from '@/script/modules/AssetSession';
import {
	AnimationGraph,
	MaterialGraph,
	NodePosition,
	MaterialNode,
	Transition,
	Operation,
	ports,
	createMaterialGraph,
	connectNodes,
	compileMaterial
} from '@/script/modules/AssetGraph';

import type { Asset, Piece, Clip, Material } from '@/script/modules/AssetPreview';

function emptyDraft() {
	return {
		colors: {} as Record<string, number[]>,
		scopes: {} as Record<string, string>,
		fixed: {} as Record<string, boolean>,
		connections: [] as string[][],
		graphs: {} as Record<string, MaterialGraph>,
		animation: { states: [], transitions: [], initial: '' } as AnimationGraph
	};
}

@Component
export default class AssetWorkbench extends Vue {
	showCode = false;
	standalone = !!document.getElementById('standalone-bar');
	session = session;
	build = build;
	tabs = ['Materials', 'Animation', 'Destruction'];
	views = { map: 'Map', inspect: 'Inspect', firstPerson: 'First person' };
	scopes = { selection: 'Selection', model: 'Model', material: 'Every use' };
	operations: Operation[] = ['Color', 'Scalar', 'Multiply', 'Add', 'Custom'];
	draft = emptyDraft();
	tab = 'Materials';
	slot = '';
	part = '';
	view = 'map';
	ortho = false;
	shading = 'lit';
	shadingModes = {
		lit: 'Lit',
		shaded: 'Simple shaded',
		wireframe: 'Wireframe',
		shadedWireframe: 'Shaded wireframe',
		normals: 'Normals'
	};
	orbit = 0;
	tilt = 0;
	zoom = 1;
	mesh = true;
	collision = false;
	supports = false;
	clipId = '';
	playing = false;
	running = '';
	lastRule = -1;
	inputs: Record<string, number> = {};
	selection = '';
	source = '';
	message = '';
	stopDrag: (() => void) | null = null;

	get asset(): Asset | null {
		return this.session.asset;
	}
	get material(): Material | undefined {
		return this.asset?.materials.find((m: Material) => m.id === this.slot);
	}
	get piece(): Piece | undefined {
		return this.asset?.parts.find((p: Piece) => p.id === this.part);
	}
	get neighbours(): Piece[] {
		return this.asset?.parts.filter((p) => p.id !== this.part) || [];
	}
	get clip(): Clip | undefined {
		return this.asset?.clips.find((c: Clip) => c.id === this.clipId);
	}
	get animation() {
		return this.draft.animation;
	}
	get graph() {
		return this.tab === 'Materials' && this.material ? this.draft.graphs[this.slot] : null;
	}
	get compiled() {
		return this.graph ? compileMaterial(this.graph) : undefined;
	}
	get incomplete() {
		return this.asset?.materials.find((m) => {
			const graph = this.draft.graphs[m.id];
			return this.draft.scopes[m.id] && graph && !compileMaterial(graph);
		});
	}
	get nodes(): NodePosition[] {
		return this.graph ? this.graph.nodes : this.animation.states;
	}
	get selectedNode() {
		return this.graph?.nodes.find((n) => n.id === this.selection);
	}
	get currentState() {
		return this.tab === 'Animation' && this.animation.states.find((s) => s.id === this.selection);
	}
	get inputNames() {
		return Array.from(new Set(this.animation.transitions.map((t) => t.input)));
	}
	get canEdit() {
		return this.session.owner && (this.tab !== 'Materials' || !!this.draft.scopes[this.slot]);
	}
	get hint() {
		if (this.message) return this.message;
		if (!this.session.owner) return 'Viewing the shared asset';
		if (!this.canEdit) return 'Select where to apply changes before editing the graph.';
		if (this.source) return 'Click a destination input to connect. Click the source again to cancel.';
		if (!this.nodes.length) return 'Select a clip and add a state.';
		return this.graph
			? 'Drag headers to move. Click an output, then an input. Click a linked input to disconnect.'
			: 'Click Out and then In to add a transition. Change live inputs to run rules.';
	}

	@Watch('session.shared')
	followPreview() {
		const options = this.session.shared;
		if (!options || this.session.owner) return;
		this.running = options.state || '';
		this.clipId = options.clip || '';
		this.inputs = options.inputs || {};
		this.playing = !!options.playing;
		this.mesh = options.mesh;
		this.collision = !!options.collision;
		this.supports = !!options.supports;
		this.view = options.view;
		this.ortho = options.ortho;
		this.shading = options.shading;
		this.orbit = options.orbit;
		this.tilt = options.tilt;
		this.zoom = options.zoom;
		this.part = options.part || '';
	}

	@Watch('asset', { immediate: true })
	receive(a: Asset | null, previous?: Asset) {
		if (!a) return;
		this.source = this.message = '';
		if (a.id !== previous?.id) {
			this.playing = false;
			this.running = '';
			this.lastRule = -1;
			this.inputs = {};
			this.selection = '';
		}
		this.draft = Object.assign(emptyDraft(), JSON.parse(JSON.stringify(a.editor || {})));
		if (!this.material) this.slot = a.materials[0]?.id || '';
		if (!this.piece) this.part = a.parts[0]?.id || '';
		if (!this.clip) this.clipId = a.clips[0]?.id || '';
		if (!this.animation.states.some((s) => s.id === this.running)) this.running = this.animation.initial;
		const state = this.animation.states.find((s) => s.id === this.running);
		if (state && a.clips.some((c) => c.id === state.clip)) this.clipId = state.clip;
		this.ensureGraph();
		if (!this.nodes.some((node) => node.id === this.selection)) this.selection = this.nodes[0]?.id || '';
		if (this.session.owner) this.show(undefined, Math.min(this.session.frame, (this.clip?.frames || 1) - 1));
	}

	escape() {
		if (this.source) this.source = '';
		else this.$emit('hide');
	}
	mounted() {
		connect();
	}
	beforeDestroy() {
		this.stopDrag?.();
		close();
	}
	cancel() {
		this.$emit('close');
	}

	switchTab(name: string) {
		this.tab = name;
		this.showCode = false;
		this.source = this.message = '';
		this.selection = this.nodes[0]?.id || '';
	}
	chooseSlot(id: string) {
		this.slot = id;
		this.ensureGraph();
		this.switchTab('Materials');
	}
	ensureGraph() {
		if (this.material && !this.draft.graphs[this.slot]) {
			this.$set(
				this.draft.graphs,
				this.slot,
				createMaterialGraph(this.draft.colors[this.slot] || this.material.color)
			);
		}
	}
	setScope(scope: string) {
		if (!this.session.owner) return;
		this.$set(this.draft.scopes, this.slot, scope);
		this.save();
	}
	save() {
		if (!this.session.owner) return;
		const editor = JSON.parse(JSON.stringify(this.draft));
		editor.sources = {};
		for (const id of Object.keys(editor.graphs)) {
			if (!editor.scopes[id]) {
				delete editor.graphs[id];
				continue;
			}
			const program = compileMaterial(editor.graphs[id]);
			if (program) editor.sources[id] = program.source;
		}
		publish(editor);
	}
	fit() {
		this.orbit = 0;
		this.tilt = 0;
		this.zoom = 1;
		this.show();
	}
	show(event?: string, frame = this.session.frame, blend = 0) {
		preview({
			view: this.view,
			ortho: this.ortho,
			shading: this.shading,
			orbit: this.orbit,
			tilt: this.tilt,
			zoom: this.zoom,
			mesh: this.mesh,
			collision: this.collision,
			supports: this.supports,
			clip: this.clipId,
			playing: this.playing,
			frame,
			blend,
			state: this.running,
			inputs: { ...this.inputs },
			event,
			part: this.part
		});
	}
	paint(value: number[]) {
		const rgb = value.slice(0, 3).map((v) => Math.round(255 * Math.pow(Math.max(0, Math.min(v, 1)), 1 / 2.2)));
		return 'rgb(' + rgb.join(',') + ')';
	}
	resetMaterial() {
		if (!this.material || !this.canEdit) return;
		this.$delete(this.draft.colors, this.slot);
		this.$delete(this.draft.graphs, this.slot);
		this.$delete(this.draft.scopes, this.slot);
		this.chooseSlot(this.slot);
		this.save();
	}
	saveGraph() {
		if (!this.graph || !this.canEdit) return;
		const color = this.compiled?.color;
		if (color && color.every(Number.isFinite)) {
			this.$set(this.draft.colors, this.slot, color);
			this.message = '';
		} else {
			this.message = this.compiled
				? 'Custom code saved for compilation.'
				: 'Connect all inputs used by Material. The last valid tint remains active.';
		}
		this.save();
	}
	setChannel(i: number, e: Event) {
		const text = (e.target as HTMLInputElement).value.trim();
		if (!text) return;
		const value = Number(text);
		if (!this.canEdit || !this.selectedNode?.value || !Number.isFinite(value)) return;
		this.$set(this.selectedNode.value, i, value);
		this.saveGraph();
	}
	saveCode(e: Event) {
		if (!this.selectedNode || !this.canEdit) return;
		this.selectedNode.code = (e.target as HTMLTextAreaElement).value;
		this.saveGraph();
	}

	get bounds() {
		return {
			width: Math.max(500, ...this.nodes.map((n) => n.x + 162)) + 'px',
			height: Math.max(170, ...this.nodes.map((n) => n.y + 112)) + 'px'
		};
	}
	get wires() {
		const lines = [];
		const edges = this.graph ? this.graph.links : this.animation.transitions;
		for (const [i, edge] of edges.entries()) {
			const from = this.nodes.find((n) => n.id === edge.from);
			const to = this.nodes.find((n) => n.id === edge.to);
			if (!from || !to) continue;
			const x = from.x + 142;
			const y = from.y + 44;
			const dx = to.x - x;
			const dy = to.y + 44 + this.inputsFor(to).indexOf(this.graph ? edge.input : 'In') * 24 - y;
			lines.push({
				live: !this.graph && this.lastRule === i,
				style: {
					left: x + 'px',
					top: y + 'px',
					width: Math.hypot(dx, dy) + 'px',
					transform: 'rotate(' + Math.atan2(dy, dx) + 'rad)'
				}
			});
		}
		return lines;
	}
	inputsFor(node: NodePosition): string[] {
		return this.graph ? ports[(node as MaterialNode).type] : ['In'];
	}
	hasInput(id: string, input: string) {
		return this.graph
			? this.graph.links.some((l) => l.to === id && l.input === input)
			: this.animation.transitions.some((t) => t.to === id);
	}
	startLink(id: string) {
		if (!this.canEdit) return;
		this.message = '';
		this.source = this.source === id ? '' : id;
	}
	link(to: string, input: string) {
		if (!this.canEdit) return;
		const from = this.source;
		this.source = '';
		if (this.graph) {
			if (!from) this.graph.links = this.graph.links.filter((l) => l.to !== to || l.input !== input);
			else {
				this.message = connectNodes(this.graph, from, to, input);
				if (this.message) return;
			}
			this.saveGraph();
		} else if (from && from !== to) {
			this.animation.transitions.push({ from, to, input: 'Speed', op: '>', value: 0.5, blend: 0.2 });
			this.lastRule = -1;
			this.save();
		}
	}
	newPosition(): NodePosition {
		const list = this.nodes;
		let n = list.length + 1;
		while (list.some((node) => node.id === 'n' + n)) n++;
		let x = 24;
		let y = 22;
		while (list.some((pos) => Math.abs(pos.x - x) < 150 && Math.abs(pos.y - y) < 92)) {
			x += 160;
			if (x > 350) {
				x = 24;
				y += 102;
			}
		}
		return { id: 'n' + n, x, y };
	}
	addNode(type: Operation) {
		this.showCode = false;
		if (!this.graph || !this.canEdit) return;
		const node: MaterialNode = { ...this.newPosition(), type };
		if (type === 'Color') node.value = [1, 1, 1, 1];
		if (type === 'Scalar') node.value = [1];
		if (type === 'Custom') node.code = 'return Color;';
		this.graph.nodes.push(node);
		this.selection = node.id;
		this.saveGraph();
	}
	removeNode() {
		if (!this.canEdit || this.selectedNode?.type === 'Material') return;
		const id = this.selection;
		this.source = this.selection = '';
		if (this.graph) {
			this.graph.nodes = this.graph.nodes.filter((n) => n.id !== id);
			this.graph.links = this.graph.links.filter((l) => l.from !== id && l.to !== id);
			this.saveGraph();
		} else {
			const a = this.animation;
			a.states = a.states.filter((n) => n.id !== id);
			a.transitions = a.transitions.filter((l) => l.from !== id && l.to !== id);
			if (a.initial === id) a.initial = a.states[0]?.id || '';
			if (this.running === id) this.selectClip(this.clipId);
			this.lastRule = -1;
			this.save();
		}
	}
	drag(node: NodePosition, e: MouseEvent) {
		this.selection = node.id;
		if (!this.canEdit || e.button !== 0) return;
		e.preventDefault();
		const { x, y } = node;
		const move = (ev: MouseEvent) => {
			if (ev.buttons === 0) {
				finish();
				return;
			}
			node.x = Math.max(0, x + ev.clientX - e.clientX);
			node.y = Math.max(0, y + ev.clientY - e.clientY);
		};
		const finish = () => {
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', finish);
			this.stopDrag = null;
			if (x !== node.x || y !== node.y) this.save();
		};
		this.stopDrag = finish;
		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', finish);
	}
	addState() {
		if (!this.clip || !this.canEdit) return;
		const node = { ...this.newPosition(), name: this.clip.name, clip: this.clip.id };
		this.animation.states.push(node);
		if (!this.animation.initial) this.animation.initial = node.id;
		this.selection = node.id;
		this.save();
		this.playState(node.id);
	}
	clipName(id: string) {
		return this.asset?.clips.find((clip) => clip.id === id)?.name || 'Missing';
	}
	assignClip() {
		if (!this.currentState || !this.canEdit) return;
		this.currentState.clip = this.clipId;
		this.message = '';
		this.save();
	}
	stateName(id: string) {
		return this.animation.states.find((s) => s.id === id)?.name;
	}
	renameState(e: Event) {
		const name = (e.target as HTMLInputElement).value.trim();
		if (!this.currentState || !name || !this.canEdit) return;
		this.currentState.name = name;
		this.save();
	}
	selectClip(id: string) {
		this.clipId = id;
		this.running = '';
		this.playing = false;
		this.lastRule = -1;
		this.show(undefined, 0);
	}
	playState(id: string, blend = 0) {
		const state = this.animation.states.find((s) => s.id === id);
		if (state && !this.asset?.clips.some((c: Clip) => c.id === state.clip)) {
			this.message = 'This state needs a new clip assignment.';
			return;
		}
		if (state) this.clipId = state.clip;
		this.running = id;
		this.playing = true;
		this.message = '';
		this.lastRule = -1;
		this.show(undefined, 0, blend);
	}
	scrub(e: Event) {
		this.playing = false;
		this.show(undefined, Number((e.target as HTMLInputElement).value));
	}
	ruleField(rule: Transition, field: 'input' | 'blend' | 'value', e: Event) {
		if (!this.canEdit) return;
		const value = (e.target as HTMLInputElement).value.trim();
		if (!value) return;
		if (field === 'input') rule.input = value;
		else if (Number.isFinite(Number(value)))
			rule[field] = field === 'blend' ? Math.max(0, Number(value)) : Number(value);
		this.save();
	}
	setInput(name: string, e: Event) {
		const text = (e.target as HTMLInputElement).value.trim();
		if (!text) return;
		const value = Number(text);
		if (!Number.isFinite(value)) return;
		this.$set(this.inputs, name, value);
		const i = this.animation.transitions.findIndex(
			(t) => t.from === this.running && t.input === name && (t.op === '>' ? value > t.value : value < t.value)
		);
		if (i < 0) {
			this.show();
			return;
		}
		const rule = this.animation.transitions[i];
		this.playState(rule.to, rule.blend);
		this.lastRule = i;
	}
	fixed(piece: Piece) {
		return this.draft.fixed[piece.id] ?? piece.fixed;
	}
	toggleFixed() {
		if (!this.session.owner || !this.piece) return;
		this.$set(this.draft.fixed, this.part, !this.fixed(this.piece));
		this.save();
	}
	connected(id: string) {
		return this.draft.connections.some((edge) => edge.includes(this.part) && edge.includes(id));
	}
	toggleConnection(id: string) {
		if (!this.session.owner) return;
		if (this.connected(id))
			this.draft.connections = this.draft.connections.filter(
				(edge) => !(edge.includes(this.part) && edge.includes(id))
			);
		else this.draft.connections.push([this.part, id]);
		this.save();
	}
}
</script>
<style lang="scss" scoped>
.asset-overlay {
	position: absolute;
	top: 46px;
	right: 8px;
	bottom: 8px;
	width: 552px;
	max-width: 95vw;
	z-index: 50;
	display: flex;
	flex-direction: column;
	color: #b6c8dc;
	background-color: #1f2633;
	border: 1px solid #05070b;
	border-radius: 6px;
	font-size: 12px;
	line-height: 18px;
	pointer-events: auto;
	overflow: hidden;
	user-select: none;

	&.standalone {
		top: 90px;
	}
	strong {
		font-weight: 600;
		color: #f2f6fb;
	}
	.grow {
		flex: 1;
		min-width: 0;
		overflow: hidden;
	}
	.row,
	.bar,
	.tabs,
	.pins {
		display: flex;
		align-items: center;
	}
	.row,
	.bar {
		padding: 3px 8px;
	}
	.bar {
		background-color: #161924;
		padding: 3px 8px;
		border-bottom: 1px solid #05070b;
	}
	.wrap {
		flex-wrap: wrap;
	}
	button {
		font-size: 12px;
		color: #d7e3ef;
		cursor: pointer;
		background-color: #303c50;
		padding: 3px 8px;
		line-height: 16px;
		border: 1px solid transparent;
		border-radius: 4px;
		margin: 2px 3px;
	}
	button:hover {
		background-color: #435571;
	}
	button.active {
		color: #fff;
		background-color: #455369;
		border-color: #8194ae;
	}
	button.primary {
		color: #fff;
		background-color: #2566a8;
	}
	.node:focus-visible,
	button:focus-visible,
	input:focus-visible,
	textarea:focus-visible {
		outline: 1px solid #ffc878;
	}
	button.selected {
		border-color: #64b7ff;
		color: white;
	}
	button[disabled],
	input[disabled],
	textarea[disabled] {
		cursor: default;
		opacity: 0.55;
	}
	.camera label {
		display: flex;
		align-items: center;
		flex: 1;
		min-width: 0;
	}
	.camera input {
		width: 100%;
		min-width: 0;
		margin: 0 8px;
	}
	.tabs {
		background-color: #101620;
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
		border-bottom-color: #4ba2ff;
		background-color: #1d2837;
	}
	.contents {
		flex: 1;
		min-height: 0;
		overflow: auto;
	}
	.tag {
		color: #a6bad2;
		margin-right: 8px;
	}
	.build-target {
		text-align: center;
		margin: 0 6px;
	}
	.status,
	.hint,
	p {
		padding: 3px 10px;
		color: #a6bad2;
		font-size: 12px;
	}
	.status {
		user-select: text;
		overflow-wrap: anywhere;
		background-color: #121720;
		overflow: auto;
		max-height: 70px;
	}
	.section,
	.rule {
		padding: 4px;
		border-top: 1px solid #2e3b4e;
	}
	label {
		margin: 0 6px;
	}
	input {
		width: 80px;
		margin: 2px 5px;
	}
	label input {
		width: 94%;
		margin: 2px 0;
	}
	textarea.generated {
		height: 184px;
		white-space: pre;
	}
	textarea {
		width: 100%;
		box-sizing: border-box;
		user-select: text;
		height: 94px;
		font-family: monospace !important;
	}
	.swatch,
	.thumb {
		display: inline-block;
		width: 14px;
		height: 14px;
		vertical-align: middle;
		border-radius: 3px;
		margin-right: 5px;
	}
	.thumb {
		width: 38px;
		height: 38px;
	}
	.board {
		height: 186px;
		overflow: auto;
		background-color: #0d121b;
		background-image: linear-gradient(#17202c 1px, transparent 1px),
			linear-gradient(90deg, #17202c 1px, transparent 1px);
		background-size: 20px 20px;
		border-top: 1px solid #2e3b4e;
		border-bottom: 1px solid #2e3b4e;
	}
	.canvas {
		position: relative;
	}
	.node {
		position: absolute;
		width: 142px;
		background-color: #242e3e;
		border: 1px solid #4d627e;
		border-radius: 5px;
		overflow: hidden;
	}
	.head {
		display: flex;
		background-color: #3a4659;
		cursor: default;
		color: white;
		padding: 5px 8px;
		white-space: nowrap;
	}
	.head.movable {
		cursor: move;
	}
	.pins {
		padding: 3px;
		justify-content: space-between;
		align-items: flex-start;
	}
	.clip-name {
		margin: 4px;
		font-size: 11px;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.pin {
		display: block;
		margin: 2px 0;
		padding: 2px 6px;
		font-size: 11px;
		line-height: 16px;
	}
	.connected {
		color: #74e9cf;
	}
	.node.selected {
		border-color: #ffc878;
	}
	.live .head {
		background-color: #16695f;
	}
	.live {
		border-color: #53edc2;
	}
	.wire {
		position: absolute;
		height: 2px;
		transform-origin: 0 0;
		background-color: #75a7e4;
		pointer-events: none;
	}
	.wire.live {
		background-color: #53edc2;
	}
}
</style>
