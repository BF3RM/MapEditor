<template>
	<div
		class="inspection"
		:class="{ narrow: narrow && !maximized }"
		@keydown.enter="openSelected"
		@keydown.esc="restore"
		@dblclick="doubleClick"
	>
		<div v-if="narrow && !maximized" class="side-tabs tabs" :style="{ width: right + 'px' }">
			<button :class="{ active: side === 'browser' }" @click="side = 'browser'">Browse</button>
			<button :class="{ active: side === 'details' }" @click="side = 'details'">Details</button>
		</div>
		<div v-show="showBrowser" class="side browser" :style="{ width: (narrow ? right : left) + 'px' }">
			<div class="tabs">
				<button :class="{ active: kind === 'shader' }" @click="setKind('shader')">Shader</button>
				<button :class="{ active: kind === 'animation' }" @click="setKind('animation')">Animation</button>
			</div>
			<div class="contents">
				<template v-if="kind === 'shader'">
					<div class="section">
						<div class="row">
							<input
								v-model.trim="shaderForm.surface"
								class="grow"
								placeholder="Surface shader name"
								aria-label="Surface shader name"
								@keydown.enter.stop="inspectShader"
							/>
							<button
								class="primary"
								:disabled="!!shaderProblem"
								:title="shaderProblem"
								@click="inspectShader"
							>
								{{ pending === 'shader' ? 'Inspecting...' : 'Inspect' }}
							</button>
						</div>
						<div class="row">
							<button
								:aria-pressed="shaderForm.advanced"
								@click="shaderForm.advanced = !shaderForm.advanced"
							>
								{{ shaderForm.advanced ? 'Hide exact fields' : 'Exact fields' }}
							</button>
							<span class="grow note">{{
								shaderProblem && shaderForm.surface ? shaderProblem : ''
							}}</span>
						</div>
						<template v-if="shaderForm.advanced">
							<label class="field"
								>Surface key
								<input
									v-model.trim="shaderForm.surfaceKey"
									placeholder="0x1a2b3c4d"
									@keydown.enter.stop="inspectShader"
							/></label>
							<label class="field"
								>Database <input v-model.trim="shaderForm.database" placeholder="levels/.../shaderdb"
							/></label>
							<div class="field">
								Path
								<button
									v-for="path in paths"
									:key="path"
									:class="{ active: shaderForm.path === path }"
									@click="shaderForm.path = path"
								>
									{{ path || 'Any' }}
								</button>
							</div>
							<label class="field">Pool index <input v-model.trim="shaderForm.poolIndex" /></label>
							<label class="field"
								>State hash <input v-model.trim="shaderForm.state" placeholder="0x..." />
							</label>
						</template>
					</div>
					<div class="section">
						<div class="row">
							<strong class="grow">Selected object</strong>
							<button :disabled="!!modelsProblem" :title="modelsProblem" @click="readModels">
								Read selection
							</button>
						</div>
						<p v-if="!live.native">Live selection needs MapEditor in game.</p>
						<p v-else-if="live.models && !live.models.length">Select an object in the map first.</p>
						<div v-for="object in live.models || []" :key="object.guid">
							<div class="row">
								<span class="grow">{{ object.name }}</span>
								<span class="tag">{{ objectStatus(object) }}</span>
							</div>
							<div v-for="model in object.models" :key="model.instanceId" class="model">
								<div class="row note">Static model {{ model.indexInBlueprint }}</div>
								<div v-for="slot in model.slots" :key="slot.index" class="row">
									<span class="grow" :title="slot.shader || ''"
										>{{ slot.index }} - {{ slot.shader || 'No shader name' }}</span
									>
									<button
										:disabled="!slot.shader || !!pending"
										:title="slot.shader ? '' : 'The mesh data names no shader for this slot.'"
										@click="open({ kind: 'shader', surface: slot.shader })"
									>
										Inspect
									</button>
									<button @click="captureDraw(object.guid, model.instanceId, slot.index)">
										Capture draw
									</button>
								</div>
							</div>
						</div>
						<template v-if="live.draw">
							<div class="row">
								<span class="grow">Draw of slot {{ live.draw.target.slot }}</span>
								<span class="tag">{{ live.draw.status }}</span>
							</div>
							<template v-if="live.draw.result">
								<div v-for="(draw, i) in list(live.draw.result.draws)" :key="i" class="model">
									<div class="row note">
										LOD {{ draw.lod }} - subset {{ draw.subset }} - row {{ draw.row + 1 }} of
										{{ draw.instanceCount }}
									</div>
									<div v-for="(pass, j) in list(draw.passes)" :key="j" class="row">
										<span class="grow" :title="pass.solution.database"
											>{{ shortMode(pass.pass) }} - {{ pass.solution.path }} #{{
												pass.solution.poolIndex
											}}{{ pass.overridden ? ' - overridden' : ''
											}}{{ pass.suppressed ? ' - suppressed' : '' }}</span
										>
										<button
											:disabled="!!pending || !pass.solution.resolved"
											@click="openDraw(pass)"
										>
											Open
										</button>
									</div>
								</div>
							</template>
						</template>
					</div>
					<template v-if="shaderReport">
						<div class="section">
							<div class="row note">Loaded level - {{ databases }}</div>
							<div class="row">
								<button
									v-for="path in paths"
									:key="path"
									:class="{ active: variantPath === path }"
									@click="variantPath = path"
								>
									{{ path || 'All paths' }}
								</button>
							</div>
							<div class="row">
								<input
									v-model.trim="variantQuery"
									class="grow"
									placeholder="Filter variants"
									aria-label="Filter variants"
								/>
							</div>
							<div class="list">
								<button
									v-for="v in shownVariants"
									:key="v.id"
									class="item"
									:class="{ selected: v.id === variantId }"
									:title="v.id"
									@click="selectVariant(v.id)"
								>
									{{ variantLabel(v) }}
								</button>
							</div>
						</div>
					</template>
				</template>
				<template v-else>
					<div class="section">
						<div class="row">
							<input
								v-model.trim="animationForm.subject"
								class="grow"
								placeholder="Subject, such as a weapon or vehicle blueprint"
								aria-label="Subject"
								@keydown.enter.stop="inspectAnimation"
							/>
							<button
								class="primary"
								:disabled="!!animationProblem"
								:title="animationProblem"
								@click="inspectAnimation"
							>
								{{ pending === 'animation' ? 'Inspecting...' : 'Inspect' }}
							</button>
						</div>
						<div class="row">
							<button
								:disabled="!!selectedBlueprintProblem"
								:title="selectedBlueprintProblem"
								@click="useSelected"
							>
								Use selected object
							</button>
							<button
								:aria-pressed="animationForm.advanced"
								@click="animationForm.advanced = !animationForm.advanced"
							>
								{{ animationForm.advanced ? 'Hide options' : 'Options' }}
							</button>
						</div>
						<template v-if="animationForm.advanced">
							<label class="field"
								>Depth <input v-model.number="animationForm.depth" type="number" min="0" step="1"
							/></label>
							<label class="field">Packages</label>
							<textarea
								v-model="animationForm.packages"
								aria-label="Extra packages, one per line"
								placeholder="Extra packages, one per line"
							></textarea>
						</template>
					</div>
					<div class="section">
						<div class="row">
							<strong class="grow">Players</strong>
							<button :disabled="!live.native" :title="liveProblem" @click="readPlayers">
								List players
							</button>
						</div>
						<p v-if="!live.native">Live selection needs MapEditor in game.</p>
						<div class="row wrap">
							<button
								v-for="player in live.players || []"
								:key="player.id"
								:disabled="!player.soldier"
								:title="player.soldier ? '' : 'No soldier'"
								@click="snapshot(player.id)"
							>
								{{ player.name }}{{ player.local ? ' (you)' : '' }}
							</button>
						</div>
						<template v-if="live.snapshot">
							<div class="row">
								<span class="grow">Snapshot - player {{ live.snapshot.playerId }}</span>
								<span class="tag">{{ live.snapshot.snapshot.status }}</span>
							</div>
							<div class="row wrap">
								<button
									v-for="(name, role) in live.snapshot.subjects"
									:key="role"
									:disabled="!!pending"
									:title="name"
									@click="open({ kind: 'animation', subject: name })"
								>
									Inspect {{ role }}
								</button>
							</div>
							<div v-for="view in snapshotViews" :key="view.view" class="model">
								<div class="row">
									<strong class="grow">{{ viewLabels[view.view] }}</strong>
									<span class="tag">{{ view.text }}</span>
								</div>
								<div
									v-for="(occurrence, i) in view.controllers"
									:key="i"
									class="row occurrence"
									:style="{ paddingLeft: 8 + 10 * occurrence.depth + 'px' }"
								>
									<span class="grow" :title="identityText(occurrence.asset)"
										>{{ occurrence.kind }} - {{ identityLabel(occurrence.asset) }}</span
									>
									<button
										v-if="occurrence.clip && identityNode(occurrence.clip.anim)"
										@click="focusAnimation(identityNode(occurrence.clip.anim))"
									>
										Clip
									</button>
									<button
										v-if="identityNode(occurrence.asset)"
										@click="focusAnimation(identityNode(occurrence.asset))"
									>
										Open
									</button>
								</div>
							</div>
						</template>
					</div>
					<template v-if="animationReport">
						<div class="section">
							<div class="row note">Loaded level - {{ animationReport.request.level }}</div>
							<div class="tabs">
								<button
									v-for="name in animationLists"
									:key="name"
									:class="{ active: animationList === name }"
									@click="animationList = name"
								>
									{{ name }}
								</button>
							</div>
							<div v-if="animationList === 'References'" class="list">
								<button
									v-for="reference in subjectReferences"
									:key="reference.index"
									class="item"
									:title="reference.item.instanceType + ' - ' + reference.item.path"
									@click="openReference(reference.item)"
								>
									{{ reference.item.path }} - {{ reference.item.kind
									}}{{ statusSuffix(reference.item.resolution) }}
								</button>
							</div>
							<div v-else-if="animationList === 'Packages'" class="list">
								<template v-for="item in animationReport.packages">
									<button
										:key="item.projectId + ':' + item.slot"
										class="item"
										:class="{ selected: openPackage === item.name }"
										:title="item.error || item.name"
										@click="openPackage = openPackage === item.name ? '' : item.name"
									>
										{{ shortName(item.name) }} - {{ packageStatus(item) }}
									</button>
									<template v-if="openPackage === item.name">
										<p v-if="item.error" :key="item.name + 'error'">{{ item.error }}</p>
										<button
											v-if="item.loaded && !item.contents.length"
											:key="item.name + 'inspect'"
											:disabled="!!pending"
											@click="inspectWithPackage(item.name)"
										>
											Inspect with this package
										</button>
										<button
											v-for="id in item.contents"
											:key="id"
											class="item record"
											:class="{ selected: id === animationFocus }"
											@click="focusAnimation(id)"
										>
											{{ recordLabel(id) }}
										</button>
									</template>
								</template>
							</div>
							<template v-else>
								<input
									v-model.trim="recordQuery"
									class="search"
									placeholder="Name, type, key or project:slot:index"
									aria-label="Search records"
								/>
								<div class="list">
									<button
										v-for="id in foundRecords.ids"
										:key="id"
										class="item record"
										:class="{ selected: id === animationFocus }"
										@click="focusAnimation(id)"
									>
										{{ recordLabel(id) }}
									</button>
									<p v-if="foundRecords.more">{{ foundRecords.more }} more. Refine the search.</p>
								</div>
							</template>
						</div>
					</template>
				</template>
			</div>
		</div>
		<div key="center" class="center" :style="centerStyle">
			<div class="row heading">
				<button v-if="kind === 'animation' && trail.length" @click="back">Back</button>
				<strong class="grow">{{ heading }}</strong>
				<template v-if="kind === 'shader' && program">
					<button
						v-for="stage in ['Pixel', 'Vertex']"
						:key="stage"
						:class="{ active: stageName === stage }"
						:disabled="!stageOf(stage)"
						:title="stageOf(stage) ? '' : 'This variant has no ' + stage.toLowerCase() + ' stage.'"
						@click="setStage(stage)"
					>
						{{ stage }}
					</button>
					<div v-if="recovered" class="menu">
						<button :aria-expanded="outputMenu" @click.stop="outputMenu = !outputMenu">
							Output: {{ outputLabel }} v
						</button>
						<div v-if="outputMenu" class="options">
							<button
								v-for="option in outputOptions"
								:key="option.value"
								:class="{ active: outputFocus === option.value }"
								@click="chooseOutput(option.value)"
							>
								{{ option.label }}
							</button>
						</div>
					</div>
				</template>
				<button :disabled="!projected" title="Find nodes (Ctrl+F)" @click="find">Find</button>
				<button :aria-pressed="maximized" @click="toggleMaximize">
					{{ maximized ? 'Restore' : 'Maximize' }}
				</button>
			</div>
			<GraphEditor
				v-if="projected"
				ref="graph"
				:key="graphKey"
				:nodes="projected.nodes"
				:edges="projected.edges"
				:selection="selection"
				:actions="noActions"
				:can-connect="readOnly"
				:view="savedView"
				@view="rememberView"
				@select="selection = $event"
			>
				<template #body="{ node }">
					<span v-if="projected.notes[node.id]" class="note" :title="projected.notes[node.id]">{{
						projected.notes[node.id]
					}}</span>
				</template>
			</GraphEditor>
			<div v-else class="empty">{{ emptyText }}</div>
			<div class="hint">{{ hint }}</div>
		</div>
		<div v-show="showDetails" class="side details" :style="{ width: right + 'px' }">
			<template v-if="kind === 'shader'">
				<div v-if="shaderNode" class="section">
					<div class="row">
						<strong class="grow">{{ shaderTitle(shaderNode) }}</strong>
						<span class="tag">{{ shaderNode.kind }}</span>
					</div>
					<div v-if="memberOf(shaderNode.id)" class="row">
						<span class="grow">In {{ memberOf(shaderNode.id).kind }} group</span>
						<button @click="collapse(memberOf(shaderNode.id).id)">Collapse group</button>
					</div>
					<div v-for="row in shaderRows" :key="row[0]" class="row top">
						<span class="tag">{{ row[0] }}</span>
						<span class="grow text">{{ row[1] }}</span>
					</div>
					<div v-for="(binding, i) in nodeBindings" :key="'b' + i" class="binding">
						<div class="row">
							<strong class="grow">{{ binding.name || binding.kind }}</strong>
							<span class="tag">{{ binding.evidence }}</span>
						</div>
						<div class="row text">
							{{ binding.kind }} - {{ binding.register }} - {{ binding.block }} block
							{{ binding.blockIndex }}, entry {{ binding.entry }}, slot {{ binding.slot }}
						</div>
						<div class="row text">{{ fieldsText(binding) }}</div>
					</div>
				</div>
				<div v-else-if="shaderGroup" class="section">
					<div class="row">
						<strong class="grow">{{ shaderGroup.kind }} group</strong>
						<button @click="expand(shaderGroup.id)">Expand group</button>
					</div>
					<div v-for="input in shaderGroup.inputs" :key="input.pin" class="row top">
						<span class="tag">{{ input.pin }}</span>
						<span class="grow text">{{ argumentText(input) }}</span>
					</div>
					<div class="row top">
						<span class="tag">Members</span>
						<span class="grow text">{{ shaderGroup.members.join(', ') }}</span>
					</div>
					<div class="row top">
						<span class="tag">Output</span><span class="grow text">{{ shaderGroup.output }}</span>
					</div>
					<div v-if="shaderGroup.shared.length" class="row top">
						<span class="tag">Shared</span>
						<span class="grow text">{{ shaderGroup.shared.join(', ') }}</span>
					</div>
				</div>
				<div v-else-if="shaderOutput" class="section">
					<div class="row">
						<strong class="grow">{{ shaderOutput }}</strong>
						<span class="tag">{{ registerNames[shaderOutput] }}</span>
					</div>
					<div
						v-for="output in recovered.outputs.filter((o) => o.register === shaderOutput)"
						:key="output.lane"
						class="row top"
					>
						<span class="tag">{{ output.lane }}</span>
						<span class="grow text"
							>{{ output.source
							}}{{
								output.readOnly.length ? ' - behind read-only ' + output.readOnly.join(', ') : ''
							}}</span
						>
					</div>
				</div>
				<div v-else-if="program" class="section">
					<div v-for="row in programRows" :key="row[0]" class="row top">
						<span class="tag">{{ row[0] }}</span>
						<span class="grow text">{{ row[1] }}</span>
					</div>
					<p v-for="(diagnostic, i) in program.diagnostics" :key="'d' + i">{{ diagnostic.message }}</p>
					<template v-if="!recovered">
						<p>Rime recovers pixel programs only. The instructions and bindings stay readable.</p>
						<div v-for="(binding, i) in stage.bindings" :key="'s' + i" class="row text">
							{{ binding.name || binding.kind }} - {{ binding.register || 'no register' }} -
							{{ binding.evidence }}
						</div>
						<pre>{{ instructionText }}</pre>
					</template>
				</div>
			</template>
			<template v-else-if="animationReport">
				<div v-if="animationRecord" class="section">
					<div class="row">
						<strong class="grow">{{ animationRecord.name || animationRecord.type }}</strong>
						<button v-if="primary !== animationFocus" @click="focusAnimation(primary)">Open</button>
					</div>
					<div v-for="row in recordRows" :key="row[0]" class="row top">
						<span class="tag">{{ row[0] }}</span>
						<span class="grow text">{{ row[1] }}</span>
					</div>
					<div v-for="(ref, i) in animationRecord.refs" :key="'r' + i" class="row top">
						<span class="tag">{{ ref.field }}</span>
						<span class="grow text"
							>{{ ref.name || ref.type || ref.expects }} - {{ ref.key
							}}{{ statusSuffix(ref.resolution) }}</span
						>
					</div>
				</div>
				<div v-else-if="selectedLink" class="section">
					<div class="row">
						<strong class="grow">{{ selectedLink.name || selectedLink.expects }}</strong>
						<span class="tag">{{ selectedLink.resolution.status }}</span>
					</div>
					<div class="row top">
						<span class="tag">Field</span><span class="grow text">{{ selectedLink.field }}</span>
					</div>
					<div class="row top">
						<span class="tag">Key</span><span class="grow text">{{ selectedLink.key }}</span>
					</div>
					<div class="row top">
						<span class="tag">Expects</span><span class="grow text">{{ selectedLink.expects }}</span>
					</div>
					<p v-if="selectedLink.resolution.reason">{{ selectedLink.resolution.reason }}</p>
					<p v-else-if="selectedLink.resolution.status === 'resolved'">
						Resolved, but the report does not list this record. Add its package to the request to list it.
					</p>
				</div>
				<div v-else-if="selectedReferences.length" class="section">
					<div v-for="(reference, i) in selectedReferences" :key="i" class="reference">
						<div class="row">
							<strong class="grow">{{ reference.path }}</strong>
							<span class="tag">{{ reference.resolution.status }}</span>
						</div>
						<div class="row text">{{ referenceText(reference) }}</div>
						<p v-if="reference.resolution.reason">{{ reference.resolution.reason }}</p>
					</div>
				</div>
				<div v-else class="section">
					<p v-for="(note, i) in animationReport.notes" :key="i">{{ note }}</p>
				</div>
			</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import GraphEditor from './GraphEditor.vue';
