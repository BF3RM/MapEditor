import { GameObjectTransferData, IPrefabTag } from '@/script/types/GameObjectTransferData';
import { MoveObjectMessage } from '@/script/messages/MoveObjectMessage';
import { Guid } from '@/script/types/Guid';
import { CtrRef } from '@/script/types/CtrRef';
import { GameObjectParentData } from '@/script/types/GameObjectParentData';
import { GameEntityData } from '@/script/types/GameEntityData';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { signals } from '@/script/modules/Signals';
import * as THREE from 'three';
import { IGameEntity } from '@/script/interfaces/IGameEntity';
import { GAMEOBJECT_ORIGIN, REALM } from '@/script/types/Enums';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { addToTree, describe, IEbxRecord } from '@/script/modules/StructuralOverrides';
import { SpatialGameEntity } from './SpatialGameEntity';
import { Vec2 } from '@/script/types/primitives/Vec2';
import { Vec3 } from '@/script/types/primitives/Vec3';
import { Vec4 } from '@/script/types/primitives/Vec4';

/**
	GameObjects dont have meshes, instead they have GameEntities that hold the AABBs. When a GameObject is hidden we set
	their GameEntities to visible = false. GameObjects should always be visible as we want to render their children even
	when the parent is hidden. Renderer ignores an object if its visible flag is false, so it would ignore their children.
 */
// The ext sends vector values as plain tables. The value controls clone what they show, so a plain table renders nothing.
const TABLE_TYPES: Partial<Record<string, (table: any) => any>> = {
	Vec2: (table) => new Vec2().setFromTable(table),
	Vec3: (table) => Vec3.setFromTable(table),
	Vec4: (table) => Vec4.setFromTable(table),
	LinearTransform: (table) => LinearTransform.setFromTable(table)
};

export function typedTable(type: string, value: any) {
	const fromTable = TABLE_TYPES[type];
	const plain = value && typeof value === 'object' && typeof value.clone !== 'function';
	return fromTable && plain ? fromTable(value) : value;
}

function recordMap(records: { [id: string]: IEbxRecord } | IEbxRecord[] | undefined) {
	const out: { [id: string]: IEbxRecord } = {};
	for (const record of Object.values(records || {})) {
		out[record.id] = record;
	}
	return out;
}

export class GameObject extends THREE.Object3D implements IGameEntity {
	/**
	 * True when THREE is the only renderer (the standalone browser editor), so objects carry real
	 * geometry and must stay visible.
	 *
	 * In-game `visible` does not mean "draw this object" -- objects have no geometry there, the
	 * engine draws the world, and the flag gates the AABB outline that marks a selection. So the
	 * default is false and deselecting hides it again. With meshes attached, that same flag would
	 * blank the level, and hiding a parent would blank its children with it.
	 */
	public static renderGeometry = false;

	public guid: Guid;

	// Holds the transform of the last client update. It doesn't update if its a web-only move (like moving before releasing left-click)
	public transform: LinearTransform;
	public parentData: GameObjectParentData;
	public blueprintCtrRef: CtrRef;
	public variation: number;
	public gameEntitiesData: GameEntityData[];
	public origin: GAMEOBJECT_ORIGIN;
	public selected: boolean = false;
	public highlighted: boolean = false;
	private _enabled: boolean = true;
	private _raycastEnabled: boolean = true;
	public declare parent: GameObject;
	public isUserModified: boolean;
	/** Placed but deliberately not instantiated (GH #394): no engine entities behind it. */
	public isPlaceholder = false;
	public isMadeInPlay = false;
	public originalRef: CtrRef | undefined;
	/** The parts of this placed prefab that the author deleted. */
	public deletedParts: GameObjectTransferData[] = [];
	/** This instance's own EbxEdits records, by id. */
	public overrides: { [id: string]: IEbxRecord } = {};
	/** The records that the ext holds. `overrides` is ahead of them until the ext has answered every step. */
	private heldOverrides: { [id: string]: IEbxRecord } = {};
	public unansweredSteps = 0;
	/**
	 * The shared records of this object's blueprint (Apply to Blueprint): every instance of it has them, under its
	 * own `overrides`.
	 */
	public blueprintOverrides: { [id: string]: IEbxRecord } = {};
	public realm: REALM;
	/** Editor prefab membership, or undefined for a free object. Set by the ext, never locally. */
	public prefab?: IPrefabTag;

	public get localTransform(): LinearTransform {
		if (this.parent) {
			const parentWorldInverse = new THREE.Matrix4().copy(this.parent.matrixWorld).invert();
			return new LinearTransform().setFromMatrix(
				new THREE.Matrix4().multiplyMatrices(parentWorldInverse, this.matrixWorld)
			);
		} else {
			return new LinearTransform().setFromMatrix(this.matrixWorld);
		}
	}

