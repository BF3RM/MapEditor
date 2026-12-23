import * as Collections from 'typescript-collections';

import { Guid } from '@/script/types/Guid';
import Command from './libs/three/Command';
import SpawnGameObjectCommand from './commands/SpawnGameObjectCommand';
import BulkCommand from './commands/BulkCommand';
import DeleteGameObjectCommand from './commands/DeleteGameObjectCommand';
import History from './libs/three/History';
import GameContext from './modules/GameContext';
import VEXTInterface, { asList } from './modules/VEXT';

import { GameObjectParentData } from './types/GameObjectParentData';
import { BlueprintManager } from './modules/BlueprintManager';
import { EditorUI } from './modules/EditorUI';
import { SelectionGroup } from './types/SelectionGroup';
import { Config } from './modules/Config';
import { Blueprint } from './types/Blueprint';
import { THREEManager } from './modules/THREEManager';
import { EditorCore } from './EditorCore';
import { SpatialGameEntity } from './types/SpatialGameEntity';
import { CommandActionResult } from './types/CommandActionResult';
import { GameObjectTransferData } from './types/GameObjectTransferData';
import { GameObject } from './types/GameObject';
import { FrostbiteDataManager } from './modules/FrostbiteDataManager';
import { LinearTransform } from './types/primitives/LinearTransform';
import { Vec3 } from './types/primitives/Vec3';
import { CtrRef } from './types/CtrRef';
import { IPrefabDefinition, signals } from '@/script/modules/Signals';
import { GAMEOBJECT_ORIGIN, REALM } from '@/script/types/Enums';
import DisableGameObjectCommand from '@/script/commands/DisableGameObjectCommand';
import EnableGameObjectCommand from '@/script/commands/EnableGameObjectCommand';
import { Quat } from './types/primitives/Quat';
import { DEG2RAD } from 'three/src/math/MathUtils';
import { Euler } from 'three';
import { TerrainBrush } from './modules/TerrainBrush';

export default class Editor {
	public config = new Config();
	public editorCore = new EditorCore();
	public debug: boolean;
	public threeManager: THREEManager;
	public ui: EditorUI;
	public history = new History(this);
	public blueprintManager = new BlueprintManager();
	public gameContext = new GameContext();
	public fbdMan = new FrostbiteDataManager();
	/** Terrain mode: the brush, its settings and the strokes applied (modules/TerrainBrush.ts). */
	public terrainBrush = new TerrainBrush();

	public playerName: string;
	public gameObjects = new Collections.Dictionary<Guid, GameObject>();
	public favorites = new Collections.Dictionary<Guid, Blueprint>();

	public spatialGameEntities = new Map();
	public copy: SpawnGameObjectCommand[];

	public selectionGroup: SelectionGroup;
	public missingParent: Collections.Dictionary<Guid, GameObject[]>;
	public test: number = 0;

	constructor(debug: boolean = false) {
		this.debug = debug;
		this.ui = new EditorUI(debug);
		this.threeManager = new THREEManager(debug);

		// Commands
		signals.editor.Ready.connect(this.onEditorReady.bind(this));
		signals.blueprintSpawnInvoked.connect(this.onBlueprintSpawnInvoked.bind(this));
		signals.enabledGameObject.connect(this.onEnabledBlueprint.bind(this));
		signals.disabledGameObject.connect(this.onDisabledBlueprint.bind(this));

		signals.deletedGameObject.connect(this.onDeletedGameObject.bind(this));
		signals.setObjectName.connect(this.onSetObjectName.bind(this));
		signals.setTransform.connect(this.onSetTransform.bind(this));
		signals.setVariation.connect(this.onSetVariation.bind(this));

		// Messages

		signals.objectChanged.connect(this.onObjectChanged.bind(this));

		/*

			Internal variables

		 */
		// this.selected = [];

		this.playerName = '';

		this.copy = [];

		// Creates selection group and adds them to the scene
		this.selectionGroup = new SelectionGroup();
		this.threeManager.attachToScene(this.selectionGroup);

		this.missingParent = new Collections.Dictionary<Guid, GameObject[]>();
		this.Initialize();
	}

