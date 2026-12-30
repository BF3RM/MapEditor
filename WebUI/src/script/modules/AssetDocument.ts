import Vue from 'vue';
import { session, publish, preview, libraryEntry, materialKey } from '@/script/modules/AssetSession';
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
	operationLabel,
	pinLabel,
	nodePins,
	compatibleInput,
	compatibleOutput,
	createNode,
	createMaterialGraph,
	untexturedTint,
	fromLegacy,
	connectNodes,
	newLinkId
} from '@/script/modules/AssetGraph';
import type { GraphEdit, GraphView } from '@/script/modules/Graph';
import type { Asset, Piece, Clip, Material } from '@/script/modules/AssetPreview';
import AssetDocumentCommand from '@/script/commands/AssetDocumentCommand';

function emptyDraft() {
	return {
		colors: {} as Record<string, number[]>,
		scopes: {} as Record<string, string>,
		fixed: {} as Record<string, boolean>,
		connections: [] as string[][],
		graphs: {} as Record<string, MaterialGraph>,
		slots: {} as Record<string, { material: string; name: string }>,
		animation: { states: [], transitions: [], initial: '' } as AnimationGraph,
		heat: {} as Record<string, number>
	};
}

// A slot whose edits do not fit what Blender sent last.
export interface SlotConflict {
	slot: string;
	name: string;
	text: string;
	// The slot can take Blender's material in place of the edits.
	useBlender: boolean;
	// Blender has no such slot any more.
	removed: boolean;
}

// The heat of a material before the author changes it, as in Rime.
export const usualHeat = 0.5;

export const scopes = { selection: 'Selection', model: 'Model', material: 'Every use' };

export function channelLabel(node: ExpressionNode, i: number) {
	if (node.op === 'Scalar') return 'Value';
	return (node.op === 'Color' ? 'RGBA' : 'XYZW')[i];
}

// Preview width and graph views stay on this client. Gameface keeps localStorage for the current client run only.
const preferencesKey = 'mapeditor.assetWorkspace';
export const preferences = loadPreferences();
let preferencesTimer = 0;

function loadPreferences() {
	const defaults = { left: 420, views: {} as Record<string, GraphView> };
	try {
		const saved = JSON.parse(window.localStorage.getItem(preferencesKey) || '{}');
		return {
			left: Number.isFinite(saved.left) ? saved.left : defaults.left,
			views: saved.views && typeof saved.views === 'object' ? saved.views : defaults.views
		};
	} catch {
		return defaults;
	}
}

export function savePreferences() {
	window.clearTimeout(preferencesTimer);
	preferencesTimer = window.setTimeout(() => {
		try {
			window.localStorage.setItem(preferencesKey, JSON.stringify(preferences));
		} catch {
			// Without storage the preferences last until the WebUI reloads.
		}
	}, 300);
}

// The editor state of the asset open in Blender imports: the draft of its material graphs, animation graph and
// destruction settings, what is selected, and the preview options. The workbench, its panes and Details all show
// this one document.
class AssetDocument {
	draft = emptyDraft();
	tab = 'Materials';
	slot = '';
	part = '';
	view = 'inspect';
	ortho = false;
	shading = 'lit';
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
	clipboard: { kind: string; document: string } | null = null;
	resets = 0;

