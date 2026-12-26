/**
 * Shows and edits an editor-authored asset (ext/Server/AssetManager.lua) in the Blueprint editor.
 *
 * An asset has no partition: its recipe is the source. Members are the components and child
 * blueprints, keyed by `key`, and connections join two members by key. Every edit is an
 * EditAssetCommand whose undo ops are built here from the recipe as it was before the edit.
 */
import Vue from 'vue';
import type Command from '@/script/libs/three/Command';
import DeleteGameObjectCommand from '@/script/commands/DeleteGameObjectCommand';
import EditAssetCommand, { EditAssetExtras } from '@/script/commands/EditAssetCommand';
import ReplacePrefabCommand from '@/script/commands/ReplacePrefabCommand';
import SpawnGameObjectCommand from '@/script/commands/SpawnGameObjectCommand';
import { ListAssetsMessage } from '@/script/messages/MessagesIndex';
import { plural } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import { IAssetConnection, IAssetMember, IAssetRecipe, IAssetVersion, signals } from '@/script/modules/Signals';
import type { BlueprintSource } from '@/script/types/Blueprint';
import { GameObject } from '@/script/types/GameObject';
import Instance from '@/script/types/ebx/Instance';
import Partition from '@/script/types/ebx/Partition';
import { CtrRef } from '@/script/types/CtrRef';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { Guid } from '@/script/types/Guid';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { BlueprintComponent, friendlyType, numberSiblings, partitionFileName } from '@/script/modules/BlueprintGraph';
import {
	BlueprintConnection,
	ConnectionEndRef,
	ConnectionKind,
	NewConnection,
	hashName,
	idOf
} from '@/script/modules/BlueprintConnections';

/** What a placed prefab has different from the recipe (ext/Shared/Modules/AssetParts.lua, StateOf). */
export interface PrefabChange {
	key: string;
	/** The changed part, or nothing for a value of the prefab itself, which is the override `record`. */
	guid?: string;
	record?: string;
	name: string;
	words: string[];
	/** The edit that puts the change into the prefab. Nothing when only the Blueprint editor can do that. */
	op?: any;
}

export interface PrefabState {
	/** The guid of the part of each member, by its key. */
	parts: Record<string, string>;
	changes: PrefabChange[];
}

const assetPrefix = 'MapEditor/Assets/';

export const store = Vue.observable({
	recipes: {} as Record<string, IAssetRecipe>,
	versions: {} as Record<string, IAssetVersion[]>,
	types: {} as Record<string, EBX.JSON.Instance>
});
let requested = false;

signals.setAssets.connect((payload) => {
	const next: Record<string, IAssetRecipe> = payload.full ? {} : { ...store.recipes };
	for (const name of payload.removed || []) {
		delete next[name];
	}
	for (const recipe of payload.recipes || []) {
		next[recipe.name] = recipe;
		window.editor.fbdMan.forgetPartition(assetPrefix + recipe.name);
	}
	store.types = { ...store.types, ...payload.types };
	store.recipes = next;
});

/** Asks the server for the library once, for a panel opened after the join publish. */
export function requestAssets() {
	if (!requested) {
		requested = true;
		window.vext.SendMessage(new ListAssetsMessage());
	}
}

signals.setAssetVersions.connect(({ name, versions }) => {
	store.versions = { ...store.versions, [name]: versions };
});

/** The asset a placed object is an instance of, or '' for a stock blueprint. */
export function assetNameOf(gameObject: GameObject): string {
	const name = String((gameObject.blueprintCtrRef && gameObject.blueprintCtrRef.name) || '');
	return name.startsWith(assetPrefix) ? name.slice(assetPrefix.length) : '';
}

/** The placed instances of an asset, also those inside other assets. */
export function instancesOf(name: string): GameObject[] {
	return window.editor.gameObjects.values().filter((gameObject) => assetNameOf(gameObject) === name);
}