	public Initialize() {
		const scope = this;
		signals.editor.Initializing.emit(true);
		// Adds the chrome background and debug window
		if (this.debug) {
			this.setPlayerName('LocalPlayer');
		}
	}

	public onEditorReady() {
		signals.menuRegistered.emit(['Edit', 'Undo'], this.undo.bind(this));
		signals.menuRegistered.emit(['Edit', 'Redo'], this.redo.bind(this));
		signals.menuRegistered.emit(['Edit', '']); // Separator
		signals.menuRegistered.emit(['Edit', 'Cut'], this.Cut.bind(this));
		signals.menuRegistered.emit(['Edit', 'Copy'], this.Copy.bind(this));
		signals.menuRegistered.emit(['Edit', 'Paste'], this.Paste.bind(this));
		signals.menuRegistered.emit(['Edit', '']); // Separator
		signals.menuRegistered.emit(['Edit', 'Duplicate'], this.Duplicate.bind(this));
		signals.menuRegistered.emit(
			['Edit', 'Duplicate in a Row'],
			() => signals.duplicateInRowRequested.emit(),
			() => (this.selectionGroup.selectedGameObjects.length ? '' : 'Select an object first.')
		);
		signals.menuRegistered.emit(['Edit', 'Delete'], this.DeleteSelected.bind(this));
		// signals.menuRegistered.emit(['Edit', '']); // Separator
		if (this.debug) {
			// this.blueprintManager.registerBlueprints(GenerateBlueprints(100));
		} else {
			console.log('Sent event');
		}
	}

	private NotImplemented() {
		console.error('Not implemented');
	}

	public setPlayerName(name: string) {
		if (name === undefined) {
			window.LogError('Failed to set player name');
		} else {
			this.playerName = name;
		}
	}

	public getPlayerName() {
		return this.playerName;
	}

	public AddFavorite(blueprint: Blueprint) {
		this.favorites.setValue(blueprint.instanceGuid, blueprint);
		blueprint.SetFavorite(true);
		signals.favoriteAdded.emit(blueprint);
		signals.favoritesChanged.emit();
	}

	public RemoveFavorite(blueprint: Blueprint) {
		blueprint.SetFavorite(false);
		this.favorites.remove(blueprint.instanceGuid);
		signals.favoriteRemoved.emit(blueprint);
		signals.favoritesChanged.emit();
	}

	public Focus(guid: Guid) {
		let target: GameObject | SelectionGroup | undefined;
		if (guid) {
			target = this.getGameObjectByGuid(guid);
		} else {
			target = this.selectionGroup;
			if (target.selectedGameObjects.length === 0) {
				return;
			} // Nothing specified, nothing selected. skip.
		}
		if (target === undefined) {
			return;
		}
		this.threeManager.focus(target);
		signals.objectFocused.emit(target);
	}

	public MiniBrushRandomizedDuplicate() {
		const spawnTransform = this.editorCore.screenToWorldTransform.clone();
		const scaleRandomness = Math.random() / 2 - 0.25; // +- 0.25
		spawnTransform.scale = new Vec3(
			spawnTransform.scale.x + scaleRandomness,
			spawnTransform.scale.y + scaleRandomness,
			spawnTransform.scale.z + scaleRandomness
		);

		const bankRandomness = Math.random() * 10 - 5; // +- 5
		const rotationRandomness = Math.random() * 360 - 180; // +- 180

		const rotationQuat = new Quat().setFromEuler(
			new Euler(bankRandomness * DEG2RAD, rotationRandomness * DEG2RAD, bankRandomness * DEG2RAD)
		);

		spawnTransform.rotation = new Quat(rotationQuat.x, rotationQuat.y, rotationQuat.z, rotationQuat.w);

		const command = this.editorCore.CopySingleSelectedObjectTo(spawnTransform);
		this.DeselectAll();
		const commands: SpawnGameObjectCommand[] = [];
		commands.push(command);
		this.editorCore.PasteObjects(commands, command.name);
	}

