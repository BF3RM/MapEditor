<template>
	<EditorComponent id="explorer-component" class="tree-panel outliner" title="Outliner" :showHeader="false">
		<div class="header">
			<Search v-model="search" />
			<!-- Plain element, not <button>: Gameface paints a native white face on a button. -->
			<span
				class="outliner-action"
				:class="{ inactive: selected.length === 0 }"
				title="Scroll to the selected object"
				@click="onFindSelected"
				>Find selected</span
			>
		</div>
		<div v-if="readyObjects.length" class="ready-tree">
			<div class="branch" @click="readyOpen = !readyOpen">
				<span class="fx-caret" :class="{ open: readyOpen }"></span>Ready-made ({{ readyObjects.length }})
			</div>
			<template v-if="readyOpen || search">
				<div
					v-for="item in readyRows"
					:data-id="item.id"
					:key="item.id"
					class="branch"
					:class="{
						chosen: ready.selected === item.id,
						muted: !inMode(item),
						child: !!item.parent,
						possible: ready.output && linkTarget(item)
					}"
					tabindex="0"
					@click="pickReady(item)"
					@keydown.enter.stop="pickReady(item)"
					@dblclick="focusReady(item)"
				>
					<img :src="readyIcon(item.type)" />
					<span>{{ item.name }}</span>
					<span v-if="hasProblem(item)" class="issue">!</span>
				</div>
			</template>
		</div>
		<infinite-tree-component
			class="scrollable datafont"
			ref="infiniteTreeComponent"
			:search="search"
			:autoOpen="true"
			:data="data"
			:selectable="true"
			:row-height="25"
			:should-select-node="shouldSelectNode"
			@node-activate="onHierarchyActivate"
			@node-toggle-enable="onDelegatedToggleEnable"
		>
			<expandable-tree-slot
				slot-scope="{ node, tree }"
				:has-visibility-options="true"
				:node="node"
				:tree="tree"
				:search="search"
				:content="node.content"
				:nodeText="nodeText(node)"
				:selected="isTicked(node)"
				@node:toggle-enable="onNodeToggleEnable"
				@node:toggle-raycast-enable="onNodeToggleRaycastEnable"
				@node:toggle-select="onToggleSelect"
				@node:hover="onNodeHover"
				@node:hover-end="onNodeHoverEnd"
				@node:click="onNodeClick"
			/>
		</infinite-tree-component>
		<div class="outliner-footer" v-if="selected.length > 0">{{ selected.length }} selected</div>
	</EditorComponent>
	<!--<ListComponent class="datafont" title="Explorer data"
					:list="list"
					:keyField="'instanceGuid'"
					:headers="['Name', 'Type']"
					:click="SpawnBlueprint">
			<template slot-scope="{ item, data }">
				<div class="slot-scope">
					<Highlighter class="td" :text="cleanPath(item.name)" :search="search"/><div class="td">{{item.typeName}}</div>
				</div>
			</template>
		</ListComponent>-->
</template>

<script lang="ts">
import { Component, Ref } from 'vue-property-decorator';
import EditorComponent from '@/script/components/EditorComponents/EditorComponent.vue';
import InfiniteTreeComponent from '@/script/components/InfiniteTreeComponent.vue';
import { signals } from '@/script/modules/Signals';
import { Blueprint } from '@/script/types/Blueprint';
import Highlighter from '../widgets/Highlighter.vue';
import ListComponent from '@/script/components/EditorComponents/ListComponent.vue';
import InfiniteTree, { Node, INode } from 'infinite-tree';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { GameObject } from '@/script/types/GameObject';
import { Guid } from '@/script/types/Guid';
import Search from '@/script/components/widgets/Search.vue';
import ExpandableTreeSlot from '@/script/components/EditorComponents/ExpandableTreeSlot.vue';
import { GAMEOBJECT_ORIGIN, REALM } from '@/script/types/Enums';
import { Vector3 } from 'three';
import { definitions, readyIcon } from '@/script/modules/ReadyDefinitions';
import { inMode, linkTarget, pickReady, ready, ReadyObject } from '@/script/modules/ReadyObjects';
import { matcher } from '@/script/modules/Utils';