	public set localTransform(newValue: LinearTransform) {
		this.matrix = newValue.toMatrix();
	}

	constructor(
		guid: Guid = Guid.create(),
		name: string = 'Unnamed GameObject',
		transform: LinearTransform = new LinearTransform(),
		parentData: GameObjectParentData = new GameObjectParentData(),
		blueprintCtrRef: CtrRef = new CtrRef(),
		variation: number = 0,
		gameEntities: GameEntityData[] = [],
		origin: GAMEOBJECT_ORIGIN = GAMEOBJECT_ORIGIN.CUSTOM,
		isUserModified: boolean = false,
		originalRef: CtrRef | undefined = undefined,
		realm: REALM = REALM.CLIENT_AND_SERVER,
		overrides: { [id: string]: IEbxRecord } = {},
		isPlaceholder: boolean = false,
		blueprintOverrides: { [id: string]: IEbxRecord } = {},
		prefab?: IPrefabTag,
		isMadeInPlay: boolean = false
	) {
		super();
		this.guid = guid;
		this.name = name;
		this.transform = transform;
		this.parentData = parentData;
		this.blueprintCtrRef = blueprintCtrRef;
		this.variation = variation;
		this.children = [];
		this.gameEntitiesData = gameEntities;
		this.origin = origin;

		this.matrixAutoUpdate = false;
		this.visible = GameObject.renderGeometry;
		this.isUserModified = isUserModified;
		this.isPlaceholder = isPlaceholder;
		this.isMadeInPlay = isMadeInPlay;
		this.originalRef = originalRef;
		this.realm = realm;
		this.prefab = prefab;
		this.setOverrides(overrides);
		this.setBlueprintOverrides(blueprintOverrides);

		this.setWorldMatrix(this.transform.toMatrix(), true);
		// Update the matrix after initialization.
		this.updateMatrix();
	}

	public get partition(): Promise<FBPartition> | null {
		// registerPartition = get-or-create: returns the preloaded partition, or lazily
		// registers one so its data still loads. Avoids the null -> stuck-loading path.
		const partition = window.editor.fbdMan.registerPartition(
			this.blueprintCtrRef.name,
			this.blueprintCtrRef.partitionGuid
		);
		if (!partition) {
			return null;
		}
		return partition.data.then((res) => {
			return partition;
		});
	}

	public static CreateWithTransferData(gameObjectTransferData: GameObjectTransferData) {
		return new this(
			gameObjectTransferData.guid,
			gameObjectTransferData.name,
			gameObjectTransferData.transform,
			gameObjectTransferData.parentData,
			gameObjectTransferData.blueprintCtrRef,
			gameObjectTransferData.variation,
			gameObjectTransferData.gameEntities,
			gameObjectTransferData.origin,
			gameObjectTransferData.isUserModified,
			gameObjectTransferData.originalRef,
			gameObjectTransferData.realm,
			gameObjectTransferData.overrides,
			gameObjectTransferData.isPlaceholder,
			gameObjectTransferData.blueprintOverrides,
			gameObjectTransferData.prefab,
			gameObjectTransferData.isMadeInPlay
		);
	}

	public descendantOf(parentGameObject: GameObject): boolean {
		if (!this.parent || this.parent.type === 'Scene') {
			return false;
		}
		if (this.parent === parentGameObject) {
			return true;
		}

		for (const child of this.children) {
			if (child.constructor !== GameObject) continue;

			if ((child as GameObject).descendantOf(parentGameObject)) {
				return true;
			}
		}

		return false;
	}

	public getCleanName() {
		return this.name.replace(/^.*[\\/]/, '');
	}

	public hasMoved() {
		return !this.transform.toMatrix().equals(this.matrixWorld);
	}

	public getGameObjectTransferData() {
		return new GameObjectTransferData({
			guid: this.guid,
			name: this.name,
			blueprintCtrRef: this.blueprintCtrRef,
			parentData: this.parentData,
			origin: this.origin,
			transform: this.transform,
			variation: this.variation,
			overrides: this.overrides,
			realm: this.realm
		});
	}