	public Duplicate() {
		const commands = this.editorCore.CopySelectedObjects();
		this.DeselectAll();
		this.editorCore.PasteObjects(commands);
	}

	public DuplicateInRow(count: number, distance: Vec3, angles: Vec3) {
		const commands = this.editorCore.CopySelectedObjectsInRow(count, distance, angles);
		this.DeselectAll();
		this.editorCore.PasteObjects(commands, 'Duplicate in a row');
	}

	public Copy() {
		this.copy = this.editorCore.CopySelectedObjects();
	}

	public Paste() {
		this.DeselectAll();
		// Every paste spawns NEW objects. Re-executing the copied commands themselves sent the first paste's guids
		// again on every later paste: the second Ctrl+V made no object (vu-devenv mapeditor_check "copy + paste twice").
		const commands = (this.copy || []).map(
			(command: SpawnGameObjectCommand) => new SpawnGameObjectCommand(command.gameObjectTransferData.copy())
		);
		this.editorCore.PasteObjects(commands);
	}

	public Cut() {
		this.Copy();
		this.DeleteSelected();
	}

	public SpawnBlueprint(
		blueprint: Blueprint,
		transform?: LinearTransform,
		variation?: number,
		parentData?: GameObjectParentData
	) {
		if (blueprint == null) {
			window.LogError('Tried to spawn a nonexistent blueprint');
			return false;
		}

		if (transform === undefined) {
			transform = this.editorCore.getRaycastTransform();
		}

		if (variation === undefined) {
			variation = blueprint.getDefaultVariation();
		}
		if (parentData === undefined) {
			parentData = GameObjectParentData.GetRootParentData();
		}

		// Spawn blueprint
		// window.Log(LOGLEVEL.VERBOSE, 'Spawning blueprint: ' + blueprint.instanceGuid);
		const gameObjectTransferData = new GameObjectTransferData({
			guid: Guid.create(),
			name: blueprint.name,
			parentData,
			blueprintCtrRef: blueprint.getCtrRef(),
			transform,
			variation,
			isDeleted: false,
			isEnabled: true
		});

		this.DeselectAll();
		this.editorCore.setPendingSelection(gameObjectTransferData.guid);

		this.execute(new SpawnGameObjectCommand(gameObjectTransferData));
	}

	/** Places a new use of a prefab with its first member, the pivot, at transform. */
	public PlacePrefab({ name, version, data }: IPrefabDefinition, transform: LinearTransform) {
		const pivot = transform.toMatrix();
		const commands = asList(data?.members).map((member) => {
			const localMatrix = LinearTransform.setFromTable(member.localTransform).toMatrix();

			return new SpawnGameObjectCommand(
				new GameObjectTransferData({
					guid: Guid.create(),
					name: member.name,
					parentData: GameObjectParentData.GetRootParentData(),
					blueprintCtrRef: new CtrRef().setFromTable(member.blueprintCtrRef),
					transform: new LinearTransform().setFromMatrix(localMatrix.premultiply(pivot)),
					variation: member.variation,
					overrides: member.overrides,
					isDeleted: false,
					isEnabled: member.isEnabled,
					// PasteObjects gives the use its id.
					prefab: { name, instanceId: '', member: member.member, version }
				})
			);
		});

		this.DeselectAll();
		this.editorCore.PasteObjects(commands, 'Place prefab ' + name);
	}

	public UpdateGameObjectRealm(guidString: string, realm: REALM) {
		const guid: Guid = new Guid(guidString);
		const go = this.getGameObjectByGuid(guid);
		if (go) {
			go.setRealm(realm);
		} else {
			console.error("Tried updating realm of a gameobject that doesn't exist. Guid: " + guidString);
		}
	}

	public DeleteSelected() {
		const scope = this;
		const commands: Command[] = [];
		this.selectionGroup.selectedGameObjects.forEach((selectedGameObject) => {
			if (selectedGameObject) {
				commands.push(new DeleteGameObjectCommand(selectedGameObject.getSpawnData()));
			}
		});

		if (commands.length > 0) {
			scope.execute(new BulkCommand(commands));
		}
	}