@Component({
	components: { InfiniteTreeComponent, ListComponent, Highlighter, Search, ExpandableTreeSlot, EditorComponent }
})
export default class HierarchyComponent extends EditorComponent {
	data: INode[] = [
		{
			type: 'folder',
			name: 'Original',
			id: 'vanilla_root',
			children: [],
			content: [
				{
					enabled: true,
					raycastEnabled: true,
					realm: REALM.CLIENT_AND_SERVER
				}
			]
		},
		{
			type: 'folder',
			name: 'Custom',
			id: 'custom_root',
			children: [],
			content: [
				{
					enabled: true,
					raycastEnabled: true,
					realm: REALM.CLIENT_AND_SERVER
				}
			]
		}
	];

	tree: InfiniteTree;
	list: Blueprint[] = [];
	selected: Node[] = [];

	search: string = '';

	queue = new Map<string, INode>();
	existingParents = new Map<string, INode[]>();

	@Ref('infiniteTreeComponent')
	infiniteTreeComponent: any;

	private connections: { disconnect(): void }[] = [];

	ready = ready;
	readyIcon = readyIcon;
	pickReady = pickReady;
	inMode = inMode;
	linkTarget = linkTarget;
	readyOpen = true;

	public mounted() {
		console.log('Mounted');
		// signals.enabledGameObject.connect(this.onEnabledBlueprint.bind(this));
		// signals.disabledGameObject.connect(this.onDisabledBlueprint.bind(this));
		this.connections = [
			signals.spawnedGameObject.connect(this.onSpawnedGameObject.bind(this)),
			signals.deletedGameObject.connect(this.onDeletedGameObject.bind(this)),
			signals.selectedGameObject.connect(this.onSelectedGameObject.bind(this)),
			signals.deselectedGameObject.connect(this.onDeselectedGameObject.bind(this)),
			signals.objectChanged.connect(this.onObjectChanged.bind(this))
		];

		if (this.infiniteTreeComponent !== undefined) {
			this.tree = this.infiniteTreeComponent.tree as InfiniteTree;
		}

		this.restoreScene();
	}

	beforeDestroy() {
		for (const connection of this.connections) {
			connection.disconnect();
		}
	}

	// The panel can be closed and opened again after the level has loaded, so rebuild the tree
	// and the selection from the objects the editor already tracks.
	private restoreScene() {
		const nodes = new Map<string, INode>();

		window.editor.gameObjects.forEach((_guid: Guid, gameObject: GameObject) => {
			if (gameObject.parentData.typeName === 'previewSpawn') return;

			const node = this.createNode(gameObject);
			nodes.set(node.id as string, node);
		});

		const roots = new Map<string, INode[]>([
			['vanilla_root', []],
			['custom_root', []]
		]);

		window.editor.gameObjects.forEach((_guid: Guid, gameObject: GameObject) => {
			const node = nodes.get(gameObject.guid.toString());
			if (!node) return;

			const parent = nodes.get(gameObject.parentData.guid.toString());
			if (parent) {
				this.addRow(parent.children!, node);
				return;
			}

			this.addRow(roots.get(node.content![0].rootId)!, node);
		});

		for (const [rootId, children] of roots) {
			if (children.length > 0) {
				this.infiniteTreeComponent.addChildNodes(children, this.tree.getNodeById(rootId));
			}
		}

		for (const gameObject of window.editor.selectionGroup.selectedGameObjects) {
			const node = this.tree.getNodeById(gameObject.guid.toString());
			if (node) {
				node.state.selected = true;
				this.selected.push(node);
			}
		}
	}

	private createNode(gameObject: GameObject): INode {
		return {
			id: gameObject.guid.toString(),
			name: gameObject.getCleanName(),
			type: gameObject.blueprintCtrRef.typeName,
			children: [],
			content: [
				{
					parentGuid: gameObject.parentData.guid,
					rootId: this.isOfLevel(gameObject) ? 'vanilla_root' : 'custom_root',
					madeInPlay: gameObject.isMadeInPlay && gameObject.parentData.guid.isEmpty(),
					enabled: gameObject.enabled,
					raycastEnabled: gameObject.raycastEnabled,
					realm: gameObject.realm
				}
			]
		};
	}