import { inspect } from '@/script/modules/AssetSession';
import type { InspectRequest, InspectionError } from '@/script/modules/AssetSession';
import { live, models, inspectDraw, players, snapshotPlayer } from '@/script/modules/LiveInspection';
import type { SelectedObject } from '@/script/modules/LiveInspection';
import {
	animationGraph,
	animationTitle,
	shaderGraph,
	shaderNodeTitle,
	sourceText,
	subjectGraph
} from '@/script/modules/InspectionGraph';
import type {
	AnimationLink,
	AnimationPackage,
	AnimationReference,
	AnimationReport,
	AnimationResolution,
	ProjectedGraph,
	ShaderArgument,
	ShaderBinding,
	ShaderNode,
	ShaderReport,
	ShaderVariant
} from '@/script/modules/InspectionGraph';
import type { GraphAction, GraphView } from '@/script/modules/Graph';

// Graph views of this client run, by graph. Kept outside Vue so panning does not re-render the panel.
const views: Record<string, GraphView> = {};

// Above this many nodes the graph starts with the nodes behind one output.
const NODE_BUDGET = 250;
const SEARCH_LIMIT = 200;

@Component({ components: { GraphEditor } })
export default class GameInspection extends Vue {
	@Prop({ required: true }) left!: number;
	@Prop({ required: true }) right!: number;
	@Prop({ default: false }) narrow!: boolean;