	public Enable(guid: Guid) {
		this.execute(new EnableGameObjectCommand(this.getGameObjectByGuid(guid)!.getGameObjectTransferData()));
	}

	public Disable(guid: Guid) {
		this.execute(new DisableGameObjectCommand(this.getGameObjectByGuid(guid)!.getGameObjectTransferData()));
	}

	public ToggleRaycastEnabled(guid: Guid, enabled: boolean) {
		const go = this.getGameObjectByGuid(guid);
		if (go) {
			go.raycastEnabled = enabled;
		}
	}

	public getGameObjectByGuidStr(s: string) {
		return this.getGameObjectByGuid(new Guid(s));
	}

	public getGameObjectByGuid(guid: Guid) {
		return this.gameObjects.getValue(guid);
	}

	public setRaycastPosition(pos: Vec3) {
		this.editorCore.raycastTransform.trans = pos;
	}

	public setScreenToWorldPosition(pos: Vec3) {
		this.editorCore.screenToWorldTransform.trans = pos;
	}

	public setUpdating(value: boolean) {
		this.editorCore.setUpdating(value);
	}

	/*

		Commands

	*/
	public Select(guid: Guid, multiSelection: boolean, scrollTo: boolean = false) {
		this.editorCore.select(guid, multiSelection, scrollTo);
	}

	public SelectMultiple(guids: Guid[]) {
		guids.forEach((guid: Guid) => {
			this.editorCore.select(guid, true);
		});
	}

	public Deselect(guid: Guid) {
		this.editorCore.deselect(guid);
	}

	public DeselectAll() {
		editor.Select(Guid.createEmpty(), false); // Deselects everything.
	}

	public onSetObjectName(commandActionResult: CommandActionResult) {
		const gameObjectTransferData = commandActionResult.gameObjectTransferData as GameObjectTransferData;
		const gameObject = this.editorCore.getGameObjectFromGameObjectTransferData(
			gameObjectTransferData,
			'onSetObjectName'
		);
		if (gameObject !== undefined) {
			gameObject.setName(gameObjectTransferData.name);
			gameObject.origin = gameObjectTransferData.origin;
		}
	}

	public onSetTransform(commandActionResult: CommandActionResult) {
		const gameObjectTransferData = commandActionResult.gameObjectTransferData as GameObjectTransferData;
		const gameObject = this.editorCore.getGameObjectFromGameObjectTransferData(
			gameObjectTransferData,
			'onSetTransform'
		);

		if (gameObject !== undefined) {
			gameObject.setTransform(gameObjectTransferData.transform);
			gameObject.origin = gameObjectTransferData.origin;

			if (gameObject.parent) {
				gameObject.parent.updateMatrixWorld();
			}

			if (this.selectionGroup.isSelected(gameObject)) {
				this.selectionGroup.RefreshTransform();
				// Gameface port: re-sync the native gizmo centre after any transform
				// command applies (undo/redo, inspector, network) -- otherwise the
				// gizmo lags at its old spot until the object is re-clicked.
				this.threeManager.pushGizmoCenter();
			}
		}

		this.threeManager.setPendingRender();
	}

	public onSetVariation(commandActionResult: CommandActionResult) {
		const gameObjectTransferData = commandActionResult.gameObjectTransferData as GameObjectTransferData;
		const gameObject = this.editorCore.getGameObjectFromGameObjectTransferData(
			gameObjectTransferData,
			'onSetVariation'
		);
		if (gameObject) {
			gameObject.setVariation(gameObjectTransferData.variation);
		}
	}