/** The outermost placed prefab that an object is or is in. */
export function prefabAbove(gameObject: GameObject): GameObject | null {
	const above = gameObject.parent instanceof GameObject ? prefabAbove(gameObject.parent) : null;
	return above || (assetNameOf(gameObject) ? gameObject : null);
}

/** The part of a placed prefab that an object is or is in, or '' for the prefab itself. */
export function partAbove(use: GameObject, guid: Guid, parent: Guid): string {
	if (parent.equals(use.guid)) return guid.toString().toUpperCase();

	const above = window.editor.getGameObjectByGuid(parent);
	return above ? partAbove(use, above.guid, above.parentData.guid) : '';
}

export function assetCtrRef(recipe: IAssetRecipe) {
	return new CtrRef(
		'SpatialPrefabBlueprint',
		assetPrefix + recipe.name,
		new Guid(recipe.partitionGuid),
		new Guid(recipe.guid)
	);
}

/** What the game needs to draw an asset. Each version has a guid of its own. */
export function assetSource({ partitionGuid, guid }: IAssetRecipe): BlueprintSource {
	return { partition: partitionGuid.toLowerCase(), instance: guid.toLowerCase(), variation: 0 };
}

/** Places one instance of an asset. */
export function placeAssetCommand(recipe: IAssetRecipe, transform: LinearTransform) {
	return new SpawnGameObjectCommand(
		new GameObjectTransferData({
			guid: Guid.create(),
			name: assetPrefix + recipe.name,
			parentData: GameObjectParentData.GetRootParentData(),
			blueprintCtrRef: assetCtrRef(recipe),
			transform,
			variation: 0,
			isDeleted: false,
			isEnabled: true
		})
	);
}

/** Places an asset, in the middle of the view without a transform, and selects it. */
export function placeAsset(recipe: IAssetRecipe, transform = window.editor.editorCore.getRaycastTransform()) {
	window.editor.DeselectAll();
	window.editor.editorCore.PasteObjects([placeAssetCommand(recipe, transform)], 'Place ' + recipe.name);
}

/** The current recipe, reactive. The library is asked for once, for a panel opened after the join publish. */
export function recipeOf(name: string): IAssetRecipe | null {
	requestAssets();
	return store.recipes[name] || null;
}

/** The layout key and graph node id of the asset itself. Member ids are lowercase keys. */
export function rootIdOf(name: string) {
	return 'asset/' + name;
}

function sameKey(a: string, b: string) {
	return String(a).toUpperCase() === String(b).toUpperCase();
}

/** Members and connections of a recipe. A variant's come resolved from AssetFactory:Effective, empty when it failed. */
export function effectiveOf(recipe: IAssetRecipe): { members: IAssetMember[]; connections: IAssetConnection[] } {
	if (recipe.base) {
		return recipe.effective || { members: [], connections: [] };
	}
	return { members: recipe.members || [], connections: recipe.connections || [] };
}

export function memberName(member: IAssetMember) {
	if (member.label) return partitionFileName(member.label);
	if (member.blueprint && member.blueprint.asset) return member.blueprint.asset;
	if (member.blueprint && member.blueprint.name) return partitionFileName(member.blueprint.name);
	return friendlyType(member.typeName);
}

/** An asset has no partition, so its components belong to an empty one. */
export function assetPartition(recipe: IAssetRecipe) {
	return new Partition(assetPrefix + recipe.name, new Guid(recipe.guid));
}

export function assetComponents(recipe: IAssetRecipe): BlueprintComponent[] {
	const partition = assetPartition(recipe);
	const list: BlueprintComponent[] = [
		{
			id: rootIdOf(recipe.name),
			name: recipe.name,
			typeName: 'SpatialPrefabBlueprint',
			partitionGuid: '',
			instance: null,
			nested: null
		}
	];

	for (const member of effectiveOf(recipe).members) {
		const partitionGuid = member.blueprint && member.blueprint.partitionGuid;
		const type = store.types[member.typeName];
		list.push({
			id: String(member.key).toLowerCase(),
			name: memberName(member),
			typeName: member.typeName,
			partitionGuid: '',
			instance: type ? Instance.fromJSON(partition, { ...type, $guid: member.key }) : null,
			nested: partitionGuid ? partitionGuid.toLowerCase() : null,
			drawnUnwired: true
		});
	}

	numberSiblings(list);
	return list;
}

