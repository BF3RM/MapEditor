import { GameObject } from '@/script/types/GameObject';
import type Partition from '@/script/types/ebx/Partition';
import { Guid } from '@/script/types/Guid';
import type { Blueprint } from '@/script/types/Blueprint';
import type { IAssetMember, IAssetRecipe } from '@/script/modules/Signals';
import {
	addAssetMember,
	addAssetMembers,
	assetComponents,
	assetConnections,
	assetPartition,
	connectAssetMembers,
	disconnectAssetMembers,
	effectiveOf,
	memberOf,
	recipeOf,
	removeAssetMembers,
	rewireAssetConnection,
	rootIdOf,
	setAssetFields
} from '@/script/modules/BlueprintAssets';
import {
	BlueprintConnection,
	BlueprintEbx,
	ConnectionEndRef,
	ConnectionKind,
	NewConnection,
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
	friendlyType,
	idOf,
	instanceEdits,
	instanceOverrides,
	liveConnections,
	nodeRealm
} from '@/script/modules/BlueprintGraph';
import {
	BlueprintMember,
	BlueprintMembers,
	addMembers,
	copiedValues,
	readMembers,
	removeMembers
} from '@/script/modules/BlueprintMembers';
import { gameplay } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { GraphPlace, GraphType, RecordValues, graphTypes, isNetworked, newElement } from '@/script/modules/GraphTypes';
import {
	LevelConnection,
	addLevelConnection,
	addLevelObjects,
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
	elementFields,
	fieldText,
	levelEdits,
	levelFieldProblem,
	levelFields,
	levelOverrides,
	objectOverrides,
	setLevelField,
	unfitLevelFields,
	withField
} from '@/script/modules/LevelFields';
import { focusConnections, readLevelGraph } from '@/script/modules/LevelGraph';
import { isStock, newElementKey, treeValue } from '@/script/modules/StructuralOverrides';
import type { IEbxElement, IEbxRecordDraft } from '@/script/modules/StructuralOverrides';

// EventConnectionTargetType of a new event wire. Details changes it.
const clientAndServer = 1;

/** An object as Copy takes it, also as a prefab keeps one. */
export type CopiedObject = IEbxElement & { member: Omit<IAssetMember, 'key'> };

/** What Copy takes from a graph: objects by their graph ids and the wires between them. */
export interface GraphClip {
	objects: CopiedObject[];
	wires: BlueprintConnection[];
	/** What the copies will not have, or ''. */
	note: string;
	/** The records of a vehicle that the objects are. */
	from?: { vehicle: RecordRef; objects: RecordRef[] };
}

export interface Copies {
	/** The graph ids of the copies by those of the originals. */
	copies: Record<string, string>;
	/** What the author has to know about them. */
	note?: string;
}