	/** An edited object of the level has the origin of a placed one, but keeps its reference in the level. */
	private isOfLevel({ origin, originalRef }: GameObject) {
		return (
			origin === GAMEOBJECT_ORIGIN.VANILLA ||
			origin === GAMEOBJECT_ORIGIN.NOHAVOK ||
			originalRef?.instanceGuid.isEmpty() === false
		);
	}

	// The folder that the Outliner makes for some objects, or null.
	private folderOf(node: INode) {
		if (node.content![0].madeInPlay) return { id: 'made_in_play', name: 'Made in play' };

		// The start positions of a new map: zone_1_spawn_1 to zone_1_spawn_8 for each zone.
		const zone = /^(zone_\d+)_spawn_\d+$/.exec(node.name)?.[1];
		return zone ? { id: zone + '_' + node.content![0].parentGuid, name: zone.replace('_', ' ') } : null;
	}

	/** Adds the row of an object to the rows of its parent, or to its folder there. */
	private addRow(rows: INode[], node: INode) {
		const folder = this.folderOf(node);
		if (!folder) {
			rows.push(node);
			return;
		}

		let folderRow = rows.find((row) => row.id === folder.id);
		if (!folderRow) {
			folderRow = { type: 'folder', ...folder, children: [] };
			rows.push(folderRow);
		}
		folderRow.children!.push(node);
	}

	nodeText(node: Node) {
		return node.children.length === 0 ? node.name : node.name + ' (' + node.children.length + ')';
	}

	onDeletedGameObject(commandActionResult: CommandActionResult) {
		const node = this.tree.getNodeById(commandActionResult.gameObjectTransferData.guid.toString());
		if (!node) return;

		const { parent } = node;
		this.infiniteTreeComponent.removeNode(node);
		if (parent.id === this.folderOf(node)?.id && parent.children.length === 0) {
			this.infiniteTreeComponent.removeNode(parent);
		}
	}

	onSpawnedGameObject(commandActionResult: CommandActionResult) {
		const gameObjectGuid = commandActionResult.gameObjectTransferData.guid;
		const gameObject = (window as any).editor.getGameObjectByGuid(gameObjectGuid);

		// Don't add preview object to hierarchy.
		if (gameObject.parentData.typeName === 'previewSpawn') return;

		// A re-instantiation (any EBX override) re-emits spawnedGameObject for an object that is
		// ALREADY in the tree, and this used to graft a second node on for the same guid. One edit
		// looks harmless; recolouring a map's lights added a few hundred duplicates to a 7000-node
		// tree, each one making every later getNodeById scan more, until the WebUI stopped
		// responding and eventually tore itself down mid-run.
		const existingNode = this.tree.getNodeById(gameObjectGuid.toString());
		if (existingNode !== null) {
			// Its children come before it in the same batch and wait in the queue.
			existingNode.name = gameObject.getCleanName();
		} else {
			const currentEntry = this.createNode(gameObject);
			this.queue.set(currentEntry.id, currentEntry);
		}

		if (!window.vext.executing) {
			for (const entry of this.queue.values()) {
				// Check if the parent is in the queue
				if (!entry.content || !entry.content[0]) {
					console.error('Found node without content field');
					continue;
				}
				const parentId = entry.content[0].parentGuid.toString();
				const folderId = this.folderOf(entry)?.id;
				if (folderId && this.tree.getNodeById(folderId) !== null) {
					this.existingParents.set(folderId, [...(this.existingParents.get(folderId) || []), entry]);
				} else if (this.queue.has(parentId)) {
					this.addRow(this.queue.get(parentId)!.children!, entry);
					// Check if the parent node is already spawned
				} else if (this.tree.getNodeById(parentId) !== null) {
					if (!this.existingParents.has(parentId)) {
						this.existingParents.set(parentId, []);
					}
					this.addRow(this.existingParents.get(parentId)!, entry);
				} else {
					// Entry does not have a parent.
					const { rootId } = entry.content[0];
					if (!this.existingParents.has(rootId)) {
						this.existingParents.set(rootId, []);
					}
					// console.log('Root');
					this.addRow(this.existingParents.get(rootId)!, entry);
				}
			}
			for (const parentNodeId of this.existingParents.keys()) {
				const parentNode = this.tree.getNodeById(parentNodeId);
				if (parentNode === null) {
					console.error('Missing parent node');
				} else {
					this.infiniteTreeComponent.addChildNodes(this.existingParents.get(parentNodeId), parentNode);
				}
				this.existingParents.delete(parentNodeId);
			}
			this.queue.clear();
		}
	}

