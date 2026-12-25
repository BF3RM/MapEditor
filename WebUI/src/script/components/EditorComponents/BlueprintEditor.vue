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
				<span class="crumb current" :title="current.ebx ? partitionHint(current.ebx) : current.asset">
					{{ current.components[0].name }}
				</span>
			</template>
			<span class="grow"></span>
			<span v-if="current" class="muted owner" :title="ownerHint()">
				{{ editable ? ownerLabel : 'Read-only: ' + readOnlyReason }}
			</span>
			<template v-if="canAddMembers">
				<SelectMenu
					v-if="memberTypes.length"
					class="add-component"
					value=""
					:placeholder="addLabel"
					:options="memberTypes.map((value) => ({ value, label: friendlyType(value) }))"
					@input="createMember"
				/>
				<template v-if="selectedMemberId">
					<span
						v-if="canDuplicate"
						class="action"
						:title="
							isAsset
								? 'Copy the component and its values without connections'
								: 'Copy simple values without references or connections'
						"
						@click="duplicateComponent([selectedMemberId])"
					>
						Duplicate
					</span>
					<span class="action" @click="removeComponents([selectedMemberId])">Remove</span>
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
					title="Lay out the graph again. Objects without a wire go back to the list"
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
								:class="{
									selected: selectedIds.includes(component.id),
									hidden: !isDrawn
								}"
								:style="{ paddingLeft: 8 + depth * 12 + 'px' }"
								:title="rowHint(component)"
								@mousedown="dragRow($event, component)"
								@click="pickRow(component.id)"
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
					:key="current.id"
					:nodes="graph.nodes"
					:edges="graph.edges"
					:selection="current.selection"
					:view="views.get(current.id) || null"
					:editable="editable"
					:movable="true"
					:actions="graphActions"
					:node-actions="nodeActions"
					:edit-problem="editProblem"
					:can-connect="canConnect"
					:comment-scope="current.id"
					:open-zoom="0.6"
					@select="onNodeSelection"
					@wire-selection="onWireSelection"
					@view="views.set(current.id, $event)"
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
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import {
	readMembers,
	allowedMemberTypes,
	addMember,
	removeMembers,
	duplicateMember,
	BlueprintMembers
} from '@/script/modules/BlueprintMembers';
import { GameObject } from '@/script/types/GameObject';
import { signals } from '@/script/modules/Signals';
import { trackDrag } from '@/script/modules/Drag';
import { inputPins, keyName } from '@/script/modules/Graph';
import type { GraphAction, GraphEdit, GraphView, PinRef } from '@/script/modules/Graph';
import { isStock, newElementKey } from '@/script/modules/StructuralOverrides';
import type { IEbxRecordDraft } from '@/script/modules/StructuralOverrides';
import {
	BlueprintComponent,
	BlueprintLayout,
	ComponentPins,
	componentOf,
	components,
	connectionError,
	drawnComponents,
	fileNameOfPartition,
	friendlyType,
	groupOf,
	idOf,
	instanceOverrides,
	interfacePins,
	isSelfLink,
	liveConnections,
	loadLayout,
	parsePin,
	partitionPath,
	pinChoices,
	pinIdOf,
	saveLayout,
	toGraph,
	undrawnPins
} from '@/script/modules/BlueprintGraph';
import {
	BlueprintConnection,
	BlueprintEbx,
	ConnectionEndRef,
	ConnectionKind,
	addConnection,
	connectionKey,
	ownedInstances,
	readBlueprint,
	readPartition,
	removeConnections,
	rewireConnection,
	setInstanceField
} from '@/script/modules/BlueprintConnections';
import {
	addAssetMember,
	assetComponents,
	assetConnections,
	assetNameOf,
	connectAssetMembers,
	disconnectAssetMembers,
	duplicateAssetMember,
	memberOf,
	recipeOf,
	removeAssetMembers,
	rewireAssetConnection,
	rootIdOf,
	setAssetField
} from '@/script/modules/BlueprintAssets';
import {
	SchematicPlace,
	focusConnections,
	holderOf,
	isLevelPart,
	levelPlaceOf,
	loadPartition,
	placesAbove,
	readLevelGraph
} from '@/script/modules/LevelGraph';
import {
	LevelConnection,
	LevelOwnerState,
	addLevelConnection,
	addLevelObject,
	copyLevelObjects,
	levelConnections,
	levelObject,
	ownerKey,
	removeLevelConnection,
	removeLevelObjects,
	replaceLevelConnection,
	setLevelObjectField,
	wireOf
} from '@/script/modules/LevelConnections';
import {
	fieldText,
	levelFieldProblem,
	levelFields,
	levelOverrides,
	objectOverrides,
	setLevelField,
	unfitLevelFields
} from '@/script/modules/LevelFields';
import { gameplay } from '@/script/modules/Gameplay';
import { matcher } from '@/script/modules/Utils';
import type { IAssetRecipe } from '@/script/modules/Signals';
import type { Blueprint } from '@/script/types/Blueprint';

// A schematic above the shown one: around the placed object, or the entry it was opened from.
interface Crumb {
	name: string;
	place?: SchematicPlace;
	entry?: Entry;
}