	live = live;
	kind: 'shader' | 'animation' = 'shader';
	side = 'browser';
	maximized = false;
	pending = '';
	message = '';
	selection: string[] = [];
	viewLabels = { firstPerson: 'First person', thirdPerson: 'Third person' };

	shaderForm = { surface: '', advanced: false, surfaceKey: '', database: '', path: '', poolIndex: '', state: '' };
	shaderReport: ShaderReport | null = null;
	variantId = '';
	variantPath = '';
	variantQuery = '';
	stageName = 'Pixel';
	outputFocus = '';
	outputMenu = false;
	paths = ['', 'Dx11', 'Dx10Plus'];
	expanded: Record<string, string[]> = {};

	animationForm = { subject: '', advanced: false, depth: 2, packages: '' };
	animationReport: AnimationReport | null = null;
	animationLists = ['References', 'Packages', 'Search'];
	animationList = 'References';
	animationFocus = '';
	openPackage = '';
	recordQuery = '';
	trail: { focus: string; selection: string[] }[] = [];

	noActions(): GraphAction[] {
		return [];
	}
	readOnly() {
		return 'Inspection is read-only.';
	}

	mounted() {
		document.addEventListener('click', this.closeOutputMenu);
	}
	beforeDestroy() {
		document.removeEventListener('click', this.closeOutputMenu);
	}
	closeOutputMenu() {
		this.outputMenu = false;
	}