	onSelectedGameObject(guid: Guid, isMultipleSelection?: boolean, scrollTo?: boolean) {
		if (guid.isEmpty()) {
			this.list = [];
			this.clearSelected();
			return;
		}
		const currentNode = this.tree.getNodeById(guid.toString());
		if (!currentNode) return;
		if (!isMultipleSelection) {
			this.clearSelected();
		}
		this.selected.push(currentNode);
		currentNode.state.selected = true;
		this.$set(currentNode.state, 'enabled', true);
		if (scrollTo) {
			this.infiniteTreeComponent.scrollTo(currentNode);
		}
	}

	private clearSelected() {
		this.selected.forEach((node) => {
			node.state.selected = false;
		});
		this.selected = [];
	}

	get readyObjects() {
		return ready.objects;
	}

	// What the search finds, or each object with those that belong to it below.
	get readyRows() {
		const objects = this.readyObjects;
		if (this.search) {
			const matches = matcher(this.search);
			return objects.filter(({ name, type }) => matches(name + ' ' + definitions[type].name));
		}

		const roots = objects.filter((item) => !objects.some(({ id }) => id === item.parent));
		return roots.flatMap((root) => [root, ...objects.filter(({ parent }) => parent === root.id)]);
	}

	hasProblem({ id }: ReadyObject) {
		return ready.problems.some((problem) => problem.id === id);
	}

	focusReady({ x, y, z, v }: ReadyObject) {
		window.editor.threeManager.frame(new Vector3(x, y, z), Number(v.radius) || 5);
	}

	onFindSelected() {
		if (this.selected.length === 0) return;
		this.infiniteTreeComponent.scrollTo(this.selected[this.selected.length - 1]);
	}

	private onDeselectedGameObject(guid: Guid) {
		const node = this.tree.getNodeById(guid.toString());
		if (node) {
			node.state.selected = false;
			this.selected = this.selected.filter((selectedNode) => selectedNode.id !== node.id);
		}
	}

	onNodeToggleEnable(node: Node) {
		if (!node.content || !node.content[0]) {
			return;
		}
		const guid = Guid.parse(node.id.toString());
		if (guid.isEmpty()) return;

		if (node.content[0].enabled) {
			window.editor.Disable(guid);
		} else {
			window.editor.Enable(guid);
		}
	}

	onNodeToggleRaycastEnable(node: Node) {
		if (!node.content || !node.content[0]) {
			return;
		}
		const guid = Guid.parse(node.id.toString());
		if (guid.isEmpty()) return;

		window.editor.ToggleRaycastEnabled(guid, !node.content[0].raycastEnabled);
	}

	// Multi-select checkbox next to the eye: add/remove this object from the current
	// selection (the box shows an X when selected).
	onToggleSelect(node: Node) {
		if (node.type === 'folder') {
			const isTicked = this.isTicked(node);
			const objects: Node[] = this.infiniteTreeComponent.foundNodes(node);
			// All leave the selection first, or an object that was selected before would be the pivot.
			objects.filter((object) => object.state.selected).forEach((object) => this.onToggleSelect(object));
			if (!isTicked) objects.forEach((object) => this.onToggleSelect(object));
			return;
		}
		const guid = Guid.parse(node.id.toString());
		if (guid.isEmpty()) return;
		if (node.state && node.state.selected) {
			window.editor.Deselect(guid);
		} else {
			window.editor.Select(guid, true);
		}
	}

