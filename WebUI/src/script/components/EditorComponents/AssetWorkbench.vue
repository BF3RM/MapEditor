<template>
	<div
		class="asset-overlay"
		:class="{
			standalone,
			expanded: workspace || inspecting,
			maximized: workspace && maximized,
			narrow: workspace && narrow
		}"
		@keydown.esc.stop="escape"
		@keydown.stop
		@keyup.stop
		@wheel.stop
		@mousedown.stop
	>
		<div class="bar">
			<strong class="grow">{{ title }}</strong>
			<span v-if="asset">r{{ session.revision }} - {{ session.owner ? 'Owner' : 'Viewer' }}</span>
			<button v-if="inspecting" @click="setInspecting(false)">
				{{ asset ? 'Back to asset' : 'Close inspection' }}
			</button>
			<template v-else-if="workspace">
				<button :disabled="!canUndo" title="Undo (Ctrl+Z)" @click="undo">Undo</button>
				<button :disabled="!canRedo" title="Redo (Ctrl+Y)" @click="redo">Redo</button>
				<button :disabled="!hasGraph" title="Find nodes (Ctrl+F)" @click="find">Find</button>
				<button :aria-pressed="maximized" @click="toggleMaximize">
					{{ maximized ? 'Restore' : 'Maximize' }}
				</button>
				<button @click="setWorkspace(false)">Close graph</button>
			</template>
			<button v-else-if="hasGraph" @click="setWorkspace(true)">Open graph</button>
			<button v-if="!inspecting" @click="setInspecting(true)">Inspect game</button>
			<button @click="$emit('hide')">Hide</button>
		</div>
		<div v-show="!inspecting" class="status">{{ session.status || 'Waiting for Blender' }}</div>
		<!-- The asset view stays mounted while inspecting, so its graph, history and selection are kept. -->
		<GameInspection v-show="inspecting" ref="inspection" :left="split.left" :right="split.right" :narrow="narrow" />
		<div v-if="!asset" v-show="!inspecting" class="section">
			<strong>Preview a game asset</strong>
			<p>Choose Preview in Blender's Game Asset tab. The model and its materials will appear here.</p>
		</div>
		<div v-else v-show="!inspecting" class="workspace">
			<div
				v-if="workspace && narrow && !maximized"
				key="side-tabs"
				class="side-tabs tabs"
				:style="{ width: sideWidth('right') }"
			>
				<button :class="{ active: side === 'browser' }" @click="showSide('browser')">Preview</button>
				<button :class="{ active: side === 'details' }" @click="showSide('details')">Details</button>
			</div>
			<div
				v-show="showBrowser"
				key="browser"
				class="browser"
				:style="workspace ? { width: sideWidth('left') } : {}"
			>
				<div class="row wrap">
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
					<label
						>Orbit <input v-model.number="orbit" type="range" min="-180" max="180" @input="show()"
					/></label>
					<label>Tilt <input v-model.number="tilt" type="range" min="-90" max="90" @input="show()" /></label>
					<label
						>Zoom <input v-model.number="zoom" type="range" min="0.5" max="3" step="0.05" @input="show()"
					/></label>
					<button @click="fit">Fit</button>
				</div>
				<div v-if="renderTarget.id" class="row wrap">
					<span class="tag">Physics</span>
					<span class="grow" title="Picks and ragdoll run only on this client. Nothing is saved or shared.">{{
						pickText
					}}</span>
					<template v-if="session.physics.ragdoll">
						<button v-if="!session.ragdoll" @click="ragdoll(true)">Ragdoll</button>
						<button v-else class="active" @click="ragdoll(false)">Reset ragdoll</button>
						<span>Local only</span>
					</template>
				</div>
				<div v-if="workspace" ref="previewSlot" class="asset-preview-slot">
					<span v-if="!renderTarget.id" class="absent">
						No engine preview. The render target exists only in MapEditor in game.
					</span>
				</div>
				<div class="tabs">
					<button
						v-for="name in visibleTabs"
						:key="name"
						:class="{ active: tab === name }"
						@click="switchTab(name)"
					>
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
							<div class="row summary">
								<img
									v-if="material.texture"
									:src="material.texture"
									class="swatch"
									alt="Base texture"
								/>
								<span class="grow">
									{{ draft.scopes[slot] ? 'Editor override' : 'From Blender' }} -
									{{ material.texture ? 'Blender texture' : 'No texture' }}
								</span>
							</div>
							<div v-if="session.owner" class="row wrap">
								<span class="tag">Apply to</span>
								<button
									v-for="(label, scope) in scopes"
									:key="scope"
									:class="{ active: draft.scopes[slot] === scope }"
									@click="setScope(scope)"
								>
									{{ label }}
								</button>
								<button v-if="draft.scopes[slot]" @click="resetMaterial">Reset</button>
							</div>
						</template>
					</template>
					<template v-else-if="tab === 'Animation'">
						<div class="row wrap">
							<button
								v-for="clip in asset.clips"
								:key="clip.id"
								:class="{ active: clip.id === clipId }"
								:disabled="session.ragdoll"
								@click="selectClip(clip.id)"
							>
								{{ clip.name }}
							</button>
							<span v-if="!clip">Send named clips from Blender to create states.</span>
						</div>
						<div v-if="clip" class="row">
							<button
								class="primary"
								:disabled="session.ragdoll"
								@click="
									playing = !playing;
									show();
								"
							>
								{{ playing ? 'Pause' : 'Play' }}
							</button>
							<button :disabled="session.ragdoll" @click="playState(animation.initial)">Restart</button>
							<span class="grow">{{ session.frame + 1 }} / {{ clip.frames }} - {{ clip.rate }} fps</span>
							<button v-if="canEdit" @click="addState">+ State</button>
						</div>
						<div v-if="clip" class="row">
							<!-- Gameface renders range inputs as text fields, so the frame track is a div. -->
							<div
								class="clip-track grow"
								:class="{ disabled: session.ragdoll }"
								role="slider"
								:tabindex="session.ragdoll ? -1 : 0"
								aria-label="Clip frame"
								aria-valuemin="0"
								:aria-valuemax="clip.frames - 1"
								:aria-valuenow="session.frame"
								:aria-disabled="session.ragdoll"
								@mousedown="scrub"
								@keydown="scrubKey"
							>
								<div class="clip-track-bar"></div>
								<div class="clip-track-handle" :style="{ left: framePercent + '%' }"></div>
							</div>
						</div>
					</template>
					<template v-if="tab === 'Destruction'">
						<div class="row">
							<strong class="grow"
								>{{ asset.parts.length }} parts, {{ asset.colliders.length }} colliders</strong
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
						<div v-if="!canBreak" class="row note">
							{{
								renderTarget.id
									? 'This preview has no breakable model. Break and Replay are unavailable.'
									: 'No engine preview, so Break and Replay are unavailable.'
							}}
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
								{{ piece.name }} - {{ fixed(piece) ? 'Fixed' : 'Free' }}
							</button>
						</div>
						<template v-if="piece">
							<div class="row">
								<button v-if="session.owner" @click="toggleFixed">
									{{ fixed(piece) ? 'Release support' : 'Fix support' }}
								</button>
								<button
									class="primary"
									:disabled="fixed(piece) || session.ragdoll || !canBreak"
									@click="show('break')"
								>
									Break selected
								</button>
								<button @click="show('reset')">Reset</button>
								<button :disabled="session.ragdoll || !canBreak" @click="show('replay')">Replay</button>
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
			</div>
			<div v-if="splitters" key="left-splitter" class="splitter" @mousedown="resizeSide('left', $event)"></div>
			<!-- Keyed, so showing or hiding a splitter never patches the graph column into another element. -->
			<div key="center" class="center" :style="centerStyle">
				<template v-if="hasGraph">
					<GraphEditor
						ref="graph"
						:key="viewKey"
						:nodes="graphNodes"
						:edges="graphEdges"
						:selection="selection"
						:editable="canEdit"
						:movable="session.owner"
						:actions="graphActions"
						:can-connect="graphConnection"
						:view="savedView"
						@view="rememberView"
						@rename="rename"
						@select="selection = $event"
						@edit="edit"
						@undo="undo"
						@redo="redo"
						@problem="message = $event"
					>
						<template #body="{ node }">
							<div
								v-if="graph && hasInlineEditor(expressions[node.id])"
								class="inline"
								@mousedown.stop="selection = [node.id]"
							>
								<template v-if="expressions[node.id].value && expressions[node.id].op !== 'Color'">
									<input
										v-for="(value, i) in expressions[node.id].value"
										:key="i"
										type="number"
										step="0.05"
										:aria-label="channelLabel(expressions[node.id], i)"
										:title="channelLabel(expressions[node.id], i)"
										:value="Number(value.toPrecision(6))"
										:disabled="!canEdit"
										@change="setChannel(expressions[node.id], i, $event)"
									/>
									<span
										v-if="expressions[node.id].value.length >= 3"
										class="swatch"
										:style="{ backgroundColor: paint(expressions[node.id].value) }"
									></span>
								</template>
								<span
									v-else-if="expressions[node.id].value"
									class="swatch"
									:title="expressions[node.id].value.join(', ')"
									:style="{ backgroundColor: paint(expressions[node.id].value) }"
								></span>
								<input
									v-if="expressions[node.id].components !== undefined"
									class="components"
									aria-label="Components"
									title="Components, such as a, rgb or zyx"
									:value="expressions[node.id].components"
									:disabled="!canEdit"
									@change="setComponents(expressions[node.id], $event)"
								/>
								<select
									v-if="expressions[node.id].texture !== undefined"
									aria-label="Texture"
									:value="expressions[node.id].texture"
									:disabled="!canEdit"
									@change="setTexture(expressions[node.id], $event)"
								>
									<option v-for="name in textures" :key="name" :value="name">{{ name }}</option>
									<option
										v-if="!textures.includes(expressions[node.id].texture)"
										:value="expressions[node.id].texture"
									>
										{{ expressions[node.id].texture }} (missing)
									</option>
								</select>
								<span
									v-if="expressions[node.id].code !== undefined"
									class="code"
									:title="expressions[node.id].code"
									>{{ expressions[node.id].code.trim().split('\n')[0] || 'No code' }}</span
								>
							</div>
							<span v-else-if="!graph" class="clip-name">{{ clipName(stateClip(node.id)) }}</span>
						</template>
					</GraphEditor>
					<div class="hint">{{ hint }}</div>
				</template>
				<div v-else-if="workspace" class="hint">
					Choose a material slot or an animation clip to show its graph.
				</div>
			</div>
			<div v-if="splitters" key="right-splitter" class="splitter" @mousedown="resizeSide('right', $event)"></div>
			<div
				v-show="showDetails"
				key="details"
				class="details"
				:style="workspace ? { width: sideWidth('right') } : {}"
			>
				<template v-if="hasGraph">
					<p v-if="graph && legacy[slot]">
						Saved before typed graphs. The first edit saves it as a typed graph with the same result.
					</p>
					<div v-if="workspace && !selectedNode && !currentState" class="hint">
						Select a node to show its details.
					</div>
					<div v-if="selectedNode" class="section">
						<div class="row">
							<strong class="grow">{{ operationLabel(selectedNode.op) }} - {{ material.name }}</strong>
							<button v-if="canEdit && selectedNode.id !== graph.output" @click="removeNode">
								Remove node
							</button>
						</div>
						<p v-if="!isSupported(selectedNode)">
							The material compiler does not support this node. It stays in the project and is not
							compiled while Surface does not use it.
						</p>
						<p v-else-if="selectedNode.op === 'Color' || selectedNode.op === 'MaterialColor'">
							Kept from an earlier graph. New graphs use Vector and Custom.
						</p>
						<div class="row" v-if="selectedNode.value">
							<label v-for="(value, i) in selectedNode.value" :key="i" class="grow">
								{{ channelLabel(selectedNode, i) }}
								<input
									type="number"
									step="0.05"
									:value="Number(value.toPrecision(6))"
									:disabled="!canEdit"
									@change="setChannel(selectedNode, i, $event)"
								/>
							</label>
							<span
								v-if="selectedNode.value.length >= 3"
								class="thumb"
								:style="{ backgroundColor: paint(selectedNode.value) }"
							></span>
						</div>
						<div class="row" v-if="selectedNode.op === 'Vector' && canEdit">
							<span class="grow">Components</span>
							<button
								v-for="width in [2, 3, 4]"
								:key="width"
								:class="{ active: selectedNode.value.length === width }"
								@click="setWidth(selectedNode, width)"
							>
								{{ width }}
							</button>
						</div>
						<div class="row" v-if="selectedNode.components !== undefined">
							<span class="grow">Components: up to four of x, y, z, w or r, g, b, a</span>
							<input
								class="components"
								:value="selectedNode.components"
								:disabled="!canEdit"
								aria-label="Components"
								@change="setComponents(selectedNode, $event)"
							/>
						</div>
						<template v-if="selectedNode.texture !== undefined">
							<div class="row">
								<span class="grow">Texture</span>
								<select
									:value="selectedNode.texture"
									:disabled="!canEdit"
									aria-label="Texture"
									@change="setTexture(selectedNode, $event)"
								>
									<option v-for="name in textures" :key="name" :value="name">{{ name }}</option>
									<option
										v-if="!textures.includes(selectedNode.texture)"
										:value="selectedNode.texture"
									>
										{{ selectedNode.texture }} (missing)
									</option>
								</select>
							</div>
							<p v-if="!textures.length">
								This slot has no Blender texture. Assign an image in Blender to sample Diffuse.
							</p>
						</template>
						<template v-if="selectedNode.code !== undefined">
							<p v-if="selectedNode.op === 'Custom'">
								Return a float4 color. Color is the connected input and UV is the mesh texture
								coordinate. Press Ctrl+Enter to apply.
							</p>
							<p v-else>
								Return a float4 color from UV, the mesh texture coordinate. Press Ctrl+Enter to apply.
							</p>
							<textarea
								aria-label="Custom shader code"
								spellcheck="false"
								:disabled="!canEdit"
								:value="selectedNode.code"
								@change="saveCode(selectedNode, $event)"
								@keydown.ctrl.enter.prevent="saveCode(selectedNode, $event)"
							></textarea>
						</template>
						<div v-for="pin in pinDetails" :key="pin.key" class="row" :class="{ problem: pin.problem }">
							<span class="tag">{{ pin.label }}</span>
							<span class="grow">{{ pin.text }}</span>
						</div>
						<template v-if="selectedNode.id === graph.output">
							<div class="row"><strong>Not available in this pass</strong></div>
							<div v-for="group in unavailableGroups" :key="group.reason" class="unavailable">
								<span class="tag">{{ group.names }}</span>
								<span>{{ group.reason }}</span>
							</div>
						</template>
					</div>
					<template v-if="currentState">
						<div class="row">
							<input
								ref="stateName"
								class="grow"
								:value="currentState.name"
								:disabled="!canEdit"
								@change="renameState"
								aria-label="State name"
							/>
						</div>
						<div class="row wrap">
							<button :disabled="session.ragdoll" @click="playState(currentState.id)">Run state</button>
							<template v-if="canEdit">
								<button @click="setStart">Set start</button>
								<button :disabled="currentState.clip === clipId" @click="assignClip">
									Assign clip
								</button>
								<button @click="removeNode">Remove</button>
							</template>
						</div>
					</template>
					<template v-if="tab === 'Animation'">
						<div
							v-for="(rule, i) in animation.transitions"
							:key="'rule' + i"
							class="rule"
							:class="{ live: lastRule === i }"
						>
							<div class="row">
								<strong class="grow">{{ stateName(rule.from) }} to {{ stateName(rule.to) }}</strong>
								<button v-if="canEdit" @click="edit({ kind: 'disconnect', edges: ['t' + i] })">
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
								<button :disabled="!canEdit" @click="toggleOperator(rule)">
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
							</div>
							<div class="row">
								<span class="grow">Blend (s)</span>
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
							<span class="tag grow">Live input - {{ name }}</span>
							<input
								type="number"
								step="0.1"
								:value="inputs[name] || 0"
								:disabled="session.ragdoll"
								@input="setInput(name, $event)"
								:aria-label="name"
							/>
						</div>
					</template>
				</template>
			</div>
		</div>
		<div v-if="asset" v-show="!inspecting" class="bar">
			<button @click="cancel">Cancel preview</button>
			<span v-if="incomplete" class="grow">Connect Surface Diffuse for {{ incomplete.name }}.</span>
			<span v-else class="grow tag build-target">MP_Subway</span>
			<button v-if="session.owner" class="primary" :disabled="!!incomplete" @click="build">
				Build local mod
			</button>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import {
	session,
	connect,
	publish,
	preview,
	build,
	close,
	resizePreview,
	pickPreview,
	ragdollPreview
} from '@/script/modules/AssetSession';
import {
	AnimationGraph,
	MaterialGraph,
	LegacyGraph,
	ExpressionNode,
	ExpressionLink,
	NodePosition,
	ClipState,
	Transition,
	operations,
	unavailable,
	isTyped,
	isSupported,
	operationLabel,
	pinLabel,
	displayType,
	nodePins,
	creatableOperations,
	compatibleInput,
	compatibleOutput,
	createNode,
	createMaterialGraph,
	fromLegacy,
	legacyWithLayout,
	connectNodes,
	connectionProblem,
	newLinkId
} from '@/script/modules/AssetGraph';
import GraphEditor from './GraphEditor.vue';
import GameInspection from './GameInspection.vue';
import type { GraphAction, GraphEdge, GraphEdit, GraphNode, GraphView, PinRef } from '@/script/modules/Graph';

