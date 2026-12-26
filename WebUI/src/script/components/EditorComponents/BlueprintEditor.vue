<template>
	<div class="blueprint-editor" tabindex="-1" @keydown="navigateKey">
		<div class="toolbar">
			<!-- Plain elements, not <button>: Gameface paints a native face on a button. -->
			<span class="action arrow" :class="{ disabled: stack.length < 2 }" title="Back (Alt+Left)" @click="back">
				<span class="triangle left"></span>
			</span>
			<span
				class="action arrow"
				:class="{ disabled: !undone.length }"
				title="Forward (Alt+Right)"
				@click="forward"
			>
				<span class="triangle"></span>
			</span>
			<template v-if="current">
				<template v-for="(crumb, i) in current.path">
					<span :key="'crumb' + i" class="crumb link" @click="openCrumb(crumb)">{{ crumb.name }}</span>
					<span :key="'separator' + i" class="crumb">/</span>
				</template>
				<span class="crumb current" :title="source.ebx ? partitionHint(source.ebx) : source.asset">
					{{ title }}
				</span>
			</template>
			<span class="grow"></span>
			<span v-if="current" class="muted owner" :title="ownerHint()">
				{{ editable ? source.ownerLabel : 'Read-only: ' + source.readOnlyReason }}
			</span>
			<template v-if="source && !source.addProblem">
				<span v-if="types.length" class="action" @click="graphEditor().showActions()">{{
					source.addLabel
				}}</span>
				<template v-if="selectedComponent && source.holds(selectedComponent.id)">
					<span
						v-if="!source.copyProblem([selectedComponent.id])"
						class="action"
						:title="source.copyHint"
						@click="duplicateComponent([selectedComponent.id])"
					>
						Duplicate
					</span>
					<span class="action" @click="removeComponents([selectedComponent.id])">Remove</span>
				</template>
			</template>
			<span
				v-if="selectedComponent && canOpen(selectedComponent)"
				class="action"
				:title="
					(selectedComponent.outside ? 'Go to ' + selectedComponent.outside : 'Open the blueprint') +
					' (Enter)'
				"
				@click="open(selectedComponent)"
			>
				Open
			</span>
			<template v-if="current">
				<span class="action" title="Find nodes in this graph (Ctrl+F)" @click="find">Find</span>
				<span
					class="action"
					title="Arrange the graph again. Objects without wires go back to the list"
					@click="arrange"
					>Arrange</span
				>
				<span class="action" title="Frame the whole graph (Home)" @click="fit">Fit</span>
			</template>
		</div>
		<div v-if="message" class="message">{{ message }}</div>
		<div v-else-if="current" class="main">
			<div ref="tree" class="tree" tabindex="0" @keydown="treeKey">
				<div class="caption">
					<Search
						v-model="query"
						class="search"
						placeholder="Search components"
						@keydown.enter.native="pickRow(treeRows.length ? treeRows[0].component.id : '')"
						@keydown.esc.native="query = ''"
					/>
				</div>
				<div ref="rows" class="rows">
					<template v-for="group in treeGroups">
						<div
							v-if="group.name"
							:key="group.name"
							class="group"
							@click="$set(collapsed, group.name, group.open)"
						>
							<span class="caret">{{ group.open ? '-' : '+' }}</span>
							<span class="name">{{ group.name }}</span>
							<span class="count">{{ group.count }}</span>
						</div>
						<template v-if="group.open">
							<div
								v-for="{ component, depth, parent, open: isRowOpen, drawn: isDrawn } in group.rows"
								:key="component.id"
								class="row"
								:data-id="component.id"
								:class="{
									selected: selectedIds.includes(component.id),
									target: dragged && dragged.holder === component.id,
									hidden: !isDrawn
								}"
								:style="{ paddingLeft: 8 + depth * 12 + 'px' }"
								:title="rowHint(component)"
								@mousedown="dragRow($event, component)"
								@click="pickRow(component.id, $event.ctrlKey)"
								@dblclick="open(component)"
							>
								<span
									v-if="group.name"
									class="caret"
									@mousedown.stop
									@dblclick.stop
									@click.stop="parent && $set(collapsed, component.id, isRowOpen)"
									>{{ parent ? (isRowOpen ? '-' : '+') : '' }}</span
								>
								<span class="marker" :class="groupOf(component).toLowerCase()"></span>
								<span class="name">{{ component.name }}</span>
								<span v-if="canOpen(component)" class="opens"><span class="triangle"></span></span>
							</div>
						</template>
					</template>
				</div>
			</div>
			<div ref="center" class="center">
				<GraphEditor
					ref="graph"
					:key="source.id"
					:nodes="graph.nodes"
					:edges="graph.edges"
					:selection="current.selection"
					:view="views.get(source.id) || null"
					:editable="editable"
					:movable="true"
					:actions="graphActions"
					:node-actions="nodeActions"
					:edit-problem="editProblem"
					:can-connect="canConnect"
					:comments="layout.comments"
					:open-zoom="0.6"
					@select="onNodeSelection"
					@wire-selection="onWireSelection"
					@view="views.set(source.id, $event)"
					@edit="edit"
					@undo="undo"
					@redo="redo"
					@problem="problem = $event"
					@open="openNode"
					@node-action="runNodeAction"
				/>
				<div v-if="!graph.nodes.length" class="empty">
					Nothing is wired here. Drag an object from the list<template v-if="editable"
						>, or right-click</template
					>.
				</div>
				<div v-if="notice" class="problem">{{ notice }}</div>
			</div>
		</div>
		<div v-else class="message">Loading blueprint</div>
		<div v-if="dragged" class="dragged" :style="{ left: dragged.x + 12 + 'px', top: dragged.y + 12 + 'px' }">
			{{ dragged.name }}
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import GraphEditor from './GraphEditor.vue';
import Search from '@/script/components/widgets/Search.vue';
import { GameObject } from '@/script/types/GameObject';
import type { Blueprint } from '@/script/types/Blueprint';
import { signals } from '@/script/modules/Signals';
import { trackDrag } from '@/script/modules/Drag';
import { inputPins, keyName } from '@/script/modules/Graph';
import type { GraphAction, GraphEdit, GraphView, PinRef } from '@/script/modules/Graph';
import {
	BlueprintComponent,
	ComponentPins,
	componentOf,
	connectionError,
	drawnComponents,
	fileNameOfPartition,
	friendlyType,
	groupOf,
	idOf,
	interfacePins,
	isSelfLink,
	parsePin,
	partitionPath,
	pinChoices,
	pinIdOf,
	pinNode,
	toGraph,
	trackPins,
	undrawnPins
} from '@/script/modules/BlueprintGraph';
import type { Position } from '@/script/modules/BlueprintGraph';
import {
	addToLayout,
	blueprintLayouts,
	editLayout,
	keepPlaces,
	layoutOf,
	loadLayouts,
	moveNodes,
	nodeAt
} from '@/script/modules/BlueprintLayouts';
import { readPartition } from '@/script/modules/BlueprintConnections';
import type {
	BlueprintConnection,
	BlueprintEbx,
	ConnectionEndRef,
	ConnectionKind
} from '@/script/modules/BlueprintConnections';
import { assetNameOf, recipeOf } from '@/script/modules/BlueprintAssets';
import type { GameplayTarget } from '@/script/modules/Gameplay';
import type { Copies, GraphClip } from '@/script/modules/GraphSource';
import { GraphSource, LevelSource, PlacementSource, PrefabSource } from '@/script/modules/GraphSource';
import { RecordSource } from '@/script/modules/RecordSource';
import { GraphType, ObjectExample, RecordValues, objectExamples } from '@/script/modules/GraphTypes';
import { vehicleOf } from '@/script/modules/OpenObject';
import {
	SchematicPlace,
	holderOf,
	isLevelPart,
	levelPlaceOf,
	loadPartition,
	placesAbove,
	readLevelGraph
} from '@/script/modules/LevelGraph';
import type { IEbxRecordDraft } from '@/script/modules/StructuralOverrides';
import { matcher } from '@/script/modules/Utils';