	get showBrowser() {
		return !this.maximized && (!this.narrow || this.side === 'browser');
	}
	get showDetails() {
		return !this.maximized && (!this.narrow || this.side === 'details');
	}
	get centerStyle() {
		return this.narrow && !this.maximized ? { marginRight: this.right + 'px' } : {};
	}
	get primary() {
		return this.selection[this.selection.length - 1] || '';
	}
	get liveProblem() {
		return this.live.native ? '' : 'Live selection needs MapEditor in game.';
	}
	get modelsProblem() {
		if (this.liveProblem) return this.liveProblem;
		return this.live.selection.length ? '' : 'Select an object in the map first.';
	}

	// Lua writes an empty list as {}.
	list<T>(value: T[] | object | undefined): T[] {
		return Array.isArray(value) ? value : [];
	}

	// Shader

	get shaderProblem() {
		if (this.pending) return 'An inspection is running.';
		const f = this.shaderForm;
		const key = f.advanced && f.surfaceKey;
		if (!f.surface && !key) return 'Enter a surface shader name.';
		if (f.surface && key) return 'Use a surface name or a surface key, not both.';
		if (key && !/^0x[0-9a-f]{1,8}$/i.test(key)) return 'A surface key is 0x and up to 8 hex digits.';
		if (!f.advanced) return '';
		if (f.poolIndex && !/^\d+$/.test(f.poolIndex)) return 'A pool index is a whole number.';
		if (f.poolIndex && (!f.database || !f.path)) return 'A pool index needs a database and a path.';
		if (f.state && !/^0x[0-9a-f]{1,16}$/i.test(f.state)) return 'A state hash is 0x and up to 16 hex digits.';
		return '';
	}
	get variants(): ShaderVariant[] {
		return this.shaderReport ? this.shaderReport.surfaces.flatMap((surface) => surface.variants) : [];
	}
	get shownVariants() {
		const words = this.variantQuery.toLowerCase().split(/\s+/).filter(Boolean);
		return this.variants.filter((v) => {
			if (this.variantPath && v.path !== this.variantPath) return false;
			const text = this.variantLabel(v).toLowerCase() + ' ' + v.stateHash;
			return words.every((word) => text.includes(word));
		});
	}
	get databases() {
		return Array.from(new Set((this.shaderReport?.surfaces || []).map((s) => s.database))).join(', ');
	}
	get programs() {
		const map: Record<string, ShaderReport['programs'][number]> = {};
		for (const program of this.shaderReport?.programs || []) map[program.id] = program;
		return map;
	}
	get variant() {
		return this.variants.find((v) => v.id === this.variantId);
	}
	get stage() {
		return this.stageOf(this.stageName);
	}
	get program() {
		return this.stage ? this.programs[this.stage.program] : undefined;
	}
	get recovered() {
		return this.program?.graph;
	}
	get shaderNodes() {
		const map: Record<string, ShaderNode> = {};
		for (const node of this.recovered?.nodes || []) map[node.id] = node;
		return map;
	}
	get instructions() {
		const map: Record<number, { offset: number; length: number; text: string }> = {};
		for (const instruction of this.program?.instructions || []) map[instruction.index] = instruction;
		return map;
	}
	// Binding names and interface semantics by register, such as cb1[0], t1, v4 or o0.
	get registerNames() {
		const names: Record<string, string> = {};
		const signature = this.program?.interface;
		for (const item of signature?.inputs || []) names['v' + item.register] = item.semanticName + item.semanticIndex;
		for (const item of signature?.outputs || [])
			names['o' + item.register] = item.semanticName + item.semanticIndex;
		for (const binding of this.stage?.bindings || []) {
			if (binding.register && binding.name) names[binding.register.split('.')[0]] = binding.name;
		}
		return names;
	}
	get outputNames() {
		const names = Array.from(new Set((this.recovered?.outputs || []).map((o) => o.register)));
		return this.recovered?.sideEffects.length ? [...names, 'discard'] : names;
	}
	get outputOptions() {
		return [
			{ value: '', label: 'Automatic' },
			{ value: 'all', label: 'All outputs' },
			...this.outputNames.map((name) => ({ value: name, label: name }))
		];
	}
	get outputLabel() {
		return this.outputOptions.find((option) => option.value === this.outputFocus)?.label || '';
	}
	get expandedGroups() {
		return (this.program && this.expanded[this.program.id]) || [];
	}
	// The whole program when it fits the budget, else the nodes behind its first output.
	get shaderProjection(): { graph: ProjectedGraph; focus: string } | null {
		const recovered = this.recovered;
		if (!recovered) return null;
		const project = (focus: string) => shaderGraph(recovered, this.expandedGroups, focus, this.registerNames);
		if (this.outputFocus)
			return { graph: project(this.outputFocus === 'all' ? '' : this.outputFocus), focus: this.outputFocus };
		const all = project('');
		if (all.nodes.length <= NODE_BUDGET || !this.outputNames.length) return { graph: all, focus: '' };
		return { graph: project(this.outputNames[0]), focus: this.outputNames[0] };
	}
	get shaderNode() {
		return this.shaderNodes[this.primary];
	}
	get shaderGroup() {
		return this.recovered?.groups.find((group) => group.id === this.primary);
	}
	get shaderOutput() {
		return this.primary.startsWith('output:') ? this.primary.slice(7) : '';
	}
	get shaderRows() {
		const node = this.shaderNode;
		if (!node) return [];
		const rows: [string, string][] = [['Id', node.id]];
		if (node.opcode) rows.push(['Opcode', node.opcode]);
		if (node.instruction !== undefined) {
			const last = node.lastInstruction ?? node.instruction;
			const text = last === node.instruction ? this.instructions[node.instruction]?.text : '';
			rows.push([
				'Instruction',
				node.instruction + (last !== node.instruction ? '-' + last : '') + (text ? ' - ' + text : '')
			]);
		}
		if (node.offset !== undefined && node.length !== undefined) {
			rows.push(['Bytes', '[' + node.offset + ', ' + (node.offset + node.length) + ')']);
		}
		if (node.register)
			rows.push([
				'Register',
				node.register + (this.registerNames[node.register] ? ' - ' + this.registerNames[node.register] : '')
			]);
		if (node.lanes.length) rows.push(['Lanes', node.lanes.join(' ')]);
		if (node.type) rows.push(['Type', node.type + (node.saturate ? ', saturated' : '')]);
		if (node.dimension) rows.push(['Resource', node.dimension + ' - channels ' + (node.channels || []).join(' ')]);
		for (const argument of node.arguments) rows.push([argument.pin, this.argumentText(argument, node.type)]);
		if (node.reason) rows.push(['Read-only', node.reason]);
		for (const diagnostic of this.program?.diagnostics || []) {
			if (diagnostic.instruction === node.instruction) rows.push(['Diagnostic', diagnostic.message]);
		}
		return rows;
	}
	// The selected variant's bindings that name the node's registers.
	get nodeBindings(): ShaderBinding[] {
		const node = this.shaderNode;
		if (!node || !this.stage) return [];
		const registers = [node.register, ...node.arguments.map((a) => a.register)].filter(Boolean);
		return this.stage.bindings.filter((binding) => registers.includes((binding.register || '').split('.')[0]));
	}
	get programRows() {
		const program = this.program!;
		const rows: [string, string][] = [
			['Program', program.id.slice(0, 16)],
			[
				'Profile',
				program.profile + ' - ' + program.size + ' bytes - ' + program.instructions.length + ' instructions'
			],
			['Used by', program.variants.length + ' variants']
		];
		const coverage = this.recovered?.coverage;
		if (coverage) {
			rows.push([
				'Bytes',
				'exact ' +
					coverage.exact +
					', read-only ' +
					coverage.readOnly +
					', declarations ' +
					coverage.declarations +
					' of ' +
					coverage.total
			]);
		}
		if (this.variant) rows.push(['State', this.variant.stateHash + ' - ' + this.variant.id]);
		return rows;
	}
	get instructionText() {
		return (this.program?.instructions || []).map((i) => i.index + '  ' + i.text).join('\n');
	}