	/** A folder has a tick when all its objects are selected, during a search all that the search found. */
	isTicked(node: Node): boolean {
		// The nodes are not reactive. This read lets the list draw its rows again when the selection changes.
		if (this.selected.length === 0) return false;
		if (node.type !== 'folder') return node.state.selected;

		const nodes = this.infiniteTreeComponent.foundNodes(node);
		return nodes.length > 0 && nodes.every((foundNode: Node) => foundNode.state.selected);
	}

	private lastHoverTime = 0;

	onNodeHover(nodeId: string) {
		// Throttle: onHighlight/onUnhighlight recurse through children/parents, so doing
		// it on every pixel of mouse movement over the huge list is wasteful.
		const now = Date.now();
		if (now - this.lastHoverTime < 60) return;
		this.lastHoverTime = now;
		const guid = Guid.parse(nodeId.toString());
		if (guid.isEmpty()) return;
		window.editor.editorCore.highlight(guid);
	}

	onNodeHoverEnd() {
		window.editor.editorCore.unhighlight();
	}

	// Gameface port: fired by the delegated listener on the tree scroll container (per-row
	// listeners silently fail on this streaming tree). Routes to the existing click logic.
	onHierarchyActivate(o: { node: Node; event: MouseEvent }) {
		if (o && o.node) {
			this.onNodeClick({ event: o.event, nodeId: o.node.id });
		}
	}

	// Gameface port: the eye button is driven by the same delegated listener (its per-row
	// @click doesn't fire in Cohtml). Routes to the existing enable/disable toggle.
	onDelegatedToggleEnable(o: { node: Node; event: MouseEvent }) {
		if (o && o.node) {
			this.onNodeToggleEnable(o.node);
		}
	}

	onNodeClick(o: any) {
		const guid = Guid.parse(o.nodeId.toString());

		const e = o.event;
		if (!e) return;

		// The row of a folder is no object. The next key must not act on objects that the author left.
		if (guid.isEmpty()) {
			if (e.button === 0 && !e.ctrlKey && !e.shiftKey) window.editor.DeselectAll();
			return;
		}

		if (e.button === 2) {
			if (e.type !== 'mousedown') return;
			if (!this.tree.getNodeById(o.nodeId).state.selected) window.editor.Select(guid, false);
			signals.objectMenuRequested.emit(e.clientX, e.clientY);
			return;
		}

		const id = String(o.nodeId);
		const now = Date.now();

		// Double-click (a click event with detail 2) = focus the camera on the object.
		if (e.type === 'click' && e.detail === 2) {
			window.editor.threeManager.focus();
			return;
		}

		// Gameface port: like the Project tree, selection is bound to BOTH mousedown and
		// click for robustness (Gameface intermittently drops one or the other). To avoid
		// a Ctrl multi-select toggling twice, the `click` only acts as a FALLBACK: if we
		// already selected this exact node moments ago (from its paired mousedown), skip.
		if (e.type === 'click' && this.lastSelectId === id && now - this.lastSelectTime < 500) {
			return;
		}
		this.lastSelectId = id;
		this.lastSelectTime = now;

		if (e.shiftKey) {
			const selectedNode = this.tree.getNodeById(o.nodeId);
			window.editor.SelectMultiple(this.getConsecutiveNodesGuids(selectedNode));
		} else {
			window.editor.Select(guid, e.ctrlKey);
			const object = window.editor.getGameObjectByGuid(guid);
			if (object && !e.ctrlKey) signals.clickedInOutliner.emit(object);
		}
	}

	private lastSelectId: string | null = null;
	private lastSelectTime = 0;

	private getConsecutiveNodesGuids(newSelectedNode: Node): Guid[] {
		const guids = [];

		// Search for the first selected node that share parent with the newly selected node
		let firstNodeId: string | null = null;
		for (let i = 0; i < this.selected.length; i++) {
			const node = this.selected[i];
			if (node.parent.id === newSelectedNode.parent.id) {
				firstNodeId = node.id;
				break;
			}
		}
		let found = false;

		if (firstNodeId) {
			for (let j = 0; j < newSelectedNode.parent.children.length - 1; j++) {
				const node = newSelectedNode.parent.children[j];

				if (node.id === firstNodeId) {
					found = true;
					continue;
				}

				if (node.id === newSelectedNode.id) {
					break;
				}

				const isFiltered = this.infiniteTreeComponent.isNodeFiltered(node);

				if (found && !isFiltered) {
					guids.push(this.getNodeGuid(node));
				}
			}
		}
		// Add selected node
		guids.push(this.getNodeGuid(newSelectedNode));
		return guids;
	}