	public onDeletedGameObject(commandActionResult: CommandActionResult) {
		const gameObjectTransferData = commandActionResult.gameObjectTransferData as GameObjectTransferData;
		const gameObjectGuid = gameObjectTransferData.guid;
		const gameObject = this.gameObjects.getValue(gameObjectGuid);

		if (gameObject === undefined) {
			return;
		}

		if (gameObject.selected) {
			this.selectionGroup.deselect(gameObject);
		}

		if (gameObjectTransferData.isDeleted) {
			gameObject.leavePrefab();
		}

		// Delete GameObject descendants and their SpatialGameEntities
		gameObject.getAllChildren().forEach((go) => {
			go.children.forEach((child) => {
				if (child instanceof SpatialGameEntity) {
					this.spatialGameEntities.delete(child.instanceId);
					child.Delete();
				}
			});
			this.gameObjects.remove(go.guid);
			this.threeManager.deleteObject(go);
		});

		// Delete children SpatialGameEntities
		gameObject.children.forEach((child) => {
			if (child instanceof SpatialGameEntity) {
				this.spatialGameEntities.delete(child.instanceId);
				child.Delete();
			}
		});

		this.threeManager.deleteObject(gameObject);
		this.gameObjects.remove(gameObjectGuid);

		if (this.selectionGroup.selectedGameObjects.length === 0) {
			this.threeManager.hideGizmo();
		}

		this.threeManager.setPendingRender();
		console.log('Deleted blueprint: ' + gameObject.name);
	}

	// TODO: Move logic to GameContext
	/**
	 * Refresh an existing GameObject after the ext re-instantiated it under the SAME editor guid
	 * (EBX override applied to a per-instance blueprint clone, or a variation change). The entity
	 * instanceIds are new, so swap the SpatialGameEntity children for fresh ones (tearing the old
	 * ones down through InstanceManager so AABB instances aren't leaked) and carry the updated
	 * overrides. Keeps selection intact, so editing a field doesn't drop your selection.
	 */
	private refreshRespawnedGameObject(gameObject: GameObject, transferData: GameObjectTransferData) {
		const wasSelected = gameObject.selected;

		// Drop the stale AABB boxes (their entities no longer exist).
		gameObject.children
			.filter((child) => child instanceof SpatialGameEntity)
			.forEach((child) => {
				const spatial = child as SpatialGameEntity;
				this.spatialGameEntities.delete(spatial.instanceId);
				spatial.Delete();
				gameObject.remove(spatial);
			});

		// Rebuild them from the new entity set.
		gameObject.gameEntitiesData = transferData.gameEntities || [];
		for (const entityData of gameObject.gameEntitiesData) {
			if (entityData.isSpatial) {
				const gameEntity = new SpatialGameEntity(
					entityData.instanceId,
					entityData.initiatorRef,
					entityData.aabb
				);
				gameObject.add(gameEntity);
				this.spatialGameEntities.set(entityData.instanceId, gameEntity);
			}
		}
		gameObject.updateMatrixWorld();

		if (transferData.overrides) {
			gameObject.setOverrides(transferData.overrides);
		}
		if (gameObject.origin !== transferData.origin) {
			gameObject.origin = transferData.origin;
			// A load puts a changed part of a prefab in place of the prefab's own part.
			gameObject.setTransform(transferData.transform);
		}
		// A respawn carries the prefab tag the ext re-adopted (or none, after a prefab is deleted).
		gameObject.prefab = transferData.prefab;

		if (wasSelected) {
			gameObject.onSelect();
		}
	}