import { renderTarget } from '@/script/modules/AssetPreview';
import type { Asset, Piece, Clip, Material } from '@/script/modules/AssetPreview';

function emptyDraft() {
	return {
		colors: {} as Record<string, number[]>,
		scopes: {} as Record<string, string>,
		fixed: {} as Record<string, boolean>,
		connections: [] as string[][],
		graphs: {} as Record<string, MaterialGraph>,
		sources: {} as Record<string, string>,
		animation: { states: [], transitions: [], initial: '' } as AnimationGraph
	};
}

// Workspace split and graph views stay on this client. Gameface keeps localStorage for the current client run only.
const preferencesKey = 'mapeditor.assetWorkspace';
const preferences = loadPreferences();
let preferencesTimer = 0;

function loadPreferences() {
	const defaults = { left: 360, right: 320, views: {} as Record<string, GraphView> };
	try {
		const saved = JSON.parse(window.localStorage.getItem(preferencesKey) || '{}');
		return {
			left: Number.isFinite(saved.left) ? saved.left : defaults.left,
			right: Number.isFinite(saved.right) ? saved.right : defaults.right,
			views: saved.views && typeof saved.views === 'object' ? saved.views : defaults.views
		};
	} catch {
		return defaults;
	}
}

function savePreferences() {
	window.clearTimeout(preferencesTimer);
	preferencesTimer = window.setTimeout(() => {
		try {
			window.localStorage.setItem(preferencesKey, JSON.stringify(preferences));
		} catch {
			// Without storage the preferences last until the WebUI reloads.
		}
	}, 300);
}