	/** The transfer data that places this object again, with the parts of it that the author changed. */
	public getSpawnData() {
		const data = this.getGameObjectTransferData();

		if (this.origin === GAMEOBJECT_ORIGIN.CUSTOM) {
			const descendants = this.getDescendants();
			const changedParts = descendants
				.filter((part) => part.origin === GAMEOBJECT_ORIGIN.CUSTOM)
				.map((part) => {
					const partData = part.getGameObjectTransferData();
					partData.isEnabled = part.enabled || !this.enabled;
					return partData;
				});
			const deletedParts = [this, ...descendants].flatMap((part) => part.deletedParts);
			data.parts = [...changedParts, ...deletedParts];
		}

		return data;
	}

	/** The game objects below this one, outer ones first. */
	private getDescendants(): GameObject[] {
		return this.children.flatMap((child) =>
			child instanceof GameObject ? [child, ...child.getDescendants()] : []
		);
	}

	/** Remembers that the author deleted this object from the placed prefab that it belongs to. */
	public leavePrefab() {
		const isPart = this.origin === GAMEOBJECT_ORIGIN.CUSTOM || this.origin === GAMEOBJECT_ORIGIN.CUSTOM_CHILD;

		if (isPart && this.originalRef?.instanceGuid.isEmpty() === false && this.parent instanceof GameObject) {
			this.parent.deletedParts.push(
				new GameObjectTransferData({ ...this.getGameObjectTransferData(), isDeleted: true })
			);
		}
	}

	public getAllChildren(): GameObject[] {
		const out = [] as GameObject[];
		this.children.forEach((go) => {
			if (go instanceof GameObject) {
				// console.log(go);
				out.push(go);
				out.concat(go.getAllChildren());
			}
		});
		return out;
	}

	public getChanges() {
		const scope = this;
		const changes: any = {};
		// Add more realtime-updates here.
		if (scope.hasMoved()) {
			const gameObjectTransferData = new GameObjectTransferData({
				guid: scope.guid,
				transform: new LinearTransform().setFromMatrix(scope.matrixWorld)
			});

			changes.transform = new MoveObjectMessage(gameObjectTransferData);
		}

		if (Object.keys(changes).length === 0) {
			return false;
		}

		return changes;
	}

	/**
	 * Updates GameObjects' transforms and SpatialGameEntities' matrices.
	 */
	public updateChildrenMatrices(updateTransform: boolean) {
		if (updateTransform) {
			this.transform = new LinearTransform().setFromMatrix(this.matrixWorld);
		}

		for (const child of this.children) {
			// children is THREE's list, so it holds this object's entity meshes as well as its
			// child GameObjects, and only a GameObject has this method. Guarding it matches
			// descendantOf() above; without it the render loop threw
			// "child.updateChildrenMatrices is not a function" on every frame for any object that
			// actually has children -- which became every parent once the scene tree started
			// nesting again instead of listing everything flat under Vanilla.
			if (child.constructor !== GameObject) continue;

			(child as GameObject).updateChildrenMatrices(updateTransform);
		}
	}

	/**
	 * Translates world matrix to local in order to set the matrix.
	 */
	public setWorldMatrix(worldMatrix: THREE.Matrix4, updateTransform: boolean) {
		// Move respective to the parent if it has one
		if (this.parent) {
			// Calculate local transform.
			const parentWorldInverse = new THREE.Matrix4();
			parentWorldInverse.copy(this.parent.matrixWorld).invert();
			worldMatrix.multiplyMatrices(parentWorldInverse, worldMatrix);
		}

		worldMatrix.decompose(this.position, this.quaternion, this.scale);
		this.updateMatrix(); // Matrix will be updated in next render call.
		this.updateMatrixWorld(true);
		// Update matrices of spatial entities and update gameobjects' transforms if it's not
		// a web-only change after the matrix is recalculated in the next frame
		editor.threeManager.nextFrame(() => {
			this.updateChildrenMatrices(updateTransform);
		});
	}

	public setTransform(linearTransform: LinearTransform) {
		this.setWorldMatrix(linearTransform.toMatrix(), true);
		editor.threeManager.setPendingRender();
		editor.threeManager.nextFrame(() => signals.objectChanged.emit(this, 'transform', linearTransform));
	}

	// An empty Lua table arrives as [].
	public setOverrides(overrides: { [id: string]: IEbxRecord } | IEbxRecord[]) {
		this.heldOverrides = recordMap(overrides);
		if (this.unansweredSteps === 0) {
			this.overrides = this.heldOverrides;
		}
	}

	// The ext answers Apply to Blueprint the same way, and those commands are not counted.
	public stepAnswered() {
		this.unansweredSteps = Math.max(0, this.unansweredSteps - 1);
		this.setOverrides(this.heldOverrides);
	}

	public setBlueprintOverrides(overrides: { [id: string]: IEbxRecord } | IEbxRecord[]) {
		this.blueprintOverrides = recordMap(overrides);
	}