function end(key: string, field: string | number) {
	const id = idOf(field);
	return { instanceGuid: String(key).toUpperCase(), partitionGuid: '', id, name: hashName(id) };
}

/** Recipe connections in the shape the graph draws. The key is the connection id. */
export function assetConnections(recipe: IAssetRecipe): BlueprintConnection[] {
	return effectiveOf(recipe).connections.map((connection) => ({
		kind: connection.kind,
		key: connection.id,
		index: null,
		source: end(connection.source, connection.sourceField),
		target: end(connection.target, connection.targetField),
		targetType: connection.targetType === undefined ? null : connection.targetType,
		added: false,
		removed: false
	}));
}

export function memberOf(recipe: IAssetRecipe, id: string): IAssetMember | null {
	return effectiveOf(recipe).members.find((member) => sameKey(member.key, id)) || null;
}

function newKey() {
	return Guid.create().toString().toUpperCase();
}

function execute(recipe: IAssetRecipe, ops: any[], undoOps: any[], name: string, extras?: EditAssetExtras) {
	window.editor.execute(new EditAssetCommand(recipe.name, ops, undoOps, name, extras));
}

/** Undoes the edit that makes the next version, unless another author changed the prefab after it. */
function undoByVersion(recipe: IAssetRecipe) {
	return [{ op: 'goBack', version: recipe.version, from: recipe.version + 1 }];
}

/** Gives an asset the content of a kept version, as its newest version. */
export function goBackToVersion(recipe: IAssetRecipe, version: number) {
	execute(recipe, [{ op: 'goBack', version }], undoByVersion(recipe), 'Go back to version ' + version);
}

/** Adds components, child blueprints and wires between them. */
export function addAssetMembers(recipe: IAssetRecipe, members: IAssetMember[], wires: NewConnection[] = []) {
	const connections = wires.map(({ kind, source, target, targetType }) =>
		connectionOf(kind, source, target, targetType ?? undefined)
	);
	const ops = [
		...members.map((member) => ({ op: 'addMember', member })),
		...connections.map((connection) => ({ op: 'connect', connection }))
	];
	const name = members.length === 1 ? memberName(members[0]) : members.length + ' components';
	execute(recipe, ops, undoOpsOf(recipe, ops), 'Add ' + name);
}

/** Adds a component or child blueprint and returns its node id. */
export function addAssetMember(recipe: IAssetRecipe, member: Omit<IAssetMember, 'key'>): string {
	const key = newKey();
	addAssetMembers(recipe, [{ ...member, key }]);
	return key.toLowerCase();
}

/**
 * The server drops the members' connections with them. Undo puts the members back at their indices, the lowest first,
 * then the connections.
 */
function putBackOps(recipe: IAssetRecipe, removed: IAssetMember[]) {
	const { members, connections } = effectiveOf(recipe);
	const wires = connections.filter((c) =>
		removed.some((member) => sameKey(c.source, member.key) || sameKey(c.target, member.key))
	);
	const added = members
		.map((member, i) => ({ op: 'addMember', member, index: i + 1 }))
		.filter(({ member }) => removed.includes(member));

	return [...added, ...wires.map((connection) => ({ op: 'connect', connection }))];
}

export function removeAssetMembers(recipe: IAssetRecipe, removed: IAssetMember[]) {
	const ops = removed.map((member) => ({ op: 'removeMember', key: member.key }));
	execute(
		recipe,
		ops,
		undoOpsOf(recipe, ops),
		'Remove ' + (removed.length === 1 ? memberName(removed[0]) : removed.length + ' components')
	);
}

