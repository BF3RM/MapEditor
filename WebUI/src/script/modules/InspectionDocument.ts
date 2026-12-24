import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { inspect, liveShaders, session } from '@/script/modules/AssetSession';
import type { InspectRequest, InspectionError, LiveSurface } from '@/script/modules/AssetSession';
import { live, models, inspectDraw } from '@/script/modules/LiveInspection';
import type { DrawTarget, SelectedObject } from '@/script/modules/LiveInspection';
import type { GameObject } from '@/script/types/GameObject';
import {
	channelLetters,
	editKey,
	editedGraph,
	isReadOnly,
	literalText,
	literalWord,
	mathGroups,
	nodeOf,
	opcodeLabel,
	shaderGraph,
	shaderNodeTitle,
	shaderLabel,
	sourceText
} from '@/script/modules/InspectionGraph';
import type {
	GraphMarks,
	NodeEditing,
	ProjectedGraph,
	ShaderArgument,
	ShaderBinding,
	ShaderDisplay,
	ShaderEdit,
	ShaderEditReport,
	ShaderNode,
	ShaderReport,
	ShaderVariant
} from '@/script/modules/InspectionGraph';
import {
	inputLane,
	materialOverview,
	pinSlots,
	relink,
	shaderBindings,
	textureCoordinates
} from '@/script/modules/MaterialOverview';
import type { PinSlot } from '@/script/modules/MaterialOverview';
import { texturePreview } from '@/script/modules/ShaderTextures';
import type { GraphEdit, PinRef } from '@/script/modules/Graph';
import { objectSlots, privateSurfaceName } from '@/script/modules/SurfaceLibrary';
import { meshMaterials } from '@/script/modules/MeshMaterials';
import type { MeshMaterial, Target } from '@/script/modules/MeshMaterials';
import { addRecord, displayPath, fieldStep, withSteps } from '@/script/modules/StructuralOverrides';
import type { IEbxRecordDraft, PathStep } from '@/script/modules/StructuralOverrides';
import type Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import type { MaterialEntry, ObjectSlot } from '@/script/modules/SurfaceLibrary';
import SetEBXFieldCommand, { recordEdit } from '@/script/commands/SetEBXFieldCommand';
import { signals } from '@/script/modules/Signals';
import { asList } from '@/script/modules/VEXT';
import ShaderDraftCommand from '@/script/commands/ShaderDraftCommand';
import AnimationInspectionState from '@/script/modules/AnimationInspectionState';
import type { AnimationInspection, ProgramEdits } from '@/script/modules/RimeRequests';

// Above this many nodes the graph starts with the nodes behind one output.

export const SEARCH_LIMIT = 200;

// Render modes that draw the visible color of a surface, best first. Other modes come next, and depth, shadow and
// motion passes last.
const COLOR_MODES = [
	'DeferredShadingGBufferLayout0',
	'Default',
	'DeferredShadingUnlit',
	'DeferredShadingEmissive',
	'DeferredShadingGBufferLayout1'
];
const HIDDEN_MODES = /ZOnly|Shadow|Depth|Velocity|Distortion/;
const MODE_LABELS: Record<string, string> = {
	DeferredShadingGBufferLayout0: 'Surface',
	DeferredShadingGBufferLayout1: 'Surface (second layout)',
	Default: 'Forward',
	ZOnly: 'Depth only',
	Velocity: 'Motion'
};

// The engine draws with Dx11 programs only.
export const SHADER_PATH = 'Dx11';

// The edits that the shader editor made on a program. The Terrain panel makes the ones that add nodes or change textures.
const shaderEdits = (programs: ProgramEdits[] | undefined, program?: string) =>
	programs?.find(
		(live): live is ProgramEdits & { edits: ShaderEdit[] } =>
			live.program === program && !!live.edits && !live.additions?.length
	);

// Compares edit lists. Edits that went through the game's JSON come back with their fields in another order.
function editsKey(edits: ShaderEdit[]) {
	return JSON.stringify(
		edits.map((edit) =>
			Object.keys(edit)
				.sort()
				.map((field) => [field, edit[field as keyof ShaderEdit]])
		)
	);
}

function sameObject(a?: GameObject | null, b?: GameObject | null) {
	return !!a && !!b && a.guid.toString() === b.guid.toString();
}

function step(field: Field<any>): PathStep {
	const value = field.value;
	return fieldStep(field.name, value instanceof Reference ? value.instanceGuid.toString() : undefined);
}

// One game inspection document: the shader report it shows, its selection, the pending shader edits, the material of
// the target's slot and the animation side. The document's panes and its Details tab read and change it. It is a Vue
// instance without a template because its getters are expensive and need caching.
@Component
export default class InspectionDocument extends Vue {
	// With a target, the view inspects only that object's materials and opens its first slot.
	@Prop({ default: null }) target!: GameObject | null;
	// The surface shader to open, and the library material it was opened from.
	@Prop({ default: '' }) surface!: string;
	@Prop({ default: null }) entry!: MaterialEntry | null;

	live = live;
	kind: 'shader' | 'animation' = 'shader';
	pending = '';
	message = '';
	selection: string[] = [];
	connections: { disconnect(): void }[] = [];

	created() {
		this.connections = [
			// A material edit respawns the object in place, so the target does not change. Its models are new instances.
			signals.spawnedGameObject.connect((result) => {
				if (this.target && this.target.guid.equals(result.gameObjectTransferData.guid)) this.readModels();
			}),
			signals.historyChanged.connect(() => {
				const undos = window.editor.history.undos;
				const last = undos[undos.length - 1];
				this.lastDraft = last instanceof ShaderDraftCommand && last.inspection === this ? last.program : '';
			})
		];
	}

	beforeDestroy() {
		this.connections.forEach((connection) => connection.disconnect());
		window.editor.history.remove((cmd: unknown) => cmd instanceof ShaderDraftCommand && cmd.inspection === this);
		this.animation.$destroy();
	}

	shaderForm = { surface: '', advanced: false, surfaceKey: '', database: '', poolIndex: '', state: '' };
	shaderReport: ShaderReport | null = null;
	surfaceName = '';
	variantId = '';
	variantQuery = '';
	stageName = 'Pixel';
	outputFocus = '';
	expanded: Record<string, string[]> = {};
	foldMath = true;
	shaderRequest: Extract<InspectRequest, { kind: 'shader' }> | null = null;

	// By original program id: the pending edits by node and pin, and the last generate_surface report with the edits it
	// answered. lastDraft is the program whose draft change is the last step in the editor's History.
	drafts: Record<string, Record<string, ShaderEdit>> = {};
	lastDraft = '';
	editResults: Record<string, { edits: string; report: ShaderEditReport }> = {};
	// Where Apply puts the edits: the surface, for every material that uses it, or a surface of the shown material alone.
	editScope: 'surface' | 'material' = 'surface';

	animation = new AnimationInspectionState();

	targetObject: SelectedObject | null = null;
	// The target's mesh materials, frozen so Vue does not observe the owners' scene objects.
	materialSlots: readonly ObjectSlot[] = [];
	materialKey = '';
	// The current slot's mesh and material instances, frozen like the slots.
	materialData: Readonly<{ object: Target; mesh: Target; material: MeshMaterial }> | null = null;
	// Counts material edits. The owner's overrides are not reactive, so values read from them depend on this.
	materialEdits = 0;
	opening: 'models' | 'draw' | '' = '';
	requested: DrawTarget | null = null;

	preview(path?: string) {
		return path ? texturePreview(path) : undefined;
	}