	public onSpawnedGameObject(commandActionResult: CommandActionResult) {
		return new Promise((resolve, reject) => {
			const scope = this;
			const gameObjectTransferData = commandActionResult.gameObjectTransferData;
			const gameObjectGuid = gameObjectTransferData.guid;

			const existing = this.gameObjects.getValue(gameObjectGuid);
			if (existing) {
				// A spawn for a guid we already track is a RE-INSTANTIATION, not a duplicate: the
				// ext deletes + respawns an object under the same editor guid when an EBX override
				// is applied (per-instance clone) or a variation changes. Treating it as an error
				// left the WebUI holding stale SpatialGameEntities (the old entity instanceIds no
				// longer exist) and spammed the console — 71 errors in seconds while dragging a
				// field, which is what froze the client. Refresh in place instead.
				this.refreshRespawnedGameObject(existing, gameObjectTransferData);
				signals.spawnedGameObject.emit(commandActionResult);
				resolve(existing);
				return;
			}

			const parentGuid = gameObjectTransferData.parentData.guid;
			const gameObject = GameObject.CreateWithTransferData(gameObjectTransferData);

			for (const gameEntityData of gameObjectTransferData.gameEntities) {
				const entityData = gameEntityData;

				if (entityData.isSpatial) {
					const gameEntity = new SpatialGameEntity(
						entityData.instanceId,
						entityData.initiatorRef,
						entityData.aabb
					);
					gameObject.add(gameEntity);
					gameObject.updateMatrixWorld(); // update matrix and their children's
					this.spatialGameEntities.set(entityData.instanceId, gameEntity);
				}
			}

			this.gameObjects.setValue(gameObjectGuid, gameObject);
			// If the parent is the leveldata, ignore all this
			// todo: make an entry for the leveldata itself maybe?

			// Allows children to be spawned before parents, and then added to the appropriate parent.
			if (!scope.gameContext.levelData.containsKey(parentGuid)) {
				// Parent doesnt exists yet
				if (!this.gameObjects.containsKey(parentGuid)) {
					let parent = this.missingParent.getValue(parentGuid);
					if (parent === undefined) {
						this.missingParent.setValue(parentGuid, []);
						parent = this.missingParent.getValue(parentGuid);
					}
					if (parent !== undefined) {
						// hack to suppress compiler warnings.
						parent.push(gameObject);
					}
				} else {
					// Parent already exists
					const parent = this.gameObjects.getValue(parentGuid);
					if (parent !== undefined) {
						parent.attach(gameObject);
						parent.deletedParts = parent.deletedParts.filter((part) => !part.guid.equals(gameObjectGuid));
					}
				}

				if (this.missingParent.containsKey(gameObjectGuid)) {
					const missingParent = this.missingParent.getValue(gameObjectGuid);
					if (missingParent !== undefined) {
						missingParent.forEach((child) => {
							gameObject.attach(child);
						});
					}
					this.missingParent.remove(gameObjectGuid);
				}
			}

			signals.spawnedGameObject.emit(commandActionResult);

			// Make selection happen after all signals have been handled
			if (!window.vext.executing) {
				this.editorCore.selectPendingSelections();
			}
		});
	}

	public onBlueprintSpawnInvoked(commandActionResult: CommandActionResult) {
		console.log(
			'Successfully invoke spawning of blueprint: ' +
				commandActionResult.gameObjectTransferData.name +
				' | ' +
				commandActionResult.gameObjectTransferData.guid
		);
	}

	public onEnabledBlueprint(commandActionResult: CommandActionResult) {
		const gameObject = this.getGameObjectByGuid(commandActionResult.gameObjectTransferData.guid);

		if (gameObject == null) {
			window.LogError("Attempted to enable a GameObject that doesn't exist");
			return;
		}

		const removeFromHierarchy = commandActionResult.gameObjectTransferData.isDeleted;
		gameObject.Enable(); // removeFromHierarchy);
		gameObject.origin = commandActionResult.gameObjectTransferData.origin;
	}

	public onDisabledBlueprint(commandActionResult: CommandActionResult) {
		const gameObject = this.getGameObjectByGuid(commandActionResult.gameObjectTransferData.guid);

		if (gameObject == null) {
			window.LogError("Attempted to disable a GameObject that doesn't exist");
			return;
		}

		const isDeletedVanillaObject = commandActionResult.gameObjectTransferData.isDeleted;
		gameObject.Disable(); // isDeletedVanillaObject:);
		gameObject.origin = commandActionResult.gameObjectTransferData.origin;
	}

	public onObjectChanged(object: GameObject) {
		this.editorCore.addPending(object.guid, object);
	}

	/*

		History

	 */

	public execute(cmd: Command, optionalName?: string) {
		this.history.execute(cmd, optionalName);
	}

	public undo() {
		this.history.undo();
	}

	public redo() {
		this.history.redo();
	}
}
window.addEventListener('resize', () => {
	signals.windowResized.emit();
});