	get asset(): Asset | null {
		return session.asset;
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
			return this.draft.scopes[m.id] && graph && !linked;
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
		return this.image ? ['Diffuse'] : [];
	}
	// The image that the slot uses.
	get image() {
		return this.material && this.imageOf(this.material);
	}
	get conflicts(): SlotConflict[] {
		const { scopes, slots } = this.draft;
		const materials = this.asset?.materials || [];
		const conflicts: SlotConflict[] = [];
		for (const m of materials) {
			const conflict = { slot: m.id, name: m.name, useBlender: true, removed: false };
			const text = this.isReplaced(m)
				? `Blender has the material ${m.name} here now. The slot keeps your changes of ${slots[m.id].name}.`
				: m.textureError
				? "Blender couldn't export the image: " +
				  m.textureError.replace(/\.?$/, '.') +
				  (m.lastTexture ? ' The slot keeps the last one.' : '')
				: m.lastTexture && scopes[m.id]
				? 'Blender has no image here now. Your changes still use the last one.'
				: '';
			if (text) conflicts.push({ ...conflict, text, useBlender: !!scopes[m.id] });
		}
		for (const id of Object.keys(scopes)) {
			if (!scopes[id] || materials.some((m) => m.id === id)) continue;
			conflicts.push({
				slot: id,
				name: slots[id]?.name || 'Removed slot',
				text: 'Blender has no such slot any more. Your changes are kept.',
				useBlender: false,
				removed: true
			});
		}
		return conflicts;
	}
	get textureOptions() {
		return this.textures.map((name) => ({ label: name, value: name }));
	}
	// The failed save's Rime diagnostic, when it belongs to this slot.
	get diagnostic() {
		const error = session.error;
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
	get documentKind() {
		return this.graph ? 'material' : 'animation';
	}
	get inputNames() {
		return Array.from(new Set(this.animation.transitions.map((t) => t.input)));
	}
	get canEdit() {
		return session.owner && (this.tab !== 'Materials' || !!this.draft.scopes[this.slot]);
	}
	get hint() {
		if (this.message) return this.message;
		if (this.diagnostic) {
			const at = [this.diagnostic.node, this.diagnostic.pin].filter(Boolean).join(' - ');
			return (at ? at + ': ' : '') + this.diagnostic.message;
		}
		if (!session.owner) return 'Viewing the shared asset';
		if (!this.canEdit) return 'Choose what your changes apply to, then edit the graph.';
		if (!this.nodes.length) return 'Select a clip and add a state.';
		return this.graph
			? 'Drag from a pin to connect. Right-click or Tab to add a node. Alt-click a pin to disconnect.'
			: 'Drag from Out to In to add a transition. Change live inputs to run rules.';
	}
	get viewKey() {
		return (this.asset?.id || '') + '/' + this.documentKey;
	}

	followPreview() {
		const options = session.shared;
		if (!options || session.owner) return;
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

	receive(a: Asset | null, previous?: Asset | null) {
		if (!a) return;
		this.message = '';
		if (session.guest) this.tab = 'Materials';
		const reset = this.resets !== session.resets;
		this.resets = session.resets;
		if (reset || a.id !== previous?.id) {
			this.playing = false;
			this.running = '';
			this.lastRule = -1;
			this.inputs = {};
			this.selection = [];
			window.editor.history.remove(
				(cmd: unknown) => cmd instanceof AssetDocumentCommand && (reset || cmd.asset !== a.id)
			);
		}
		// Graphs saved before typed graphs, with their HLSL in sources, build as unedited slots. The owner saves them
		// converted.
		const { sources = {}, ...editor } = a.effective as typeof a.effective & { sources?: Record<string, string> };
		const draft = Object.assign(emptyDraft(), JSON.parse(JSON.stringify(editor)));
		let converted = false;
		for (const m of a.materials) {
			const saved: MaterialGraph | LegacyGraph | undefined = draft.graphs[m.id];
			const source = sources[m.id];
			if (saved && isTyped(saved)) {
				if (!saved.layout) saved.layout = { nodes: {} };
				continue;
			}
			if (!saved && source === undefined) continue;
			draft.graphs[m.id] = fromLegacy(saved, source, !!(m.texture || m.lastTexture));
			converted ||= !!draft.scopes[m.id];
		}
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
		if (session.owner) this.show(undefined, Math.min(session.frame, (this.clip?.frames || 1) - 1));
		if (converted) this.save();
	}

	// Takes what Blender has in the slot now.
	takeBlender(slot: string) {
		this.chooseSlot(slot);
		this.resetMaterial();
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
			Vue.set(
				this.draft.graphs,
				this.slot,
				createMaterialGraph(this.draft.colors[this.slot] || this.material.color, !!this.image)
			);
		}
	}
	// The edits of the slot were made on another material than the one Blender has in it now.
	isReplaced(m: Material) {
		const edited = this.draft.scopes[m.id] && this.draft.slots[m.id];
		return !!edited && edited.material !== materialKey(m);
	}
	setImage(file: { name: string; image: string }) {
		const graph = this.graph;
		if (!graph) return;
		this.change(false, () => {
			const tint = !this.image && untexturedTint(graph);
			if (tint) Vue.set(this.draft.graphs, this.slot, createMaterialGraph(tint, true));
			Vue.set(this.draft.graphs[this.slot], 'image', { name: file.name, data: file.image });
		});
	}
	imageOf(m: Material) {
		const image = this.draft.graphs[m.id]?.image;
		if (image && this.draft.scopes[m.id]) return image.data;
		return (m.textureError || this.draft.scopes[m.id] ? m.lastTexture : undefined) || m.texture;
	}
	setScope(scope: string) {
		if (!session.owner || !this.material || this.draft.scopes[this.slot] === scope) return;
		if (!this.draft.scopes[this.slot]) {
			const { name } = this.material;
			Vue.set(this.draft.slots, this.slot, { material: materialKey(this.material), name });
		}
		Vue.set(this.draft.scopes, this.slot, scope);
		this.save();
	}
	// Gives the edits of a slot that Blender removed to the slot target, or discards them.
	moveEdits(slot: string, target = '') {
		if (!session.owner) return;
		const material = this.asset?.materials.find((m) => m.id === target);
		for (const member of ['scopes', 'graphs', 'colors', 'slots'] as const) {
			const edits = this.draft[member] as Record<string, unknown>;
			if (material && edits[slot] !== undefined) Vue.set(edits, target, edits[slot]);
			Vue.delete(edits, slot);
		}
		if (material) {
			Vue.set(this.draft.slots, target, { material: materialKey(material), name: material.name });
			this.chooseSlot(target);
		}
		this.save();
	}
	// The other slots with the material of this one show its edits when they are for every use.
	shareEdits() {
		const { material, slot } = this;
		if (!material || this.draft.scopes[slot] !== 'material') return;
		for (const other of this.asset!.materials) {
			const scope = this.draft.scopes[other.id];
			if (other.id === slot || materialKey(other) !== materialKey(material)) continue;
			if (this.isReplaced(other) || (scope && scope !== 'material')) continue;
			for (const member of ['scopes', 'graphs', 'colors'] as const) {
				const edits = this.draft[member] as Record<string, unknown>;
				if (edits[slot] === undefined) Vue.delete(edits, other.id);
				else Vue.set(edits, other.id, JSON.parse(JSON.stringify(edits[slot])));
			}
		}
	}
	save() {
		if (!session.owner) return;
		this.shareEdits();
		const editor = JSON.parse(JSON.stringify(this.draft));
		for (const id of Object.keys(editor.graphs)) {
			if (!editor.scopes[id]) delete editor.graphs[id];
		}
		// A refused material edit keeps its draft for correction. Refused supports go back to the saved ones, which
		// the preview still shows.
		publish(editor, (saved) => {
			this.draft.fixed = JSON.parse(JSON.stringify(saved.fixed || {}));
			this.draft.connections = JSON.parse(JSON.stringify(saved.connections || []));
		});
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
	show(event?: string, frame = session.frame, blend = 0) {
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
	resetMaterial() {
		if (!this.material || !this.canEdit) return;
		const wasShared = this.draft.scopes[this.slot] === 'material';
		const shared = !wasShared && libraryEntry(this.material);
		const key = materialKey(this.material);
		const reset = this.asset!.materials.filter(
			(m) => m.id === this.slot || (wasShared && materialKey(m) === key && this.draft.scopes[m.id] === 'material')
		);
		for (const { id } of reset) {
			Vue.delete(this.draft.colors, id);
			Vue.delete(this.draft.graphs, id);
			Vue.delete(this.draft.scopes, id);
			Vue.delete(this.draft.slots, id);
		}
		// Without its own edits a slot takes the edits shared with every use, as Rime builds it. Resetting a shared
		// slot resets the shared edits instead.
		if (shared) {
			Vue.set(this.draft.scopes, this.slot, 'material');
			if (shared.graphs) Vue.set(this.draft.graphs, this.slot, JSON.parse(JSON.stringify(shared.graphs)));
			if (shared.colors) Vue.set(this.draft.colors, this.slot, JSON.parse(JSON.stringify(shared.colors)));
		}
		this.chooseSlot(this.slot);
		this.save();
	}
	setHeat(value: number) {
		if (!session.owner) return;
		Vue.set(this.draft.heat, this.slot, value);
		this.save();
	}
	setColor(node: ExpressionNode, value: number[]) {
		this.change(false, () => {
			node.value = value;
		});
	}
	setChannel(node: ExpressionNode, i: number, e: Event) {
		const text = (e.target as HTMLInputElement).value.trim();
		const value = Number(text);
		const values = node.value;
		if (!text || !values || !Number.isFinite(value) || values[i] === value) return;
		this.change(false, () => {
			Vue.set(values, i, value);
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
	setTexture(node: ExpressionNode, texture: string) {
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

	documentJson() {
		return JSON.stringify(this.graph || this.animation);
	}
	restore(document: string) {
		if (this.graph) Vue.set(this.draft.graphs, this.slot, JSON.parse(document));
		else this.draft.animation = JSON.parse(document);
		this.selection = this.selection.filter((id) => this.nodes.some((node) => node.id === id));
	}
	// Layout is saved without compiling. Moves in a material without a scope stay local.
	commit() {
		if (this.graph && !this.canEdit) return;
		this.save();
	}
	// apply returns a problem message to reject the edit.
	change(layout: boolean, apply: () => string | void) {
		if (!(layout ? session.owner : this.canEdit)) return;
		const before = this.documentJson();
		this.message = '';
		const problem = apply();
		if (typeof problem === 'string' && problem) {
			this.restore(before);
			this.message = problem;
			return;
		}
		const after = this.documentJson();
		if (after === before) return;
		// The history gets the entry of a guest model when the model is built.
		if (session.guest) {
			this.lastRule = -1;
			this.commit();
			return;
		}
		window.editor.execute(new AssetDocumentCommand(this.asset!.id, this.documentKey, before, after, layout));
	}
	// Undo and redo show the document they change.
	applyDocument(key: string, document: string, layout: boolean) {
		if (key !== this.documentKey) {
			if (key === 'animation') this.switchTab('Animation');
			else this.chooseSlot(key.slice('material:'.length));
		}
		if (!(layout ? session.owner : this.canEdit)) return;
		if (document !== this.documentJson()) {
			this.restore(document);
			this.lastRule = -1;
		}
		this.commit();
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
			for (const node of nodes) Vue.set(graph.layout.nodes, node.id, [node.x, node.y]);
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
				Vue.set(graph.layout.nodes, position.id, [position.x, position.y]);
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
			for (const id of removed) Vue.delete(graph.layout.nodes, id);
			this.selection = this.selection.filter((id) => !removed.includes(id));
		} else if (edit.kind === 'create') {
			const operation = operations[edit.action];
			if (!operation) return 'Unknown operation ' + edit.action + '.';
			const node = createNode(operation.op, this.newId());
			graph.nodes.push(node);
			Vue.set(graph.layout.nodes, node.id, [edit.x, edit.y]);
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
			if (edit.from === edit.to) return "A state can't transition to itself.";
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
			if (!clip) return 'Send clips from Blender to make states.';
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

	addState() {
		if (!this.clip || !this.canEdit) return;
		const count = this.animation.states.length;
		this.edit({ kind: 'create', action: this.clip.id, ...this.newPosition() });
		if (this.animation.states.length > count) this.playState(this.primary);
	}
	stateClip(id: string) {
		return this.animation.states.find((state) => state.id === id)?.clip || '';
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
	seek(frame: number) {
		if (session.ragdoll || !this.clip) return;
		this.playing = false;
		this.show(undefined, Math.max(0, Math.min(frame, this.clip.frames - 1)));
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
		Vue.set(this.inputs, name, value);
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
		if (!session.owner || !this.piece) return;
		Vue.set(this.draft.fixed, this.part, !this.fixed(this.piece));
		this.save();
	}
	connected(id: string) {
		return this.draft.connections.some((edge) => edge.includes(this.part) && edge.includes(id));
	}
	toggleConnection(id: string) {
		if (!session.owner) return;
		if (this.connected(id))
			this.draft.connections = this.draft.connections.filter(
				(edge) => !(edge.includes(this.part) && edge.includes(id))
			);
		else this.draft.connections.push([this.part, id]);
		this.save();
	}
}

export const assetDocument = Vue.observable(new AssetDocument());
