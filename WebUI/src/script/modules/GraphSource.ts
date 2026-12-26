import { GameObject } from '@/script/types/GameObject';
import type Partition from '@/script/types/ebx/Partition';
import { Guid } from '@/script/types/Guid';
import type { Blueprint } from '@/script/types/Blueprint';
import type { IAssetRecipe } from '@/script/modules/Signals';
import {
	addAssetMember,
	assetComponents,
	assetConnections,
	assetPartition,
	connectAssetMembers,
	disconnectAssetMembers,
	duplicateAssetMember,
	effectiveOf,
	memberOf,
	recipeOf,
	removeAssetMembers,
	rewireAssetConnection,
	rootIdOf,
	setAssetField
} from '@/script/modules/BlueprintAssets';
import {
	BlueprintConnection,
	BlueprintEbx,
	ConnectionEndRef,
	ConnectionKind,
	addConnection,
	connectionKey,
	ownedInstances,
	readBlueprint,
	removeConnections,
	rewireConnection,
	setInstanceField
} from '@/script/modules/BlueprintConnections';
import {
	BlueprintComponent,
	components,
	fileNameOfPartition,
	idOf,
	instanceOverrides,
	liveConnections
} from '@/script/modules/BlueprintGraph';
import {
	BlueprintMember,
	BlueprintMembers,
	addMember,
	allowedMemberTypes,
	duplicateMember,
	readMembers,
	removeMembers
} from '@/script/modules/BlueprintMembers';
import { gameplay } from '@/script/modules/Gameplay';
import {
	LevelConnection,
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
import { focusConnections, readLevelGraph } from '@/script/modules/LevelGraph';
import { isStock, newElementKey } from '@/script/modules/StructuralOverrides';
import type { IEbxRecordDraft } from '@/script/modules/StructuralOverrides';

// EventConnectionTargetType of a new event wire. Details changes it.
const clientAndServer = 1;

/** The edits of a source that can change. */
export interface GraphSource {
	/** Returns the graph id of the new object, or '' when it was refused. */
	add(type: string, selected: string): Promise<string>;
	/** Returns the graph ids of the copies by those of the originals, and what the author has to know about them. */
	copy(ids: string[]): Promise<{ copies: Record<string, string>; note?: string }>;
	remove(ids: string[]): Promise<void>;
	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef): void;
	disconnect(connections: BlueprintConnection[]): void;
	/** Moves an end of a wire, or changes the route of an event. */
	rewire(
		connection: BlueprintConnection,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		targetType: number | null
	): void;
	setField(component: BlueprintComponent, draft: IEbxRecordDraft): Promise<void>;
}

/**
 * What a graph shows and how an edit in it is kept. The graph editor and its Details know nothing else about where the
 * objects and wires come from. This class is a blueprint that is only shown.
 */
export class GraphSource {
	components: BlueprintComponent[];
	/** The name of the prefab when the author made this one, or ''. */
	readonly asset: string = '';
	/** Label of the menu that adds an object. */
	readonly addLabel: string = 'Add component';
	readonly copyHint: string = '';
	/** Details also changes the data behind the references of an object. */
	readonly editsBelow: boolean = false;
	/** Details also changes where an object is. */
	readonly movesObjects: boolean = false;
	/** An event wire keeps its route. */
	readonly hasRoutes: boolean = true;

	/**
	 * @param id Layout key: the partition guid, or the root id of a prefab.
	 * @param ebx Null for a prefab, which has no partition.
	 * @param object The placed object that this belongs to. Null for the level and for a blueprint opened without one.
	 */
	constructor(
		readonly id: string,
		public ebx: BlueprintEbx | null,
		public object: GameObject | null,
		list: BlueprintComponent[] = ebx ? components(ebx) : []
	) {
		this.components = list;
	}

	get readOnlyReason(): string {
		return 'Nested blueprint';
	}

	/** What an edit here changes. */
	get ownerLabel(): string {
		return '';
	}

	/** What the author has to know about the whole graph now, or ''. */
	get notice(): string {
		return '';
	}

	get connections(): BlueprintConnection[] {
		return liveConnections(this.ebx!);
	}

	/** The object that holds each other one, by graph id. */
	get parents(): Map<string, string> {
		const parents = new Map<string, string>();
		if (this.ebx) ownedInstances(this.ebx).forEach(({ owner }, id) => parents.set(id, owner));
		return parents;
	}

	/** The editor reads the objects again when this changes. */
	state(_connections: BlueprintConnection[]): unknown {
		return null;
	}

	async refresh() {}

	/** Names of partitions arrived. */
	rename() {
		if (this.ebx) this.components = components(this.ebx);
	}

	partitionOf(component: BlueprintComponent): Partition {
		return window.editor.fbdMan.getPartition(new Guid(component.partitionGuid)) || this.ebx!.partition;
	}