interface Entry {
	// Layout key: the partition guid, or the root id of an editor-authored asset.
	id: string;
	// Null for an asset, which has no partition. Its recipe is the source.
	ebx: BlueprintEbx | null;
	asset: string;
	// The placed object this schematic belongs to. Null for the level and for a blueprint opened without a placement.
	object: GameObject | null;
	// The components of a placed object with its edits. Null for a level part and for an asset.
	members: BlueprintMembers | null;
	path: Crumb[];
	components: BlueprintComponent[];
	selection: string[];
	// The selected component when nothing else would draw it.
	unwiredId: string;
	layout: BlueprintLayout;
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

// EventConnectionTargetType of a new event wire. Details changes it.
const clientAndServer = 1;

@Component({ components: { GraphEditor, Search, SelectMenu } })
export default class BlueprintEditor extends Vue {
	@Prop({ required: true }) target!: GameObject;

	stack: Entry[] = [];
	// Schematics that Back left, the next one last.
	undone: Entry[] = [];
	// Closed groups by name and closed components by id. Other holds data that is rarely wired.
	collapsed: Record<string, boolean> = { Other: true };
	groupOf = groupOf;
	friendlyType = friendlyType;
	// Pins of the referenced blueprints, by partition guid.
	interfaces: Record<string, ComponentPins> = {};
	allowedTypes = allowedMemberTypes();
	assetTypes = window.editor.config.assetMemberAllowed.slice();
	message = '';
	problem = '';
	// Refused field edits. Details draws its rows again, so no box keeps the refused text.
	refusals = 0;
	query = '';
	// The list row being dragged to the graph, at the pointer.
	dragged: { name: string; x: number; y: number } | null = null;
	// Graph wire selection, the latest last. Node and wire selection exclude each other.
	wireKeys: string[] = [];
	// Pan and zoom per graph. Vue does not observe Map entries, so a pan does not re-render the panel.
	views = new Map<string, GraphView>();
	// Counts opened schematics and level re-reads. One that is no longer the latest is dropped.
	opening = 0;
	levelLoad = 0;
	placedObjectsTimer = 0;
	connections: { disconnect(): void }[] = [];