// Positions removed, so an edit that only moved nodes compares equal.
function withoutLayout(document: string) {
	const graph = JSON.parse(document);
	delete graph.layout;
	for (const node of graph.nodes || graph.states) {
		delete node.x;
		delete node.y;
	}
	return JSON.stringify(graph);
}

@Component({ components: { GraphEditor, GameInspection } })
export default class AssetWorkbench extends Vue {
	standalone = !!document.getElementById('standalone-bar');
	session = session;
	build = build;
	tabs = ['Materials', 'Animation', 'Destruction'];
	views = { map: 'Map', inspect: 'Inspect', firstPerson: 'First person' };
	scopes = { selection: 'Selection', model: 'Model', material: 'Every use' };
	operationLabel = operationLabel;
	isSupported = isSupported;
	draft = emptyDraft();
	// Slots still saved in the form before typed graphs. Saves keep that form until the slot's first semantic edit.
	legacy: Record<string, { graph?: LegacyGraph; source?: string }> = {};
	tab = 'Materials';
	slot = '';
	part = '';
	view = 'inspect';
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
	panX = 0;
	panY = 0;
	mesh = true;
	collision = false;
	supports = false;
	clipId = '';
	playing = false;
	running = '';
	lastRule = -1;
	inputs: Record<string, number> = {};
	selection: string[] = [];
	message = '';
	stopDrag: (() => void) | null = null;
	history: Record<string, { undo: string[]; redo: string[] }> = {};
	renderTarget = renderTarget;
	workspace = false;
	inspecting = false;
	maximized = false;
	narrow = window.innerWidth < 1200;
	side = 'browser';
	split = { left: preferences.left, right: preferences.right };
	clipboard: { kind: string; document: string } | null = null;
	slotObserver: ResizeObserver | null = null;
	observedSlot: HTMLElement | null = null;