	/** The edited values of an object, as the property rows show them. */
	overridesOf(_id: string): any {
		return {};
	}

	/** Why the values of an object cannot change, or ''. */
	fieldProblem(_component: BlueprintComponent): string {
		return '';
	}

	/** What Details says about an object. */
	hintOf(_component: BlueprintComponent): string {
		return '';
	}

	/** The types that the author can add. */
	get types(): string[] {
		return [];
	}

	/** Why no object can be added, or ''. */
	get addProblem(): string {
		return this.readOnlyReason;
	}

	/** An object that can be taken out of this graph. */
	holds(_id: string): boolean {
		return false;
	}

	removeProblem(ids: string[]): string {
		return ids.every((id) => this.holds(id)) ? '' : 'Only the components of this object can be removed';
	}

	copyProblem(ids: string[]): string {
		if (ids.length > 1) return 'Select a single component';
		return this.holds(ids[0]) ? '' : 'Select a direct component of this object';
	}

	connectProblem(
		kind: ConnectionKind,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		connections: BlueprintConnection[]
	): string {
		const key = connectionKey({ source, target });
		const isThere = connections.some((c) => c.kind === kind && connectionKey(c) === key);
		return isThere ? 'These pins are already connected' : '';
	}

	protected touchesRoot(...ends: ConnectionEndRef[]) {
		const root = idOf(this.components[0].id);
		return ends.some((end) => idOf(end.instanceGuid) === root);
	}
}

/** The wires of a level or subworld around one of its layers. They run after a build. */
export class LevelSource extends GraphSource {
	readonly addLabel: string = 'Add object';
	readonly copyHint: string = 'Copy the object and the wires between copied objects';
	private reads = 0;

	get readOnlyReason() {
		return levelConnections.testing ? 'Test Build running, showing the built level' : '';
	}

	private get owner() {
		return this.ebx!.level!.owner;
	}

	private get edits() {
		return levelConnections.owners[ownerKey(this.owner)] || null;
	}

	get ownerLabel() {
		let where = 'run in Test Build and in the built mod';
		if (this.edits && this.edits.local) where = 'not saved, browser only';
		else if (this.edits && this.edits.pending.length) where = 'saving';
		return 'Wires of ' + this.ebx!.level!.ownerName + ' / ' + where;
	}

	get notice() {
		return (this.edits && this.edits.error) || gameplay.errors[levelFields] || unfitLevelFields();
	}

	get connections(): LevelConnection[] {
		return focusConnections(this.ebx!).filter((connection) => !connection.removed);
	}

	// Edits of this editor, another one, undo or redo add and remove objects, and they can wire objects that are not read
	// yet.
	state(connections: BlueprintConnection[]) {
		const ids = new Set(this.components.map((component) => component.id));
		const unread = connections
			.flatMap(({ source, target }) => [idOf(source.instanceGuid), idOf(target.instanceGuid)])
			.filter((id) => !ids.has(id));
		return [...(this.edits ? this.edits.objects.map((object) => object.guid) : []), ...unread].join();
	}

	// Only the latest read applies.
	async refresh() {
		const read = ++this.reads;
		try {
			const ebx = await readLevelGraph(this.id, idOf(this.owner.partitionGuid));
			if (read !== this.reads) return;
			this.ebx = ebx;
			this.components = components(ebx);
		} catch (error) {
			if (read === this.reads) throw error;
		}
	}

	rename() {
		const level = this.ebx!.level!;
		level.ownerName = fileNameOfPartition(level.owner.partitionGuid) || level.ownerName;
		super.rename();
	}

	overridesOf(id: string) {
		const added = levelObject(this.owner, id);
		return added ? objectOverrides(added.fields) : levelOverrides(id);
	}

	fieldProblem(component: BlueprintComponent) {
		return levelFieldProblem(component, component === this.components[0]);
	}

	get types() {
		return Object.keys(levelConnections.objectTypes);
	}

	// A layer has no wires of its own, so new objects go into the level or subworld that holds them.
	get addProblem() {
		const isOwner = this.id === idOf(this.owner.partitionGuid);
		return this.readOnlyReason || (isOwner ? '' : 'Add objects in the graph of ' + this.ebx!.level!.ownerName);
	}

	holds(id: string) {
		return !!levelObject(this.owner, id);
	}

	removeProblem(ids: string[]) {
		return super.removeProblem(ids) && 'Only objects that you added in this graph can be removed here';
	}

	copyProblem(ids: string[]) {
		const isAuthored = (id: string) => this.ebx!.authored!.some((c) => c.id === id && !c.outside);
		return ids.every(isAuthored) ? '' : 'Only objects that you added or placed can be copied';
	}