	mounted() {
		this.connections = [
			signals.setEBXField.connect(() => this.reload()),
			signals.clickedInOutliner.connect((object) => this.showObject(object)),
			// A respawn under the same guid keeps the GameObject and replaces its overrides, so the target does not change.
			signals.spawnedGameObject.connect((result) => {
				const { guid } = result.gameObjectTransferData;
				if (this.stack.some((entry) => entry.object && entry.object.guid.equals(guid))) this.reload();
				this.onPlacedObjects();
			}),
			signals.deletedGameObject.connect(() => this.onPlacedObjects()),
			signals.objectChanged.connect((_object, field) => {
				if (field === 'name') this.onPlacedObjects();
			}),
			signals.setEditorConfig.connect(() => {
				this.allowedTypes = allowedMemberTypes();
				this.assetTypes = window.editor.config.assetMemberAllowed.slice();
			}),
			signals.assetResult.connect((result) => {
				if (!this.isAsset) return;
				if (!result.ok) this.problem = String(result.result);
				else if (result.result?.note) this.problem = result.result.note;
			}),
			signals.commandRefused.connect((refusal) => {
				const object = this.current && this.current.object;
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
		if (this.assetName && this.stack.length && this.stack[0].asset === this.assetName) {
			this.stack[0].object = this.target;
			return;
		}

		this.opening++;
		this.stack = [];
		this.undone = [];
		this.wireKeys = [];
		this.message = '';
		this.problem = '';
		if (!this.target) {
			this.message = 'Select an object to open its blueprint';
			return;
		}

		// An editor-authored asset opens from its recipe, now or when the library arrives (onRecipe).
		if (this.assetName) {
			if (this.recipe) this.pushAsset(this.recipe);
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
			else if (!this.current || this.current.object !== target) await this.pushObject(target);
		} catch (e: any) {
			if (target !== this.target) return;
			const error = 'Could not load the blueprint: ' + errorText(e);
			if (this.stack.length) this.problem = error;
			else this.message = error;
		}
	}

	// The name of the shown schematic, for the tab.
	get title(): string {
		return this.current ? this.current.components[0].name : '';
	}

	// Re-read the placed blueprints after an edit or undo. Layout and selection stay.
	async reload() {
		await Promise.all(this.stack.filter((entry) => entry.members).map((entry) => this.reloadEntry(entry)));
	}

	async reloadEntry(entry: Entry) {
		const object = entry.object!;
		try {
			const [ebx, members] = await Promise.all([readBlueprint(object), readMembers(object)]);
			if (!this.stack.includes(entry)) return;
			entry.members = members;
			entry.ebx = ebx;
			this.setComponents(entry, this.placedComponents(ebx, members, object));
		} catch (e: any) {
			this.problem = 'Could not reload the blueprint: ' + errorText(e);
		}
	}

	// The selection keeps the components that are still there.
	setComponents(entry: Entry, list: BlueprintComponent[]) {
		entry.components = list;
		entry.selection = entry.selection.filter((id) => list.some((node) => node.id === componentOf(id)));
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
			if (!entry.ebx) continue;

			const { level } = entry.ebx;
			if (level) level.ownerName = fileNameOfPartition(level.owner.partitionGuid) || level.ownerName;
			entry.components = entry.members
				? this.placedComponents(entry.ebx, entry.members, entry.object!)
				: components(entry.ebx);
		}
	}

	get assetName(): string {
		return this.target ? assetNameOf(this.target) : '';
	}

	get recipe(): IAssetRecipe | null {
		return this.assetName ? recipeOf(this.assetName) : null;
	}

	// A variant's members also change with its base.
	get assetList(): BlueprintComponent[] | null {
		return this.recipe ? assetComponents(this.recipe) : null;
	}

	// Every published version replaces the recipe. Layout and selection stay.
	@Watch('assetList')
	onAssetList(list: BlueprintComponent[] | null) {
		const root = this.stack[0];
		if (!this.assetName) {
			return;
		}
		if (!root) {
			if (list) this.pushAsset(this.recipe!);
			return;
		}
		// The target can change in the same tick. onTarget rebuilds the stack for it.
		if (root.asset !== this.assetName) {
			return;
		}
		if (!list) {
			this.stack = [];
			this.message = 'The prefab ' + this.assetName + ' was deleted';
			return;
		}

		this.setComponents(root, list);
	}

	get current(): Entry | null {
		return this.stack.length ? this.stack[this.stack.length - 1] : null;
	}

	get isAsset(): boolean {
		return !!this.current && !!this.current.asset;
	}

	// The level wires around the target. Edits go to the level owner through the level connection store.
	get isLevel(): boolean {
		return !!this.current && !!this.current.ebx && !!this.current.ebx.level;
	}

	// The blueprint of a placed object, which the placement edits change.
	get isPlacement(): boolean {
		return !!this.current && !!this.current.members;
	}

	get isRoot(): boolean {
		return !!this.current && this.selectedComponent === this.current.components[0];
	}

	get levelState(): LevelOwnerState | null {
		const level = this.isLevel && this.current!.ebx!.level;
		return level ? levelConnections.owners[ownerKey(level.owner)] || null : null;
	}

	get connectionList(): BlueprintConnection[] {
		const entry = this.current;
		if (!entry) {
			return [];
		}
		if (entry.asset) {
			return this.recipe ? assetConnections(this.recipe) : [];
		}
		if (entry.ebx!.level) {
			return focusConnections(entry.ebx!).filter((connection) => !connection.removed);
		}
		return liveConnections(entry.ebx!);
	}

	get selectedWires(): BlueprintConnection[] {
		return this.wireKeys
			.map((key) => this.connectionList.find((connection) => connection.key === key))
			.filter((connection): connection is BlueprintConnection => !!connection);
	}

	get drawn(): BlueprintComponent[] {
		const entry = this.current;
		return entry ? drawnComponents(entry.components, this.connectionList, entry.layout, entry.unwiredId) : [];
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
		if (!this.current || !this.current.ebx) return owners;

		const parents = this.current.components.slice(1).filter((component) => !component.isInterface);
		const byId = new Map(parents.map((component) => [component.id, component] as [string, BlueprintComponent]));
		ownedInstances(this.current.ebx).forEach(({ owner }, id) => {
			const component = byId.get(owner);
			if (component) owners[id] = component;
		});
		return owners;
	}

	// Components by type, each with the ones it owns below it. A search lists its matches only.
	get treeGroups(): TreeGroup[] {
		const matches = matcher(this.query);
		const isSearch = !!this.query.trim();
		const list = this.current ? this.current.components.filter((component) => !component.outside) : [];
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

	get graph() {
		const entry = this.current;
		if (!entry) {
			return { nodes: [], edges: [] };
		}

		// Nodes show the effective values.
		return toGraph(
			entry.components,
			this.drawn,
			this.connectionList,
			entry.layout,
			this.interfaces,
			this.overridesOf
		);
	}

	get selectedComponent(): BlueprintComponent | null {
		const entry = this.current;
		if (!entry || !entry.selection.length) {
			return null;
		}
		return this.componentById(componentOf(entry.selection[entry.selection.length - 1])) || null;
	}

	// Overrides apply to the placed object's own blueprint only. Nested ones show the base.
	// Vue cannot observe changes to the game object’s overrides.
	overrideRecords(object: GameObject) {
		return [...Object.values(object.blueprintOverrides || {}), ...Object.values(object.overrides || {})];
	}

	placedComponents(ebx: BlueprintEbx, members: BlueprintMembers, object: GameObject) {
		const list = components(ebx, members.members);
		const records = this.overrideRecords(object);
		for (const component of list) {
			if (component.typeName !== 'HealthStateData') continue;
			const health = instanceOverrides(ebx, records, component.id).health;
			if (health !== undefined) component.name = 'Health ' + health;
		}
		return list;
	}

	get selectedOverrides() {
		const component = this.selectedComponent;
		if (!component || (this.isPlacement && !this.editable)) {
			return {};
		}
		return this.overridesOf(component.id);
	}

	// The edited values of a component in the shown graph.
	overridesOf(id: string) {
		const { ebx, object } = this.current!;
		if (this.isPlacement) return instanceOverrides(ebx!, this.overrideRecords(object!), id);

		const authored = this.isAsset ? this.recipe && memberOf(this.recipe, id) : this.addedObject(id);
		if (authored) return objectOverrides(authored.fields);
		return this.isLevel ? levelOverrides(id) : {};
	}

	// An object that the author added to the shown level.
	addedObject(id: string) {
		return this.isLevel ? levelObject(this.current!.ebx!.level!.owner, id) : undefined;
	}

	get addLabel(): string {
		return this.isLevel ? 'Add object' : 'Add component';
	}

	// An asset member can be any type the server builds for assets. A placement adds runtime components only.
	get memberTypes(): string[] {
		if (this.isLevel) return Object.keys(levelConnections.objectTypes);
		return this.isAsset ? this.assetTypes : this.allowedTypes;
	}

	get canAddMembers(): boolean {
		if (!this.editable) return false;
		// A layer has no wires of its own, so new objects go into the level or subworld that holds them.
		if (this.isLevel) return this.current!.id === idOf(this.current!.ebx!.level!.owner.partitionGuid);
		return this.isAsset || (this.isPlacement && this.current!.members!.supported);
	}

	get selectedAssetMember() {
		const component = this.selectedComponent;
		return this.isAsset && this.recipe && component ? memberOf(this.recipe, component.id) : null;
	}

	get selectedMemberId(): string {
		if (this.isAsset) {
			return this.selectedAssetMember ? this.selectedAssetMember.key : '';
		}
		if (this.isLevel) {
			const id = this.selectedComponent ? this.selectedComponent.id : '';
			return this.addedObject(id) ? id : '';
		}
		return this.selectedMember ? this.selectedMember.instanceGuid : '';
	}

	get canDuplicate(): boolean {
		return this.isAsset || (!!this.selectedMember && this.allowedTypes.includes(this.selectedMember.typeName));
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
		const blueprint = this.current!.ebx && this.current!.ebx.blueprint;
		const declared =
			component.isInterface && blueprint
				? interfacePins(blueprint, (guid) => this.current!.ebx!.partition.getInstance(guid))
				: this.interfaces[component.nested || ''];
		const all = pinChoices(component, this.current!.components, this.connectionList, declared || null);
		return all.filter((choice) => choice.kind === kind);
	}

	// Placement edits change the placed object's own blueprint. Level edits change the level owner's wires.
	get editable() {
		return !!this.current && !this.readOnlyReason;
	}

	get fieldsEditable() {
		return this.editable && !this.fieldProblem;
	}

	// Why the selected object of a level graph keeps its values, or ''.
	get fieldProblem(): string {
		return this.isLevel && this.selectedComponent ? levelFieldProblem(this.selectedComponent, this.isRoot) : '';
	}

	get readOnlyReason() {
		const entry = this.current;
		if (!entry) return '';
		if (entry.ebx && entry.ebx.level) {
			return levelConnections.testing ? 'Test Build running, showing the built level' : '';
		}
		if (!entry.object) return 'Nested blueprint';
		// A variant records overrides by position, so its undo cannot address them by key.
		if (this.isAsset) return this.recipe?.base ? 'Variant: edit its overrides in the panel Prefab' : '';
		const blueprint = entry.ebx && entry.ebx.blueprint;
		return blueprint &&
			(blueprint.typeName === 'VehicleBlueprint' || blueprint.fields.needNetworkId?.value === true)
			? 'Networked blueprint'
			: '';
	}

	// What an edit in this graph changes.
	get ownerLabel(): string {
		const entry = this.current;
		if (!entry) return '';
		if (entry.asset) return 'Prefab ' + entry.asset;
		if (entry.ebx!.level) {
			const state = this.levelState;
			let where = 'run in Test Build and in the built mod';
			if (state && state.local) where = 'not saved, browser only';
			else if (state && state.pending.length) where = 'saving';
			return 'Wires of ' + entry.ebx!.level.ownerName + ' / ' + where;
		}
		return 'This placement only';
	}

	// A method, so the path is read again on each render.
	ownerHint(): string {
		const entry = this.current;
		if (!entry || !entry.ebx) return '';
		const owner = entry.ebx.blueprint;
		return this.partitionHint(entry.ebx) + ' / ' + owner.typeName + ' ' + idOf(owner.guid);
	}

	partitionHint(ebx: BlueprintEbx): string {
		const guid = idOf(ebx.partition.guid);
		return partitionPath(guid) || guid;
	}

	get notice(): string {
		if (this.problem || !this.isLevel) return this.problem || '';
		return (this.levelState && this.levelState.error) || gameplay.errors[levelFields] || unfitLevelFields();
	}

	get selectedMember() {
		return this.selectedComponent && this.member(this.selectedComponent.id);
	}

	member(id: string) {
		if (!this.isPlacement) return undefined;
		return this.current!.members!.members.find(
			(m) => !m.removed && m.instanceGuid.toLowerCase() === id.toLowerCase()
		);
	}

	componentName(instanceGuid: string): string {
		const id = instanceGuid.toLowerCase();
		const component = this.componentById(id);
		return component ? component.name : 'Unresolved ' + id.slice(0, 8);
	}

	pinLabel(connection: BlueprintConnection, end: 'source' | 'target'): string {
		return isSelfLink(connection.kind, connection[end].id) ? 'Self' : connection[end].name;
	}

	async duplicateComponent(nodes: string[]) {
		this.problem = this.editProblem('duplicate', nodes);
		if (this.problem) return;

		if (this.isLevel) {
			await this.duplicateLevelObjects([...new Set(nodes.map(componentOf))]);
			return;
		}
		const id = componentOf(nodes[0]);
		if (this.isAsset) {
			this.selectComponent(duplicateAssetMember(this.recipe!, memberOf(this.recipe!, id)!));
			return;
		}
		try {
			const skipped = await duplicateMember(this.current!.object!, this.member(id)!);
			if (skipped.length) this.problem = 'Left at defaults: ' + skipped.join(', ');
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	// Copies added and placed objects with the wires between them. The copy of a placed object is selected in the level.
	async duplicateLevelObjects(ids: string[]) {
		const entry = this.current!;
		const { editorCore } = window.editor;
		const placed = ids.filter((id) => !this.addedObject(id));
		const spawns = editorCore.CopyObjects(placed.map((id) => window.editor.getGameObjectByGuidStr(id)!));

		const copies: Record<string, string> = {};
		placed.forEach((id, i) => (copies[id] = spawns[i].gameObjectTransferData.guid.toString()));
		ids.filter((id) => !copies[id]).forEach((id) => (copies[id] = newElementKey()));

		for (const { id, x, y } of this.graph.nodes) {
			if (copies[id]) this.$set(entry.layout.positions, copies[id].toLowerCase(), { x: x + 40, y: y + 40 });
		}
		this.saveLayout(entry);

		const name = ids.length === 1 ? 'Copy object' : `Copy ${ids.length} objects`;
		const step = copyLevelObjects(entry.ebx!.level!.owner, name, copies);
		if (spawns.length) {
			window.editor.DeselectAll();
			editorCore.PasteObjects(spawns, name, [step]);
		} else {
			window.editor.execute(step);
		}

		try {
			await step.reply;
		} catch {
			return;
		}
		await this.loadLevel(entry);
		if (entry === this.current) this.select(Object.values(copies).map(idOf));
	}

	// Removes components in one history step. An object that only waits in the graph for a wire leaves the graph.
	async removeComponents(nodes: string[]) {
		this.problem = this.editProblem('delete', nodes);
		if (this.problem) return;

		const entry = this.current!;
		const ids = [...new Set(nodes.map(componentOf))];
		const waiting = ids.filter((id) => !this.isComponent(id));
		if (waiting.length) {
			for (const id of waiting) this.$delete(entry.layout.positions, id);
			this.saveLayout(entry);
			this.select([]);
		}

		const owned = ids.filter((id) => this.isComponent(id));
		if (!owned.length) return;
		if (this.isAsset) {
			removeAssetMembers(
				this.recipe!,
				owned.map((id) => memberOf(this.recipe!, id)!)
			);
			return;
		}
		if (this.isLevel) {
			removeLevelObjects(entry.ebx!.level!.owner, owned);
			return;
		}
		try {
			const members = owned.map((id) => this.member(id)!);
			const wires = this.connectionList.filter((c) =>
				[c.source, c.target].some((end) => owned.includes(end.instanceGuid.toLowerCase()))
			);
			await removeMembers(entry.object!, members, wires);
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	// A component that this graph can remove from the object.
	isComponent(id: string): boolean {
		if (this.isLevel) return !!this.addedObject(id);
		return this.isAsset ? !!this.recipe && !!memberOf(this.recipe, id) : !!this.member(id);
	}

	// An object of the shown level that the author added or placed.
	isAuthored(id: string): boolean {
		return this.current!.ebx!.authored!.some((component) => component.id === id && !component.outside);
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
		if (!this.editable) return this.readOnlyReason;

		const ids = [...new Set(nodes.map(componentOf))];
		if (kind === 'delete' && ids.every((id) => this.isComponent(id) || this.isWaiting(id))) return '';
		if (this.isLevel && kind === 'duplicate' && ids.every((id) => this.isAuthored(id))) return '';
		if (this.isLevel) {
			return kind === 'delete'
				? 'Only objects that you added in this graph can be removed here'
				: 'Only objects that you added or placed can be copied';
		}
		if (kind === 'delete') return 'Only the components of this object can be removed';

		if (ids.length > 1) return 'Select a single component';
		if (!this.isComponent(ids[0])) return 'Select a direct component of this object';
		const member = this.member(ids[0]);
		return member && !this.allowedTypes.includes(member.typeName)
			? 'The server cannot create this component type'
			: '';
	}

	async createMember(type: string, position?: { x: number; y: number }) {
		const entry = this.current;
		if (!entry || !this.canAddMembers || !this.memberTypes.includes(type)) return;
		this.problem = '';
		this.keepPositions();
		try {
			let id: string;
			if (this.isAsset) {
				id = addAssetMember(this.recipe!, { typeName: type });
			} else if (this.isLevel) {
				id = await addLevelObject(entry.ebx!.level!.owner, type);
				await this.loadLevel(entry);
			} else {
				id = await addMember(entry.object!, type);
			}
			if (entry !== this.current) return;
			if (!position) {
				this.selectComponent(id);
				return;
			}
			this.$set(entry.layout.positions, id, { x: position.x, y: position.y });
			this.select([id]);
		} catch (e) {
			this.problem = errorText(e);
		}
	}

	addChild(blueprint: Blueprint) {
		if (!this.editable || !this.recipe) {
			return;
		}

		const id = addAssetMember(this.recipe, {
			typeName: 'ReferenceObjectData',
			blueprint: {
				instanceGuid: blueprint.instanceGuid.toString(),
				partitionGuid: blueprint.partitionGuid.toString(),
				name: blueprint.name
			},
			variation: blueprint.getDefaultVariation()
		});
		this.selectComponent(id);
	}

	push(ebx: BlueprintEbx, list: BlueprintComponent[], object: GameObject | null, members: BlueprintMembers | null) {
		const id = idOf(ebx.partition.guid);
		this.wireKeys = [];
		this.message = '';
		this.problem = '';
		const entry: Entry = {
			id,
			ebx,
			asset: '',
			object,
			members,
			path: [],
			components: list,
			selection: [],
			unwiredId: '',
			layout: loadLayout(id)
		};
		this.undone = [];
		this.stack.push(entry);
		if (object) this.loadPath(entry, object);
	}

	async loadPath(entry: Entry, object: GameObject) {
		const places = await placesAbove(object);
		entry.path = places.map((place) => ({ name: place.name, place }));
	}

	// Loads the pins of the referenced blueprints before a schematic is shown, so its nodes do not change size after.
	async prepare(ebx: BlueprintEbx, list: BlueprintComponent[]) {
		await this.loadInterfaces(drawnComponents(list, liveConnections(ebx), loadLayout(idOf(ebx.partition.guid))));
	}

	// Opens a level, a subworld or a layer, with one of its objects selected.
	async pushLevel(partitionGuid: string, ownerGuid: string, object: GameObject | null, selectedId = '') {
		const opening = ++this.opening;
		const ebx = await readLevelGraph(partitionGuid, ownerGuid);
		const list = components(ebx);
		await this.prepare(ebx, list);
		if (opening !== this.opening) return;

		this.push(ebx, list, object, null);
		this.selectComponent(selectedId);
	}

	// Opens the blueprint of a placed object, with one of its components selected.
	async pushObject(object: GameObject, selectedId = '') {
		// An asset instance shows its recipe, which needs a document of its own.
		if (assetNameOf(object)) {
			signals.openDocument.emit('blueprint', object);
			return;
		}

		const opening = ++this.opening;
		const [ebx, members] = await Promise.all([readBlueprint(object), readMembers(object)]);
		const list = this.placedComponents(ebx, members, object);
		await this.prepare(ebx, list);
		if (opening !== this.opening) return;

		this.push(ebx, list, object, members);
		this.selectComponent(selectedId);
	}

	async showPlace(place: SchematicPlace) {
		const entry = this.current;
		if (entry && entry.id === place.partitionGuid && entry.object === place.object) {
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

	pushAsset(recipe: IAssetRecipe) {
		const list = assetComponents(recipe);
		const id = rootIdOf(recipe.name);
		this.message = '';
		this.wireKeys = [];
		this.stack.push({
			id,
			ebx: null,
			asset: recipe.name,
			object: this.target,
			members: null,
			path: [],
			components: list,
			selection: [list[0].id],
			unwiredId: '',
			layout: loadLayout(id)
		});
	}

	async openCrumb(crumb: Crumb) {
		if (crumb.entry) {
			this.undone = [];
			this.stack = this.stack.slice(0, this.stack.indexOf(crumb.entry) + 1);
			this.wireKeys = [];
			this.problem = '';
			return;
		}

		try {
			await this.showPlace(crumb.place!);
		} catch (e: any) {
			this.problem = errorText(e);
		}
	}

	// Edits from other editors and restored projects can wire objects the level graph has not loaded.
	@Watch('connectionList')
	onConnectionList(list: BlueprintConnection[]) {
		const entry = this.current;
		if (!entry || !entry.ebx || !entry.ebx.level) {
			return;
		}

		const ids = new Set(entry.components.map((component) => component.id));
		if (list.some((c) => !ids.has(idOf(c.source.instanceGuid)) || !ids.has(idOf(c.target.instanceGuid)))) {
			this.loadLevel(entry);
		}
	}

	// Added and removed by this editor, another one, undo or redo.
	get addedIds(): string {
		return this.levelState ? this.levelState.objects.map((object) => object.guid).join() : '';
	}

	@Watch('addedIds')
	onAddedIds() {
		if (this.isLevel) this.loadLevel(this.current!);
	}

	// A project load places many objects one after the other.
	onPlacedObjects() {
		if (!this.isLevel) return;
		window.clearTimeout(this.placedObjectsTimer);
		this.placedObjectsTimer = window.setTimeout(() => {
			if (this.isLevel) this.loadLevel(this.current!);
		}, 100);
	}

	// Re-reads a level graph in place, so navigation, layout and view stay. Only the latest read applies.
	async loadLevel(entry: Entry) {
		const load = ++this.levelLoad;
		try {
			const ebx = await readLevelGraph(entry.id, idOf(entry.ebx!.level!.owner.partitionGuid));
			if (load !== this.levelLoad || !this.stack.includes(entry)) return;
			entry.ebx = ebx;
			this.setComponents(entry, components(ebx));
		} catch (e: any) {
			if (load === this.levelLoad && this.stack.includes(entry)) {
				this.problem = 'Could not read the level wiring: ' + errorText(e);
			}
		}
	}

	saveLayout(entry: Entry) {
		saveLayout(entry.id, entry.layout);
	}

	canOpen(component: BlueprintComponent): boolean {
		if (component.outside) return this.isLevel;
		return !!component.nested || component.typeName === 'SubWorldReferenceObjectData';
	}

	rowHint(component: BlueprintComponent): string {
		return component.typeName + (this.canOpen(component) ? ' (double click to open)' : '');
	}

	// The object in the level that a component of the shown schematic places.
	placedObject(component: BlueprintComponent): GameObject | null {
		if (component.outside) return null;

		const authored = window.editor.getGameObjectByGuidStr(component.id);
		if (authored) return authored;

		const entry = this.current!;
		let placed: any[] = [];
		if (entry.object) placed = entry.object.children;
		else if (this.isLevel) placed = window.editor.gameObjects.values();
		const children = placed.filter((child): child is GameObject => child instanceof GameObject);

		// The reference object tells repeated placements of the same blueprint apart.
		const own = children.filter(
			(child) =>
				child.originalRef &&
				idOf(child.originalRef.instanceGuid) === component.id &&
				(entry.object || idOf(holderOf(child)) === entry.id)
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

		const level = entry.ebx && entry.ebx.level;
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
				throw new Error('Could not load ' + component.name);
			}
			if (entry !== this.current) return;

			const typeName = partition.primaryInstance.typeName;
			if (isLevelPart(typeName)) {
				await this.pushLevel(partitionGuid!, typeName === 'WorldPartData' ? ownerGuid : partitionGuid!, placed);
				return;
			}

			const ebx = readPartition(partition);
			const list = components(ebx);
			await this.prepare(ebx, list);
			if (entry !== this.current) return;
			this.push(ebx, list, null, null);
			this.current!.path = [...entry.path, { name: entry.components[0].name, entry }];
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
		if (this.current!.members) this.reloadEntry(this.current!);
	}

	get currentId(): string {
		return this.current ? this.current.id : '';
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
		const list = this.current ? this.current.components : [];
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

	// Puts an unwired object into the graph where the list row is dropped.
	dragRow(e: MouseEvent, component: BlueprintComponent) {
		const entry = this.current;
		if (!entry || e.button !== 0 || component === entry.components[0] || this.drawnIds.has(component.id)) {
			return;
		}

		trackDrag(
			e,
			(dx, dy) => {
				if (!this.dragged && Math.hypot(dx, dy) < 4) return;
				this.dragged = { name: component.name, x: e.clientX + dx, y: e.clientY + dy };
			},
			() => {
				const drop = this.dragged;
				this.dragged = null;
				const area = (this.$refs.center as HTMLElement).getBoundingClientRect();
				if (!drop || entry !== this.current || drop.x < area.left || drop.x > area.right) return;
				if (drop.y < area.top || drop.y > area.bottom) return;

				this.$set(entry.layout.positions, component.id, this.graphEditor()!.pointAt(drop.x, drop.y));
				this.saveLayout(entry);
				this.select([component.id]);
			}
		);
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
		const waiting = Object.keys(entry.layout.positions).filter((id) => this.isWaiting(id));
		entry.layout.positions = Object.fromEntries(waiting.map((id) => [id, null]));
		this.saveLayout(entry);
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
		const drawn = drawnComponents(entry.components, this.connectionList, entry.layout);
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

	pickRow(id: string) {
		this.selectComponent(id);
		this.$emit('inspect');
	}

	// Arrow keys walk the tree rows, Enter opens a nested blueprint, F frames the selection, Delete removes it.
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
		const pins = entry.layout.pins[component.id] || [];
		const known = pins.some((p) => p.kind === pin.kind && p.direction === pin.direction && p.id === pin.id);
		if (!known) {
			this.$set(entry.layout.pins, component.id, [...pins, pin]);
			this.saveLayout(entry);
		}
	}

	graphActions(pin?: PinRef): GraphAction[] {
		if (pin) return this.connectActions(pin);

		const actions: GraphAction[] = this.canAddMembers
			? this.memberTypes.map((name) => ({
					key: 'add\n' + name,
					label: friendlyType(name),
					category: this.addLabel,
					keywords: name
			  }))
			: [];
		for (const component of this.undrawn) {
			actions.push({
				key: 'place\n' + component.id,
				label: component.name,
				category: groupOf(component),
				keywords: component.typeName + ' place'
			});
		}
		if (actions.length) return actions;

		let reason = this.readOnlyReason || 'No component types enabled by the server';
		if (this.isLevel && !this.canAddMembers)
			reason = 'Add objects in the graph of ' + this.current!.ebx!.level!.ownerName;
		else if (this.isPlacement && this.current!.members!.reason) reason = this.current!.members!.reason;
		return [{ key: 'component', label: 'Add component', category: 'Blueprint', disabled: reason }];
	}

	// Objects that wait in the list. The interface has no node of its own, only its pins.
	get undrawn(): BlueprintComponent[] {
		const { drawnIds } = this;
		return this.current!.components.slice(1)
			.filter(({ id, outside, isInterface }) => !outside && !isInterface && !drawnIds.has(id))
			.sort(byName);
	}

	// Every pin that a wire dragged from `pin` can end at, on the drawn nodes first.
	connectActions(pin: PinRef): GraphAction[] {
		const direction = pin.direction === 'out' ? 'in' : 'out';
		const actions: GraphAction[] = [];
		const add = (node: string, title: string, key: string, label: string, category: string) => {
			const end: PinRef = { node, pin: key, direction };
			if (direction === 'in' ? this.canConnect(pin, end) : this.canConnect(end, pin)) return;
			actions.push({
				key: ['connect', node, key].join('\n'),
				label: label ? title + ' / ' + label : title,
				category
			});
		};

		for (const node of this.graph.nodes) {
			for (const end of direction === 'out' ? node.outputs : inputPins(node)) {
				add(node.id, node.title, end.key, node.shape ? '' : end.label, 'Connect');
			}
		}
		for (const component of this.undrawn) {
			for (const end of undrawnPins(component, direction, this.interfaces)) {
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
			this.createMember(id, edit);
			return;
		}

		const entry = this.current!;
		if (!this.drawnIds.has(componentOf(id))) {
			this.$set(entry.layout.positions, id, { x: edit.x, y: edit.y });
			this.saveLayout(entry);
			this.select([id]);
		}
		if (action !== 'connect') return;

		const pin = edit.pin!;
		const target = { node: id, pin: end };
		const [output, input] = pin.direction === 'out' ? [pin, target] : [target, pin];
		this.connect(parsePin(output.pin).kind, this.end(output.node, output.pin), this.end(input.node, input.pin));
	}

	canConnect(output: PinRef, input: PinRef): string {
		if (!this.editable) {
			return this.readOnlyReason;
		}
		const root = this.current!.components[0].id;
		if ((this.isAsset || this.isLevel) && [output.node, input.node].some((node) => componentOf(node) === root)) {
			return 'Connect the components of this object';
		}
		const error = connectionError(output, input);
		if (error) return error;

		// A placement remove names a connection by its ends, so a second identical one could not be told apart.
		// Level edits address the array slot, and the arrays can hold identical wires.
		const key = connectionKey({
			source: this.end(output.node, output.pin),
			target: this.end(input.node, input.pin)
		});
		const kind = parsePin(output.pin).kind;
		if (!this.isLevel && this.connectionList.some((c) => c.kind === kind && connectionKey(c) === key)) {
			return 'These pins are already connected';
		}
		return '';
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
			for (const position of edit.positions) {
				this.$set(entry.layout.positions, position.id, { x: position.x, y: position.y });
			}
			this.saveLayout(entry);
			return;
		}
		if (!this.editable) {
			this.problem = this.readOnlyReason;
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
		} else {
			this.problem = 'Copy and paste are not supported in blueprints yet';
		}
	}

	// Before an edit: the automatic layout would move the other nodes, and a node without a wire would leave the graph.
	keepPositions() {
		const entry = this.current!;
		const positions = { ...entry.layout.positions };
		for (const { id, x, y } of this.graph.nodes) positions[id] = { x, y };
		entry.layout.positions = positions;
		this.saveLayout(entry);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		this.keepPositions();
		const targetType = kind === 'event' ? clientAndServer : undefined;
		if (this.isAsset) {
			connectAssetMembers(this.recipe!, kind, source, target);
		} else if (this.isLevel) {
			addLevelConnection(this.current!.ebx!.level!.owner, kind, { source, target, targetType });
		} else {
			addConnection(this.current!.object!, kind, source, target, targetType);
		}
	}

	removeWires(connections: BlueprintConnection[]) {
		if (!this.editable) {
			this.problem = this.readOnlyReason;
			return;
		}
		if (!connections.length) {
			return;
		}

		this.keepPositions();
		if (this.isAsset) {
			disconnectAssetMembers(this.recipe!, connections);
		} else if (this.isLevel) {
			// Removing an addition renumbers the later ones, so the last addition goes first.
			const owner = this.current!.ebx!.level!.owner;
			const ordered = (connections as LevelConnection[]).slice().sort((a, b) => a.editIndex - b.editIndex);
			for (const connection of ordered) {
				removeLevelConnection(owner, connection);
			}
		} else {
			removeConnections(this.current!.object!, connections);
		}
	}

	reconnect(edit: Extract<GraphEdit, { kind: 'reconnect' }>) {
		const old = this.byKeys([edit.edge])[0];
		if (!old) {
			return;
		}

		this.keepPositions();
		const source = this.end(edit.from, edit.output);
		const target = this.end(edit.to, edit.input);
		if (this.isAsset) {
			rewireAssetConnection(this.recipe!, old, source, target);
			return;
		}
		if (this.isLevel) {
			const targetType = old.targetType === null ? undefined : old.targetType;
			replaceLevelConnection(this.current!.ebx!.level!.owner, old as LevelConnection, {
				source,
				target,
				targetType
			});
			return;
		}

		const sameSource = source.instanceGuid === old.source.instanceGuid.toUpperCase() && source.id === old.source.id;
		const sameTarget = target.instanceGuid === old.target.instanceGuid.toUpperCase() && target.id === old.target.id;

		if (sameSource) {
			rewireConnection(this.current!.object!, old, 'target', target);
		} else if (sameTarget) {
			rewireConnection(this.current!.object!, old, 'source', source);
		} else {
			removeConnections(this.current!.object!, [old]);
			addConnection(
				this.current!.object!,
				old.kind,
				source,
				target,
				old.targetType === null ? undefined : old.targetType
			);
		}
	}

	// Changes where an event wire runs. The other fields of the wire stay.
	setRoute(connection: BlueprintConnection, targetType: number) {
		if (!this.editable) {
			this.problem = this.readOnlyReason;
			return;
		}
		if (connection.kind !== 'event' || connection.targetType === targetType) {
			return;
		}

		this.problem = '';
		if (this.isAsset) {
			this.problem = 'Prefabs do not store event routes';
		} else if (this.isLevel) {
			const wire = { ...wireOf(connection), targetType };
			replaceLevelConnection(this.current!.ebx!.level!.owner, connection as LevelConnection, wire);
		} else {
			rewireConnection(this.current!.object!, connection, 'target', connection.target, targetType);
		}
	}

	setField(draft: IEbxRecordDraft) {
		const component = this.selectedComponent;
		if (!component) {
			return;
		}
		if (!this.fieldsEditable) {
			this.problem = this.readOnlyReason || this.fieldProblem;
			return;
		}

		this.problem = '';
		if (this.isAsset) {
			const type = component.instance!.fields[String(draft.path[0])].type;
			const leaf = isStock(draft) ? null : { type, value: draft.value };
			setAssetField(this.recipe!, this.selectedAssetMember!, fieldText(draft.path), leaf);
			return;
		}
		if (this.addedObject(component.id)) {
			setLevelObjectField(this.current!.ebx!.level!.owner, component.id, fieldText(draft.path), draft.value);
			return;
		}

		const sent = this.isLevel
			? setLevelField(component, draft)
			: setInstanceField(this.current!.object!, component.id, draft);
		sent.catch((error) => {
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
.add-component {
	width: 160px;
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