	public setOverride(id: string, record: IEbxRecord | null) {
		const next = { ...this.overrides };
		if (record) {
			next[id] = record;
		} else {
			delete next[id];
		}
		this.overrides = next;
	}

	public ApplyOverrides() {}

	public get overrideSummary(): { id: string; path: string; label: string; newValue: any; oldValue: any }[] {
		return Object.values(this.overrides).map((record) => ({ id: record.id, ...describe(record) }));
	}

	/** Adds and removes (component, connection and parameter adds) recorded on this object. */
	public get structuralOverrides(): IEbxRecord[] {
		return Object.values(this.overrides).filter((record) => record.op !== 'set');
	}

	public get blueprintOverrideSummary(): { id: string; path: string; label: string; newValue: any }[] {
		return Object.values(this.blueprintOverrides).map((record) => ({ id: record.id, ...describe(record) }));
	}

	public setName(name: string) {
		this.name = name;
		signals.objectChanged.emit(this, 'name', name);
	}

	public setVariation(key: number) {
		this.variation = key;
		signals.objectChanged.emit(this, 'variation', key);
	}

	public setRealm(realm: REALM) {
		this.realm = realm;
		signals.objectChanged.emit(this, 'realm', realm);
	}

	public getLinearTransform() {
		new LinearTransform().setFromMatrix(this.matrixWorld);
	}

	set raycastEnabled(value: boolean) {
		for (const child of this.children) {
			if (child instanceof GameObject) {
				child.raycastEnabled = value;
			}
		}
		this._raycastEnabled = value;
		signals.objectChanged.emit(this, 'raycastEnabled', this.raycastEnabled);
	}

	get raycastEnabled() {
		return this._raycastEnabled;
	}

	public Enable() {
		for (const child of this.children) {
			if (child instanceof GameObject) {
				child.Enable();
			}
		}
		this._enabled = true;
		signals.objectChanged.emit(this, 'enabled', this.enabled);
	}

	public Disable() {
		for (const child of this.children) {
			if (child instanceof GameObject) {
				child.Disable();
			}
		}
		this._enabled = false;
		signals.objectChanged.emit(this, 'enabled', this.enabled);
	}

	get enabled() {
		return this._enabled;
	}

	/**
	 * Children that take part in selection and highlighting.
	 *
	 * Standalone, a GameObject also carries its rendered geometry as a child, and a glTF Group is
	 * not an IGameEntity -- calling onSelect on it throws ("go.onUnhighlight is not a function"),
	 * which took selection out entirely. In-game every child is an entity and this filters nothing.
	 */
	private entityChildren(): IGameEntity[] {
		return this.children.filter(
			(child) => typeof (child as unknown as IGameEntity).onSelect === 'function'
		) as unknown as IGameEntity[];
	}

	onSelect() {
		this.selected = true;
		this.visible = true;
		this.makeParentsVisible();
		this.entityChildren().forEach((go) => go.onSelect());
	}

	onDeselect() {
		this.selected = false;
		this.visible = GameObject.renderGeometry;
		this.makeParentsInvisible();
		this.entityChildren().forEach((go) => go.onDeselect());
	}

	onHighlight() {
		if (this.selected) return;
		this.highlighted = true;
		this.visible = true;
		this.makeParentsVisible();
		this.entityChildren().forEach((go) => go.onHighlight());
	}

	onUnhighlight() {
		if (this.selected) return;
		this.highlighted = false;
		this.visible = GameObject.renderGeometry;
		this.makeParentsInvisible();
		this.entityChildren().forEach((go) => go.onUnhighlight());
	}

	makeParentsInvisible() {
		if (this.parent !== null && this.parent.constructor === GameObject) {
			this.parent.visible = GameObject.renderGeometry;
			this.parent.makeParentsInvisible();
		}
		editor.selectionGroup.makeParentsVisible();
	}

	makeParentsVisible() {
		if (this.parent !== null && this.parent.constructor === GameObject) {
			this.parent.visible = true;
			this.parent.makeParentsVisible();
		}
	}

	public get EBXOverrides(): any {
		const out: any = {};
		for (const record of Object.values(this.overrides)) {
			addToTree(out, record.path, { ...record, value: typedTable(record.type || '', record.value) });
		}
		if (this.blueprintCtrRef.typeName === 'PrefabBlueprint') {
			return out.objects;
		}
		return out.object;
	}

	public isSelectableWithRaycast(): boolean {
		if (this.name === 'Gameplay/Logic/ShowRoom' || !this.raycastEnabled) {
			return false;
		}

		return true;
	}
}