	stageOf(name: string) {
		return this.variant?.stages.find((stage) => stage.stage === name);
	}
	shortMode(mode: string) {
		return (mode || '').replace(/^ShaderRenderMode_/, '');
	}
	variantLabel(v: ShaderVariant) {
		const state = v.state;
		return [
			v.path + ' #' + v.solution,
			this.shortMode(state.mode),
			(state.skinningMethod || '').replace(/^ShaderSkinningMethod_/, ''),
			(state.instancingMethod || '').replace(/^ShaderInstancingMethod_/, '')
		]
			.filter(Boolean)
			.join(' - ');
	}
	shaderTitle(node: ShaderNode) {
		return shaderNodeTitle(node);
	}
	argumentText(argument: ShaderArgument, type?: string) {
		const sources =
			argument.sources.map((source) => sourceText(source, this.shaderNodes, type)).join(', ') ||
			argument.register ||
			'none';
		return (argument.negate ? '-' : '') + (argument.absolute ? '|' + sources + '|' : sources);
	}
	fieldsText(binding: ShaderBinding) {
		const fields = Object.entries(binding.fields).map(([key, value]) => key + ' ' + value);
		if (binding.floats?.length) fields.push('values ' + binding.floats.join(', '));
		return fields.join(' - ');
	}
	memberOf(id: string) {
		return this.recovered?.groups.find(
			(group) => this.expandedGroups.includes(group.id) && group.members.includes(id)
		);
	}
	expand(group: string) {
		const program = this.program!.id;
		this.$set(this.expanded, program, [...this.expandedGroups, group]);
		this.selection = [this.recovered!.groups.find((g) => g.id === group)!.output];
	}
	collapse(group: string) {
		this.$set(
			this.expanded,
			this.program!.id,
			this.expandedGroups.filter((id) => id !== group)
		);
		this.selection = [group];
	}
	selectVariant(id: string) {
		this.variantId = id;
		this.outputFocus = '';
		this.selection = [];
		if (!this.stage) this.stageName = this.variant?.stages[0]?.stage || 'Pixel';
	}
	chooseOutput(value: string) {
		this.outputFocus = value;
		this.outputMenu = false;
	}
	setStage(name: string) {
		this.stageName = name;
		this.outputFocus = '';
		this.selection = [];
	}
	inspectShader() {
		if (this.shaderProblem) return;
		const f = this.shaderForm;
		const request: InspectRequest = { kind: 'shader' };
		if (f.surface) request.surface = f.surface;
		if (f.advanced) {
			if (f.surfaceKey) request.surfaceKey = f.surfaceKey;
			if (f.database) request.database = f.database;
			if (f.path) request.path = f.path;
			if (f.poolIndex) request.poolIndex = Number(f.poolIndex);
			if (f.state) request.state = f.state;
		}
		this.open(request);
	}
	openDraw(pass: { solution: { surfaceKey: string; database: string; path: string; poolIndex: number } }) {
		const s = pass.solution;
		this.open({
			kind: 'shader',
			surfaceKey: s.surfaceKey,
			database: s.database,
			path: s.path,
			poolIndex: s.poolIndex
		});
	}
	readModels() {
		models();
	}
	captureDraw(guid: string, instanceId: number, slot: number) {
		inspectDraw({ guid, instanceId, slot });
	}
	objectStatus(object: SelectedObject) {
		if (object.status === 'missing') return 'Not in the level now';
		if (object.status === 'noStaticModel') return 'No static model';
		return object.models.length + ' static models';
	}