// What Copy took, for all graphs.
let clipboard: { clip: GraphClip; positions: Record<string, Position> } | null = null;

// A schematic above the shown one: around the placed object, or the entry it was opened from.
interface Crumb {
	name: string;
	place?: SchematicPlace;
	entry?: Entry;
}

interface Entry {
	source: GraphSource;
	path: Crumb[];
	selection: string[];
	// The selected component when nothing else would draw it.
	unwiredId: string;
}

interface TreeGroup {
	// Empty for the blueprint and its interface, which have no header.
	name: string;
	rows: TreeRow[];
	// Rows at the top level.
	count: number;
	open: boolean;
}

interface TreeRow {
	component: BlueprintComponent;
	depth: number;
	// Whether it owns other components.
	parent: boolean;
	open: boolean;
	drawn: boolean;
}

const treeGroupNames = ['Layers', 'Prefabs', 'Logic', 'Objects', 'Components', 'Other'];

const errorText = (e: any) => (e && e.message ? e.message : String(e));

const byName = (a: BlueprintComponent, b: BlueprintComponent) =>
	a.name.localeCompare(b.name, undefined, { numeric: true });

function isAt(element: Element, x: number, y: number) {
	const { left, right, top, bottom } = element.getBoundingClientRect();
	return x >= left && x <= right && y >= top && y <= bottom;
}

@Component({ components: { GraphEditor, Search } })
export default class BlueprintEditor extends Vue {
	@Prop({ required: true }) target!: GameObject;
	// Shown in place of the target.
	@Prop() vehicle?: GameplayTarget;

	stack: Entry[] = [];
	// Schematics that Back left, the next one last.
	undone: Entry[] = [];
	// Closed groups by name and closed components by id. Other holds data that is rarely wired.
	collapsed: Record<string, boolean> = { Other: true };
	groupOf = groupOf;
	// Pins of the referenced blueprints, by partition guid.
	interfaces: Record<string, ComponentPins> = {};
	message = '';
	problem = '';
	// Refused field edits. Details draws its rows again, so no box keeps the refused text.
	refusals = 0;
	query = '';
	// Those of the type that the author chose last.
	examples: ObjectExample[] = [];
	// The list row being dragged to the graph or onto another row, at the pointer.
	dragged: { name: string; x: number; y: number; holder: string } | null = null;
	// Graph wire selection, the latest last. Node and wire selection exclude each other.
	wireKeys: string[] = [];
	// Pan and zoom per graph. Vue does not observe Map entries, so a pan does not re-render the panel.
	views = new Map<string, GraphView>();
	// Counts opened schematics. One that is no longer the latest is dropped.
	opening = 0;
	placedObjectsTimer = 0;
	connections: { disconnect(): void }[] = [];

	mounted() {
		this.connections = [
			signals.setEBXField.connect(() => this.reload()),
			signals.clickedInOutliner.connect((object) => this.showObject(object)),
			// A respawn under the same guid keeps the GameObject and replaces its overrides, so the target does not change.
			signals.spawnedGameObject.connect((result) => {
				const { guid } = result.gameObjectTransferData;
				if (this.stack.some(({ source }) => source.object && source.object.guid.equals(guid))) this.reload();
				this.onPlacedObjects();
			}),
			signals.deletedGameObject.connect(() => this.onPlacedObjects()),
			signals.objectChanged.connect((_object, field) => {
				if (field === 'name') this.onPlacedObjects();
			}),
			signals.assetResult.connect((result) => {
				if (!this.prefab) return;
				if (!result.ok) this.problem = String(result.result);
				else if (result.result?.note) this.problem = result.result.note;
			}),
			signals.commandRefused.connect((refusal) => {
				const object = this.source && this.source.object;
				const guid = object && object.guid.toString().toUpperCase();
				if (refusal.guid && refusal.guid.toUpperCase() === guid) this.problem = refusal.reason;
			})
		];
		this.$emit('ready', this);
	}

	beforeDestroy() {
		window.clearTimeout(this.placedObjectsTimer);
		for (const connection of this.connections) {
			connection.disconnect();
		}
		this.$emit('ready', null);
	}

	@Watch('target', { immediate: true })
	async onTarget() {
		// An edit of an asset places its instances again. Layout and selection stay.
		if (this.assetName && this.stack.length && this.stack[0].source.asset === this.assetName) {
			this.stack[0].source.object = this.target;
			return;
		}

		this.opening++;
		this.stack = [];
		this.undone = [];
		this.wireKeys = [];
		this.message = '';
		this.problem = '';
		if (this.vehicle) {
			await this.pushVehicle(this.vehicle, null).catch((e) => (this.message = errorText(e)));
			return;
		}
		if (!this.target) {
			this.message = 'Select an object to open its blueprint';
			return;
		}

		// An editor-authored asset opens from its recipe, now or when the library arrives (onRecipe).
		if (this.assetName) {
			if (this.hasRecipe) this.pushAsset();
			return;
		}

		await this.showTarget();
	}

	// The schematic of the object that the tab was opened for. The tab can show another one by then.
	async showTarget() {
		const target = this.target;
		const opening = ++this.opening;
		try {
			const place = await levelPlaceOf(target);
			if (opening !== this.opening) return;

			if (place) await this.showPlace(place);
			else if (!this.source || this.source.object !== target) await this.pushObject(target);
		} catch (e: any) {
			if (target !== this.target) return;
			const error = "Couldn't load the blueprint: " + errorText(e);
			if (this.stack.length) this.problem = error;
			else this.message = error;
		}
	}

	// The name of the shown schematic, for the tab.
	get title(): string {
		return this.source ? this.source.components[0].name : '';
	}

	// Re-read the placed blueprints after an edit or undo.
	async reload() {
		await Promise.all(
			this.stack.filter(({ source }) => source instanceof PlacementSource).map((entry) => this.refresh(entry))
		);
	}

	// Layout and view stay, and the selection keeps the components that are still there.
	async refresh(entry: Entry) {
		try {
			await entry.source.refresh();
			const ids = new Set(entry.source.components.map((component) => component.id));
			entry.selection = entry.selection.filter((id) => ids.has(componentOf(id)));
		} catch (e: any) {
			if (this.stack.includes(entry)) this.problem = "Couldn't reload the graph: " + errorText(e);
		}
	}

	// Edits from this editor, another one, undo or redo.
	get shownState() {
		return { source: this.source, state: this.source && this.source.state(this.connectionList) };
	}

	@Watch('shownState')
	onShownState(now: { source: unknown; state: unknown }, before: { source: unknown; state: unknown }) {
		if (now.source === before.source && now.state !== before.state) this.refresh(this.current!);
	}