	private getNodeGuid(node: Node) {
		return Guid.parse(node.id.toString());
	}

	shouldSelectNode() {
		// TODO: logic to check if selectable
	}

	SpawnBlueprint(blueprint: Blueprint) {
		if (!blueprint) {
			return;
		}
		window.editor.SpawnBlueprint(blueprint);
	}

	private onObjectChanged(gameObject: GameObject, field: string, value: any) {
		if (!gameObject) {
			return;
		}
		if (field !== 'enabled' && field !== 'raycastEnabled' && field !== 'realm' && field !== 'name') {
			return;
		}
		const node = this.tree.getNodeById(gameObject.guid.toString());
		if (!node || !node.content || !node.content[0]) {
			return;
		}
		if (field === 'name') {
			node.name = gameObject.getCleanName();
			this.infiniteTreeComponent.addChildNodes([], node.parent);
			if (node.state.selected) this.infiniteTreeComponent.scrollTo(node);
			return;
		}
		// Gameface port: the tree nodes are marked non-reactive (_isVue) for perf, so a
		// plain `node.content[0].enabled = value` never re-renders the row — the eye icon
		// (eye <-> eye-crossed) and the disabled strikethrough would stay stale even though
		// the object really did hide/show in the world. Swap in a FRESH content object so
		// the slot's `:content` prop identity changes, then force the tree to re-render (the
		// same path selection uses). The slot's `enabled` computed then re-reads the value.
		node.content = [{ ...node.content[0], [field]: value }];
		this.forceTreeRerender();
	}

	// Bump the (non-reactive) tree's render version so the visible rows re-evaluate their
	// slot props. Used whenever we mutate node.content out-of-band (visibility / realm).
	private forceTreeRerender() {
		if (this.tree && typeof (this.tree as any).emit === 'function') {
			(this.tree as any).emit('contentWillUpdate');
		}
	}
}
</script>
<style lang="scss" scoped>
.expand {
	display: inline;
}

.outliner {
	background: #292d32;
	color: #dfe4ea;
	font-size: 13px;
}

.header {
	align-items: center;
	padding: 7px 8px;
	border-bottom: 1px solid #15181b;
}

.outliner-action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 24px;
	margin-left: 6px;
	padding: 0 8px;
	background-color: #404751;
	border: 1px solid #15181b;
	border-radius: 3px;
	color: #dfe4ea;
	white-space: nowrap;
	cursor: pointer;

	&:hover {
		background-color: #505b68;
	}

	&.inactive {
		opacity: 0.48;
		cursor: default;
	}
}

.outliner-footer {
	flex: 0 0 auto;
	padding: 6px 10px;
	border-top: 1px solid #15181b;
	color: #abb3bd;
	font-size: 12px;
}

.ready-tree {
	flex: 0 1 auto;
	max-height: 40%;
	overflow-y: auto;
}
.ready-tree::-webkit-scrollbar {
	width: 8px;
}
.ready-tree::-webkit-scrollbar-thumb {
	background-color: #4a5058;
	border-radius: 4px;
}
.branch {
	display: flex;
	align-items: center;
	height: 25px;
	padding: 0 8px;
	cursor: pointer;
	white-space: nowrap;
}
.branch img {
	width: 18px;
	height: 18px;
	margin-right: 5px;
}
.branch:hover {
	background: #373c43;
}
.branch.muted {
	color: #939ca6;
}
.branch.muted img {
	opacity: 0.45;
}
.branch.possible {
	color: #65b5ed;
}
.branch.chosen {
	background: #304c64;
}
.branch.child {
	padding-left: 28px;
}
.issue {
	margin-left: auto;
	color: #ffce75;
}
</style>