	// Animation

	get animationProblem() {
		if (this.pending) return 'An inspection is running.';
		if (!this.animationForm.subject) return 'Enter a subject partition name.';
		const depth = this.animationForm.depth;
		if (this.animationForm.advanced && (!Number.isInteger(depth) || depth < 0)) return 'Depth is a whole number.';
		return '';
	}
	get selectedBlueprintProblem() {
		return this.selectedBlueprint() ? '' : 'Select an object in the map first.';
	}
	get animationNodes() {
		return this.animationReport?.nodes || {};
	}
	get subjectReferences() {
		return (this.animationReport?.references || [])
			.map((item, index) => ({ item, index }))
			.filter((reference) => reference.item.kind !== 'bundlePackage');
	}
	get foundRecords() {
		const words = this.recordQuery.toLowerCase().split(/\s+/).filter(Boolean);
		if (!words.length) return { ids: [] as string[], more: 0 };
		const ids = Object.keys(this.animationNodes).filter((id) => {
			const node = this.animationNodes[id];
			const text = [id, node.key, node.type, node.name, node.package].join(' ').toLowerCase();
			return words.every((word) => text.includes(word));
		});
		return { ids: ids.slice(0, SEARCH_LIMIT), more: Math.max(0, ids.length - SEARCH_LIMIT) };
	}
	get animationRecord() {
		return this.animationNodes[this.primary];
	}
	// The reference or user link behind a selected node that the report does not list.
	get selectedLink(): AnimationLink | undefined {
		const focus = this.animationNodes[this.animationFocus];
		if (!focus || this.animationRecord) return undefined;
		const links = [...focus.refs, ...focus.users];
		return links.find((link, i) => link.resolution.nodes.includes(this.primary) || this.primary === 'status:' + i);
	}
	get selectedReferences(): AnimationReference[] {
		const references = this.animationReport?.references || [];
		const id = this.primary;
		if (id.startsWith('instance:')) return references.filter((r) => 'instance:' + r.instance === id);
		return references.filter(
			(r, i) => r.resolution.nodes.includes(id) || id === 'package:' + r.package || id === 'reference:' + i
		);
	}
	get recordRows() {
		const node = this.animationRecord!;
		const rows: [string, string][] = [
			['Type', node.type],
			['Record', this.primary + ' - ' + node.package],
			['Key', node.key],
			['Users', node.userCount + ' in the loaded banks, ' + node.users.length + ' listed']
		];
		const clip = node.clip;
		if (clip) {
			rows.push([
				'Clip',
				[clip.codec, clip.frames !== null ? clip.frames + ' frames' : '', 'end ' + clip.endFrame]
					.filter(Boolean)
					.join(' - ')
			]);
			rows.push(['Flags', 'additive ' + clip.additive + ' - cycle ' + clip.cycle + ' - trim ' + clip.trimOffset]);
			rows.push(['Payload', clip.payload + (clip.payloadDetail ? ' - ' + clip.payloadDetail : '')]);
		}
		return rows;
	}
	// Live identities name their bank in lower case. Keyed by package and full key.
	get identityIndex() {
		const index: Record<string, string> = {};
		for (const [id, node] of Object.entries(this.animationNodes))
			index[node.package.toLowerCase() + '|' + node.key] = id;
		return index;
	}
	get snapshotViews() {
		const snapshot = this.live.snapshot?.snapshot;
		if (!snapshot) return [];
		return ['firstPerson', 'thirdPerson'].map((name) => {
			const view = this.list<{ view: string; [key: string]: any }>(snapshot.views).find((v) => v.view === name);
			if (!view) return { view: name, text: 'Not in this snapshot', controllers: [] };
			const state = [
				view.status,
				view.active ? 'active' : '',
				view.visible ? 'visible' : 'hidden',
				'generation ' + view.generation
			];
			return { view: name, text: state.filter(Boolean).join(' - '), controllers: this.list(view.controllers) };
		});
	}