	connectProblem(_kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		return this.touchesRoot(source, target) ? 'Connect the components of this object' : '';
	}

	async add(type: string) {
		const id = await addLevelObject(this.owner, type);
		await this.refresh();
		return id;
	}

	// Placed objects come from the editor's own copy, which also selects them in the level.
	async copy(ids: string[]) {
		const { editorCore } = window.editor;
		const placed = ids.filter((id) => !this.holds(id));
		const spawns = editorCore.CopyObjects(placed.map((id) => window.editor.getGameObjectByGuidStr(id)!));

		const copies: Record<string, string> = {};
		placed.forEach((id, i) => (copies[id] = spawns[i].gameObjectTransferData.guid.toString()));
		ids.filter((id) => !copies[id]).forEach((id) => (copies[id] = newElementKey()));

		const name = ids.length === 1 ? 'Copy object' : `Copy ${ids.length} objects`;
		const step = copyLevelObjects(this.owner, name, copies);
		if (spawns.length) {
			window.editor.DeselectAll();
			editorCore.PasteObjects(spawns, name, [step]);
		} else {
			window.editor.execute(step);
		}

		try {
			await step.reply;
		} catch {
			return { copies: {} };
		}
		await this.refresh();
		return { copies };
	}

	async remove(ids: string[]) {
		await removeLevelObjects(this.owner, ids);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		const targetType = kind === 'event' ? clientAndServer : undefined;
		addLevelConnection(this.owner, kind, { source, target, targetType });
	}

	// Removing an addition renumbers the later ones, so the last addition goes first.
	disconnect(connections: BlueprintConnection[]) {
		const ordered = (connections as LevelConnection[]).slice().sort((a, b) => a.editIndex - b.editIndex);
		for (const connection of ordered) removeLevelConnection(this.owner, connection);
	}

	rewire(
		connection: BlueprintConnection,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		targetType: number | null
	) {
		const wire = wireOf({ ...connection, source, target, targetType });
		replaceLevelConnection(this.owner, connection as LevelConnection, wire);
	}

	async setField(component: BlueprintComponent, draft: IEbxRecordDraft) {
		if (this.holds(component.id)) {
			await setLevelObjectField(this.owner, component.id, fieldText(draft.path), draft.value);
		} else {
			await setLevelField(component, draft);
		}
	}
}

/** A prefab of the author, shown from its recipe. */
export class PrefabSource extends GraphSource {
	readonly hasRoutes: boolean = false;
	readonly copyHint: string = 'Copy the component and its values without connections';

	constructor(readonly asset: string, object: GameObject) {
		super(rootIdOf(asset), null, object, assetComponents(recipeOf(asset)!));
	}

	/** Null after the prefab was deleted. */
	get recipe(): IAssetRecipe | null {
		return recipeOf(this.asset);
	}

	// A variant records overrides by position, so its undo cannot address them by key.
	get readOnlyReason() {
		return this.recipe && this.recipe.base ? 'Variant: edit its overrides in the panel Prefab' : '';
	}

	get ownerLabel() {
		return 'Prefab ' + this.asset;
	}

	get connections() {
		return this.recipe ? assetConnections(this.recipe) : [];
	}

	// Every published version replaces the recipe. A variant's members also change with its base.
	state() {
		return this.recipe && effectiveOf(this.recipe);
	}

	async refresh() {
		if (this.recipe) this.components = assetComponents(this.recipe);
	}

	partitionOf() {
		return assetPartition(this.recipe!);
	}

	overridesOf(id: string) {
		const member = this.recipe && memberOf(this.recipe, id);
		return member ? objectOverrides(member.fields) : {};
	}

	hintOf(component: BlueprintComponent) {
		if (component !== this.components[0]) return '';
		return 'New object. Add components from the toolbar or the graph, and child blueprints below.';
	}

	get types() {
		return window.editor.config.assetMemberAllowed.slice();
	}

	holds(id: string) {
		return !!this.recipe && !!memberOf(this.recipe, id);
	}

	connectProblem(
		kind: ConnectionKind,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		connections: BlueprintConnection[]
	) {
		if (this.touchesRoot(source, target)) return 'Connect the components of this object';
		return super.connectProblem(kind, source, target, connections);
	}

	async add(typeName: string) {
		return addAssetMember(this.recipe!, { typeName });
	}

	/** Adds a blueprint below the root and returns its graph id. */
	addChild(blueprint: Blueprint) {
		return addAssetMember(this.recipe!, {
			typeName: 'ReferenceObjectData',
			blueprint: {
				instanceGuid: blueprint.instanceGuid.toString(),
				partitionGuid: blueprint.partitionGuid.toString(),
				name: blueprint.name
			},
			variation: blueprint.getDefaultVariation()
		});
	}

