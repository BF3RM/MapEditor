<template>
	<div class="shader-pane">
		<div class="section">
			<div class="row">
				<InputPlaceholder :value="inspection.shaderForm.surface" text="Surface shader name">
					<input
						v-model.trim="inspection.shaderForm.surface"
						class="grow"
						aria-label="Surface shader name"
						@keydown.enter.stop="inspectShader"
					/>
				</InputPlaceholder>
				<button class="primary" :disabled="!!shaderProblem" :title="shaderProblem" @click="inspectShader">
					{{ inspection.pending === 'shader' ? 'Inspecting...' : 'Inspect' }}
				</button>
			</div>
			<div class="row">
				<button
					:aria-pressed="inspection.shaderForm.advanced"
					@click="inspection.shaderForm.advanced = !inspection.shaderForm.advanced"
				>
					{{ inspection.shaderForm.advanced ? 'Hide advanced' : 'Advanced' }}
				</button>
				<button
					v-if="!inspection.live.native"
					:disabled="!!inspection.pending"
					title="Open a Rime inspect_shader inspection.json"
					@click="chooseReport"
				>
					Open report
				</button>
				<input
					v-if="!inspection.live.native"
					ref="reportFile"
					class="file"
					type="file"
					accept=".json,application/json"
					@change="readReport"
				/>
				<span class="grow note">{{ shaderProblem && inspection.shaderForm.surface ? shaderProblem : '' }}</span>
			</div>
			<div v-if="libraryShaders.length" class="list">
				<button
					v-for="name in libraryShaders"
					:key="name"
					class="item"
					:title="name"
					:disabled="!!inspection.pending"
					@click="inspection.openSurface(name)"
				>
					{{ inspection.shortName(name) }}
				</button>
			</div>
			<template v-if="inspection.shaderForm.advanced">
				<label class="field"
					>Surface key
					<InputPlaceholder :value="inspection.shaderForm.surfaceKey" text="0x1a2b3c4d">
						<input v-model.trim="inspection.shaderForm.surfaceKey" @keydown.enter.stop="inspectShader" />
					</InputPlaceholder>
				</label>
				<label class="field"
					>Database
					<InputPlaceholder :value="inspection.shaderForm.database" text="levels/.../shaderdb">
						<input v-model.trim="inspection.shaderForm.database" />
					</InputPlaceholder>
				</label>
				<label class="field">Pool index <input v-model.trim="inspection.shaderForm.poolIndex" /></label>
				<label class="field"
					>State hash
					<InputPlaceholder :value="inspection.shaderForm.state" text="0x...">
						<input v-model.trim="inspection.shaderForm.state" />
					</InputPlaceholder>
				</label>
			</template>
		</div>
		<div v-if="inspection.live.native || inspection.target" class="section">
			<div class="row">
				<strong class="grow" :title="inspection.target ? inspection.target.name : ''">{{
					inspection.target ? inspection.target.name : 'Selected object'
				}}</strong>
				<button v-if="inspection.target" @click="frameTarget">Frame</button>
				<button :disabled="!!modelsProblem" :title="modelsProblem" @click="inspection.readModels">
					{{ inspection.target ? 'Reload' : 'Read selection' }}
				</button>
			</div>
			<p v-if="inspection.materialScope" :class="{ warning: !inspection.materialSlot.owner }">
				{{ inspection.materialScope }}
			</p>
			<DocumentPreview v-if="inspection.live.native && inspection.target" class="preview" :guids="previewGuids" />
			<p v-if="!inspection.live.native && !inspection.target">You can only select live objects in the game.</p>
			<p v-else-if="!inspection.live.native && inspection.targetObject">From the mesh of the blueprint.</p>
			<p v-else-if="!inspection.target && inspection.live.models && !inspection.live.models.length">
				Select an object in the map first.
			</p>
			<div v-for="object in inspection.liveObjects" :key="object.guid">
				<div class="row">
					<span class="grow">{{ object.name }}</span>
					<span class="tag">{{ inspection.objectStatus(object) }}</span>
				</div>
				<div v-for="model in object.models" :key="model.instanceId" class="model">
					<div v-if="object.models.length > 1" class="row note">Model {{ model.indexInBlueprint + 1 }}</div>
					<div
						v-for="slot in model.slots"
						:key="slot.index"
						class="row"
						:class="{ current: isMaterialSlot(slot) }"
					>
						<span class="grow" :title="slot.shader || ''">{{
							slot.shader ? inspection.shortName(slot.shader) : 'No shader name'
						}}</span>
						<button
							:disabled="!slot.shader || !!inspection.pending"
							:title="slot.shader ? '' : 'This slot has no shader name.'"
							@click="inspectSlot(slot)"
						>
							Inspect
						</button>
						<button
							v-if="inspection.live.native"
							@click="inspection.captureDraw(object.guid, model.instanceId, slot.index)"
						>
							Capture draw
						</button>
					</div>
				</div>
			</div>
			<template v-if="shownDraw">
				<div class="row">
					<span class="grow">Draw of slot {{ shownDraw.target.slot }}</span>
					<span class="tag">{{ shownDraw.status }}</span>
				</div>
				<template v-if="shownDraw.result">
					<div v-for="(draw, i) in inspection.list(shownDraw.result.draws)" :key="i" class="model">
						<div class="row note">
							LOD {{ draw.lod }} - subset {{ draw.subset }} - row {{ draw.row + 1 }} of
							{{ draw.instanceCount }}
						</div>
						<div v-for="(pass, j) in inspection.dx11Passes(draw.passes)" :key="j" class="row">
							<span class="grow" :title="inspection.shaderForm.advanced ? pass.solution.database : ''"
								>{{ inspection.modeLabel(pass.pass)
								}}{{
									inspection.shaderForm.advanced
										? ' - ' + pass.solution.path + ' #' + pass.solution.poolIndex
										: ''
								}}{{ pass.overridden ? ' - overridden' : ''
								}}{{ pass.suppressed ? ' - suppressed' : '' }}</span
							>
							<button
								:disabled="!!inspection.pending || !pass.solution.resolved"
								@click="inspection.openDraw(pass, inspection.slotShader(shownDraw.target))"
							>
								Open
							</button>
						</div>
					</div>
				</template>
			</template>
		</div>
		<div v-if="shaderUsers.length" class="section">
			<div class="row">
				<strong class="grow">Used by</strong>
				<span class="tag">{{ shaderUsers.length }}</span>
			</div>
			<div class="list">
				<button
					v-for="user in shaderUsers"
					:key="user.id"
					class="item"
					:class="{ selected: !!inspection.entry && user.id === inspection.entry.id }"
					:title="user.path"
					@click="openUser(user)"
				>
					{{ user.name }}
				</button>
			</div>
		</div>
		<template v-if="inspection.shaderReport">
			<div class="section">
				<div class="row"><strong class="grow">Passes</strong></div>
				<div class="list">
					<button
						v-for="pass in passes"
						:key="pass.label"
						class="item"
						:class="{ selected: pass.ids.includes(inspection.variantId) }"
						@click="inspection.selectVariant(pass.ids[0])"
					>
						{{ pass.label }}
					</button>
				</div>
			</div>
			<div v-if="inspection.shaderForm.advanced" class="section">
				<div class="row note">Loaded level - {{ databases }}</div>
				<div class="row">
					<InputPlaceholder :value="inspection.variantQuery" text="Filter variants">
						<input v-model.trim="inspection.variantQuery" class="grow" aria-label="Filter variants" />
					</InputPlaceholder>
				</div>
				<div class="list">
					<button
						v-for="v in shownVariants"
						:key="v.id"
						class="item"
						:class="{ selected: v.id === inspection.variantId }"
						:title="v.id"
						@click="inspection.selectVariant(v.id)"
					>
						{{ inspection.variantLabel(v) }}
					</button>
				</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import DocumentPreview from './DocumentPreview.vue';