/** Moves a member to a place in the list, counted from 1. */
export function moveAssetMember(recipe: IAssetRecipe, member: IAssetMember, index: number) {
	const old = effectiveOf(recipe).members.indexOf(member) + 1;
	execute(
		recipe,
		[{ op: 'moveMember', key: member.key, index }],
		[{ op: 'moveMember', key: member.key, index: old }],
		'Reorder ' + memberName(member)
	);
}

/** Takes one override out of a variant, counted from 1. */
export function revertOverride(recipe: IAssetRecipe, index: number, name: string) {
	execute(recipe, [{ op: 'revertOverride', index }], undoByVersion(recipe), 'Revert ' + name);
}

/** A variant goes back as a whole, because its overrides are a list without keys. */
function undoOpsOf(recipe: IAssetRecipe, ops: any[]): any[] {
	if (recipe.base) return undoByVersion(recipe);

	const undoOps = ops.flatMap((op): any[] => {
		if (op.op === 'addMember') return [{ op: 'removeMember', key: op.member.key }];

		const member = memberOf(recipe, op.key);

		if (op.op === 'setMember') return [{ ...op, member }];
		if (op.op !== 'setField') return [];

		const old = member?.fields?.[op.field];
		return [old ? { ...op, ...old } : { op: 'clearField', key: op.key, field: op.field }];
	});
	const removed = ops.filter(({ op }) => op === 'removeMember').map(({ key }) => memberOf(recipe, key)!);

	return [...undoOps, ...putBackOps(recipe, removed)];
}

function changeName(changes: PrefabChange[]) {
	return changes.length === 1 ? changes[0].name : changes.length + ' changes';
}

/** Puts local changes of a placed prefab into the prefab. */
export function applyChanges(recipe: IAssetRecipe, use: GameObject, changes: PrefabChange[]) {
	const ops = changes.map(({ op }) => op);
	const name = 'Apply ' + changeName(changes);
	execute(recipe, ops, undoOpsOf(recipe, ops), name, { use: use.getSpawnData() });
}

/** Gives parts of a prefab another variation. `others` belong to the same step. */
export function memberVariationCommand(recipe: IAssetRecipe, keys: string[], variation: number, others: Command[]) {
	const ops = keys.map((key) => ({ op: 'setMember', key, member: { ...memberOf(recipe, key)!, variation } }));
	const name = `Change the variation of ${plural(ops.length, 'part')} of ${recipe.name}`;

	return new EditAssetCommand(recipe.name, ops, undoOpsOf(recipe, ops), name, { others });
}

/** Gives the parts of a placed prefab the state that the prefab has. */
export function resetChanges(use: GameObject, changes: PrefabChange[]) {
	const data = use.getSpawnData();
	const reset = changes.map(({ guid }) => guid);

	data.parts = data.parts?.filter((part) => !reset.includes(partAbove(use, part.guid, part.parentData.guid)));
	data.overrides = Object.fromEntries(
		Object.entries(data.overrides || {}).filter(([id]) => !changes.some(({ record }) => record === id))
	);

	window.editor.execute(new ReplacePrefabCommand(use.getSpawnData(), data, 'Reset ' + changeName(changes)));
}

/** Makes placed objects members of the prefab of `use`. */
export async function addSelection(recipe: IAssetRecipe, use: GameObject, selected: GameObject[]) {
	const guids = selected.map((gameObject) => gameObject.guid.toString());
	const reply = await window.vext.request('PrefabMembers', { guids, use: use.guid.toString() });
	const members: IAssetMember[] = asList(reply.members).map((member) => ({ ...member, key: newKey() }));
	const ops = members.map((member) => ({ op: 'addMember', member }));

	execute(
		recipe,
		ops,
		undoOpsOf(recipe, ops),
		'Add ' + (members.length === 1 ? memberName(members[0]) : members.length + ' objects'),
		{ others: selected.map((gameObject) => new DeleteGameObjectCommand(gameObject.getSpawnData())) }
	);
}