	get primary() {
		return this.selection[this.selection.length - 1] || '';
	}
	get liveProblem() {
		return this.live.native ? '' : 'Live selection needs VeniceEditor in game.';
	}
	get liveObjects() {
		if (this.target) return this.targetObject ? [this.targetObject] : [];
		return this.live.models || [];
	}
	// Lua writes an empty list as {}.
	list<T>(value: T[] | object | undefined): T[] {
		return Array.isArray(value) ? value : [];
	}

	// Shader

	// Dx11 variants only, best pass first.
	get variants(): ShaderVariant[] {
		const variants = (this.shaderReport?.surfaces || [])
			.flatMap((surface) => surface.variants)
			.filter((v) => v.path === SHADER_PATH);
		return variants.sort((a, b) => this.variantRank(a) - this.variantRank(b));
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
	// The original graph with the pending edits.
	get recovered() {
		return this.program?.graph && editedGraph(this.program.graph, this.draftEdits);
	}
	// Math groups first, as they hold Rime's groups whole, so expanding them reveals the smaller ones.
	get grouped() {
		const recovered = this.recovered;
		if (!recovered) return undefined;
		return { ...recovered, groups: [...(this.foldMath ? mathGroups(recovered) : []), ...recovered.groups] };
	}
	get groups() {
		return this.grouped?.groups || [];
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
		if (
			this.stageName === 'Pixel' &&
			this.variant?.state.mode === 'ShaderRenderMode_DeferredShadingGBufferLayout0'
		) {
			Object.assign(names, {
				o0: 'Normal and smoothness',
				o1: 'Base color and specular',
				o2: 'Material data',
				o3: 'Indirect lighting'
			});
		}
		const fields = shaderBindings(this.stage?.bindings || []);
		const rows = new Map<string, Set<string>>();
		for (const [key, binding] of fields) {
			if (!binding.name) continue;
			const register = key.split(':')[0];
			const labels = rows.get(register) || new Set<string>();
			labels.add(binding.name);
			rows.set(register, labels);
		}
		for (const [register, labels] of rows) names[register] = Array.from(labels).join(' - ');
		for (const [register, name] of Object.entries(this.engineConstants)) names[register] = name;
		const sets: Record<string, Set<number>> = {};
		for (const [source, uv] of Object.entries(this.uvLanes)) {
			(sets[nodeOf(source)] = sets[nodeOf(source)] || new Set()).add(uv.set);
		}
		for (const [register, set] of Object.entries(sets)) {
			names[register] = 'UV ' + Array.from(set).sort().join(' and ');
		}
		return names;
	}
	// The constant rows no binding names, by the variable the program's reflection gives them. The engine sets these,
	// such as the camera position and the light probe.
	get engineConstants() {
		const signature = this.program?.interface;
		const bound = new Set(
			Array.from(shaderBindings(this.stage?.bindings || []).keys()).map((key) => key.split(':')[0])
		);
		const names: Record<string, string> = {};
		for (const buffer of signature?.constantBuffers || []) {
			const resource = signature!.resources?.find((r) => r.kind === 'ConstantBuffer' && r.name === buffer.name);
			if (!resource) continue;
			for (const variable of buffer.variables) {
				const last = Math.floor((variable.offset + variable.size - 1) / 16);
				for (let row = Math.floor(variable.offset / 16); row <= last; row++) {
					const register = 'cb' + resource.register + '[' + row + ']';
					if (!bound.has(register))
						names[register] = names[register] ? names[register] + ' - ' + variable.name : variable.name;
				}
			}
		}
		return names;
	}
	get uvLanes() {
		const surface = this.shaderReport?.surfaces.find((s) => s.variants.some((v) => v.id === this.variantId));
		if (!this.recovered || !surface) return {};
		return textureCoordinates(this.recovered, this.stage?.bindings || [], surface.streamedTextures || []);
	}
	// Lane names of texture coordinates, U and V, with the set when one input carries several.
	get shaderDisplay(): ShaderDisplay {
		const uv = this.uvLanes;
		const sets: Record<string, Set<number>> = {};
		for (const [source, { set }] of Object.entries(uv))
			(sets[nodeOf(source)] = sets[nodeOf(source)] || new Set()).add(set);
		const lanes: Record<string, string> = {};
		for (const [source, { set, axis }] of Object.entries(uv)) {
			lanes[source] = sets[nodeOf(source)].size > 1 ? axis + set : axis;
		}
		return { lanes, engine: new Set(Object.keys(this.engineConstants)), values: this.parameterValues };
	}
	// The value of each parameter lane, such as 0.25 for cb1[5]:x: the material's, else the shader's default.
	get parameterValues() {
		const values: Record<string, number> = {};
		for (const binding of this.stage?.bindings || []) {
			const match = /^(\w+\[\d+\])\.([xyzw]+)$/.exec(binding.register || '');
			if (binding.kind !== 'externalValue' || !binding.floats || !match) continue;
			const floats = binding.name
				? this.parameterValue({ name: binding.name, defaults: binding.floats })
				: binding.floats;
			Array.from(match[2]).forEach((lane, i) => (values[match[1] + ':' + lane] = floats[i]));
		}
		return values;
	}
	get outputNames() {
		const names = Array.from(new Set((this.recovered?.outputs || []).map((o) => o.register)));
		return this.recovered?.sideEffects.length ? [...names, 'discard'] : names;
	}
	get expandedGroups() {
		return (this.program && this.expanded[this.program.id]) || [];
	}
	get overview() {
		if (!this.grouped || !this.stage) return null;
		const layout0 = this.variant?.state.mode === 'ShaderRenderMode_DeferredShadingGBufferLayout0';
		return materialOverview(this.grouped, layout0, this.registerNames, this.editMarks, this.shaderDisplay);
	}
	get selectedChannel() {
		return this.overview?.channels.find((c) => c.id === this.primary);
	}
	// The surface view's Material outputs show with the Material node, a channel or nothing selected.
	get showOutputs() {
		const overview = this.overview;
		if (!overview || this.outputFocus || !overview.channels.length) return false;
		return !this.primary || this.primary === 'surface' || !!this.selectedChannel;
	}
	// The pins of the selected Material node, channel or group, with the operands behind each.
	get selectedPins() {
		if (this.showOutputs) {
			const channels = this.selectedChannel ? [this.selectedChannel] : this.overview!.channels;
			return channels
				.filter((channel) => this.overview!.slots[channel.id]?.length && !channel.constant)
				.map((channel) => ({
					key: channel.id,
					label: channel.name,
					// Render targets store floats, whatever operation copies the value there.
					type: 'float',
					slots: this.overview!.slots[channel.id]
				}));
		}
		const group = this.shaderGroup;
		if (!group || !this.recovered) return [];
		return group.inputs.map((input) => ({
			key: input.pin,
			label: input.pin,
			slots: pinSlots(this.recovered!, group.id, input.pin, group)
		}));
	}
	selectNodes(ids: string[]) {
		this.selection = ids;
	}

	get surfaceChannels() {
		if (this.selectedChannel) return [this.selectedChannel];
		return this.overview?.channels || [];
	}

	// The textures and named parameters a channel reads, else its values, else that it is computed.
	channelSummary(channel: { id: string; name: string; members: Set<string> }) {
		const names = new Set<string>();
		for (const id of channel.members) {
			const node = this.shaderNodes[id];
			const named = node?.kind === 'constant' && this.registerNames[node.register || ''];
			if (node?.kind === 'resource' || named) names.add(this.shaderTitle(node));
		}
		if (names.size) return Array.from(names).join(', ');
		const pin = this.overview!.projected.nodes.find((node) => node.id === 'surface')?.inputs.find(
			(p) => p.key === channel.id
		);
		return pin && pin.label !== channel.name ? pin.label.slice(channel.name.length + 3) : 'Computed';
	}

	get surfaceSamples() {
		const samples = new Set(this.surfaceChannels.flatMap((channel) => Array.from(channel.samples.keys())));
		const result = [];
		for (const id of samples) {
			const node = this.originalNodes[id];
			const texture = node?.arguments.find((arg) => arg.pin === 'texture')?.register;
			if (!texture || !node.channels) continue;
			const channels = this.draft[editKey(id)]?.channels || node.channels;
			const lanes = [];
			for (const [index, value] of channels.entries()) {
				const targets = this.overview!.channels.filter((channel) => channel.samples.get(id)?.has(index));
				if (!targets.some((channel) => this.surfaceChannels.includes(channel))) continue;
				const shared = targets
					.filter((channel) => channel !== this.selectedChannel)
					.map((channel) => channel.name);
				lanes.push({
					index,
					label: ['Red', 'Green', 'Blue', 'Alpha'][index] + ' from',
					value,
					shared: this.selectedChannel ? shared.join(', ') : ''
				});
			}
			result.push({ id, name: this.shaderTitle(node), lanes });
		}
		return result;
	}

	setSample(id: string, index: number, value: number) {
		const channels = [...(this.draft[editKey(id)]?.channels || this.originalNodes[id].channels!)];
		if (channels[index] === value) return;
		channels[index] = value;
		this.setSurfaceValue(id, 'channels', channels);
	}

	constantText({ node, index }: { node: string; index: number }) {
		const values = this.draft[editKey(node)]?.values || this.originalNodes[node].values!;
		return literalText(values[index]);
	}

	setConstant(constant: { node: string; index: number }, input: HTMLInputElement) {
		const { node, index } = constant;
		const value = Number(input.value);
		if (!input.value.trim() || !(value >= 0 && value <= 1)) {
			input.value = this.constantText(constant);
			this.message = 'Enter a value between 0 and 1.';
			return;
		}
		const values = [...(this.draft[editKey(node)]?.values || this.originalNodes[node].values!)];
		values[index] = literalWord(input.value)!;
		this.message = '';
		this.setSurfaceValue(node, 'values', values);
	}

	setSurfaceValue(node: string, field: 'values' | 'channels', values: number[]) {
		const key = editKey(node);
		const edit: ShaderEdit = { ...this.draft[key], node, [field]: values };
		if (values.every((value, i) => value === this.originalNodes[node][field]![i])) delete edit[field];
		this.editNode(key, Object.keys(edit).length > 1 ? edit : null);
	}

	get shaderProjection(): { graph: ProjectedGraph; focus: string } | null {
		const recovered = this.grouped;
		if (!recovered) return null;
		const focus = this.outputFocus;
		if (!focus && this.overview?.channels.length) return { graph: this.overview.projected, focus: '' };
		const channel = this.overview?.channels.find((c) => c.id === focus);
		const register = channel?.register || (focus === 'all' ? '' : focus);
		return {
			graph: shaderGraph(
				recovered,
				this.expandedGroups,
				register,
				this.registerNames,
				channel?.lanes,
				this.editMarks,
				this.shaderDisplay
			),
			focus
		};
	}
	get shaderNode() {
		return this.shaderNodes[this.primary];
	}
	get shaderGroup() {
		return this.groups.find((group) => group.id === this.primary);
	}
	get shaderOutput() {
		return this.primary.startsWith('output:') ? this.primary.slice(7) : '';
	}
	get shaderRows() {
		const node = this.shaderNode;
		if (!node) return [];
		const rows: [string, string][] = [];
		const name = node.register && this.registerNames[node.register];
		if (name && this.shaderForm.advanced) rows.push(['Name', name]);
		if (node.kind === 'resource' && node.channels) rows.push(...this.textureRows(node));
		else if (node.lanes.length) rows.push(['Lanes', node.lanes.join(' ')]);
		if (node.type) rows.push(['Type', node.type + (node.saturate ? ', saturated' : '')]);
		if (node.dimension) rows.push(['Resource', node.dimension]);
		for (const argument of node.arguments) rows.push([argument.pin, this.argumentText(argument, node.type)]);
		if (node.reason) rows.push(['Read-only', node.reason]);
		for (const diagnostic of this.program?.diagnostics || []) {
			if (diagnostic.instruction === node.instruction) rows.push(['Diagnostic', diagnostic.message]);
		}
		if (!this.shaderForm.advanced) return rows;

		rows.push(['Id', node.id]);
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
		if (node.register) rows.push(['Register', node.register]);
		if (node.channels) rows.push(['Channels', node.channels.join(' ')]);
		return rows;
	}
	// What a texture sample reads and which parts of the material it colours.
	textureRows(node: ShaderNode): [string, string][] {
		const rows: [string, string][] = [];
		const letter = (index: number) => channelLetters[node.channels![index]];

		const coordinate = node.arguments.find((a) => a.pin === 'coordinate')?.sources.slice(0, 2) || [];
		const inputs = coordinate.map((source) => inputLane(source, this.shaderNodes));
		const sets = new Set(inputs.map((input) => input && this.uvLanes[input]?.set));
		const [set] = Array.from(sets);
		if (sets.size === 1 && set !== undefined) {
			const direct = inputs.every((input, i) => input === coordinate[i]);
			rows.push(['UV', 'UV ' + set + (direct ? '' : ', transformed')]);
		}

		// The node editor offers the channels of an editable sample.
		if (!this.editableNode) rows.push(['Channels', node.channels!.map((_, i) => letter(i)).join(' ')]);

		const feeds = (this.overview?.channels || [])
			.filter((channel) => channel.samples.has(node.id))
			.map((channel) => {
				const read = Array.from(channel.samples.get(node.id)!).sort();
				return channel.name + ' (' + read.map(letter).join(' ') + ')';
			});
		if (feeds.length) rows.push(['Feeds', feeds.join(', ')]);
		return rows;
	}
	// The selected variant's bindings that name the node's registers.
	get nodeBindings(): ShaderBinding[] {
		const node = this.shaderNode;
		if (!node || !this.stage) return [];
		const registers = [node.register, ...node.arguments.map((a) => a.register)].filter(Boolean);
		return this.stage.bindings.filter((binding) => registers.includes((binding.register || '').split('.')[0]));
	}
	// Named bindings of the shown stage, once per name.
	get parameters(): ShaderBinding[] {
		const seen = new Set<string>();
		return (this.stage?.bindings || []).filter((binding) => {
			if (!binding.name || seen.has(binding.name)) return false;
			seen.add(binding.name);
			return true;
		});
	}
	get programRows() {
		const program = this.program!;
		const rows: [string, string][] = [['Instructions', String(program.instructions.length)]];
		if (!this.shaderForm.advanced) return [];

		rows.push(['Program', program.id.slice(0, 16)]);
		rows.push(['Profile', program.profile + ' - ' + program.size + ' bytes']);
		rows.push(['Used by', program.variants.length + ' variants']);
		const editing = program.editing;
		if (editing) rows.push(['Regeneration', editing.editable ? 'Regenerated' : editing.problem || editing.status]);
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

	// Editing

	get originalNodes() {
		const map: Record<string, ShaderNode> = {};
		for (const node of this.program?.graph?.nodes || []) map[node.id] = node;
		return map;
	}
	// Why nothing in the shown program can be edited, or empty.
	get editProblem() {
		const program = this.program;
		if (!program || !program.graph) return '';
		if (this.stageName !== 'Pixel') return 'Only pixel programs can be edited.';
		if (!program.editing) return 'Rime reported no edits for this program.';
		if (!program.editing.editable)
			return 'Rime cannot regenerate this program: ' + (program.editing.problem || program.editing.status);
		if (!program.editing.nodes.length) return 'Rime found nothing it can change in this program.';
		return '';
	}
	get capabilities() {
		const map: Record<string, NodeEditing> = {};
		if (this.editProblem) return map;
		for (const node of this.program?.editing?.nodes || []) map[node.node] = node;
		return map;
	}
	// The operation that reads each literal. Literals show on that operation's pins.
	get literalReaders() {
		const map: Record<string, string> = {};
		for (const node of Object.values(this.originalNodes)) {
			for (const argument of node.arguments) {
				for (const source of argument.sources) map[source.split(':')[0]] = node.id;
			}
		}
		return map;
	}
	get editMarks(): GraphMarks {
		return {
			edited: new Set(this.draftEdits.map((edit) => this.editTarget(edit.node))),
			editable: new Set(Object.keys(this.capabilities).map((id) => this.editTarget(id)))
		};
	}
	get editableNodes() {
		return Array.from(this.editMarks.editable)
			.map((id) => this.originalNodes[id])
			.filter(Boolean)
			.sort((a, b) => (a.instruction ?? -1) - (b.instruction ?? -1))
			.map((node) => ({
				id: node.id,
				label: this.shaderTitle(node) + (this.shaderForm.advanced ? ' - ' + node.id : '')
			}));
	}
	get draft(): Record<string, ShaderEdit> {
		return (this.program && this.drafts[this.program.id]) || {};
	}
	get draftEdits() {
		return Object.values(this.draft);
	}
	get draftKey() {
		return editsKey(this.draftEdits);
	}
	get canUndoEdit() {
		return !!this.program && this.lastDraft === this.program.id;
	}
	// The last report, while it answers the pending edits.
	get editResult() {
		const result = this.program && this.editResults[this.program.id];
		return result && result.edits === this.draftKey ? result.report : null;
	}
	get surfaceKey() {
		return this.shaderReport?.surfaces.find((s) => s.variants.some((v) => v.id === this.variantId))?.key || '';
	}
	// The edited surface the game runs in the chosen scope. A material has its own while it names it.
	get liveSurface(): LiveSurface | undefined {
		if (this.editScope !== 'material') return liveShaders.surfaces[this.surfaceKey];
		const name = this.privateName;
		if (!name || !this.namesPrivateSurface) return undefined;
		return Object.values(liveShaders.surfaces).find((live) => live.name === name);
	}
	// The edits the game runs that were made on the shown program, whoever applied them.
	get liveEdit() {
		return shaderEdits(this.liveSurface?.programs, this.program?.id);
	}
	// The other edits of the surface that the game runs. Apply and Revert in game keep them.
	get otherLiveEdits() {
		return (this.liveSurface?.programs || []).filter((live) => live !== this.liveEdit);
	}
	get draftIsLive() {
		return !!this.liveEdit && editsKey(this.liveEdit.edits) === this.draftKey;
	}
	// The name of the surface that Apply makes for the shown material alone.
	get privateName() {
		const owner = this.materialSlot?.owner;
		const material = this.materialData?.material;
		if (!owner || !material?.surface) return '';
		return privateSurfaceName(material.surface, owner.guid.toString(), material.index);
	}
	// The surface asset the mesh asset gives the shown material.
	get originalSurfaceAsset() {
		const reference = this.materialData?.material.instance.fields.shader?.value?.shader?.value;
		return reference
			? { partitionGuid: String(reference.partitionGuid), instanceGuid: String(reference.instanceGuid) }
			: null;
	}
	// The instance guid of the surface asset that the owner's override makes the shown material name, if any.
	get overriddenSurface() {
		void this.materialEdits;
		const owner = this.materialSlot?.owner;
		const material = this.materialData?.material;
		if (!owner || !material) return '';
		const path = ['object', 'mesh', 'materials', String(material.field.name), 'shader', 'shader'].join('.');
		const record = Object.values(owner.overrides).find((r) => r.op === 'set' && displayPath(r.path) === path);
		return record?.ref ? String(record.value?.instance || '') : '';
	}
	get namesPrivateSurface() {
		const guid = this.overriddenSurface.toUpperCase();
		return !!guid && guid !== this.originalSurfaceAsset?.instanceGuid.toUpperCase();
	}
	// The results for the programs that render in a mode of the shown program.
	get passResults() {
		const programs = this.editResult?.programs || [];
		const shown = programs.find((p) => p.program === this.program?.id);
		return programs.filter((p) => p.modes.some((mode) => shown?.modes.includes(mode)));
	}
	get passedChecks() {
		const programs = this.passResults;
		return programs.filter((p) => p.status === 'generated').length + ' of ' + programs.length + ' programs';
	}
	get previewProblem() {
		if (this.pending) return 'An inspection is running.';
		if (!this.draftEdits.length) return 'Make an edit first.';
		return '';
	}
	get applyProblem() {
		if (this.previewProblem) return this.previewProblem;
		if (!session.owner) return 'Only the owner of the asset view can change the game.';
		if (this.editScope === 'material' && !this.privateName)
			return 'Open the material from an object in the level to edit it alone.';
		if (this.editResult?.refusal) return 'Rime refused these edits. Change them first.';
		return '';
	}
	get revertProblem() {
		if (this.pending) return 'An inspection is running.';
		if (!session.owner) return 'Only the owner of the asset view can change the game.';
		return '';
	}
	// The passes that run the shown program. The game swaps the program itself, so every user changes.
	get scopeText() {
		if (this.editScope === 'material') {
			const owner = this.materialSlot?.owner;
			return (
				'Applies to all players, on this material of ' +
				(owner ? owner.getCleanName() : 'the object') +
				' only. Other materials that use the surface keep the original.'
			);
		}
		const ids = this.program?.variants || [];
		const passes = Array.from(new Set(this.variants.filter((v) => ids.includes(v.id)).map(this.passLabel)));
		return (
			'Applies to all players and every material using this surface, in every program of ' +
			(passes.join(', ') || 'this pass') +
			' that has what the edits change.'
		);
	}
	// The selected node of the original graph, when Rime can change it or a literal it reads.
	get editableNode() {
		const node = this.originalNodes[this.primary];
		if (!node || this.editProblem) return undefined;
		const literals = node.arguments.some((argument) =>
			argument.sources.some((source) => this.capabilities[source.split(':')[0]]?.values)
		);
		return this.capabilities[node.id] || literals ? node : undefined;
	}
	get nodeEditProblem() {
		const node = this.shaderNode;
		if (!node || this.editableNode) return '';
		if (this.editProblem) return this.editProblem;
		if (isReadOnly(node)) return 'Read-only code. Rime keeps it unchanged.';
		if (node.kind === 'input' || node.kind === 'constant')
			return 'Change the inputs of the operations that read it.';
		return 'Rime cannot change this node.';
	}
	get groupEditable() {
		return !!this.shaderGroup && this.shaderGroup.members.some((id) => this.editMarks.editable.has(id));
	}
	// Nodes that can feed the selected node: inputs, parameters and earlier results. Rime refuses a result that its
	// register no longer holds.
	get sourceOptions() {
		const target = this.editableNode;
		if (!target) return [];
		const counts: Record<string, number> = {};
		const options: { value: string; label: string }[] = [];
		for (const node of Object.values(this.originalNodes)) {
			const earlier =
				(node.kind === 'operation' || node.kind === 'resource') &&
				node.id !== target.id &&
				(node.instruction ?? -1) < (target.instruction ?? -1);
			if (!earlier && node.kind !== 'input' && node.kind !== 'constant') continue;
			const title = this.shaderTitle(node);
			counts[title] = (counts[title] || 0) + 1;
			const label = counts[title] > 1 ? title + ' ' + counts[title] : title;
			options.push({ value: node.id, label: this.shaderForm.advanced ? label + ' - ' + node.id : label });
		}
		return options;
	}

	// A literal's edit marks the operation that reads it.
	editTarget(id: string) {
		return this.originalNodes[id]?.kind === 'literal' ? this.literalReaders[id] || id : id;
	}
	editText(edit: ShaderEdit) {
		const id = this.editTarget(edit.node);
		const node = this.originalNodes[id];
		const parts: string[] = [];
		const pin = edit.pin ? edit.pin + ' ' : '';
		if (edit.opcode) parts.push('operation ' + opcodeLabel(edit.opcode));
		if (edit.saturate !== undefined) parts.push(edit.saturate ? 'clamped to 0-1' : 'not clamped');
		if (edit.channels) parts.push('channels ' + edit.channels.map((c) => 'RGBA'[c]).join(''));
		if (edit.values) {
			const channel = this.overview?.channels.find((c) => c.constant?.node === edit.node);
			if (channel?.constant) return channel.name + ': ' + this.constantText(channel.constant);
			const argument = node?.arguments.find((a) =>
				a.sources.some((source) => source.startsWith(edit.node + ':'))
			);
			parts.push((argument ? argument.pin + ' ' : '') + 'value');
		}
		if (edit.sources) {
			const source = this.originalNodes[edit.sources[0].split(':')[0]];
			parts.push(pin + 'from ' + (source ? this.shaderTitle(source) : edit.sources[0]));
		}
		if (edit.negate !== undefined) parts.push(pin + (edit.negate ? 'negated' : 'not negated'));
		if (edit.absolute !== undefined) parts.push(pin + (edit.absolute ? 'absolute' : 'not absolute'));
		if (edit.register) parts.push(pin + 'reads ' + shaderLabel(this.registerNames[edit.register] || edit.register));
		return (node ? this.shaderTitle(node) : id) + ': ' + parts.join(', ');
	}
	editNode(key: string, edit: ShaderEdit | null) {
		this.editNodes([[key, edit]]);
	}
	// One undo step for all changes.
	editNodes(changes: [string, ShaderEdit | null][]) {
		const next = { ...this.draft };
		for (const [key, edit] of changes) {
			if (edit) next[key] = edit;
			else delete next[key];
		}
		window.editor.execute(new ShaderDraftCommand(this, this.program!.id, this.draft, next));
	}
	setDraft(program: string, draft: Record<string, ShaderEdit>) {
		this.$set(this.drafts, program, draft);
	}

	// Graph links. A drop on a pin relinks the operands of the original program behind it.
	get graphEditable() {
		return this.kind === 'shader' && !!this.recovered && !this.editProblem && !!this.program?.editing;
	}
	slotsAt(node: string, pin: string): PinSlot[] {
		if (node === 'surface') return this.overview?.slots[pin] || [];
		return pinSlots(
			this.recovered!,
			node,
			pin,
			this.groups.find((group) => group.id === node)
		);
	}
	// A collapsed group's output pins are their lane sources. Other nodes' are their lanes.
	sourceAt(ref: PinRef) {
		return this.groups.some((group) => group.id === ref.node) ? ref.pin : ref.node + ':' + ref.pin;
	}
	relinkAt(output: PinRef, input: PinRef, replacing = '') {
		const slots = this.slotsAt(input.node, input.pin);
		return relink(slots, this.originalNodes, this.capabilities, this.draft, this.sourceAt(output), replacing);
	}
	connectProblem(output: PinRef, input: PinRef) {
		if (!this.graphEditable) return this.editProblem || 'Inspection is read-only.';
		if (this.pending) return 'An inspection is running.';
		return this.relinkAt(output, input).problem;
	}
	// A moved link replaces its source on the same pin. Moved to another pin, it links there and the old pin keeps its
	// source, because an edit cannot remove an operand.
	graphEdit(edit: GraphEdit) {
		if (edit.kind === 'connect' || edit.kind === 'reconnect') {
			const output = { node: edit.from, pin: edit.output, direction: 'out' as const };
			const input = { node: edit.to, pin: edit.input, direction: 'in' as const };
			const moved = edit.kind === 'reconnect' && this.projected?.edges.find((e) => e.id === edit.edge);
			const replacing =
				moved && moved.to === edit.to && moved.input === edit.input ? moved.id.split('\n')[2] : '';
			const { changes, problem } = this.relinkAt(output, input, replacing);
			this.message = problem;
			if (!problem) this.editNodes(changes);
		} else if (edit.kind === 'disconnect' || edit.kind === 'delete' || edit.kind === 'cut') {
			this.message =
				'Rime cannot remove operands or operations. Drag another output onto the pin to replace its link.';
		}
	}
	undoEdit() {
		window.editor.undo();
	}
	redoEdit() {
		window.editor.redo();
	}
	// Rime makes the edits in every program of the original surface and regenerates them. With apply, the game then runs
	// the edited surface.
	generateSurface(programs: ProgramEdits[], apply: boolean) {
		const request = this.shaderRequest;
		const material = this.editScope === 'material';
		return inspect({
			kind: 'shader-edit',
			surface: request?.surface,
			surfaceKey: request?.surfaceKey,
			database: request?.database,
			programs,
			apply,
			name: material ? this.privateName : undefined,
			original: material ? this.materialData?.material.surface : undefined
		}) as Promise<ShaderEditReport>;
	}
	// Previews or applies the pending edits.
	async runEdit(apply: boolean) {
		if (apply ? this.applyProblem : this.previewProblem) return;
		const program = this.program!.id;
		const edits = this.draftEdits;
		const key = this.draftKey;
		this.pending = 'edit';
		this.message = apply ? 'Regenerating and applying the surface...' : 'Regenerating the surface...';
		try {
			const report = await this.generateSurface([...this.otherLiveEdits, { program, edits }], apply);
			// Lua writes an empty list as {}.
			report.programs = asList(report.programs);
			report.diagnostics = asList(report.diagnostics);
			this.$set(this.editResults, program, { edits: key, report: Object.freeze(report) });
			if (report.refusal) this.message = 'Rime refused the edits. See Details.';
			else if (!report.surfaceKey) this.message = 'No program of the surface takes these edits. See Details.';
			else if (!apply) this.message = 'Preview of the regenerated surface.';
			else {
				const live = shaderEdits(liveShaders.surfaces[report.surfaceKey]?.programs, program);
				if (live && editsKey(live.edits) === key) {
					const missing = report.diagnostics.find(({ code }) => code === 'missing_program');
					this.message = 'The game runs the edited surface.' + (missing ? ' ' + missing.message : '');
					if (report.privateSurface) this.pointMaterial(report.privateSurface);
				} else {
					this.message = 'The server accepted the edit. This client has not applied it.';
				}
			}
		} catch (error) {
			const failure = error as InspectionError;
			this.message = failure.message + (failure.status ? ' (' + failure.status + ')' : '');
		} finally {
			this.pending = '';
		}
	}
	// The game sends the live edits after each change, so liveEdit follows without help.
	async revertEdit() {
		if (!this.liveEdit || this.revertProblem) return;
		const others = this.otherLiveEdits;
		// The material's own surface stays loaded, so that undo can point the material at it again.
		if (this.editScope === 'material' && !others.length) {
			if (this.originalSurfaceAsset) this.pointMaterial(this.originalSurfaceAsset);
			this.message = 'The material uses the original surface.';
			return;
		}
		this.pending = 'edit';
		this.message = 'Restoring the original surface...';
		try {
			if (others.length) {
				const report = await this.generateSurface(others, true);
				this.message = report.refusal || 'The game runs the surface with the edits of the other passes.';
			} else {
				await inspect({ kind: 'shader-revert', target: this.surfaceKey });
				this.message = 'The game runs the original surface.';
			}
		} catch (error) {
			const failure = error as InspectionError;
			this.message = failure.message + (failure.status ? ' (' + failure.status + ')' : '');
		} finally {
			this.pending = '';
		}
	}
	// Shows a node of the operations graph: all operations when the shown output does not use it, with its groups open.
	revealNode(id: string) {
		if (!this.recovered) return;
		if (!this.shaderProjection?.graph.nodes.some((node) => node.id === id)) {
			const closed = this.groups.filter((g) => g.members.includes(id) && !this.expandedGroups.includes(g.id));
			const channel = this.surfaceChannels.find((item) => item.members.has(id));
			this.outputFocus = channel?.id || 'all';
			this.$set(this.expanded, this.program!.id, [...this.expandedGroups, ...closed.map((g) => g.id)]);
		}
		this.selectNodes([id]);
		this.frameGroup([id]);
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
	modeLabel(mode: string) {
		const name = this.shortMode(mode);
		return (
			MODE_LABELS[name] ||
			name
				.replace(/^DeferredShading/, '')
				.replace(/([a-z])([A-Z])/g, '$1 $2')
				.trim()
		);
	}
	passLabel(v: ShaderVariant) {
		return this.modeLabel(v.state.mode);
	}
	variantRank(v: ShaderVariant) {
		const state = v.state;
		return (
			this.passRank(state.mode) * 4 +
			(state.instancingMethod?.endsWith('_None') ? 0 : 2) +
			(state.skinningMethod?.endsWith('_None') ? 0 : 1)
		);
	}
	outputText(name: string) {
		if (name === 'discard') return 'Discard';
		if (name === 'all') return 'All outputs';
		return shaderLabel(this.registerNames[name] || 'Shader output');
	}
	// A lane source by its node's title, or a literal by its value. Advanced shows the raw source.
	sourceLabel(source: string, type?: string) {
		const text = sourceText(source, this.shaderNodes, type);
		if (this.shaderForm.advanced || text !== source) return text;
		const split = source.indexOf(':');
		const node = this.shaderNodes[source.slice(0, split)];
		return node ? this.shaderTitle(node) + '.' + source.slice(split + 1) : source;
	}
	dx11Passes(passes: any[] | object | undefined) {
		return this.list<any>(passes).filter((pass) => pass.solution.path === SHADER_PATH);
	}
	slotShader(target: DrawTarget) {
		const model = this.liveObjects
			.find((object) => object.guid === target.guid)
			?.models.find((m) => m.instanceId === target.instanceId);
		return model?.slots.find((slot) => slot.index === target.slot)?.shader || '';
	}
	// The entry's slot when it is on the target, else the slot of the requested surface, else the first named slot.
	preferredSlot<T extends { index: number; shader: string | null }>(slots: T[]) {
		const entry = this.entry;
		const onTarget = !!entry && !!this.target && entry.objectGuid === this.target.guid.toString();
		return (
			slots.find((slot) => onTarget && slot.index === entry!.slot) ||
			slots.find((slot) => this.surface && slot.shader === this.surface) ||
			slots.find((slot) => slot.shader) ||
			slots[0]
		);
	}
	shaderLabel = shaderLabel;
	shaderTitle(node: ShaderNode) {
		return shaderNodeTitle(node, this.registerNames);
	}
	argumentText(argument: ShaderArgument, type?: string) {
		const sources =
			argument.sources.map((source) => this.sourceLabel(source, type)).join(', ') ||
			(this.shaderForm.advanced && argument.register) ||
			this.registerNames[(argument.register || '').split('.')[0]] ||
			'none';
		return (argument.negate ? '-' : '') + (argument.absolute ? '|' + sources + '|' : sources);
	}
	fieldsText(binding: ShaderBinding) {
		const fields = Object.entries(binding.fields).map(([key, value]) => key + ' ' + value);
		if (binding.floats?.length) fields.push('values ' + binding.floats.join(', '));
		return fields.join(' - ');
	}
	memberOf(id: string) {
		return this.groups
			.slice()
			.reverse()
			.find((group) => this.expandedGroups.includes(group.id) && group.members.includes(id));
	}
	get parentGroup() {
		return this.shaderGroup && this.memberOf(this.shaderGroup.output);
	}
	expand(group: string) {
		const program = this.program!.id;
		this.$set(this.expanded, program, [...this.expandedGroups, group]);
		const { output, members } = this.groups.find((g) => g.id === group)!;
		const nested = this.groups.filter((g) => members.includes(g.output) && !this.expandedGroups.includes(g.id));
		const result = nested.find((g) => g.members.includes(output));
		this.selection = [result ? result.id : output];
		this.frameGroup([...members, ...nested.map((g) => g.id)]);
	}
	collapse(group: string) {
		this.$set(
			this.expanded,
			this.program!.id,
			this.expandedGroups.filter((id) => id !== group)
		);
		this.selection = [group];
		this.frameGroup([group]);
	}
	// The shell's graph frames the nodes once it shows them.
	frameGroup(ids: string[]) {
		this.$emit('frame', ids);
	}
	selectVariant(id: string) {
		this.variantId = id;
		this.outputFocus = '';
		this.selection = [];
		if (!this.stage) this.stageName = this.variant?.stages[0]?.stage || 'Pixel';
	}
	chooseOutput(value: string) {
		this.selection = [];
		this.outputFocus = value;
	}
	setStage(name: string) {
		this.stageName = name;
		this.outputFocus = '';
		this.selection = [];
	}
	setScope(scope: 'surface' | 'material') {
		this.editScope = scope;
	}
	// A draw of a material's private surface opens as the surface it was made from, which the game's databases hold.
	liveOriginal(key: string) {
		const live = liveShaders.surfaces[key];
		return live?.name ? live.surface || '' : '';
	}
	openSurface(surface: string) {
		this.shaderForm.surface = surface;
		this.open({ kind: 'shader', surface, path: SHADER_PATH });
	}
	// surface names the slot's surface shader, which the draw's solution does not.
	openDraw(
		pass: { solution: { surfaceKey: string; database: string; path: string; poolIndex: number } },
		surface: string
	) {
		const s = pass.solution;
		const original = this.liveOriginal(s.surfaceKey);
		if (original) {
			this.openSurface(original);
			return;
		}
		this.open(
			{
				kind: 'shader',
				surfaceKey: s.surfaceKey,
				database: s.database,
				path: s.path,
				poolIndex: s.poolIndex
			},
			surface
		);
	}
	readModels() {
		if (this.target && !this.live.native) this.readBlueprint();
		else models(this.target ? [this.target.guid.toString()] : undefined);
	}
	@Watch('target', { immediate: true })
	async readMaterialSlots(target: GameObject | null, old?: GameObject | null) {
		// A material edit respawns the object as a new instance with the same guid. Its slots have new owners.
		if (!sameObject(target, old)) {
			this.materialSlots = [];
			this.materialKey = '';
		}
		if (!target) return;
		try {
			const slots = await objectSlots(target);
			if (target === this.target) this.materialSlots = Object.freeze(slots);
		} catch (error) {
			if (target === this.target) this.message = 'Could not read the materials: ' + error;
		}
	}
	// The slot last inspected, else the entry's slot on the target, else the first slot of the shown shader.
	get materialSlot(): ObjectSlot | undefined {
		const slots = this.materialSlots;
		const entry = this.entry;
		const onEntry = (slot: ObjectSlot) =>
			!!entry &&
			entry.slot === slot.index &&
			entry.path === slot.mesh &&
			entry.objectGuid === (slot.owner || this.target)?.guid.toString();
		return (
			slots.find((slot) => slot.key === this.materialKey) ||
			slots.find(onEntry) ||
			slots.find((slot) => slot.surface && slot.surface === this.shaderForm.surface) ||
			slots[0]
		);
	}
	get materialScope() {
		const slot = this.materialSlot;
		if (!slot) return '';
		if (!slot.owner)
			return 'Read-only. This model is nested in the blueprint and has no object of its own in the level.';
		if (slot.owner !== this.target)
			return 'Material edits apply to the nested object ' + slot.owner.getCleanName() + ' only.';
		return 'Material edits apply to this placement only.';
	}
	@Watch('materialSlot')
	async resolveMaterial() {
		const slot = this.materialSlot;
		this.materialData = null;
		if (!slot) return;
		const resolved = await meshMaterials(slot.blueprint);
		const material = resolved?.materials.find((m) => m.index === slot.index);
		if (slot !== this.materialSlot || !resolved || !material) return;
		this.materialData = Object.freeze({ object: resolved.object, mesh: resolved.mesh, material });
	}
	// The material parameters a selected parameter node holds: the shader's values bound to its register.
	get nodeParameters() {
		const node = this.shaderNode;
		if (node?.kind !== 'constant' || !node.register) return [];
		return (this.stage?.bindings || [])
			.filter(
				(b) => b.kind === 'externalValue' && b.name && b.floats && b.register?.split('.')[0] === node.register
			)
			.map((b) => {
				const lanes = b.register!.split('.')[1] || 'xyzw';
				return {
					name: b.name!,
					lanes,
					defaults: b.floats!,
					color: lanes.length >= 3 && /colou?r|tint/i.test(b.name!)
				};
			});
	}
	get parameterScope() {
		const slot = this.materialSlot;
		if (!slot)
			return 'These are the shader defaults. Open the material from an object to change them for that object.';
		if (!slot.owner) return this.materialScope;
		return (
			'Changes apply to ' +
			(slot.owner === this.target ? 'this object' : slot.owner.getCleanName()) +
			' only. Changing the default for every user of the shader needs shader generation, which is not available yet.'
		);
	}
	// The material's own entry for the parameter, when the mesh asset names it.
	materialParameter(name: string): Field<any> | undefined {
		const parameters: Field<any>[] =
			this.materialData?.material.instance.fields.shader?.value?.vectorParameters?.value || [];
		return parameters.find((p) => p.value.parameterName?.value === name);
	}
	// The recorded add of the parameter on the slot's owner, when an earlier edit added it.
	parameterAdd(name: string) {
		const field = this.materialData?.material.field.name;
		const path = ['object', 'mesh', 'materials', field, 'shader', 'vectorParameters'].join('.');
		return this.materialSlot?.owner?.structuralOverrides.find(
			(record) =>
				record.op === 'add' &&
				record.element!.type === 'VectorShaderParameter' &&
				record.element!.fields.parameterName?.value === name &&
				displayPath(record.path) === path
		);
	}
	parameterValue(parameter: { name: string; defaults: number[] }): number[] {
		void this.materialEdits;
		const vector = (v: any) => [v.x, v.y, v.z, v.w].map(Number);
		const added = this.parameterAdd(parameter.name);
		if (added) return vector(added.element!.fields.value.value);
		const existing = this.materialParameter(parameter.name);
		if (existing) {
			const overrides = this.materialSlot?.owner?.EBXOverrides?.mesh?.materials;
			const override =
				overrides?.[this.materialData!.material.field.name]?.shader?.vectorParameters?.[existing.name]?.value;
			return vector(override || existing.value.value.value);
		}
		return parameter.defaults;
	}
	// Writes the value into the slot owner's material override. A parameter the mesh asset leaves at the shader's
	// default is added to the material, under the same key on every later edit so that it replaces the earlier add.
	setParameter(parameter: { name: string; lanes: string; color: boolean; defaults: number[] }, values: number[]) {
		const data = this.materialData;
		if (!data || !this.materialSlot?.owner) return;
		const current = this.parameterValue(parameter);
		const [x, y, z, w] = current.map((value, i) => (i < values.length ? values[i] : value));
		const vector = { x, y, z, w };

		const material = data.material;
		const shader = material.instance.fields.shader;
		const existing = this.materialParameter(parameter.name);
		let parameters: IEbxRecordDraft;
		if (existing) {
			const value = existing.value.value;
			parameters = {
				op: 'set',
				path: [step(shader.value.vectorParameters), step(existing), value.name],
				type: value.type,
				value: vector,
				stock: value.value
			};
		} else {
			// ShaderParameterType: Scalar 2, Vec2 3, Vec3 4, Vec4 5, Color 6.
			const type = parameter.color ? 6 : parameter.lanes.length + 1;
			parameters = addRecord(
				['vectorParameters'],
				'VectorShaderParameter',
				{
					parameterName: { value: parameter.name },
					parameterType: { value: type },
					value: { value: vector }
				},
				this.parameterAdd(parameter.name)?.element!.guid
			);
		}
		this.editMaterial(this.materialChain(withSteps([step(shader)], parameters)));
	}
	// Makes the shown material name a surface asset, through the override of its owner.
	pointMaterial(asset: { partitionGuid: string; instanceGuid: string }) {
		const material = this.materialData?.material;
		const shader = material?.instance.fields.shader;
		if (!material || !shader?.value?.shader) return;
		const field: Field<any> = shader.value.shader;
		const stock = field.value
			? { partition: String(field.value.partitionGuid), instance: String(field.value.instanceGuid) }
			: null;
		this.editMaterial(
			this.materialChain({
				op: 'set',
				path: [step(shader), step(field)],
				type: field.type,
				ref: true,
				value: { partition: asset.partitionGuid, instance: asset.instanceGuid },
				stock
			})
		);
	}
	// A change inside the shown material, as a change of the object field that holds its mesh.
	materialChain(draft: IEbxRecordDraft) {
		const data = this.materialData!;
		const steps = [
			step(data.object.instance.fields.mesh),
			step(data.mesh.instance.fields.materials),
			step(data.material.field)
		];
		return withSteps(steps, draft);
	}
	// The per-object override of the mesh material, on the object that places the model. A changed parameter add
	// keeps its id, and the new record replaces the recorded one.
	editMaterial(draft: IEbxRecordDraft) {
		const owner = this.materialSlot?.owner;
		if (!owner) return;
		const edit = recordEdit(owner, withSteps(['object'], draft));
		window.editor.execute(new SetEBXFieldCommand(owner.guid, [edit], 'Change material'));
		this.materialEdits++;
	}

	@Watch('target', { immediate: true })
	readTarget(target?: GameObject | null, old?: GameObject | null) {
		if (target && sameObject(target, old)) return;
		this.targetObject = null;
		this.opening = '';
		this.requested = null;
		if (!this.target) return;
		this.setKind('shader');
		this.opening = 'models';
		if (this.live.native) this.readModels();
		else this.readBlueprint();
	}
	// A new surface reopens the target on its slot. Without a target, the surface opens by name.
	@Watch('surface', { immediate: true })
	readSurface(surface: string, old?: string) {
		if (this.target) {
			if (old !== undefined) this.readTarget();
			return;
		}
		if (surface) this.openSurface(surface);
	}
	// Without the game, the slots come from the blueprint's mesh data and name the authored surface shaders.
	async readBlueprint() {
		const target = this.target!;
		this.message = '';
		try {
			const materials = await objectSlots(target);
			if (target !== this.target) return;
			if (!materials.length) {
				this.opening = '';
				this.message = 'No mesh materials found. Enter the surface shader name to inspect it.';
				return;
			}
			const models = new Map<string, SelectedObject['models'][number]>();
			for (const material of materials) {
				const key = material.model;
				if (!models.has(key)) {
					models.set(key, { instanceId: models.size, indexInBlueprint: models.size, data: null, slots: [] });
				}
				models.get(key)!.slots.push({ index: material.index, shader: material.surface || null });
			}
			const object: SelectedObject = {
				guid: target.guid.toString(),
				name: target.getCleanName(),
				status: 'ok',
				entityTypes: [],
				models: Array.from(models.values())
			};
			this.targetObject = Object.freeze(object);
			const first = this.preferredSlot(object.models.flatMap((model) => model.slots));
			if (first?.shader) this.shaderForm.surface = first.shader;
			if (this.opening !== 'models') return;
			this.opening = '';
			if (first?.shader) this.openSurface(first.shader);
			else this.message = 'The mesh data names no surface shader. Enter the surface shader name to inspect it.';
		} catch (error) {
			if (target !== this.target) return;
			this.opening = '';
			this.message = 'Could not read the mesh materials: ' + error;
		}
	}
	@Watch('live.objects')
	receiveTarget() {
		const object = this.target && this.live.objects[this.target.guid.toString()];
		if (!object) return;
		this.targetObject = object;
		// After a respawn the shown draw names an instance that is gone. Capture the slot on the new one.
		const draw = this.live.draw;
		const respawned = object.models[0];
		if (
			draw?.target.guid === object.guid &&
			respawned &&
			!object.models.some((m) => m.instanceId === draw.target.instanceId)
		) {
			this.captureDraw(object.guid, respawned.instanceId, draw.target.slot);
		}
		if (this.opening !== 'models') return;
		this.opening = '';
		const model = object.models[0];
		if (!model || !model.slots.length) {
			this.message = this.objectStatus(object) + '. There is no material to open.';
			return;
		}
		this.opening = 'draw';
		this.requested = this.captureDraw(object.guid, model.instanceId, this.preferredSlot(model.slots).index);
	}
	// The captured draw names the exact solution. Without one, fall back to the slot's surface shader name.
	@Watch('live.draw')
	receiveDraw() {
		const draw = this.live.draw;
		const requested = this.requested;
		if (this.opening !== 'draw' || !requested) return;
		if (draw?.status === 'pending') return;
		// Another view replaced or cancelled this capture. Capture again now that the engine is free.
		if (!draw || draw.target !== requested) {
			this.requested = this.captureDraw(requested.guid, requested.instanceId, requested.slot);
			return;
		}
		this.opening = '';
		const passes = this.list<any>(draw.result?.draws).flatMap((d) => this.dx11Passes(d.passes));
		const resolved = passes.filter((p) => p.solution.resolved);
		resolved.sort((a, b) => this.passRank(a.pass) - this.passRank(b.pass));
		const shader = this.slotShader(draw.target);
		if (resolved.length) {
			this.openDraw(resolved[0], shader);
			return;
		}
		if (shader) this.openSurface(shader);
		else this.message = 'No program found for this slot (draw ' + draw.status + ').';
	}
	passRank(mode: string) {
		const name = this.shortMode(mode);
		const rank = COLOR_MODES.indexOf(name);
		if (rank >= 0) return rank;
		return HIDDEN_MODES.test(name) ? COLOR_MODES.length + 1 : COLOR_MODES.length;
	}
	captureDraw(guid: string, instanceId: number, slot: number) {
		const target = { guid, instanceId, slot };
		inspectDraw(target, !!this.target);
		return target;
	}
	objectStatus(object: SelectedObject) {
		if (object.status === 'missing') return 'Not in the level now';
		if (object.status === 'noStaticModel') return 'No static model';
		return object.models.length + ' static models';
	}

	// Shared

	shortName(name: string) {
		return name.split('/').pop() || name;
	}
	get projected(): ProjectedGraph | null {
		if (this.kind === 'shader') return this.shaderProjection?.graph || null;
		return this.animation.projection;
	}

	setKind(kind: 'shader' | 'animation') {
		this.kind = kind;
		this.selection = [];
	}
	// A program the game runs edited opens with those edits as its draft, in any view and after a project load.
	// A material that names its own surface opens on it.
	@Watch('namesPrivateSurface', { immediate: true })
	readScope(names: boolean) {
		if (names) this.editScope = 'material';
	}
	@Watch('liveEdit', { immediate: true })
	seedDraft() {
		const live = this.liveEdit;
		if (!live || this.drafts[live.program]) return;
		const draft: Record<string, ShaderEdit> = {};
		for (const edit of live.edits) draft[editKey(edit.node, edit.pin)] = edit;
		this.$set(this.drafts, live.program, draft);
	}

	openNode(id: string) {
		if (this.kind === 'shader') {
			if (this.overview && !this.outputFocus && id !== 'surface') {
				this.outputFocus = 'all';
				if (this.groups.some((group) => group.id === id)) this.expand(id);
				else this.revealNode(id);
			} else if (this.overview?.channels.some((channel) => channel.id === id)) this.chooseOutput(id);
			else if (this.groups.some((group) => group.id === id) && !this.expandedGroups.includes(id)) this.expand(id);
		} else this.animation.openNode(id);
	}

	// Runs one inspection of the loaded level. The previous report stays until the new one arrives. surface names the
	// surface shader of a shader request that has only its key.
	async open(request: Extract<InspectRequest, { kind: 'shader' | 'animation' }>, surface = '') {
		if (this.pending) return;
		this.kind = request.kind;
		this.pending = request.kind;
		this.message = 'Inspecting the loaded level...';
		try {
			const report = await inspect(request);
			if (request.kind === 'shader') this.showShader(report as ShaderReport, request, surface);
			else this.animation.show(report as AnimationInspection);
			this.message = '';
		} catch (error) {
			const failure = error as InspectionError;
			this.message = failure.message + (failure.status ? ' (' + failure.status + ')' : '');
		} finally {
			this.pending = '';
		}
	}
	// Opens the requested solution when the request names one, else the best pass whose program the game runs edited,
	// so that the edits show, else the best pass.
	showShader(report: ShaderReport, request: Extract<InspectRequest, { kind: 'shader' }>, surface = '') {
		this.shaderReport = Object.freeze(report);
		this.shaderRequest = request;
		this.surfaceName = request.surface || surface;
		this.expanded = {};
		this.variantQuery = '';
		const exact =
			request.poolIndex !== undefined ? request.database + '|' + request.path + '|' + request.poolIndex : '';
		const edited = Object.entries(liveShaders.surfaces)
			.filter(([key, live]) => live.surface === this.surfaceName || report.surfaces.some((s) => s.key === key))
			.flatMap(([, live]) => live.programs.map(({ program }) => program));
		const pixel = (v: ShaderVariant) => v.stages.find((stage) => stage.stage === 'Pixel')?.program || '';
		const variant =
			this.variants.find((v) => v.id === exact) ||
			this.variants.find((v) => edited.includes(pixel(v))) ||
			this.variants[0];
		this.stageName = 'Pixel';
		this.selectVariant(variant ? variant.id : '');
	}
}
