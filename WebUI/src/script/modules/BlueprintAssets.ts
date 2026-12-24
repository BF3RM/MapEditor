/**
 * Shows and edits an editor-authored asset (ext/Server/AssetManager.lua) in the Blueprint editor.
 *
 * An asset has no partition: its recipe is the source. Members are the components and child
 * blueprints, keyed by `key`, and connections join two members by key. Every edit is an
 * EditAssetCommand whose undo ops are built here from the recipe as it was before the edit.
 */
import Vue from 'vue';
import EditAssetCommand from '@/script/commands/EditAssetCommand';
import SpawnGameObjectCommand from '@/script/commands/SpawnGameObjectCommand';
import { ListAssetsMessage } from '@/script/messages/MessagesIndex';
import { IAssetConnection, IAssetMember, IAssetRecipe, IAssetVersion, signals } from '@/script/modules/Signals';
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
	hashName,
	idOf
} from '@/script/modules/BlueprintConnections';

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

/** Places one instance of an asset. */
export function placeAssetCommand(recipe: IAssetRecipe, transform: LinearTransform) {
	const name = assetPrefix + recipe.name;

	return new SpawnGameObjectCommand(
		new GameObjectTransferData({
			guid: Guid.create(),
			name,
			parentData: GameObjectParentData.GetRootParentData(),
			blueprintCtrRef: new CtrRef(
				'SpatialPrefabBlueprint',
				name,
				new Guid(recipe.partitionGuid),
				new Guid(recipe.guid)
			),
			transform,
			variation: 0,
			isDeleted: false,
			isEnabled: true
		})
	);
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

function memberName(member: IAssetMember) {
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

function execute(recipe: IAssetRecipe, ops: any[], undoOps: any[], name: string) {
	window.editor.execute(new EditAssetCommand(recipe.name, ops, undoOps, name));
}

/** Gives an asset the content of a kept version, as its newest version. */
export function goBackToVersion(recipe: IAssetRecipe, version: number) {
	execute(
		recipe,
		[{ op: 'goBack', version }],
		[{ op: 'goBack', version: recipe.version }],
		'Go back to version ' + version
	);
}

/** Adds a component or child blueprint and returns its node id. */
export function addAssetMember(recipe: IAssetRecipe, member: Omit<IAssetMember, 'key'>): string {
	const key = newKey();
	execute(
		recipe,
		[{ op: 'addMember', member: { ...member, key } }],
		[{ op: 'removeMember', key }],
		'Add ' + memberName(member as IAssetMember)
	);
	return key.toLowerCase();
}

export function duplicateAssetMember(recipe: IAssetRecipe, member: IAssetMember): string {
	const copy = JSON.parse(JSON.stringify(member));
	delete copy.key;
	return addAssetMember(recipe, copy);
}

/**
 * The server drops the members' connections with them. Undo puts the members back at their indices, the lowest first,
 * then the connections.
 */
export function removeAssetMembers(recipe: IAssetRecipe, removed: IAssetMember[]) {
	const { members, connections } = effectiveOf(recipe);
	const wires = connections.filter((c) =>
		removed.some((member) => sameKey(c.source, member.key) || sameKey(c.target, member.key))
	);
	const added = members
		.map((member, i) => ({ op: 'addMember', member, index: i + 1 }))
		.filter(({ member }) => removed.includes(member));

	execute(
		recipe,
		removed.map((member) => ({ op: 'removeMember', key: member.key })),
		[...added, ...wires.map((connection) => ({ op: 'connect', connection }))],
		'Remove ' + (removed.length === 1 ? memberName(removed[0]) : removed.length + ' components')
	);
}

export interface AssetFieldValue {
	type: string;
	value: any;
}

/** Sets a member's initial value, or clears it when `leaf` is null. */
export function setAssetField(recipe: IAssetRecipe, member: IAssetMember, field: string, leaf: AssetFieldValue | null) {
	const old = member.fields && member.fields[field];
	const set = (value: AssetFieldValue) => ({
		op: 'setField',
		key: member.key,
		field,
		type: value.type,
		value: value.value
	});
	const clear = { op: 'clearField', key: member.key, field };

	execute(recipe, [leaf ? set(leaf) : clear], [old ? set(old) : clear], (leaf ? 'Set ' : 'Clear ') + field);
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