	get partitionRevision(): number {
		return window.editor.fbdMan.revision.partitions;
	}

	// In game a graph can be built before the names of its partitions arrive.
	@Watch('partitionRevision')
	onPartitionRevision() {
		for (const entry of this.stack) {
			for (const crumb of entry.path) {
				if (crumb.place) crumb.name = fileNameOfPartition(crumb.place.partitionGuid) || crumb.name;
			}
			entry.source.rename();
		}
	}

	get assetName(): string {
		return this.target ? assetNameOf(this.target) : '';
	}

	get hasRecipe(): boolean {
		return !!this.assetName && !!recipeOf(this.assetName);
	}

	@Watch('hasRecipe')
	onRecipe(isThere: boolean) {
		if (!this.assetName) return;
		if (isThere) {
			if (!this.stack.length) this.pushAsset();
			return;
		}
		// The target can change in the same tick. onTarget rebuilds the stack for it.
		if (!this.stack.length || this.stack[0].source.asset !== this.assetName) return;
		this.stack = [];
		this.message = 'The prefab ' + this.assetName + ' was deleted';
	}

	get current(): Entry | null {
		return this.stack.length ? this.stack[this.stack.length - 1] : null;
	}

	get source(): GraphSource | null {
		return this.current && this.current.source;
	}

	get prefab(): PrefabSource | null {
		return this.source instanceof PrefabSource ? this.source : null;
	}

	get isLevel(): boolean {
		return this.source instanceof LevelSource;
	}

	get isRoot(): boolean {
		return !!this.source && this.selectedComponent === this.source.components[0];
	}

	get connectionList(): BlueprintConnection[] {
		return this.source ? this.source.connections : [];
	}

	get selectedWires(): BlueprintConnection[] {
		return this.wireKeys
			.map((key) => this.connectionList.find((connection) => connection.key === key))
			.filter((connection): connection is BlueprintConnection => !!connection);
	}

	get drawn(): BlueprintComponent[] {
		const entry = this.current;
		if (!entry) return [];
		return drawnComponents(entry.source.components, this.connectionList, this.layout, entry.unwiredId);
	}

	get drawnIds(): Set<string> {
		return new Set(this.drawn.map((component) => component.id));
	}

	// A new wire or a dragged-in object can show another referenced blueprint.
	@Watch('drawn', { immediate: true })
	onDrawn() {
		this.loadInterfaces(this.drawn);
	}

	// Reads the pins of the referenced blueprints in a graph. One that does not load shows its wired pins only.
	async loadInterfaces(drawn: BlueprintComponent[]) {
		const nested = drawn
			.filter((component) => component.nested && !component.outside)
			.map((component) => component.nested!);
		const missing = [...new Set(nested)].filter((guid) => !this.interfaces[guid]);

		if (!missing.length) return;

		const loaded: Record<string, ComponentPins> = {};
		await Promise.all(
			missing.map(async (guid) => {
				const partition = await loadPartition(guid);
				if (partition && partition.primaryInstance) {
					loaded[guid] = interfacePins(partition.primaryInstance, (instance) =>
						partition.getInstance(instance)
					);
				}
			})
		);
		// All at once, because each change builds the shown graph again.
		this.interfaces = { ...this.interfaces, ...loaded };
	}

	// The owner of each component, when that is not the blueprint itself.
	get owners(): Record<string, BlueprintComponent> {
		const owners: Record<string, BlueprintComponent> = {};
		if (!this.source) return owners;

		const parents = this.source.components.slice(1).filter((component) => !component.isInterface);
		const byId = new Map(parents.map((component) => [component.id, component] as [string, BlueprintComponent]));
		this.source.parents.forEach((owner, id) => {
			const component = byId.get(owner);
			if (component) owners[id] = component;
		});
		return owners;
	}

	// Components by type, each with the ones it owns below it. A search lists its matches only.
	get treeGroups(): TreeGroup[] {
		const matches = matcher(this.query);
		const isSearch = !!this.query.trim();
		const list = this.source ? this.source.components.filter((component) => !component.outside) : [];
		const found = list.filter((component) => matches(component.name + ' ' + component.typeName));

		// Vue registers every dependency of a getter again at each read, so a read per row takes seconds in a level.
		const { owners, drawnIds } = this;
		const children = new Map<BlueprintComponent, BlueprintComponent[]>();
		const tops: BlueprintComponent[] = [];
		for (const component of found) {
			const owner = isSearch ? undefined : owners[component.id];
			if (owner) children.set(owner, [...(children.get(owner) || []), component]);
			else tops.push(component);
		}

		const rowsOf = (components: BlueprintComponent[], depth: number): TreeRow[] =>
			components.sort(byName).flatMap((component) => {
				const owned = children.get(component) || [];
				const open = this.isRowOpen(component.id);
				const row = { component, depth, parent: !!owned.length, open, drawn: drawnIds.has(component.id) };
				return open ? [row, ...rowsOf(owned, depth + 1)] : [row];
			});

		const isHeader = (component: BlueprintComponent) => component === list[0] || !!component.isInterface;
		const headers = tops.filter(isHeader).map((component) => ({
			component,
			depth: 0,
			parent: false,
			open: false,
			drawn: drawnIds.has(component.id)
		}));
		const groups = treeGroupNames.map((name) => {
			const components = tops.filter((component) => !isHeader(component) && groupOf(component) === name);
			return {
				name,
				rows: rowsOf(components, 0),
				count: components.length,
				open: isSearch || !this.collapsed[name]
			};
		});
		return [{ name: '', rows: headers, count: headers.length, open: true }, ...groups].filter(
			(group) => group.rows.length
		);
	}

	// A level has many objects, so their parts start closed there.
	isRowOpen(id: string) {
		return id in this.collapsed ? !this.collapsed[id] : !this.isLevel;
	}

	// The rows on screen, for the arrow keys.
	get treeRows(): TreeRow[] {
		return this.treeGroups.filter((group) => group.open).flatMap((group) => group.rows);
	}

	// Shows the row of a component that was selected in the graph.
	@Watch('selectedIds')
	onSelectedIds(ids: string[]) {
		const id = ids[ids.length - 1];
		for (let owner = this.owners[id]; owner; owner = this.owners[owner.id]) {
			if (!this.isRowOpen(owner.id)) this.$set(this.collapsed, owner.id, false);
		}
		const group = this.treeGroups.find((group) => group.rows.some((row) => row.component.id === id));
		if (!group) return;

		if (!group.open) this.$set(this.collapsed, group.name, false);
		this.$nextTick(() => {
			const rows = this.$refs.rows as HTMLElement | undefined;
			const row = rows && rows.querySelector<HTMLElement>('.row.selected');
			if (!rows || !row) return;
			if (row.offsetTop < rows.scrollTop) rows.scrollTop = row.offsetTop;
			const bottom = row.offsetTop + row.offsetHeight - rows.clientHeight;
			if (bottom > rows.scrollTop) rows.scrollTop = bottom;
		});
	}

	// Selected components. The graph selects nodes, and the interface has one for each pin.
	get selectedIds(): string[] {
		return this.current ? this.current.selection.map(componentOf) : [];
	}

	get layout() {
		return layoutOf(this.source ? this.source.id : '');
	}