	async copy([id]: string[]) {
		return { copies: { [id]: duplicateAssetMember(this.recipe!, memberOf(this.recipe!, id)!) } };
	}

	async remove(ids: string[]) {
		const recipe = this.recipe!;
		removeAssetMembers(
			recipe,
			ids.map((id) => memberOf(recipe, id)!)
		);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		connectAssetMembers(this.recipe!, kind, source, target);
	}

	disconnect(connections: BlueprintConnection[]) {
		disconnectAssetMembers(this.recipe!, connections);
	}

	rewire(connection: BlueprintConnection, source: ConnectionEndRef, target: ConnectionEndRef) {
		rewireAssetConnection(this.recipe!, connection, source, target);
	}

	async setField(component: BlueprintComponent, draft: IEbxRecordDraft) {
		const type = component.instance!.fields[String(draft.path[0])].type;
		const leaf = isStock(draft) ? null : { type, value: draft.value };
		setAssetField(this.recipe!, memberOf(this.recipe!, component.id)!, fieldText(draft.path), leaf);
	}
}

/** The blueprint of a placed object with the edits of this placement. */
export class PlacementSource extends GraphSource {
	readonly copyHint: string = 'Copy simple values without references or connections';
	readonly editsBelow: boolean = true;
	readonly movesObjects: boolean = true;

	constructor(ebx: BlueprintEbx, readonly object: GameObject, private members: BlueprintMembers) {
		super(idOf(ebx.partition.guid), ebx, object, []);
		this.rename();
	}

	static async read(object: GameObject) {
		const [ebx, members] = await Promise.all([readBlueprint(object), readMembers(object)]);
		return new PlacementSource(ebx, object, members);
	}

	get readOnlyReason() {
		const { typeName, fields } = this.ebx!.blueprint;
		const isNetworked = typeName === 'VehicleBlueprint' || fields.needNetworkId?.value === true;
		return isNetworked ? 'Networked blueprint' : '';
	}

	get ownerLabel() {
		return 'This placement only';
	}

	async refresh() {
		[this.ebx, this.members] = await Promise.all([readBlueprint(this.object), readMembers(this.object)]);
		this.rename();
	}

	rename() {
		const list = components(this.ebx!, this.members.members);
		const records = this.records;
		for (const component of list) {
			if (component.typeName !== 'HealthStateData') continue;
			const health = instanceOverrides(this.ebx!, records, component.id).health;
			if (health !== undefined) component.name = 'Health ' + health;
		}
		this.components = list;
	}

	// Vue cannot observe changes to the game object's overrides.
	private get records() {
		return [...Object.values(this.object.blueprintOverrides || {}), ...Object.values(this.object.overrides || {})];
	}

	private member(id: string): BlueprintMember | undefined {
		return this.members.members.find((m) => !m.removed && idOf(m.instanceGuid) === id);
	}

	overridesOf(id: string) {
		return instanceOverrides(this.ebx!, this.records, id);
	}

	hintOf(component: BlueprintComponent) {
		const isAdded = this.member(component.id)?.added;
		return isAdded ? 'Added to this placement. Connect its pins, or use Remove to discard it.' : '';
	}

	get types() {
		return allowedMemberTypes();
	}

	get addProblem() {
		return this.readOnlyReason || this.members.reason;
	}

	holds(id: string) {
		return !!this.member(id);
	}

	copyProblem(ids: string[]) {
		const problem = super.copyProblem(ids);
		if (problem || this.types.includes(this.member(ids[0])!.typeName)) return problem;
		return 'The server cannot create this component type';
	}

	add(type: string) {
		return addMember(this.object, type);
	}

	async copy([id]: string[]) {
		const skipped = await duplicateMember(this.object, this.member(id)!);
		return { copies: {}, note: skipped.length ? 'Left at defaults: ' + skipped.join(', ') : '' };
	}

	async remove(ids: string[]) {
		const wires = this.connections.filter((c) =>
			[c.source, c.target].some((end) => ids.includes(idOf(end.instanceGuid)))
		);
		await removeMembers(
			this.object,
			ids.map((id) => this.member(id)!),
			wires
		);
	}

	connect(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		addConnection(this.object, kind, source, target, kind === 'event' ? clientAndServer : undefined);
	}

	disconnect(connections: BlueprintConnection[]) {
		removeConnections(this.object, connections);
	}

	rewire(
		connection: BlueprintConnection,
		source: ConnectionEndRef,
		target: ConnectionEndRef,
		targetType: number | null
	) {
		rewireConnection(this.object, connection, source, target, targetType === null ? undefined : targetType);
	}

	async setField(component: BlueprintComponent, draft: IEbxRecordDraft) {
		await setInstanceField(this.object, component.id, draft);
	}
}