/** Takes a member out of the prefab. The part of this placed prefab stays as an object of its own. */
export function takeOut(recipe: IAssetRecipe, use: GameObject, member: IAssetMember, part: GameObject) {
	const { editorCore } = window.editor;
	const [copy] = editorCore.CopyObjects([part]);
	const ops = [{ op: 'removeMember', key: member.key }];

	copy.gameObjectTransferData.parentData = GameObjectParentData.GetRootParentData();
	editorCore.setPendingSelection(copy.gameObjectTransferData.guid);
	execute(recipe, ops, undoOpsOf(recipe, ops), 'Take out ' + memberName(member), {
		others: [copy],
		use: use.getSpawnData()
	});
}

export type AssetFields = NonNullable<IAssetMember['fields']>;

/** Gives a member other initial values. `field` is the one that the author changed. */
export function setAssetFields(recipe: IAssetRecipe, member: IAssetMember, fields: AssetFields, field: string) {
	const old: AssetFields = member.fields || {};
	const opsTo = (from: AssetFields, to: AssetFields) =>
		[...new Set([...Object.keys(from), ...Object.keys(to)])]
			.filter((name) => from[name] !== to[name])
			.map((name) => ({ op: to[name] ? 'setField' : 'clearField', key: member.key, field: name, ...to[name] }));

	execute(recipe, opsTo(old, fields), opsTo(fields, old), (fields[field] ? 'Set ' : 'Clear ') + field);
}

// A known name reads better in the recipe and the bake. FieldId on the server hashes it back.
function fieldOf(id: number): string | number {
	const name = hashName(id);
	return name.startsWith('0x') ? id : name;
}

function connectionOf(kind: ConnectionKind, source: ConnectionEndRef, target: ConnectionEndRef, targetType?: number) {
	const connection: IAssetConnection = {
		id: newKey(),
		kind,
		source: source.instanceGuid.toUpperCase(),
		sourceField: fieldOf(source.id),
		target: target.instanceGuid.toUpperCase(),
		targetField: fieldOf(target.id)
	};
	if (targetType !== undefined) connection.targetType = targetType;
	return connection;
}

function recipeConnection(recipe: IAssetRecipe, connection: BlueprintConnection): IAssetConnection {
	return effectiveOf(recipe).connections.find((c) => c.id === connection.key)!;
}

export function connectAssetMembers(
	recipe: IAssetRecipe,
	kind: ConnectionKind,
	source: ConnectionEndRef,
	target: ConnectionEndRef
) {
	const connection = connectionOf(kind, source, target);
	execute(
		recipe,
		[{ op: 'connect', connection }],
		[{ op: 'disconnect', id: connection.id }],
		'Add ' + kind + ' connection'
	);
}

export function disconnectAssetMembers(recipe: IAssetRecipe, connections: BlueprintConnection[]) {
	const old = connections.map((connection) => recipeConnection(recipe, connection));
	execute(
		recipe,
		old.map((connection) => ({ op: 'disconnect', id: connection.id })),
		old.map((connection) => ({ op: 'connect', connection })),
		'Remove connection'
	);
}

export function rewireAssetConnection(
	recipe: IAssetRecipe,
	connection: BlueprintConnection,
	source: ConnectionEndRef,
	target: ConnectionEndRef
) {
	const old = recipeConnection(recipe, connection);
	const next = connectionOf(old.kind, source, target, old.targetType);
	execute(
		recipe,
		[
			{ op: 'disconnect', id: old.id },
			{ op: 'connect', connection: next }
		],
		[
			{ op: 'disconnect', id: next.id },
			{ op: 'connect', connection: old }
		],
		'Rewire ' + old.kind + ' connection'
	);
}