	selectedBlueprint(): string {
		return window.editor?.selectionGroup?.selectedGameObjects[0]?.blueprintCtrRef?.name || '';
	}
	useSelected() {
		const name = this.selectedBlueprint();
		if (name) this.animationForm.subject = name;
	}
	inspectAnimation() {
		if (this.animationProblem) return;
		const f = this.animationForm;
		const request: InspectRequest = { kind: 'animation', subject: f.subject };
		if (f.advanced) {
			request.depth = f.depth;
			const packages = f.packages
				.split('\n')
				.map((p) => p.trim())
				.filter(Boolean);
			if (packages.length) request.packages = packages;
		}
		this.open(request);
	}
	inspectWithPackage(name: string) {
		const request = this.animationReport!.request;
		const packages = Array.from(new Set([...(request.packages || []), name]));
		this.animationForm.packages = packages.join('\n');
		this.animationForm.subject = request.subject;
		this.open({ kind: 'animation', subject: request.subject, depth: request.depth, packages });
	}
	readPlayers() {
		players();
	}
	snapshot(id: number) {
		snapshotPlayer(id);
	}
	identityNode(identity?: { package?: string; key?: string }) {
		if (!identity?.package || !identity.key) return '';
		return this.identityIndex[identity.package.toLowerCase() + '|' + identity.key] || '';
	}
	identityLabel(identity?: { package?: string; key?: string; unresolved?: string }) {
		if (!identity) return 'no asset';
		if (identity.unresolved) return 'unresolved - ' + identity.unresolved;
		const id = this.identityNode(identity);
		return id
			? animationTitle(this.animationNodes[id])
			: this.shortName(identity.package || '') + ' - ' + (identity.key || '').slice(0, 8);
	}
	identityText(identity?: { package?: string; key?: string; unresolved?: string }) {
		if (!identity || identity.unresolved) return '';
		return (
			identity.package +
			' - ' +
			identity.key +
			(this.identityNode(identity) ? '' : ' - not in the inspected report')
		);
	}
	shortName(name: string) {
		return name.split('/').pop() || name;
	}
	recordLabel(id: string) {
		const node = this.animationNodes[id];
		return node ? animationTitle(node) + ' - ' + node.type : id;
	}
	packageStatus(item: AnimationPackage) {
		if (item.contents.length) return item.contents.length + ' records listed';
		if (item.loaded) return 'loaded for key lookups';
		return item.partitionFound ? 'unavailable' : 'partition not mounted';
	}
	statusSuffix(resolution: AnimationResolution) {
		return resolution.status === 'resolved' ? '' : ' - ' + resolution.status;
	}
	referenceText(reference: AnimationReference) {
		const parts = [reference.kind, reference.instanceType];
		if (reference.assetId !== null) parts.push('asset ' + reference.assetId);
		if (reference.projectId !== null)
			parts.push(
				reference.projectId + ':' + reference.slot + (reference.index !== null ? ':' + reference.index : '')
			);
		if (reference.enumerator) parts.push(reference.enumerator + ' (' + reference.enumerationValue + ')');
		if (reference.package) parts.push(reference.package);
		if (reference.resolution.via) parts.push('via ' + reference.resolution.via);
		return parts.join(' - ');
	}
	openReference(reference: AnimationReference) {
		const target = reference.resolution.nodes.find((id) => this.animationNodes[id]);
		if (target) this.focusAnimation(target);
		else {
			this.focusAnimation('');
			this.selection = ['instance:' + reference.instance];
		}
	}
	focusAnimation(id: string) {
		if (id === this.animationFocus) {
			this.selection = id ? [id] : [];
			return;
		}
		this.trail.push({ focus: this.animationFocus, selection: this.selection.slice() });
		this.animationFocus = id;
		this.selection = id ? [id] : [];
	}
	back() {
		const previous = this.trail.pop();
		if (!previous) return;
		this.animationFocus = previous.focus;
		this.selection = previous.selection;
	}

	// Shared

	get projected(): ProjectedGraph | null {
		if (this.kind === 'shader') return this.shaderProjection?.graph || null;
		if (!this.animationReport) return null;
		if (this.animationNodes[this.animationFocus]) return animationGraph(this.animationNodes, this.animationFocus);
		return subjectGraph(this.animationReport.references, this.animationNodes);
	}
	get graphKey() {
		if (this.kind === 'shader')
			return 'shader:' + this.variantId + ':' + this.stageName + ':' + (this.shaderProjection?.focus || '');
		return 'animation:' + this.animationReport?.request.subject + ':' + this.animationFocus;
	}
	get savedView() {
		return views[this.graphKey] || null;
	}
	get heading() {
		if (this.kind === 'shader') {
			if (!this.variant) return 'Game shader';
			const surface = this.shaderReport!.request.surface || this.shaderReport!.request.surfaceKey;
			return surface + ' / ' + this.variantLabel(this.variant) + ' / ' + this.stageName;
		}
		if (!this.animationReport) return 'Game animation';
		const focus = this.animationNodes[this.animationFocus];
		return [this.animationReport.request.subject, focus ? animationTitle(focus) : 'References'].join(' / ');
	}
	get emptyText() {
		if (this.kind === 'shader') {
			if (!this.shaderReport) return 'Inspect a surface shader of the loaded level. Nothing is changed.';
			if (!this.variant) return 'Choose a variant.';
			return '';
		}
		return 'Inspect the animation records of a weapon, vehicle or other subject in the loaded level.';
	}
	get hint() {
		if (this.message) return this.message;
		if (this.kind === 'shader' && this.shaderProjection && this.shaderProjection.focus && !this.outputFocus) {
			return (
				'This program is large. Showing the nodes behind ' +
				this.shaderProjection.focus +
				'. Choose All outputs for everything.'
			);
		}
		if (this.kind === 'shader' && this.program && !this.recovered) return 'Rime recovers pixel programs only.';
		if (this.projected)
			return 'Read-only. Double-click a group to expand it, or a record to open it. Ctrl+F finds nodes.';
		return '';
	}