	get graph() {
		const entry = this.current;
		if (!entry) {
			return { nodes: [], edges: [] };
		}

		// Nodes show the effective values.
		const { source } = entry;
		const overrides = (id: string) => source.overridesOf(id);
		return toGraph(
			source.components,
			this.drawn,
			this.connectionList,
			this.layout,
			this.interfaces,
			overrides,
			this.trackPins
		);
	}

	get trackPins() {
		const source = this.source!;
		return trackPins(source.components, this.connectionList, (id) => source.overridesOf(id));
	}

	get selectedComponent(): BlueprintComponent | null {
		const entry = this.current;
		if (!entry || !entry.selection.length) {
			return null;
		}
		return this.componentById(componentOf(entry.selection[entry.selection.length - 1])) || null;
	}

	get selectedOverrides() {
		const { source, selectedComponent } = this;
		if (!source || !selectedComponent || (source.editsBelow && !this.editable)) return {};
		return source.overridesOf(selectedComponent.id);
	}

	get directionOptions() {
		const isInterface = this.selectedComponent?.isInterface;
		return [
			{ value: 'in', label: isInterface ? 'Interface output' : 'Input' },
			{ value: 'out', label: isInterface ? 'Interface input' : 'Output' }
		];
	}

	pinChoices(kind: ConnectionKind) {
		const component = this.selectedComponent;
		if (!component) {
			return [];
		}
		const { ebx } = this.source!;
		const declared =
			component.isInterface && ebx
				? interfacePins(ebx.blueprint, (guid) => ebx.partition.getInstance(guid))
				: this.interfaces[component.nested || ''];
		const all = pinChoices(component, this.source!.components, this.connectionList, declared || null);
		return all.filter((choice) => choice.kind === kind);
	}

	get editable() {
		return !!this.source && !this.source.readOnlyReason;
	}

	get fieldsEditable() {
		return this.editable && !this.fieldProblem;
	}

	// Why the selected object keeps its values, or ''.
	get fieldProblem(): string {
		return this.source && this.selectedComponent ? this.source.fieldProblem(this.selectedComponent) : '';
	}

	// A method, so the path is read again on each render.
	ownerHint(): string {
		const ebx = this.source && this.source.ebx;
		if (!ebx) return '';
		return this.partitionHint(ebx) + ' / ' + ebx.blueprint.typeName + ' ' + idOf(ebx.blueprint.guid);
	}

	partitionHint(ebx: BlueprintEbx): string {
		const guid = idOf(ebx.partition.guid);
		return partitionPath(guid) || guid;
	}

	get notice(): string {
		return this.problem || blueprintLayouts.error || (this.source ? this.source.notice : '');
	}

	componentName(instanceGuid: string): string {
		const id = instanceGuid.toLowerCase();
		const component = this.componentById(id);
		return component ? component.name : 'Unresolved ' + id.slice(0, 8);
	}

	pinLabel(connection: BlueprintConnection, end: 'source' | 'target'): string {
		const { kind, [end]: pin } = connection;
		if (isSelfLink(kind, pin.id)) return 'Self';
		const track = kind === 'property' && end === 'source' && this.trackPins[pin.instanceGuid.toLowerCase()];
		return (track && track.get(pin.id)?.label) || pin.name;
	}

	async duplicateComponent(nodes: string[]) {
		this.problem = this.editProblem('duplicate', nodes);
		if (this.problem) return;

		const ids = [...new Set(nodes.map(componentOf))];
		await this.showCopies((source) => source.copy(ids), this.positionsOf(ids), { x: 40, y: 40 });
	}

	copyComponents(nodes: string[]) {
		const source = this.source!;
		const ids = [...new Set(nodes.map(componentOf))];
		this.problem = source.clipProblem(ids);
		if (!this.problem) clipboard = { clip: source.clip(ids), positions: this.positionsOf(ids) };
	}

	positionsOf(ids: string[]): Record<string, Position> {
		const nodes = this.graph.nodes.filter(({ id }) => ids.includes(id));
		return Object.fromEntries(nodes.map(({ id, x, y }) => [id, { x, y }]));
	}

	async paste({ x, y }: Position) {
		if (!clipboard) return;
		const { clip, positions } = clipboard;
		this.problem = this.source!.addProblem || this.source!.pasteProblem(clip);
		if (this.problem) return;

		const places = Object.values(positions);
		const left = Math.min(...places.map((place) => place.x));
		const top = Math.min(...places.map((place) => place.y));
		await this.showCopies((source) => source.paste(clip), positions, { x: x - left, y: y - top });
	}