import type InspectionDocument from '@/script/modules/InspectionDocument';
import { SEARCH_LIMIT, SHADER_PATH } from '@/script/modules/InspectionDocument';
import type { InspectRequest } from '@/script/modules/AssetSession';
import { library, openMaterial } from '@/script/modules/SurfaceLibrary';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import { matcher } from '@/script/modules/Utils';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

// The shader side of a game inspection document: the surface to inspect, the target's models and slots with their
// draws, the library materials that use the shader, and its passes and variants.
@Component({ components: { InputPlaceholder, DocumentPreview } })
export default class ShaderInspectionPane extends Vue {
	@Prop({ required: true }) inspection!: InspectionDocument;

	library = library;
	get modelsProblem() {
		if (this.inspection.target) return '';
		if (this.inspection.liveProblem) return this.inspection.liveProblem;
		return this.inspection.live.selection.length ? '' : 'Select an object in the map first.';
	}
	// A document shows only draws of its target. The selection view shows only draws of the selection.
	get shownDraw() {
		const draw = this.inspection.live.draw;
		if (!draw) return null;
		if (this.inspection.target) return draw.target.guid === this.inspection.target.guid.toString() ? draw : null;
		return draw.pinned ? null : draw;
	}

	get shaderProblem() {
		if (this.inspection.pending) return 'Wait until the current inspection is done.';
		const f = this.inspection.shaderForm;
		const key = f.advanced && f.surfaceKey;
		if (!f.surface && !key) return 'Enter a surface shader name.';
		if (f.surface && key) return 'Enter a surface name or a surface key, not both.';
		if (key && !/^0x[0-9a-f]{1,8}$/i.test(key)) return 'A surface key is 0x and up to 8 hex digits.';
		if (!f.advanced) return '';
		if (f.poolIndex && !/^\d+$/.test(f.poolIndex)) return 'The pool index must be a whole number.';
		if (f.poolIndex && !f.database) return 'A pool index needs a database.';
		if (f.state && !/^0x[0-9a-f]{1,16}$/i.test(f.state)) return 'A state hash is 0x and up to 16 hex digits.';
		return '';
	}
	// One entry per distinct pass label. Variants that differ only in state the label does not name share an entry.
	get passes() {
		const passes: { label: string; ids: string[] }[] = [];
		for (const v of this.inspection.variants) {
			const label = this.inspection.passLabel(v);
			const pass = passes.find((p) => p.label === label);
			if (pass) pass.ids.push(v.id);
			else passes.push({ label, ids: [v.id] });
		}
		return passes;
	}
	get shownVariants() {
		const matches = matcher(this.inspection.variantQuery);
		return this.inspection.variants.filter((v) => matches(this.inspection.variantLabel(v) + ' ' + v.stateHash));
	}
	// Library shaders that match the typed name, until that name is the open shader.
	get libraryShaders() {
		const query = this.inspection.shaderForm.surface.toLowerCase();
		if (!query || query === this.inspection.surfaceName.toLowerCase()) return [];
		return this.library.shaders.filter((name) => name.toLowerCase().includes(query)).slice(0, SEARCH_LIMIT);
	}
	// Library materials that use the open shader.
	get shaderUsers(): MaterialEntry[] {
		const surface = (this.inspection.surfaceName || this.inspection.surface).toLowerCase();
		if (!surface) return [];
		return this.library.materials.filter((m) => m.surface.toLowerCase() === surface);
	}
	get databases() {
		return Array.from(new Set((this.inspection.shaderReport?.surfaces || []).map((s) => s.database))).join(', ');
	}
	inspectShader() {
		if (this.shaderProblem) return;
		const f = this.inspection.shaderForm;
		const request: InspectRequest = { kind: 'shader', path: SHADER_PATH };
		if (f.surface) request.surface = f.surface;
		if (f.advanced) {
			if (f.surfaceKey) request.surfaceKey = f.surfaceKey;
			if (f.database) request.database = f.database;
			if (f.poolIndex) request.poolIndex = Number(f.poolIndex);
			if (f.state) request.state = f.state;
		}
		this.inspection.open(request);
	}
	openUser(entry: MaterialEntry) {
		openMaterial(entry);
	}
	get previewGuids() {
		const object = this.inspection.materialSlot?.owner || this.inspection.target;
		return object ? [object.guid.toString()] : [];
	}
	// The live slot list and the mesh data name a slot by its index and surface shader.
	isMaterialSlot(slot: { index: number; shader: string | null }) {
		return (
			!!this.inspection.materialSlot &&
			this.inspection.materialSlot.index === slot.index &&
			this.inspection.materialSlot.surface === slot.shader
		);
	}
	inspectSlot(slot: { index: number; shader: string | null }) {
		const match = this.inspection.materialSlots.find((s) => s.index === slot.index && s.surface === slot.shader);
		this.inspection.materialKey = match ? match.key : '';
		if (slot.shader) this.inspection.openSurface(slot.shader);
	}
	frameTarget() {
		const object = this.inspection.materialSlot?.owner || this.inspection.target;
		if (!object) return;
		window.editor.Select(object.guid, false, true);
		window.editor.threeManager.focus();
	}
	chooseReport() {
		const input = this.$refs.reportFile as HTMLInputElement;
		input.value = '';
		input.click();
	}
	// Opens a report that Rime's inspect_shader wrote to disk. Nothing is sent to the game or the server.
	async readReport(e: Event) {
		const file = (e.target as HTMLInputElement).files?.[0];
		if (!file || this.inspection.pending) return;
		try {
			const report = JSON.parse(await file.text());
			if (!Array.isArray(report?.surfaces) || !Array.isArray(report?.programs)) {
				this.inspection.message = file.name + " isn't a shader inspection report.";
				return;
			}
			report.request = report.request || {};
			report.diagnostics = report.diagnostics || [];
			this.inspection.kind = 'shader';
			this.inspection.showShader(report, { kind: 'shader', ...report.request });
			this.inspection.message = '';
		} catch (error) {
			this.inspection.message = "Couldn't read " + file.name + ': ' + error;
		}
	}
}
</script>
<style lang="scss" scoped>
@use '@/style/inspection.scss' as *;

.shader-pane {
	@include inspection-controls;

	.field {
		display: flex;
		align-items: center;
		padding: 0 8px;
	}
	.field input {
		flex: 1;
	}
	.model {
		margin: 2px 0 2px 8px;
		border-left: 2px solid #15181b;
	}
	.file {
		display: none;
	}
	.warning {
		color: #ffd27a;
	}
	.row.current {
		background-color: #2a3542;
	}
	.preview {
		height: 200px;
		padding: 0 8px 6px;
	}
}
</style>