	setKind(kind: 'shader' | 'animation') {
		this.kind = kind;
		this.outputMenu = false;
		this.selection = [];
	}
	find() {
		(this.$refs.graph as GraphEditor | undefined)?.openFind();
	}
	// A large program opens on its outputs at a readable zoom. Home frames all of it.
	@Watch('graphKey')
	frameOutputs() {
		if (views[this.graphKey] || this.kind !== 'shader') return;
		this.$nextTick(() => {
			const graph = this.$refs.graph as GraphEditor | undefined;
			const nodes = this.projected?.nodes || [];
			if (graph && nodes.length > 60) graph.frameNodes(nodes.filter((n) => !n.outputs.length).map((n) => n.id));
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
		// Gameface runs animation callbacks before layout, so wait two frames.
		requestAnimationFrame(() => requestAnimationFrame(() => this.resized()));
	}
	restore() {
		if (this.maximized) this.toggleMaximize();
	}
	resized() {
		(this.$refs.graph as GraphEditor | undefined)?.resized();
	}
	openSelected(e: KeyboardEvent) {
		if ((e.target as HTMLElement).tagName === 'INPUT' || (e.target as HTMLElement).tagName === 'TEXTAREA') return;
		this.openNode(this.primary);
	}
	doubleClick(e: MouseEvent) {
		const node = (e.target as HTMLElement).closest('.graph [data-node]') as HTMLElement | null;
		if (node) this.openNode(node.dataset.node!);
	}
	openNode(id: string) {
		if (this.kind === 'shader') {
			if (this.recovered?.groups.some((group) => group.id === id) && !this.expandedGroups.includes(id))
				this.expand(id);
		} else if (this.animationNodes[id]) {
			this.focusAnimation(id);
		}
	}

	// Runs one inspection of the loaded level. The previous report stays until the new one arrives.
	async open(request: InspectRequest) {
		if (this.pending) return;
		this.kind = request.kind;
		this.pending = request.kind;
		this.message = 'Inspecting the loaded level...';
		try {
			const report = await inspect(request);
			if (request.kind === 'shader') this.showShader(report as ShaderReport, request);
			else this.showAnimation(report as AnimationReport);
			this.message = '';
		} catch (error) {
			const failure = error as InspectionError;
			this.message = failure.message + (failure.status ? ' (' + failure.status + ')' : '');
		} finally {
			this.pending = '';
		}
	}
	showShader(report: ShaderReport, request: Extract<InspectRequest, { kind: 'shader' }>) {
		this.shaderReport = Object.freeze(report);
		this.expanded = {};
		this.variantQuery = '';
		this.variantPath = '';
		const exact =
			request.poolIndex !== undefined ? request.database + '|' + request.path + '|' + request.poolIndex : '';
		const variant = this.variants.find((v) => v.id === exact) || this.variants[0];
		this.stageName = 'Pixel';
		this.selectVariant(variant ? variant.id : '');
	}
	showAnimation(report: AnimationReport) {
		this.animationReport = Object.freeze(report);
		this.animationFocus = '';
		this.trail = [];
		this.openPackage = '';
		this.animationList = 'References';
		this.selection = [];
	}
}
</script>
<style lang="scss" scoped>
.inspection {
	position: relative;
	flex: 1;
	min-height: 0;
	display: flex;
	overflow: hidden;
	color: #b6c8dc;
	font-size: 12px;
	line-height: 18px;

	strong {
		font-weight: 600;
		color: #f2f6fb;
	}
	.grow {
		flex: 1;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.row,
	.tabs {
		display: flex;
		align-items: center;
	}
	.row {
		padding: 2px 8px;
	}
	.row.top {
		align-items: flex-start;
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
		white-space: nowrap;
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
	button[disabled] {
		cursor: default;
		opacity: 0.55;
	}
	input,
	textarea {
		font-size: 12px;
		color: #d7e3ef;
		background-color: #101620;
		border: 1px solid #2e3b4e;
		border-radius: 3px;
		margin: 2px 3px;
		min-width: 0;
	}
	textarea {
		display: block;
		width: calc(100% - 22px);
		height: 54px;
		margin: 2px 8px;
		user-select: text;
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
	.side {
		flex-shrink: 0;
		display: flex;
		flex-direction: column;
		min-height: 0;
		background-color: #1f2633;
	}
	.browser {
		border-right: 4px solid #05070b;
	}
	.details {
		border-left: 4px solid #05070b;
		overflow: auto;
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
		background-color: #161924;
		border-bottom: 1px solid #05070b;
	}
	.menu {
		position: relative;
	}
	.options {
		position: absolute;
		top: 100%;
		right: 0;
		z-index: 10;
		min-width: 100%;
		max-height: 300px;
		overflow: auto;
		padding: 4px 0;
		background-color: #1f2633;
		border: 1px solid #05070b;
		border-radius: 4px;
	}
	.options button {
		display: block;
		width: calc(100% - 6px);
		text-align: left;
		background-color: transparent;
	}
	.empty {
		flex: 1;
		display: flex;
		align-items: center;
		justify-content: center;
		padding: 8px;
		color: #a6bad2;
		background-color: #0d121b;
	}
	.section {
		padding: 4px 0;
		border-top: 1px solid #2e3b4e;
	}
	.field {
		display: flex;
		align-items: center;
		padding: 0 8px;
	}
	.field input {
		flex: 1;
	}
	.list {
		max-height: 340px;
		overflow: auto;
	}
	.item {
		display: block;
		width: calc(100% - 16px);
		margin: 1px 8px;
		text-align: left;
		overflow: hidden;
		white-space: normal;
		overflow-wrap: break-word;
		background-color: transparent;
	}
	.item.record {
		width: calc(100% - 28px);
		margin-left: 20px;
	}
	.item.selected {
		color: #fff;
		border-color: #64b7ff;
	}
	.search {
		display: block;
		width: calc(100% - 22px);
		margin: 4px 8px;
	}
	.model {
		margin: 2px 0 2px 8px;
		border-left: 2px solid #2e3b4e;
	}
	.occurrence button {
		padding: 0 6px;
	}
	.tag {
		color: #a6bad2;
		margin-right: 8px;
		white-space: nowrap;
	}
	.text {
		white-space: normal;
		overflow-wrap: break-word;
		user-select: text;
	}
	.binding,
	.reference {
		margin: 4px 0;
		border-top: 1px solid #2e3b4e;
	}
	p,
	.hint,
	.note {
		color: #a6bad2;
	}
	p {
		margin: 0;
		padding: 3px 10px;
		overflow-wrap: break-word;
	}
	.hint {
		padding: 3px 10px;
		background-color: #161924;
	}
	.note {
		display: inline-block;
		max-width: 180px;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		font-size: 11px;
	}
	.row.note {
		display: flex;
		max-width: none;
	}
	pre {
		margin: 4px 8px;
		font-size: 11px;
		line-height: 15px;
		white-space: pre-wrap;
		user-select: text;
	}
	&.narrow .side-tabs {
		position: absolute;
		top: 0;
		right: 0;
		height: 26px;
		z-index: 1;
		border-left: 4px solid #05070b;
		box-sizing: border-box;
	}
	&.narrow .side {
		position: absolute;
		top: 26px;
		right: 0;
		bottom: 0;
		border-left: 4px solid #05070b;
		border-right: none;
		z-index: 1;
	}
}
</style>