// The field of an object that a path begins with.
const rootOf = (path: string) => path.split(/[.[]/)[0];

/** The edits of a source that can change. */
export interface GraphSource {
	/** `values` has what the type needs. Returns the graph id of the new object, or '' when it was refused. */
	add(type: string, values: RecordValues, selected: string): Promise<string>;
	paste(clip: GraphClip): Promise<Copies>;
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
	/** Puts an object below another one, for objects that are parts. */
	move(id: string, holder: string): Promise<void>;
}

// EventConnectionTargetType_Server
const SERVER_ROUTE = 3;

/**
 * What a graph shows and how an edit in it is kept. The graph editor and its Details know nothing else about where the
 * objects and wires come from. This class is a blueprint that is only shown.
 */
export class GraphSource {
	components: BlueprintComponent[];
	/** The name of the prefab when the author made this one, or ''. */
	readonly asset: string = '';
	/** The place whose types the author can add. */
	readonly place: GraphPlace | null = null;
	/** Label of the menu that adds an object. */
	readonly addLabel: string = 'Add component';
	readonly copyHint: string = 'Copy the objects with the wires between them';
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

	/** The edited values of the data behind a reference, where that data has edits of its own. */
	readonly overridesBehind: ((reference: RecordRef) => any) | null = null;

	/** Why the values of an object cannot change, or ''. */
	fieldProblem(_component: BlueprintComponent): string {
		return '';
	}

	/** Whether an object is a part of a vehicle, which can go below another part. */
	isPart(_id: string): boolean {
		return false;
	}

	/** The records of an object that the game has as a part of a vehicle in the level. */
	partRecords(_id: string): string[] {
		return [];
	}

	/** What Details says about an object. */
	hintOf(component: BlueprintComponent): string {
		if (this.place !== 'prefab' && this.place !== 'object') return '';
		if (component.typeName !== 'MapMarkerEntityData') return '';

		return treeValue(this.overridesOf(component.id).useMarkerTransform)
			? 'Its position counts from the origin of the map because Use Marker Transform is on. Turn that off to keep the marker here.'
			: '';
	}

	/** What Details says about a wire. In the editor a player has the networked objects apart from the rest of their prefab or
	 * object, so a wire between the two does nothing for him. */
	wireHint(wire: BlueprintConnection): string {
		if (this.place !== 'prefab' && this.place !== 'object') return '';

		const [source, target] = [wire.source, wire.target].map((end) =>
			this.components.find((component) => component.id === idOf(end.instanceGuid))
		);
		if (!source || !target || !isNetworked(source.typeName) || isNetworked(target.typeName)) return '';

		const isServerOnly =
			wire.targetType === SERVER_ROUTE || nodeRealm(target, this.overridesOf(target.id)) === 'Server';
		return isServerOnly ? '' : 'Works in Test Build, not in the editor.';
	}

	/** The types that the author can add while this object is selected. */
	typesFor(_selected: string): GraphType[] {
		return this.place ? graphTypes(this.place) : [];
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
		return ids.every((id) => this.holds(id)) ? '' : 'You can only remove components of this object';
	}

	/** Why Duplicate cannot copy the objects within this graph, or ''. */
	copyProblem(ids: string[]): string {
		return ids.every((id) => this.holds(id)) ? '' : 'Only the components of this object can be copied';
	}

	/** Why the objects cannot be copied to another graph, or ''. */
	clipProblem(ids: string[]): string {
		const [root, ...components] = this.components;
		if (ids.includes(root.id)) return 'Select the objects inside this one';
		const isPlain = (c: BlueprintComponent) => !c.isInterface && !c.outside && !c.nested;
		const other = components.find((c) => ids.includes(c.id) && !isPlain(c));
		return other ? "Can't copy " + other.name : '';
	}

	clip(ids: string[]): GraphClip {
		const left: string[] = [];
		const objects = this.components
			.filter(({ id }) => ids.includes(id))
			.map((component) => {
				const { fields, skipped } = component.instance
					? copiedValues(component.instance)
					: { fields: {}, skipped: [] };
				left.push(...skipped);
				const values = { ...fields };
				for (const [path, value] of Object.entries(this.valuesOf(component))) {
					const field = component.instance?.fields[rootOf(path)];
					// The copy has no such record or element.
					const isWhole = !field || path === field.name || !(field.isReference() || field.isArray());
					if (isWhole) values[path] = value;
					else left.push(field.name);
				}
				const typed = Object.entries(values).map(([path, { value }]) => {
					return [path, { type: component.instance?.fields[rootOf(path)]?.type, value }];
				});
				const member = { typeName: component.typeName, fields: Object.fromEntries(typed) };
				return { type: component.typeName, guid: component.id, fields: values, member };
			});
		const isIn = ({ instanceGuid }: ConnectionEndRef) => ids.includes(idOf(instanceGuid));
		return {
			objects,
			wires: this.connections.filter(({ source, target }) => isIn(source) && isIn(target)),
			note: left.length ? 'Left at defaults: ' + [...new Set(left)].join(', ') : ''
		};
	}

	/** The edited values of an object by field. */
	protected valuesOf(_component: BlueprintComponent): IEbxElement['fields'] {
		return {};
	}

	/** Why the objects of a clip cannot be in this graph, or ''. */
	pasteProblem({ objects }: GraphClip): string {
		const types = new Set(this.typesFor('').map(({ type }) => type));
		const other = objects.find(({ type }) => !types.has(type));
		return other ? "This graph can't have a " + friendlyType(other.type) : '';
	}

	/** New ids for the objects of a clip, and its wires between them. */
	protected renew({ objects, wires }: GraphClip, partitionGuid = '') {
		const copies = Object.fromEntries(objects.map(({ guid }) => [guid, newElementKey()]));
		const end = ({ instanceGuid, id }: ConnectionEndRef) => ({
			partitionGuid,
			instanceGuid: copies[idOf(instanceGuid)],
			id
		});
		return {
			copies,
			objects: objects.map(({ type, guid, fields }) => ({ type, guid: copies[guid], fields })),
			wires: wires.map((wire): NewConnection => ({ ...wire, source: end(wire.source), target: end(wire.target) }))
		};
	}

	copy(ids: string[]): Promise<Copies> {
		return this.paste(this.clip(ids));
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

	/** The wires that go away when another wire gets to `target`. */
	replacedWires(_kind: ConnectionKind, _target: ConnectionEndRef): BlueprintConnection[] {
		return [];
	}

	protected touchesRoot(...ends: ConnectionEndRef[]) {
		const root = idOf(this.components[0].id);
		return ends.some((end) => idOf(end.instanceGuid) === root);
	}
}

/** The wires of a level or subworld around one of its layers. They run after a build. */
export class LevelSource extends GraphSource {
	readonly place: GraphPlace = 'level';
	readonly addLabel: string = 'Add object';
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
		if (this.edits && this.edits.local) where = 'not saved, only on this page';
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

	// A layer has no wires of its own, so new objects go into the level or subworld that holds them.
	get addProblem() {
		const isOwner = this.id === idOf(this.owner.partitionGuid);
		return this.readOnlyReason || (isOwner ? '' : 'Add objects in the graph of ' + this.ebx!.level!.ownerName);
	}

	holds(id: string) {
		return !!levelObject(this.owner, id);
	}

	removeProblem(ids: string[]) {
		return super.removeProblem(ids) && 'You can only remove objects that you added in this graph';
	}

	copyProblem(ids: string[]) {
		const isAuthored = (id: string) => this.ebx!.authored!.some((c) => c.id === id && !c.outside);
		return ids.every(isAuthored) ? '' : 'You can only copy objects that you added or placed';
	}

	connectProblem(_kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef) {
		return this.touchesRoot(source, target) ? 'Connect the components of this object' : '';
	}

	async add(type: string, values: RecordValues) {
		const object = await newElement(type, values);
		const isAdded = await addLevelObjects(this.owner, [object]);
		await this.refresh();
		return isAdded ? idOf(object.guid) : '';
	}

	protected valuesOf({ id }: BlueprintComponent) {
		const added = levelObject(this.owner, id);
		return added ? added.fields : elementFields(levelEdits(id));
	}

	async paste(clip: GraphClip) {
		const { copies, objects, wires } = this.renew(clip, this.owner.partitionGuid.toUpperCase());
		const isAdded = await addLevelObjects(this.owner, objects, wires);
		await this.refresh();
		return { copies: isAdded ? copies : {}, note: clip.note };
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
			await setLevelObjectField(this.owner, component.id, draft.path, draft.value);
		} else {
			await setLevelField(component, draft);
		}
	}
}

/** A prefab of the author, shown from its recipe. */
export class PrefabSource extends GraphSource {
	readonly place: GraphPlace = 'prefab';
	readonly hasRoutes: boolean = false;

	constructor(readonly asset: string, object: GameObject) {
		super(rootIdOf(asset), null, object, assetComponents(recipeOf(asset)!));
	}

	/** Null after the prefab was deleted. */
	get recipe(): IAssetRecipe | null {
		return recipeOf(this.asset);
	}

	// A variant records overrides by position, so its undo cannot address them by key.
	get readOnlyReason() {
		return this.recipe && this.recipe.base ? 'Variant. Change it in the Prefab panel' : '';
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
		if (component !== this.components[0]) return super.hintOf(component);
		return 'Add components from the toolbar or the graph, and child blueprints below.';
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

	async add(typeName: string, values: RecordValues) {
		const fields = Object.entries(values).map(([field, value]) => [field, { type: 'DataContainer', value }]);
		return addAssetMember(this.recipe!, { typeName, fields: Object.fromEntries(fields) });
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

	clipProblem(ids: string[]) {
		return ids.includes(this.components[0].id) ? 'Select the objects inside this one' : '';
	}

	clip(ids: string[]) {
		const clip = super.clip(ids);
		for (const object of clip.objects) Object.assign(object.member, memberOf(this.recipe!, object.guid));
		return clip;
	}

	protected valuesOf({ id }: BlueprintComponent) {
		return memberOf(this.recipe!, id)!.fields || {};
	}

	pasteProblem(clip: GraphClip) {
		return super.pasteProblem({ ...clip, objects: clip.objects.filter(({ member }) => !member.blueprint) });
	}

	async paste(clip: GraphClip) {
		const { copies, wires } = this.renew(clip);
		const members = clip.objects.map(({ guid, member }) => ({
			...JSON.parse(JSON.stringify(member)),
			key: copies[guid]
		}));
		addAssetMembers(this.recipe!, members, wires);
		return { copies, note: clip.note };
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
		const member = memberOf(this.recipe!, component.id)!;
		const field = fieldText(draft.path);
		const fields = withField(member.fields || {}, draft.path, { type, value: draft.value });
		if (isStock(draft)) delete fields[field];
		setAssetFields(this.recipe!, member, fields, field);
	}
}

/** The blueprint of a placed object with the edits of this placement. */
export class PlacementSource extends GraphSource {
	readonly place: GraphPlace = 'object';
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
		return '';
	}

	get ownerLabel() {
		const isNetworked = this.ebx!.blueprint.fields.needNetworkId?.value === true;
		return 'This placement only' + (isNetworked ? ' / runs in Test Build and in the built mod' : '');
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
			const health = treeValue(instanceOverrides(this.ebx!, records, component.id).health);
			if (health !== undefined) component.name = 'Health ' + health;
		}
		this.components = list;
	}

	// Vue cannot observe changes to the game object's overrides.
	private get records() {
		return this.object.records;
	}

	private member(id: string): BlueprintMember | undefined {
		return this.members.members.find((m) => !m.removed && idOf(m.instanceGuid) === id);
	}

	private addedFields(id: string) {
		return this.member(id)?.addRecord?.element?.fields;
	}

	overridesOf(id: string) {
		return instanceOverrides(this.ebx!, this.records, id, objectOverrides(this.addedFields(id)));
	}

	hintOf(component: BlueprintComponent) {
		const isAdded = this.member(component.id)?.added;
		return super.hintOf(component) || (isAdded ? 'You added this here. Connect its pins or remove it.' : '');
	}

	get addProblem() {
		return this.members.reason;
	}

	holds(id: string) {
		return !!this.member(id);
	}

	copyProblem(ids: string[]) {
		const problem = super.copyProblem(ids);
		const types = this.typesFor('').map(({ type }) => type);
		if (problem || ids.every((id) => types.includes(this.member(id)!.typeName))) return problem;
		return 'The server cannot create this component type';
	}

	async add(type: string, values: RecordValues) {
		const member = await newElement(type, values);
		await addMembers(this.object, [member]);
		return idOf(member.guid);
	}

	protected valuesOf({ id }: BlueprintComponent) {
		const edits = instanceEdits(this.ebx!, this.records, id);
		return {
			...this.addedFields(id),
			...Object.fromEntries(edits.map(({ path, value }) => [fieldText(path), { value }]))
		};
	}

	async paste(clip: GraphClip) {
		const { copies, objects, wires } = this.renew(clip, idOf(this.ebx!.partition.guid).toUpperCase());
		await addMembers(this.object, objects, wires);
		return { copies, note: clip.note };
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
		const given = this.addedFields(component.id)?.[fieldText(draft.path)];
		const edit = given ? { ...draft, stock: given.value } : draft;
		await setInstanceField(this.object, component.id, edit, this.member(component.id)?.addRecord);
	}
}