	// Puts copies where the originals are, moved by an offset.
	async showCopies(
		make: (source: GraphSource) => Promise<Copies>,
		positions: Record<string, Position>,
		offset: Position
	) {
		const entry = this.current!;
		this.keepPositions();
		try {
			const { copies, note } = await make(entry.source);
			const places = Object.entries(copies)
				.filter(([id]) => positions[id])
				.map(([id, copy]) =>
					nodeAt(idOf(copy), { x: positions[id].x + offset.x, y: positions[id].y + offset.y })
				);
			addToLayout(entry.source.id, places);
			const made = Object.values(copies).map(idOf);
			if (entry === this.current && made.length) this.select(made);
			this.problem = note || '';
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	// An object that only waits in the graph for a wire leaves the graph, in a history step of its own.
	async removeComponents(nodes: string[]) {
		this.problem = this.editProblem('delete', nodes);
		if (this.problem) return;

		const source = this.source!;
		const ids = [...new Set(nodes.map(componentOf))];
		const waiting = ids.filter((id) => !source.holds(id));
		if (waiting.length) {
			editLayout(
				source.id,
				'Take out of the graph',
				waiting.filter((id) => id in this.layout.positions).map((id) => ({ kind: 'node', id }))
			);
			this.select([]);
		}

		const owned = ids.filter((id) => source.holds(id));
		if (!owned.length) return;
		try {
			await source.remove(owned);
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	// An object that is drawn only because it was dragged in or selected.
	isWaiting(id: string): boolean {
		const component = this.componentById(id);
		if (!component || component.drawnUnwired) return false;
		return !this.connectionList.some((c) =>
			[c.source, c.target].some((end) => end.instanceGuid.toLowerCase() === id)
		);
	}

	editProblem(kind: 'delete' | 'duplicate', nodes: string[]): string {
		const source = this.source!;
		const ids = [...new Set(nodes.map(componentOf))];
		if (source.readOnlyReason) return source.readOnlyReason;
		return kind === 'delete'
			? source.removeProblem(ids.filter((id) => source.holds(id) || !this.isWaiting(id)))
			: source.copyProblem(ids);
	}

	// The types that the author can add now.
	get types(): GraphType[] {
		const { source, selectedIds } = this;
		return source && !source.addProblem ? source.typesFor(selectedIds[selectedIds.length - 1] || '') : [];
	}

	// Some types need values that only the game has. The author takes them from an object of the level.
	async chooseType(type: string, position: { x: number; y: number }) {
		const { needs } = this.types.find((choice) => choice.type === type)!;
		if (!needs.length) {
			this.createMember(type, {}, position);
			return;
		}

		try {
			this.examples = await objectExamples(type);
			this.problem = this.examples.length ? '' : `No object of this level has a ${needs.join(' and ')} for it`;
		} catch (e) {
			this.problem = errorText(e);
		}
		if (this.problem) return;

		const actions = this.examples.map(({ name, about }, i) => ({
			key: ['add', type, i].join('\n'),
			label: name,
			category: '',
			note: about,
			keywords: about,
			group: needs.join(' and ') + ' of'
		}));
		this.graphEditor()?.showActions(position, actions);
	}

	async createMember(type: string, values: RecordValues, position: { x: number; y: number }) {
		const entry = this.current;
		if (!entry) return;
		this.problem = '';
		this.keepPositions();
		try {
			const id = await entry.source.add(type, values, this.selectedIds[this.selectedIds.length - 1] || '');
			if (entry !== this.current) return;
			addToLayout(entry.source.id, [nodeAt(id, position)]);
			this.select([id]);
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	addChild(blueprint: Blueprint) {
		if (this.prefab && this.editable) this.selectComponent(this.prefab.addChild(blueprint));
	}

	push(source: GraphSource) {
		this.wireKeys = [];
		this.message = '';
		this.problem = '';
		this.undone = [];
		this.stack.push({ source, path: [], selection: [], unwiredId: '' });
		if (source.object && !source.asset) this.loadPath(this.current!, source.object);
	}

	async loadPath(entry: Entry, object: GameObject) {
		const places = await placesAbove(object);
		entry.path = places.map((place) => ({ name: place.name, place }));
	}

	// Loads the pins of the referenced blueprints before a schematic is shown, so its nodes do not change size after.
	async prepare({ id, components, connections }: GraphSource) {
		await loadLayouts();
		await this.loadInterfaces(drawnComponents(components, connections, layoutOf(id)));
	}

	// Opens a level, a subworld or a layer, with one of its objects selected.
	async pushLevel(partitionGuid: string, ownerGuid: string, object: GameObject | null, selectedId = '') {
		const opening = ++this.opening;
		const ebx = await readLevelGraph(partitionGuid, ownerGuid);
		const source = new LevelSource(idOf(ebx.partition.guid), ebx, object);
		await this.prepare(source);
		if (opening !== this.opening) return;

		this.push(source);
		this.selectComponent(selectedId);
	}

	// Opens the blueprint of a placed object, with one of its components selected.
	async pushObject(object: GameObject, selectedId = '') {
		// An asset instance shows its recipe, which needs a document of its own.
		if (assetNameOf(object)) {
			signals.openDocument.emit('blueprint', object);
			return;
		}

		const vehicle = vehicleOf(object);
		if (vehicle) await this.pushVehicle(vehicle, object, selectedId);
		else await this.pushSource(PlacementSource.read(object), selectedId);
	}

	pushVehicle(vehicle: GameplayTarget, object: GameObject | null, selectedId = '') {
		return this.pushSource(RecordSource.read(vehicle, object), selectedId);
	}

	async pushSource(reading: Promise<GraphSource>, selectedId: string) {
		const opening = ++this.opening;
		const source = await reading;
		await this.prepare(source);
		if (opening !== this.opening) return;

		this.push(source);
		this.selectComponent(selectedId);
	}

	async showPlace(place: SchematicPlace) {
		const { source } = this;
		if (source && source.id === place.partitionGuid && source.object === place.object) {
			this.opening++;
			this.selectComponent(place.childId);
		} else if (place.ownerGuid) {
			await this.pushLevel(place.partitionGuid, place.ownerGuid, place.object, place.childId);
		} else if (place.object) {
			await this.pushObject(place.object, place.childId);
		}
	}

	// Shows an object clicked in the outliner: a layer or subworld as its own schematic, any other object as a node in
	// the schematic that holds it.
	async showObject(object: GameObject) {
		if (!this.target || !(this.$el as HTMLElement).offsetWidth) {
			return;
		}

		const opening = ++this.opening;
		try {
			const place = (await levelPlaceOf(object)) || (await placesAbove(object)).pop();
			if (opening !== this.opening) return;
			// An asset is in no schematic, so its own blueprint opens.
			if (place) await this.showPlace(place);
			else await this.pushObject(object);
		} catch (e: any) {
			this.problem = errorText(e);
		}
	}

	pushAsset() {
		loadLayouts();
		this.push(new PrefabSource(this.assetName, this.target));
		this.select([this.source!.components[0].id]);
	}

	async openCrumb(crumb: Crumb) {
		if (crumb.entry) {
			this.undone = [];
			this.stack = this.stack.slice(0, this.stack.indexOf(crumb.entry) + 1);
			this.showEntry();
			return;
		}

		try {
			await this.showPlace(crumb.place!);
		} catch (e: any) {
			this.problem = errorText(e);
		}
	}

	// A project load places many objects one after the other.
	onPlacedObjects() {
		if (!this.isLevel) return;
		window.clearTimeout(this.placedObjectsTimer);
		this.placedObjectsTimer = window.setTimeout(() => {
			if (this.isLevel) this.refresh(this.current!);
		}, 100);
	}

	canOpen(component: BlueprintComponent): boolean {
		if (component.outside) return this.isLevel;
		return !!component.nested || component.typeName === 'SubWorldReferenceObjectData';
	}

	rowHint(component: BlueprintComponent): string {
		if (this.canOpen(component)) return component.typeName + ' (double click to open)';
		return (
			component.typeName +
			(this.canMove(component.id) ? '. Drag it onto another part to put it below that part.' : '')
		);
	}

	// The object in the level that a component of the shown schematic places.
	placedObject(component: BlueprintComponent): GameObject | null {
		if (component.outside) return null;

		const authored = window.editor.getGameObjectByGuidStr(component.id);
		if (authored) return authored;

		const { id, object } = this.source!;
		let placed: any[] = [];
		if (object) placed = object.children;
		else if (this.isLevel) placed = window.editor.gameObjects.values();
		const children = placed.filter((child): child is GameObject => child instanceof GameObject);

		// The reference object tells repeated placements of the same blueprint apart.
		const own = children.filter(
			(child) =>
				child.originalRef &&
				idOf(child.originalRef.instanceGuid) === component.id &&
				(object || idOf(holderOf(child)) === id)
		);
		if (own.length) {
			return own.length === 1 ? own[0] : null;
		}

		const same = children.filter(
			(child) => child.blueprintCtrRef && idOf(child.blueprintCtrRef.partitionGuid) === component.nested
		);
		return same.length === 1 ? same[0] : null;
	}

	async open(component: BlueprintComponent) {
		const entry = this.current;
		if (!entry || !this.canOpen(component)) {
			return;
		}

		const level = entry.source.ebx && entry.source.ebx.level;
		const ownerGuid = level ? idOf(level.owner.partitionGuid) : '';
		try {
			if (component.outside) {
				const layer = window.editor.gameObjects
					.values()
					.find((object) => idOf(object.blueprintCtrRef.partitionGuid) === component.partitionGuid);
				// A placed object is in the graph of the level.
				await this.pushLevel(component.partitionGuid || ownerGuid, ownerGuid, layer || null, component.id);
				return;
			}

			const placed = this.placedObject(component);
			if (placed && !isLevelPart(placed.blueprintCtrRef.typeName)) {
				await this.pushObject(placed);
				return;
			}

			const partitionGuid = placed ? idOf(placed.blueprintCtrRef.partitionGuid) : component.nested;
			const partition = partitionGuid ? await loadPartition(partitionGuid) : null;
			if (!partition || !partition.primaryInstance) {
				throw new Error("Couldn't load " + component.name);
			}
			if (entry !== this.current) return;

			const typeName = partition.primaryInstance.typeName;
			if (isLevelPart(typeName)) {
				await this.pushLevel(partitionGuid!, typeName === 'WorldPartData' ? ownerGuid : partitionGuid!, placed);
				return;
			}

			const source = new GraphSource(partitionGuid!, readPartition(partition), null);
			await this.prepare(source);
			if (entry !== this.current) return;
			this.push(source);
			this.current!.path = [...entry.path, { name: entry.source.components[0].name, entry }];
		} catch (e: any) {
			this.problem = errorText(e);
		}
	}

	back() {
		if (this.stack.length < 2) return;
		this.undone.push(this.stack.pop()!);
		this.showEntry();
	}

	forward() {
		if (!this.undone.length) return;
		this.stack.push(this.undone.pop()!);
		this.showEntry();
	}

	// After a step through the opened schematics. Only the ones on the stack follow edits.
	showEntry() {
		this.opening++;
		this.wireKeys = [];
		this.problem = '';
		this.refresh(this.current!);
	}

	get currentId(): string {
		return this.source ? this.source.id : '';
	}

	// Each schematic has its own canvas, so the keyboard focus moves to the new one.
	@Watch('currentId')
	onCurrentId() {
		if (this.$el && this.$el.contains(document.activeElement)) {
			this.$nextTick(() => this.graphEditor()?.focus());
		}
	}

	navigateKey(e: KeyboardEvent) {
		const key = keyName(e);
		const path = this.current ? this.current.path : [];
		if (e.altKey && key === 'arrowleft') this.back();
		else if (e.altKey && key === 'arrowright') this.forward();
		else if (key === 'pageup' && path.length) this.openCrumb(path[path.length - 1]);
		else {
			// The level editor would apply these keys to its own selection.
			const edits = key === 'delete' || ((e.ctrlKey || e.metaKey) && ['c', 'x', 'v', 'd'].includes(key));
			if (edits) e.stopPropagation();
			return;
		}
		e.preventDefault();
		e.stopPropagation();
	}

	openNode(node: string) {
		const component = this.componentById(componentOf(node));
		if (component) this.open(component);
	}

	get componentsById(): Map<string, BlueprintComponent> {
		const list = this.source ? this.source.components : [];
		return new Map(list.map((component) => [component.id, component] as [string, BlueprintComponent]));
	}

	componentById(id: string): BlueprintComponent | undefined {
		return this.componentsById.get(id);
	}

	nodeActions(node: string): GraphAction[] {
		const component = this.componentById(componentOf(node));
		const actions: GraphAction[] = [];
		if (!component) return actions;

		if (this.canOpen(component)) {
			const label = component.outside ? 'Go to ' + component.outside : 'Open ' + component.name;
			actions.push({ key: 'open', label, category: '' });
		}
		if (this.placedObject(component)) actions.push({ key: 'select', label: 'Select in level', category: '' });
		return actions;
	}

	runNodeAction(key: string, node: string) {
		const component = this.componentById(componentOf(node))!;
		if (key === 'open') this.open(component);
		else window.editor.Select(this.placedObject(component)!.guid, false, true);
	}

	// A part of a vehicle other than its body.
	canMove(id: string) {
		return this.source!.isPart(id) && this.source!.holds(id);
	}

	// Puts an unwired object into the graph where the list row is dropped, or a part below the one of that row.
	dragRow(e: MouseEvent, component: BlueprintComponent) {
		const entry = this.current;
		if (!entry || e.button !== 0 || component === entry.source.components[0]) return;
		const isDrawn = this.drawnIds.has(component.id);
		const canMove = this.canMove(component.id);
		if (isDrawn && !canMove) return;

		const dragTo = (x: number, y: number) => {
			const row = canMove ? this.rowAt(x, y) : '';
			const holder = row !== component.id && entry.source.isPart(row) ? row : '';
			this.dragged = { name: component.name, x, y, holder };
		};
		const scroller = window.setInterval(() => {
			if (canMove && this.dragged && this.scrollRows(this.dragged)) dragTo(this.dragged.x, this.dragged.y);
		}, 30);

		trackDrag(
			e,
			(dx, dy) => {
				if (!this.dragged && Math.hypot(dx, dy) < 4) return;
				dragTo(e.clientX + dx, e.clientY + dy);
			},
			(_released, end) => {
				window.clearInterval(scroller);
				const drop = this.dragged;
				this.dragged = null;
				if (!drop || end?.type !== 'mouseup' || entry !== this.current) return;
				if (drop.holder) {
					this.movePart(component.id, drop.holder);
					return;
				}
				if (isDrawn || !isAt(this.$refs.center as HTMLElement, drop.x, drop.y)) return;

				this.placeInGraph(component.id, this.graphEditor()!.pointAt(drop.x, drop.y));
				this.select([component.id]);
			}
		);
	}

	placeInGraph(id: string, position: Position) {
		editLayout(this.source!.id, 'Place in the graph', [nodeAt(id, position)]);
	}

	// Scrolls the list while a row is dragged to its top or bottom edge.
	scrollRows({ x, y }: { x: number; y: number }): boolean {
		const list = this.$refs.rows as HTMLElement;
		const { left, right, top, bottom } = list.getBoundingClientRect();
		if (x < left || x > right) return false;
		const before = list.scrollTop;
		if (y < top + 24) list.scrollTop -= 40;
		else if (y > bottom - 24) list.scrollTop += 40;
		return list.scrollTop !== before;
	}

	// The row of the list at a point, or ''.
	rowAt(x: number, y: number): string {
		const list = this.$refs.rows as HTMLElement;
		const row = isAt(list, x, y) && Array.from(list.querySelectorAll('.row')).find((one) => isAt(one, x, y));
		return (row && row.getAttribute('data-id')) || '';
	}

	async movePart(id: string, holder: string) {
		this.problem = this.source!.readOnlyReason;
		if (this.problem) return;
		this.keepPositions();
		try {
			await this.source!.move(id, holder);
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	// A method, not a getter: Vue would cache a getter, and $refs is not reactive.
	graphEditor(): GraphEditor | undefined {
		return this.$refs.graph as GraphEditor | undefined;
	}

	fit() {
		this.graphEditor()?.fit();
	}

	find() {
		this.graphEditor()?.openFind();
	}

	// Automatic layout again: moved positions are dropped.
	arrange() {
		const entry = this.current;
		if (!entry) {
			return;
		}
		const placed = Object.entries(this.layout.positions).filter(([, position]) => position);
		editLayout(
			entry.source.id,
			'Arrange the graph',
			placed.map(([id]) => ({ kind: 'node', id, value: this.isWaiting(id) ? { auto: true } : undefined }))
		);
		this.$nextTick(() => this.fit());
	}

	onNodeSelection(ids: string[]) {
		this.select(ids);
		if (ids.length) this.$emit('inspect');
	}

	onWireSelection(keys: string[]) {
		this.wireKeys = keys;
		if (keys.length) {
			this.select([]);
			this.$emit('inspect');
		}
	}

	// Details selects a wire, for example a sibling branch of the same output.
	selectWires(keys: string[]) {
		this.graphEditor()?.selectWires(keys);
		this.$nextTick(() => this.graphEditor()?.frameSelection());
	}

	select(ids: string[]) {
		const entry = this.current!;
		const id = ids.length ? componentOf(ids[ids.length - 1]) : '';
		const drawn = drawnComponents(entry.source.components, this.connectionList, this.layout);
		entry.unwiredId = drawn.some((component) => component.id === id) ? '' : id;
		entry.selection = ids;
	}

	selectComponent(id: string) {
		const entry = this.current;
		if (!entry || !id) {
			return;
		}
		this.select([id]);
		// A component of the interface or of another layer has one node for each pin.
		const nodes = this.graph.nodes.filter((node) => componentOf(node.id) === id).map((node) => node.id);
		if (nodes.length) entry.selection = nodes;

		this.wireKeys = [];
		this.$nextTick(() => {
			this.graphEditor()?.selectWires([]);
			this.graphEditor()?.frameSelection();
		});
	}

	pickRow(id: string, additive = false) {
		if (additive) {
			const { selection } = this.current!;
			const others = selection.filter((node) => componentOf(node) !== id);
			this.select(others.length < selection.length ? others : [...selection, id]);
		} else {
			this.selectComponent(id);
		}
		// A press on a row starts a drag, which leaves the keys with the level editor.
		(this.$refs.tree as HTMLElement).focus({ preventScroll: true });
		this.$emit('inspect');
	}

	// Arrow keys walk the tree rows, Enter opens a nested blueprint, F frames the selection, Delete removes it. The keys that
	// copy and paste work as in the graph.
	treeKey(e: KeyboardEvent) {
		if ((e.target as HTMLElement).tagName === 'INPUT') return;
		const rows = this.treeRows;
		const index = rows.findIndex((row) => this.selectedIds.includes(row.component.id));
		const control = e.ctrlKey || e.metaKey;
		const key = keyName(e);

		if (control && (key === 'z' || key === 'y')) {
			if (key === 'y' || e.shiftKey) this.redo();
			else this.undo();
		} else if (key === 'arrowdown' && rows.length) {
			this.pickRow(rows[Math.min(rows.length - 1, index + 1)].component.id);
		} else if (key === 'arrowup' && rows.length) {
			this.pickRow(rows[Math.max(0, index - 1)].component.id);
		} else if (key === 'enter' && index >= 0) {
			this.open(rows[index].component);
		} else if (key === 'f' && !control) {
			this.graphEditor()?.frameSelection();
		} else if (key === 'delete' && this.selectedIds.length) {
			this.removeComponents(this.selectedIds);
		} else if (control && ['c', 'x', 'd', 'v'].includes(key)) {
			this.graphEditor()?.key(e);
			return;
		} else {
			return;
		}
		e.preventDefault();
		e.stopPropagation();
	}

	addPin(kind: ConnectionKind, direction: 'in' | 'out', name: string) {
		const entry = this.current;
		const component = this.selectedComponent;
		if (!entry || !component || !name.trim()) {
			return;
		}

		const pin = { kind, direction, id: pinIdOf(name.trim()) };
		const id = pinNode(component.id, direction, kind, pin.id);
		addToLayout(entry.source.id, [{ kind: 'pin', id, value: pin }]);
	}

	graphActions(pin?: PinRef): GraphAction[] {
		if (pin) return this.connectActions(pin);

		const { addLabel, addProblem, place } = this.source!;
		const actions: GraphAction[] = this.types.map(({ type, isUsed, needs }) => ({
			key: 'add\n' + type,
			label: friendlyType(type),
			category: isUsed ? addLabel : '',
			keywords: type,
			group: isUsed ? undefined : `Not used in original ${place}s`,
			note: needs.length ? 'Needs ' + needs.join(' and ') : undefined
		}));
		for (const component of this.undrawn) {
			actions.push({
				key: 'place\n' + component.id,
				label: component.name,
				category: groupOf(component),
				keywords: component.typeName + ' place'
			});
		}
		if (actions.length) return actions;

		const reason = addProblem || 'Nothing can be added here';
		return [{ key: 'component', label: 'Add component', category: 'Blueprint', disabled: reason }];
	}

	// Objects that wait in the list. The interface has no node of its own, only its pins.
	get undrawn(): BlueprintComponent[] {
		const { drawnIds } = this;
		return this.source!.components.slice(1)
			.filter(({ id, outside, isInterface }) => !outside && !isInterface && !drawnIds.has(id))
			.sort(byName);
	}

	// Every pin that a wire dragged from `pin` can end at, on the drawn nodes first.
	connectActions(pin: PinRef): GraphAction[] {
		const direction = pin.direction === 'out' ? 'in' : 'out';
		const actions: GraphAction[] = [];
		const add = (node: string, title: string, key: string, label: string, category: string) => {
			const end: PinRef = { node, pin: key, direction };
			const [output, input] = direction === 'in' ? [pin, end] : [end, pin];
			if (this.canConnect(output, input)) return;

			const { kind } = parsePin(input.pin);
			const replaced = this.source!.replacedWires(kind, this.end(input.node, input.pin));
			actions.push({
				key: ['connect', node, key].join('\n'),
				label: label ? title + ' / ' + label : title,
				category,
				note: replaced.length ? 'Replaces a wire' : undefined
			});
		};

		for (const node of this.graph.nodes) {
			for (const end of direction === 'out' ? node.outputs : inputPins(node)) {
				add(node.id, node.subtitle || node.title, end.key, node.shape ? '' : end.label, 'Connect');
			}
		}
		for (const component of this.undrawn) {
			for (const end of undrawnPins(component, direction, this.interfaces, this.trackPins[component.id])) {
				add(component.id, component.name, end.key, end.label, 'Place and connect');
			}
		}
		if (actions.length) return actions;

		const reason = 'Drag the object into the graph first to see its pins';
		return [{ key: 'none', label: 'No known pin fits', category: '', disabled: reason }];
	}

	runGraphAction(edit: Extract<GraphEdit, { kind: 'create' }>) {
		const [action, id, end] = edit.action.split('\n');
		if (action === 'add') {
			if (end) this.createMember(id, this.examples[Number(end)].values, edit);
			else this.chooseType(id, edit);
			return;
		}

		if (!this.drawnIds.has(componentOf(id))) {
			this.placeInGraph(id, edit);
			this.select([id]);
		}
		if (action !== 'connect') return;

		const pin = edit.pin!;
		const target = { node: id, pin: end };
		const [output, input] = pin.direction === 'out' ? [pin, target] : [target, pin];
		this.connect(parsePin(output.pin).kind, this.end(output.node, output.pin), this.end(input.node, input.pin));
	}

	canConnect(output: PinRef, input: PinRef): string {
		const source = this.source!;
		return (
			source.readOnlyReason ||
			connectionError(output, input) ||
			source.connectProblem(
				parsePin(output.pin).kind,
				this.end(output.node, output.pin),
				this.end(input.node, input.pin),
				this.connectionList
			)
		);
	}

	end(node: string, pin: string): ConnectionEndRef {
		const id = componentOf(node);
		const component = this.componentById(id)!;
		// The ext keys connection ends by uppercase guid.
		return {
			instanceGuid: id.toUpperCase(),
			partitionGuid: component.partitionGuid.toUpperCase(),
			id: parsePin(pin).id
		};
	}

	byKeys(keys: string[]): BlueprintConnection[] {
		return this.connectionList.filter((connection) => keys.includes(connection.key));
	}

	edit(edit: GraphEdit) {
		const entry = this.current;
		if (!entry) {
			return;
		}

		if (edit.kind === 'move') {
			moveNodes(entry.source.id, edit.positions, this.graph.nodes);
			return;
		}
		if (edit.kind === 'comment') {
			const name = edit.comment ? 'Edit comment' : 'Remove comment';
			editLayout(entry.source.id, name, [{ kind: 'comment', id: edit.id, value: edit.comment }]);
			return;
		}
		if (edit.kind === 'copy') {
			this.copyComponents(edit.nodes);
			return;
		}
		if (!this.editable) {
			this.problem = this.source!.readOnlyReason;
			return;
		}

		this.problem = '';
		if (edit.kind === 'connect') {
			this.connect(parsePin(edit.output).kind, this.end(edit.from, edit.output), this.end(edit.to, edit.input));
		} else if (edit.kind === 'reconnect') {
			this.reconnect(edit);
		} else if (edit.kind === 'disconnect' || (edit.kind === 'delete' && !edit.nodes.length)) {
			this.removeWires(this.byKeys(edit.edges));
		} else if (edit.kind === 'create') {
			this.runGraphAction(edit);
		} else if (edit.kind === 'delete') {
			this.removeComponents(edit.nodes);
		} else if (edit.kind === 'duplicate') {
			this.duplicateComponent(edit.nodes);
		} else if (edit.kind === 'paste') {
			this.paste(edit);
		} else {
			this.problem = 'Use Copy and then Remove';
		}
	}

	// Before an edit: the automatic layout would move the other nodes, and a node without a wire would leave the graph.
	keepPositions() {
		keepPlaces(this.source!.id, this.graph.nodes);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		this.keepPositions();
		this.source!.connect(kind, source, target);
	}

	removeWires(connections: BlueprintConnection[]) {
		if (!this.editable) {
			this.problem = this.source!.readOnlyReason;
			return;
		}
		if (!connections.length) return;

		this.keepPositions();
		this.source!.disconnect(connections);
	}

	reconnect(edit: Extract<GraphEdit, { kind: 'reconnect' }>) {
		const old = this.byKeys([edit.edge])[0];
		if (!old) return;

		this.keepPositions();
		const source = this.end(edit.from, edit.output);
		const target = this.end(edit.to, edit.input);
		this.source!.rewire(old, source, target, old.targetType);
	}

	// Changes where an event wire runs. The other fields of the wire stay.
	setRoute(connection: BlueprintConnection, targetType: number) {
		if (!this.editable) {
			this.problem = this.source!.readOnlyReason;
			return;
		}
		if (connection.kind !== 'event' || connection.targetType === targetType) return;

		this.problem = '';
		this.source!.rewire(connection, connection.source, connection.target, targetType);
	}

	setField(draft: IEbxRecordDraft) {
		const component = this.selectedComponent;
		if (!component) return;
		if (!this.fieldsEditable) {
			this.problem = this.source!.readOnlyReason || this.fieldProblem;
			return;
		}

		this.problem = '';
		this.source!.setField(component, draft).catch((error) => {
			this.refusals++;
			this.problem = errorText(error);
		});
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
@use '@/style/inspection.scss' as *;

.blueprint-editor {
	display: flex;
	flex-direction: column;
	width: 100%;
	height: 100%;
	background-color: #1b1e22;
	color: #dfe3e8;
	font-family: Roboto, sans-serif;
	font-size: 13px;
	outline: none;
}
/* Wraps to a second row in a narrow dock instead of hiding actions. */
.toolbar {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
	min-height: 30px;
	padding: 2px 6px;
	box-sizing: border-box;
	background-color: #292d32;
	border-bottom: 1px solid #15181b;
}
.action {
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 8px;
	box-sizing: border-box;
	background-color: #1e2125;
	color: #dfe3e8;
	border: 1px solid #15181b;
	border-radius: 3px;
	white-space: nowrap;
	cursor: pointer;
	user-select: none;
}
.action:hover {
	border-color: #65b5ed;
}
/* Gameface does not match :disabled, so disabled actions use a class. */
.action.disabled {
	color: #abb3bd;
	border-color: #15181b;
	cursor: default;
}
.toolbar .action,
.toolbar .select-menu {
	margin-left: 4px;
}
/* A CSS triangle, because Gameface has no font with one. */
.triangle {
	width: 0;
	height: 0;
	border-left: 5px solid currentColor;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}
.triangle.left {
	transform: rotate(180deg);
}
.action.arrow.disabled {
	color: #5b636d;
}
.crumb {
	margin-left: 6px;
	color: #abb3bd;
}
.crumb.current {
	color: #dfe3e8;
}
.crumb.link {
	cursor: pointer;
}
.crumb.link:hover {
	color: #65b5ed;
}
.grow {
	flex: 1;
}
.owner {
	padding: 0 8px;
	white-space: nowrap;
}
.main {
	display: flex;
	flex: 1;
	min-height: 0;
}
.tree {
	display: flex;
	flex-direction: column;
	width: 220px;
	background-color: #292d32;
	border-right: 1px solid #15181b;
	outline: none;
}
.tree:focus .row.selected {
	background-color: #15181b;
}
.caption {
	padding: 4px 6px;
	border-bottom: 1px solid #15181b;
}
.search ::v-deep input {
	height: 22px;
	padding: 0 4px;
	box-sizing: border-box;
	background-color: #1e2125;
	color: #dfe3e8;
	border: 1px solid #15181b;
	font-size: 13px;
}
.rows {
	position: relative;
	flex: 1;
	min-height: 0;
	overflow-y: auto;
}
.rows::-webkit-scrollbar {
	width: 8px;
}
.rows::-webkit-scrollbar-thumb {
	background-color: #4a5058;
	border-radius: 4px;
}
.group,
.row {
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 8px;
	cursor: pointer;
	user-select: none;
}
.group {
	background-color: #20242a;
	border-top: 1px solid #15181b;
	font-weight: 500;
}
.caret {
	width: 14px;
	color: #abb3bd;
}
.count {
	color: #7d848c;
	font-size: 12px;
}
.row:hover {
	background-color: #32373d;
}
.row.target {
	box-shadow: inset 0 0 0 1px #65b5ed;
}
.row.selected {
	background-color: #1e2125;
	color: #65b5ed;
}
.row.hidden .name {
	color: #abb3bd;
}
.name {
	display: block;
	flex: 1;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}
@include component-marker;
.opens {
	display: flex;
	margin-left: 6px;
	color: #abb3bd;
}
.center {
	position: relative;
	display: flex;
	flex: 1;
	min-width: 0;
}
.problem {
	position: absolute;
	left: 8px;
	bottom: 8px;
	padding: 4px 8px;
	background-color: #292d32;
	border: 1px solid #15181b;
	color: #abb3bd;
}
.empty {
	position: absolute;
	left: 0;
	right: 0;
	top: 45%;
	color: #abb3bd;
	text-align: center;
	pointer-events: none;
}
.dragged {
	position: fixed;
	z-index: 100;
	padding: 2px 8px;
	background-color: #1e2125;
	border: 1px solid #65b5ed;
	border-radius: 3px;
	pointer-events: none;
}
.message,
.muted {
	padding: 8px;
	color: #abb3bd;
}
</style>