	get asset(): Asset | null {
		return this.session.asset;
	}
	get title() {
		if (this.inspecting) return 'Game inspection';
		if (!this.asset) return 'Asset authoring';
		if (!this.workspace) return this.asset.name;
		const document = this.graph ? this.material?.name : this.tab === 'Animation' ? 'Animation' : '';
		return ['Assets', this.asset.name, document].filter(Boolean).join(' / ');
	}
	get hasGraph() {
		return !!this.graph || (this.tab === 'Animation' && !!this.clip);
	}
	get visibleTabs() {
		return this.workspace ? ['Materials', 'Animation'] : this.tabs;
	}
	get showBrowser() {
		return !this.workspace || (!this.maximized && (!this.narrow || this.side === 'browser'));
	}
	get showDetails() {
		return !this.workspace || (!this.maximized && (!this.narrow || this.side === 'details'));
	}
	get splitters() {
		return this.workspace && !this.narrow && !this.maximized;
	}
	get centerStyle() {
		return this.workspace && this.narrow && !this.maximized ? { marginRight: this.sideWidth('right') } : {};
	}
	get viewKey() {
		return (this.asset?.id || '') + '/' + this.documentKey;
	}
	get savedView() {
		return preferences.views[this.viewKey] || null;
	}
	get canUndo() {
		return this.session.owner && !!this.history[this.documentKey]?.undo.length;
	}
	get canRedo() {
		return this.session.owner && !!this.history[this.documentKey]?.redo.length;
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
	get incomplete() {
		return this.asset?.materials.find((m) => {
			const graph = this.draft.graphs[m.id];
			const linked = graph?.links.some((link) => link.to === graph.output && link.input === 'diffuse');
			return this.draft.scopes[m.id] && graph && !this.legacy[m.id] && !linked;
		});
	}
	get nodes(): NodePosition[] {
		const graph = this.graph;
		if (!graph) return this.animation.states;
		return graph.nodes.map((node) => {
			const position = graph.layout.nodes[node.id] || [0, 0];
			return { id: node.id, x: position[0], y: position[1] };
		});
	}
	get expressions() {
		const nodes: Record<string, ExpressionNode> = {};
		for (const node of this.graph?.nodes || []) nodes[node.id] = node;
		return nodes;
	}
	// One row per reason, so the Surface inputs that share one are listed together.
	get unavailableGroups() {
		const groups: { reason: string; names: string }[] = [];
		for (const item of unavailable) {
			const name = item.input ? pinLabel(item.input) : operationLabel(item.op);
			const group = groups.find((g) => g.reason === item.reason);
			if (group) group.names += ', ' + name;
			else groups.push({ reason: item.reason, names: name });
		}
		return groups;
	}
	get textures() {
		return this.material?.texture ? ['Diffuse'] : [];
	}
	// The failed save's Rime diagnostic, when it belongs to this slot.
	get diagnostic() {
		const error = this.session.error;
		return this.graph && error && error.slot === this.slot ? error : null;
	}
	get pinDetails() {
		const graph = this.graph;
		const node = this.selectedNode;
		if (!graph || !node) return [];
		return nodePins(graph, node).inputs.map((pin) => {
			const link = graph.links.find((l) => l.to === node.id && l.input === pin.key);
			const source = link && graph.nodes.find((n) => n.id === link.from);
			let text = 'Not linked';
			if (link) {
				text = source
					? 'From ' + operationLabel(source.op) + ' - ' + pinLabel(link.output)
					: 'From missing node ' + link.from;
			} else if (pin.default === 'uv0') {
				text = 'Default: texture coordinate set 0';
			} else if (pin.default) {
				text = 'Default: ' + pin.default;
			}
			const problem = this.diagnostic?.node === node.id && this.diagnostic.pin === pin.key;
			return { key: pin.key, label: pinLabel(pin.key), text: problem ? this.diagnostic!.message : text, problem };
		});
	}
	get primary() {
		return this.selection[this.selection.length - 1] || '';
	}
	get selectedNode() {
		return this.graph?.nodes.find((n) => n.id === this.primary);
	}
	get currentState() {
		return this.tab === 'Animation' && this.animation.states.find((s) => s.id === this.primary);
	}
	get documentKey() {
		return this.graph ? 'material:' + this.slot : 'animation';
	}
	get graphNodes(): GraphNode[] {
		const graph = this.graph;
		if (graph) {
			return graph.nodes.map((node) => {
				const pins = nodePins(graph, node);
				const pin = (p: { key: string; type: string }) => ({
					key: p.key,
					label: pinLabel(p.key),
					type: displayType(p.type)
				});
				const position = graph.layout.nodes[node.id] || [0, 0];
				let badge: string | undefined;
				if (this.diagnostic?.node === node.id) badge = 'Error';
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
		return this.animation.states.map((state) => ({
			id: state.id,
			title: state.name,
			x: state.x,
			y: state.y,
			inputs: [{ key: 'in', label: 'In', type: 'state' }],
			outputs: [{ key: 'out', label: 'Out', type: 'state' }],
			badge: this.animation.initial === state.id ? 'Start' : undefined,
			live: this.running === state.id
		}));
	}
	get graphEdges(): GraphEdge[] {
		if (this.graph) {
			return this.graph.links.map((link) => ({
				id: link.id,
				from: link.from,
				output: link.output,
				to: link.to,
				input: link.input
			}));
		}
		return this.animation.transitions.map((rule, i) => ({
			id: 't' + i,
			from: rule.from,
			output: 'out',
			to: rule.to,
			input: 'in',
			label: rule.input + ' ' + rule.op + ' ' + rule.value,
			live: this.lastRule === i
		}));
	}
	get inputNames() {
		return Array.from(new Set(this.animation.transitions.map((t) => t.input)));
	}
	get canBreak() {
		return !!this.renderTarget.id && this.session.physics.breakable;
	}
	get canEdit() {
		return this.session.owner && (this.tab !== 'Materials' || !!this.draft.scopes[this.slot]);
	}
	get hint() {
		if (this.message) return this.message;
		if (this.diagnostic) {
			const at = [this.diagnostic.node, this.diagnostic.pin].filter(Boolean).join(' - ');
			return (at ? at + ': ' : '') + this.diagnostic.message;
		}
		if (!this.session.owner) return 'Viewing the shared asset';
		if (!this.canEdit) return 'Select where to apply changes before editing the graph.';
		if (!this.nodes.length) return 'Select a clip and add a state.';
		return this.graph
			? 'Drag from a pin to connect. Right-click or Tab to add a node. Alt-click a pin to disconnect.'
			: 'Drag from Out to In to add a transition. Change live inputs to run rules.';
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
		this.panX = options.panX;
		this.panY = options.panY;
		this.part = options.part || '';
	}

	@Watch('asset', { immediate: true })
	receive(a: Asset | null, previous?: Asset) {
		if (!a) return;
		this.message = '';
		if (a.id !== previous?.id) {
			this.playing = false;
			this.running = '';
			this.lastRule = -1;
			this.inputs = {};
			this.selection = [];
			this.history = {};
		}
		const draft = Object.assign(emptyDraft(), JSON.parse(JSON.stringify(a.editor || {})));
		const legacy: AssetWorkbench['legacy'] = {};
		for (const m of a.materials) {
			const saved: MaterialGraph | LegacyGraph | undefined = draft.graphs[m.id];
			const source = draft.sources[m.id];
			if (saved && isTyped(saved)) {
				if (!saved.layout) saved.layout = { nodes: {} };
				continue;
			}
			if (!saved && source === undefined) continue;
			legacy[m.id] = { graph: saved, source };
			draft.graphs[m.id] = fromLegacy(saved, source, !!m.texture);
		}
		this.legacy = legacy;
		this.draft = draft;
		if (!this.material) this.slot = a.materials[0]?.id || '';
		if (!this.piece) this.part = a.parts[0]?.id || '';
		if (!this.clip) this.clipId = a.clips[0]?.id || '';
		if (!this.animation.states.some((s) => s.id === this.running)) this.running = this.animation.initial;
		const state = this.animation.states.find((s) => s.id === this.running);
		if (state && a.clips.some((c) => c.id === state.clip)) this.clipId = state.clip;
		this.ensureGraph();
		this.selection = this.selection.filter((id) => this.nodes.some((node) => node.id === id));
		if (!this.selection.length && this.nodes.length) this.selection = [this.nodes[0].id];
		if (this.session.owner) this.show(undefined, Math.min(this.session.frame, (this.clip?.frames || 1) - 1));
	}

	// Escape leaves maximize first. It never closes the workspace, so a stray Escape in the graph keeps the layout.
	escape() {
		if (this.inspecting) return;
		if (this.workspace && this.maximized) this.toggleMaximize();
		else if (!this.workspace) this.$emit('hide');
	}
	mounted() {
		connect();
		window.addEventListener('resize', this.windowResized);

		// Gameface can lay out the preview slot frames after relayout() measures it, and rows above it, such as
		// Physics, come and go. Watching the slot itself keeps the docked preview on it. A splitter drag resizes
		// the slot on every move, so it measures once when the drag ends.
		if (typeof ResizeObserver !== 'undefined') {
			this.slotObserver = new ResizeObserver(() => {
				if (!this.stopDrag) resizePreview();
			});
		}
	}
	updated() {
		const slot = (this.$refs.previewSlot as HTMLElement | undefined) || null;
		if (!this.slotObserver || slot === this.observedSlot) return;
		this.slotObserver.disconnect();
		if (slot) this.slotObserver.observe(slot);
		this.observedSlot = slot;
	}
	beforeDestroy() {
		this.stopDrag?.();
		this.slotObserver?.disconnect();
		window.removeEventListener('resize', this.windowResized);
		close();
	}
	windowResized() {
		const narrow = window.innerWidth < 1200;
		if (narrow === this.narrow) return;
		this.narrow = narrow;
		this.relayout();
	}
	setWorkspace(open: boolean) {
		this.workspace = open;
		this.maximized = false;
		this.relayout(open);
	}
	// Focus leaves the view being hidden, so its graph shortcuts cannot edit while the other view shows.
	setInspecting(open: boolean) {
		(document.activeElement as HTMLElement | null)?.blur();
		this.inspecting = open;
		this.relayout(true);
	}
	toggleMaximize() {
		this.maximized = !this.maximized;
		this.relayout(true);
	}
	showSide(side: string) {
		this.side = side;
		this.relayout();
	}
	sideWidth(side: 'left' | 'right') {
		return (this.narrow ? this.split.right : this.split[side]) + 'px';
	}
	// Runs after the layout change has applied. Gameface runs animation callbacks before layout, so wait two frames.
	relayout(focus = false) {
		this.$emit('layout', {
			expanded: this.workspace || this.inspecting,
			preview: this.showBrowser && !this.inspecting
		});
		requestAnimationFrame(() =>
			requestAnimationFrame(() => {
				const graph = (this.inspecting ? this.$refs.inspection : this.$refs.graph) as
					| GameInspection
					| GraphEditor
					| undefined;
				graph?.resized();
				if (focus) graph?.focus();
				resizePreview();
			})
		);
	}
	resizeSide(side: 'left' | 'right', e: MouseEvent) {
		if (e.button !== 0) return;
		const start = this.split[side];
		const total = (this.$el as HTMLElement).clientWidth;
		const graph = this.$refs.graph as GraphEditor | undefined;
		this.trackDrag(
			e,
			(dx) => {
				const width = start + (side === 'left' ? dx : -dx);
				const other = this.split[side === 'left' ? 'right' : 'left'];
				this.split[side] = Math.round(Math.max(220, Math.min(width, total * 0.45, total - other - 360)));
				this.$nextTick(() => graph?.resized());
			},
			() => {
				preferences.left = this.split.left;
				preferences.right = this.split.right;
				savePreferences();
				resizePreview();
			}
		);
	}
	rememberView(view: GraphView) {
		preferences.views[this.viewKey] = view;
		savePreferences();
	}
	find() {
		(this.$refs.graph as GraphEditor | undefined)?.openFind();
	}
	rename(id: string) {
		if (this.tab !== 'Animation') return;
		this.selection = [id];
		if (this.workspace && this.narrow) this.showSide('details');
		this.$nextTick(() => {
			const input = this.$refs.stateName as HTMLInputElement | undefined;
			input?.focus();
			input?.select();
		});
	}
	cancel() {
		this.$emit('close');
	}

	switchTab(name: string) {
		this.tab = name;
		this.message = '';
		this.selection = this.nodes.length ? [this.nodes[0].id] : [];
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
				createMaterialGraph(this.draft.colors[this.slot] || this.material.color, !!this.material.texture)
			);
		}
	}
	setScope(scope: string) {
		if (!this.session.owner || this.draft.scopes[this.slot] === scope) return;
		this.$set(this.draft.scopes, this.slot, scope);
		this.save();
	}
	save() {
		if (!this.session.owner) return;
		const editor = JSON.parse(JSON.stringify(this.draft));
		for (const id of Object.keys(editor.graphs)) {
			const legacy = this.legacy[id];
			if (legacy) {
				if (legacy.graph) editor.graphs[id] = legacyWithLayout(legacy.graph, editor.graphs[id]);
				else delete editor.graphs[id];
			} else if (!editor.scopes[id]) {
				delete editor.graphs[id];
			} else {
				delete editor.sources[id];
			}
		}
		publish(editor);
	}
	inspect() {
		this.view = 'inspect';
		this.mesh = true;
		this.fit();
	}
	fit() {
		this.orbit = 0;
		this.tilt = 0;
		this.zoom = 1;
		this.panX = 0;
		this.panY = 0;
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
			panX: this.panX,
			panY: this.panY,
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
		this.$delete(this.draft.sources, this.slot);
		this.$delete(this.legacy, this.slot);
		this.chooseSlot(this.slot);
		this.save();
	}
	channelLabel(node: ExpressionNode, i: number) {
		if (node.op === 'Scalar') return 'Value';
		return (node.op === 'Color' ? 'RGBA' : 'XYZW')[i];
	}
	hasInlineEditor(node: ExpressionNode) {
		const editable = node.value || node.components !== undefined || node.texture !== undefined;
		return isSupported(node) && (editable || node.code !== undefined);
	}
	setChannel(node: ExpressionNode, i: number, e: Event) {
		const text = (e.target as HTMLInputElement).value.trim();
		const value = Number(text);
		const values = node.value;
		if (!text || !values || !Number.isFinite(value) || values[i] === value) return;
		this.change(false, () => {
			this.$set(values, i, value);
		});
	}
	setWidth(node: ExpressionNode, width: number) {
		const values = node.value || [];
		if (values.length === width) return;
		this.change(false, () => {
			node.value = Array.from({ length: width }, (_, i) => values[i] ?? values[values.length - 1] ?? 1);
		});
	}
	setComponents(node: ExpressionNode, e: Event) {
		const input = e.target as HTMLInputElement;
		const components = input.value.trim().toLowerCase();
		if (!/^([xyzw]{1,4}|[rgba]{1,4})$/.test(components)) {
			input.value = node.components || '';
			this.message = 'Use up to four of x, y, z, w or of r, g, b, a, such as a or zyx.';
			return;
		}
		if (components === node.components) return;
		this.change(false, () => {
			node.components = components;
		});
	}
	setTexture(node: ExpressionNode, e: Event) {
		const texture = (e.target as HTMLSelectElement).value;
		if (texture === node.texture) return;
		this.change(false, () => {
			node.texture = texture;
		});
	}
	saveCode(node: ExpressionNode, e: Event) {
		const code = (e.target as HTMLTextAreaElement).value;
		if (code === node.code) return;
		this.change(false, () => {
			node.code = code;
		});
	}

	stateClip(id: string) {
		return this.animation.states.find((state) => state.id === id)?.clip || '';
	}
	graphActions(pin?: PinRef): GraphAction[] {
		if (!this.graph) {
			return (this.asset?.clips || []).map((clip) => ({
				key: clip.id,
				label: clip.name,
				category: 'State',
				keywords: 'clip animation'
			}));
		}
		const node = pin && this.expressions[pin.node];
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
		if (this.graph) return connectionProblem(this.graph, output.node, output.pin, input.node, input.pin);
		return output.node === input.node ? 'A state cannot transition to itself.' : '';
	}
	documentJson() {
		return JSON.stringify(this.graph || this.animation);
	}
	restore(document: string) {
		if (this.graph) this.$set(this.draft.graphs, this.slot, JSON.parse(document));
		else this.draft.animation = JSON.parse(document);
		this.selection = this.selection.filter((id) => this.nodes.some((node) => node.id === id));
	}
	// Layout is saved without compiling. Moves in a material without a scope stay local.
	commit(layout: boolean) {
		if (this.graph && !this.canEdit) return;
		if (this.graph && !layout) this.$delete(this.legacy, this.slot);
		this.save();
	}
	// apply returns a problem message to reject the edit.
	change(layout: boolean, apply: () => string | void) {
		if (!(layout ? this.session.owner : this.canEdit)) return;
		const before = this.documentJson();
		this.message = '';
		const problem = apply();
		if (typeof problem === 'string' && problem) {
			this.restore(before);
			this.message = problem;
			return;
		}
		if (this.documentJson() === before) return;
		if (!this.history[this.documentKey]) this.$set(this.history, this.documentKey, { undo: [], redo: [] });
		const history = this.history[this.documentKey];
		history.undo.push(before);
		if (history.undo.length > 100) history.undo.shift();
		history.redo = [];
		this.commit(layout);
	}
	undo() {
		this.step('undo', 'redo');
	}
	redo() {
		this.step('redo', 'undo');
	}
	step(from: 'undo' | 'redo', to: 'undo' | 'redo') {
		const history = this.history[this.documentKey];
		const document = history?.[from][history[from].length - 1];
		if (document === undefined) return;
		const current = this.documentJson();
		const layout = withoutLayout(document) === withoutLayout(current);
		if (!(layout ? this.session.owner : this.canEdit)) return;
		history[from].pop();
		history[to].push(current);
		this.restore(document);
		this.lastRule = -1;
		this.commit(layout);
	}
	edit(edit: GraphEdit) {
		if (edit.kind === 'copy' || edit.kind === 'cut') {
			const document = this.copied(edit.nodes);
			if (document) this.clipboard = { kind: this.documentKind, document };
			if (edit.kind === 'copy') return;
			edit = { kind: 'delete', nodes: edit.nodes, edges: [] };
		}
		const current = edit;
		this.change(current.kind === 'move', () => {
			if (current.kind === 'paste') {
				if (this.clipboard?.kind === this.documentKind) this.insert(this.clipboard.document, current);
				return;
			}
			if (current.kind === 'duplicate') {
				const document = this.copied(current.nodes);
				if (document) this.insert(document);
				return;
			}
			return this.graph ? this.editMaterial(this.graph, current) : this.editAnimation(current);
		});
	}
	get documentKind() {
		return this.graph ? 'material' : 'animation';
	}
	newId(taken: string[] = []) {
		let n = this.nodes.length + 1;
		while (this.nodes.some((node) => node.id === 'n' + n) || taken.includes('n' + n)) n++;
		return 'n' + n;
	}
	newPosition() {
		const list = this.nodes;
		let x = 24;
		let y = 22;
		while (list.some((pos) => Math.abs(pos.x - x) < 150 && Math.abs(pos.y - y) < 92)) {
			x += 160;
			if (x > 350) {
				x = 24;
				y += 102;
			}
		}
		return { x, y };
	}
	setPositions(nodes: NodePosition[], positions: { id: string; x: number; y: number }[]) {
		for (const position of positions) {
			const node = nodes.find((n) => n.id === position.id);
			if (!node) continue;
			node.x = position.x;
			node.y = position.y;
		}
	}
	// The mandatory Material node is never copied. Only wiring inside the selection is kept.
	copied(ids: string[]) {
		const graph = this.graph;
		if (graph) {
			const nodes = graph.nodes.filter((node) => ids.includes(node.id) && node.id !== graph.output);
			const kept = nodes.map((node) => node.id);
			const links = graph.links.filter((link) => kept.includes(link.from) && kept.includes(link.to));
			const positions = this.nodes.filter((node) => kept.includes(node.id));
			return nodes.length ? JSON.stringify({ nodes, links, positions }) : '';
		}
		const states = this.animation.states.filter((state) => ids.includes(state.id));
		const transitions = this.animation.transitions.filter(
			(rule) => ids.includes(rule.from) && ids.includes(rule.to)
		);
		return states.length ? JSON.stringify({ states, transitions }) : '';
	}
	insert(document: string, at?: { x: number; y: number }) {
		const copied = JSON.parse(document);
		const nodes: NodePosition[] = copied.positions || copied.states;
		const edges: { from: string; to: string }[] = copied.links || copied.transitions;
		const dx = at ? at.x - Math.min(...nodes.map((node) => node.x)) : 30;
		const dy = at ? at.y - Math.min(...nodes.map((node) => node.y)) : 30;
		const ids: Record<string, string> = {};
		for (const node of nodes) {
			ids[node.id] = this.newId(Object.values(ids));
			node.id = ids[node.id];
			node.x += dx;
			node.y += dy;
		}
		for (const edge of edges) {
			edge.from = ids[edge.from];
			edge.to = ids[edge.to];
		}
		const graph = this.graph;
		if (graph) {
			for (const node of copied.nodes as ExpressionNode[]) {
				node.id = ids[node.id];
				graph.nodes.push(node);
			}
			for (const node of nodes) this.$set(graph.layout.nodes, node.id, [node.x, node.y]);
			for (const link of edges as ExpressionLink[]) {
				link.id = newLinkId(graph);
				graph.links.push(link);
			}
		} else {
			this.animation.states.push(...(nodes as ClipState[]));
			this.animation.transitions.push(...(edges as Transition[]));
			if (!this.animation.initial) this.animation.initial = nodes[0].id;
		}
		this.selection = Object.values(ids);
	}
	editMaterial(graph: MaterialGraph, edit: GraphEdit): string {
		if (edit.kind === 'move') {
			for (const position of edit.positions) {
				this.$set(graph.layout.nodes, position.id, [position.x, position.y]);
			}
		} else if (edit.kind === 'connect') {
			return connectNodes(graph, edit.from, edit.output, edit.to, edit.input);
		} else if (edit.kind === 'reconnect') {
			graph.links = graph.links.filter((link) => link.id !== edit.edge);
			return connectNodes(graph, edit.from, edit.output, edit.to, edit.input);
		} else if (edit.kind === 'disconnect') {
			graph.links = graph.links.filter((link) => !edit.edges.includes(link.id));
		} else if (edit.kind === 'delete') {
			const removed = edit.nodes.filter((id) => id !== graph.output);
			graph.nodes = graph.nodes.filter((node) => !removed.includes(node.id));
			graph.links = graph.links.filter(
				(link) => !removed.includes(link.from) && !removed.includes(link.to) && !edit.edges.includes(link.id)
			);
			for (const id of removed) this.$delete(graph.layout.nodes, id);
			this.selection = this.selection.filter((id) => !removed.includes(id));
		} else if (edit.kind === 'create') {
			const operation = operations[edit.action];
			if (!operation) return 'Unknown operation ' + edit.action + '.';
			const node = createNode(operation.op, this.newId());
			graph.nodes.push(node);
			this.$set(graph.layout.nodes, node.id, [edit.x, edit.y]);
			this.selection = [node.id];
			const pin = edit.pin;
			const other = pin && this.expressions[pin.node];
			if (!pin || !other) return '';
			if (pin.direction === 'out') {
				const input = compatibleInput(operation, other, pin.pin);
				return input ? connectNodes(graph, pin.node, pin.pin, node.id, input.key) : '';
			}
			const output = compatibleOutput(operation, other, pin.pin);
			return output ? connectNodes(graph, node.id, output.key, pin.node, pin.pin) : '';
		}
		return '';
	}
	editAnimation(edit: GraphEdit): string {
		const a = this.animation;
		if (edit.kind === 'move') {
			this.setPositions(a.states, edit.positions);
			return '';
		}
		if (edit.kind === 'connect' || edit.kind === 'reconnect') {
			if (edit.from === edit.to) return 'A state cannot transition to itself.';
			if (edit.kind === 'connect') {
				a.transitions.push({ from: edit.from, to: edit.to, input: 'Speed', op: '>', value: 0.5, blend: 0.2 });
			} else {
				const rule = a.transitions[Number(edit.edge.slice(1))];
				rule.from = edit.from;
				rule.to = edit.to;
			}
		} else if (edit.kind === 'disconnect') {
			a.transitions = a.transitions.filter((rule, i) => !edit.edges.includes('t' + i));
		} else if (edit.kind === 'delete') {
			a.states = a.states.filter((state) => !edit.nodes.includes(state.id));
			a.transitions = a.transitions.filter(
				(rule, i) =>
					!edit.nodes.includes(rule.from) && !edit.nodes.includes(rule.to) && !edit.edges.includes('t' + i)
			);
			if (edit.nodes.includes(a.initial)) a.initial = a.states[0]?.id || '';
			if (edit.nodes.includes(this.running)) this.selectClip(this.clipId);
			this.selection = this.selection.filter((id) => !edit.nodes.includes(id));
		} else if (edit.kind === 'create') {
			const clip = this.asset?.clips.find((c) => c.id === edit.action);
			if (!clip) return 'Send named clips from Blender to create states.';
			const state: ClipState = { id: this.newId(), name: clip.name, clip: clip.id, x: edit.x, y: edit.y };
			a.states.push(state);
			if (!a.initial) a.initial = state.id;
			this.selection = [state.id];
			const pin = edit.pin;
			if (pin) {
				const from = pin.direction === 'out' ? pin.node : state.id;
				const to = pin.direction === 'out' ? state.id : pin.node;
				a.transitions.push({ from, to, input: 'Speed', op: '>', value: 0.5, blend: 0.2 });
			}
		}
		this.lastRule = -1;
		return '';
	}
	removeNode() {
		if (this.primary) this.edit({ kind: 'delete', nodes: [this.primary], edges: [] });
	}
	zoomPreview(e: WheelEvent) {
		if (!this.session.owner || this.view !== 'inspect' || !e.deltaY) return;
		const zoom = Math.round((this.zoom - Math.sign(e.deltaY) * 0.1) * 100) / 100;
		const next = Math.min(3, Math.max(0.5, zoom));
		if (next === this.zoom) return;
		this.zoom = next;
		this.show();
	}
	get pickText() {
		const pick = session.pick;
		if (!pick) return 'Click the model to pick its collision.';
		if (!pick.kind) return 'Pick: no hit';
		const distance = (pick.distance || 0).toFixed(2) + ' m';
		return pick.kind === 'bone' ? `Pick: bone ${pick.name}, ${distance}` : `Pick: world collision, ${distance}`;
	}
	ragdoll(start: boolean) {
		ragdollPreview(start);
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
		if (e.button === 0) this.pickOnClick(e);
		if (!this.session.owner || this.view !== 'inspect' || (e.button !== 0 && e.button !== 2)) return;
		const { orbit, tilt, panX, panY, zoom } = this;
		const image = e.currentTarget as HTMLElement;
		const degrees = 180 / image.clientWidth;
		const height = image.clientHeight * zoom;
		let frame = 0;
		let dx = 0;
		let dy = 0;
		const apply = () => {
			frame = 0;
			if (e.button === 2) {
				this.panX = panX + dx / height;
				this.panY = panY + dy / height;
			} else {
				const angle = orbit - dx * degrees;
				const yaw = Math.round(angle - 360 * Math.floor((angle + 180) / 360));
				const pitch = Math.round(Math.max(-90, Math.min(90, tilt + dy * degrees)));
				if (yaw === this.orbit && pitch === this.tilt) return;
				this.orbit = yaw;
				this.tilt = pitch;
			}
			this.show();
		};
		this.trackDrag(
			e,
			(x, y) => {
				dx = x;
				dy = y;
				if (!frame) frame = requestAnimationFrame(apply);
			},
			() => {
				if (!frame) return;
				cancelAnimationFrame(frame);
				apply();
			}
		);
	}
	trackDrag(e: MouseEvent, update: (dx: number, dy: number) => void, done?: () => void) {
		e.preventDefault();
		const move = (ev: MouseEvent) => {
			if (ev.buttons === 0) return finish();
			update(ev.clientX - e.clientX, ev.clientY - e.clientY);
		};
		const finish = () => {
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', finish);
			window.removeEventListener('blur', finish);
			this.stopDrag = null;
			done?.();
		};
		this.stopDrag = finish;
		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', finish);
		window.addEventListener('blur', finish);
	}
	addState() {
		if (!this.clip || !this.canEdit) return;
		const count = this.animation.states.length;
		this.edit({ kind: 'create', action: this.clip.id, ...this.newPosition() });
		if (this.animation.states.length > count) this.playState(this.primary);
	}
	clipName(id: string) {
		return this.asset?.clips.find((clip) => clip.id === id)?.name || 'Missing';
	}
	assignClip() {
		const state = this.currentState;
		if (!state) return;
		this.change(false, () => {
			state.clip = this.clipId;
		});
	}
	setStart() {
		const state = this.currentState;
		if (!state) return;
		this.change(false, () => {
			this.animation.initial = state.id;
		});
	}
	toggleOperator(rule: Transition) {
		this.change(false, () => {
			rule.op = rule.op === '>' ? '<' : '>';
		});
	}
	stateName(id: string) {
		return this.animation.states.find((s) => s.id === id)?.name;
	}
	renameState(e: Event) {
		const name = (e.target as HTMLInputElement).value.trim();
		const state = this.currentState;
		if (!state || !name) return;
		this.change(false, () => {
			state.name = name;
		});
	}
	selectClip(id: string) {
		if (session.ragdoll) return;
		this.clipId = id;
		this.running = '';
		this.playing = false;
		this.lastRule = -1;
		this.show(undefined, 0);
	}
	playState(id: string, blend = 0) {
		if (session.ragdoll) return;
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
	get framePercent() {
		const last = (this.clip?.frames || 1) - 1;
		return last ? (Math.min(this.session.frame, last) / last) * 100 : 0;
	}
	seek(frame: number) {
		if (session.ragdoll || !this.clip) return;
		this.playing = false;
		this.show(undefined, Math.max(0, Math.min(frame, this.clip.frames - 1)));
	}
	scrub(e: MouseEvent) {
		if (session.ragdoll || !this.clip || (e.button !== undefined && e.button !== 0)) return;
		const rect = (e.currentTarget as HTMLElement).getBoundingClientRect();
		const last = this.clip.frames - 1;
		let sent = -1;
		const seekAt = (ev: MouseEvent) => {
			const fraction = Math.max(0, Math.min(1, (ev.clientX - rect.left) / rect.width));
			const frame = Math.round(fraction * last);
			if (frame === sent) return;
			sent = frame;
			this.seek(frame);
		};
		const move = (ev: MouseEvent) => {
			if (ev.buttons === 0) up();
			else seekAt(ev);
		};
		const up = () => {
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', up);
		};
		seekAt(e);
		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', up);
	}
	scrubKey(e: KeyboardEvent) {
		if (!this.clip) return;
		const frame = this.session.frame;
		const last = this.clip.frames - 1;
		const page = Math.max(1, Math.round(last / 10));
		// Gameface can leave e.key undefined, so keys are identified by their key code.
		const targets: Record<number, number> = {
			33: frame + page,
			34: frame - page,
			35: last,
			36: 0,
			37: frame - 1,
			38: frame + 1,
			39: frame + 1,
			40: frame - 1
		};
		const target = targets[e.keyCode || e.which];
		if (target === undefined) return;
		e.preventDefault();
		this.seek(target);
	}
	ruleField(rule: Transition, field: 'input' | 'blend' | 'value', e: Event) {
		const value = (e.target as HTMLInputElement).value.trim();
		if (!value) return;
		this.change(false, () => {
			if (field === 'input') rule.input = value;
			else if (Number.isFinite(Number(value)))
				rule[field] = field === 'blend' ? Math.max(0, Number(value)) : Number(value);
		});
	}
	setInput(name: string, e: Event) {
		if (session.ragdoll) return;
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
	.summary .grow {
		overflow-wrap: anywhere;
	}
	.clip-track {
		position: relative;
		height: 16px;
		margin: 4px 5px;
		cursor: pointer;
		overflow: visible;
	}
	.clip-track.disabled {
		cursor: default;
		opacity: 0.55;
	}
	.clip-track:focus-visible {
		outline: 1px solid #ffc878;
	}
	.clip-track-bar {
		position: absolute;
		top: 6px;
		left: 0;
		right: 0;
		height: 4px;
		background-color: #161924;
		border-radius: 2px;
		pointer-events: none;
	}
	.clip-track-handle {
		position: absolute;
		pointer-events: none;
		top: 1px;
		width: 10px;
		height: 14px;
		background-color: #fff;
		border-radius: 3px;
		transform: translateX(-50%);
	}
	.note {
		color: #a6bad2;
	}
	.row,
	.bar,
	.tabs {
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
	.workspace {
		flex: 1;
		min-height: 0;
		overflow: auto;
	}
	.splitter {
		flex-shrink: 0;
		width: 4px;
		cursor: col-resize;
		background-color: #05070b;
	}
	.splitter:hover {
		background-color: #4ba2ff;
	}
	.asset-preview-slot {
		flex: 1;
		min-height: 160px;
		display: flex;
		align-items: center;
		justify-content: center;
		background-color: #0d121b;
		border-top: 1px solid #2e3b4e;
		border-bottom: 1px solid #2e3b4e;
	}
	.absent {
		padding: 8px;
		color: #a6bad2;
		text-align: center;
	}
	&.expanded {
		left: 8px;
		width: auto;
		max-width: none;

		.workspace {
			position: relative;
			display: flex;
			overflow: hidden;
		}
		.browser,
		.details {
			flex-shrink: 0;
			display: flex;
			flex-direction: column;
			min-height: 0;
			background-color: #1f2633;
		}
		.browser .contents {
			max-height: 45%;
			overflow: auto;
		}
		.browser .wrap .grow {
			flex-basis: 100%;
		}
		.details {
			overflow: auto;
		}
		.center {
			flex: 1;
			min-width: 0;
			display: flex;
			flex-direction: column;
		}
		.graph {
			flex: 1;
			height: auto;
			min-height: 0;
			border-top: none;
		}
	}
	&.narrow {
		.side-tabs {
			position: absolute;
			top: 0;
			right: 0;
			height: 26px;
		}
		.browser,
		.details {
			position: absolute;
			top: 26px;
			right: 0;
			bottom: 0;
			border-left: 4px solid #05070b;
		}
		.side-tabs {
			border-left: 4px solid #05070b;
			box-sizing: border-box;
		}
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
			max-width: 110px;
			font-family: monospace;
			font-size: 11px;
			white-space: nowrap;
			overflow: hidden;
			text-overflow: ellipsis;
		}
	}
	select {
		margin: 1px;
		font-size: 11px;
		color: #d7e3ef;
		background-color: #101620;
		border: 1px solid #2e3b4e;
		border-radius: 3px;
	}
	.unavailable {
		padding: 3px 8px;
	}
	.unavailable .tag {
		display: block;
		color: #d7e3ef;
	}
	.problem .grow {
		color: #ff9a8a;
	}
	.clip-name {
		margin: 4px;
		font-size: 11px;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.live {
		border-color: #53edc2;
	}
}
</style>
