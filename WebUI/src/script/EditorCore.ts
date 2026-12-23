import { Euler, Matrix4 } from 'three';
import { DEG2RAD } from 'three/src/math/MathUtils';
import { LinearTransform } from './types/primitives/LinearTransform';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { Blueprint } from '@/script/types/Blueprint';
import { Guid } from '@/script/types/Guid';
import { GameObject } from '@/script/types/GameObject';
import { LogError } from '@/script/modules/Logger';
import { getFilename } from '@/script/modules/Utils';
import { signals } from '@/script/modules/Signals';
import {
	SetScreenToWorldTransformMessage,
	PreviewDestroyMessage,
	MoveObjectMessage,
	PreviewSpawnMessage
} from '@/script/messages/MessagesIndex';
import { Vec3 } from '@/script/types/primitives/Vec3';
import Stats from 'three/examples/jsm/libs/stats.module';
import { Vec2 } from '@/script/types/primitives/Vec2';
import { InputControls } from '@/script/modules/InputControls';
import { Dictionary } from 'typescript-collections';
import SpawnGameObjectCommand from '@/script/commands/SpawnGameObjectCommand';
import BulkCommand from '@/script/commands/BulkCommand';
import Command from '@/script/libs/three/Command';
import InstanceManager from '@/script/modules/InstanceManager';

export class EditorCore {
	public raycastTransform = new LinearTransform();
	public screenToWorldTransform = new LinearTransform();
	private previewBlueprint: Blueprint | null;
	private isPreviewBlueprintSpawned = false;
	private isUpdating = false;
	private lastUpdateTime: number;
	private deltaTime: number;
	private pendingUpdates = new Map<Guid, GameObject>();
	private updateRequested = false;
	public highlightedObjects: Dictionary<Guid, GameObject> = new Dictionary<Guid, GameObject>();
	private pendingSelections: Guid[] = [];

	// @ts-ignore
	public stats = new Stats();

	// Cached once so the rAF loop doesn't allocate a new bound closure per frame.
	private boundRenderLoop: () => void = this.renderLoop.bind(this);

	constructor() {
		this.stats.showPanel(0); // 0: fps, 1: ms, 2: mb, 3+: custom
		signals.editor.Ready.connect(this.boundRenderLoop);
		this.previewBlueprint = null;

		this.lastUpdateTime = 0;
		this.deltaTime = 1.0 / 30.0;
	}

	public setPendingSelection(guid: Guid) {
		this.pendingSelections.push(guid);
	}

	public selectPendingSelections() {
		const spawned = this.pendingSelections.filter((guid) => editor.getGameObjectByGuid(guid));
		this.pendingSelections = this.pendingSelections.filter((guid) => !spawned.includes(guid));

		// The first object holds the gizmo, so the order counts.
		editor.threeManager.nextFrame(() => {
			spawned.forEach((guid) => this.select(guid, true, true));
		});
	}

	public getRaycastTransform() {
		return this.raycastTransform.clone();
	}

	public setUpdating(value: boolean) {
		this.isUpdating = value;
		if (value) {
			editor.threeManager.setPendingRender();
		}
	}

	public RequestUpdate() {
		this.updateRequested = true;
		this.setUpdating(true);
	}

	public renderLoop() {
		const scope = this;
		// eslint-disable-next-line no-prototype-builtins
		if (!window.hasOwnProperty('editor')) {
			return;
		}
		scope.stats.begin();
		// GameObject update
		this.pendingUpdates.forEach((gameObject, guid) => {
			const changes = gameObject.getChanges();
			if (!changes || !window.vext.doneExecuting) {
				return;
			}
			for (const changeKey in changes) {
				if (!(changeKey in changes)) {
					continue;
				}
				const change = changes[changeKey];
				window.vext.SendMessage(change);
			}
		});
		this.pendingUpdates.clear();
		// An update was requested outside of the usual ThreeJS render loop, this probably means some command has been executed.
		if (this.updateRequested) {
			editor.threeManager.setPendingRender();
			this.updateRequested = false;
		}
		// TODO: Add an FPS and rendering indicator.
		// Gameface port: reuse ONE bound function instead of allocating a fresh
		// `.bind(this)` closure every frame (60/s of garbage feeding GC stalls).
		requestAnimationFrame(this.boundRenderLoop);
		editor.threeManager.RenderLoop();
		scope.stats.end();
	}

	public addPending(guid: Guid, gameObject: GameObject) {
		this.pendingUpdates.set(guid, gameObject);
	}

	public getGameObjectFromGameObjectTransferData(gameObjectTransferData: GameObjectTransferData, callerName: string) {
		const gameObject = editor.getGameObjectByGuid(gameObjectTransferData.guid);

		if (gameObject === undefined) {
			window.LogError(
				callerName +
					": Couldn't find the GameObject for GameObjectTransferData. Name: " +
					gameObjectTransferData.name +
					' | Guid: ' +
					gameObjectTransferData.guid
			);
			return;
		}
		return gameObject;
	}

	public onPreviewDragStart(blueprint: Blueprint) {
		this.previewBlueprint = blueprint;
	}

	public GetMouseToScreenPosition(e: MouseEvent) {
		const direction = editor.threeManager.getMouse3D(e);
		const coordinates = InputControls.getMousePos(e);
		const s2wMessage = new SetScreenToWorldTransformMessage(
			new Vec3(direction.x, direction.y, direction.z),
			coordinates
		);
		window.vext.SendMessage(s2wMessage);
	}

	public onPreviewDrag(e: MouseEvent) {
		// this.GetMouseToScreenPosition(e);
		if (this.previewBlueprint == null || !this.isPreviewBlueprintSpawned) {
			return;
		}

		const gameObjectTransferData = new GameObjectTransferData({
			guid: editor.config.PreviewGameObjectGuid,
			transform: this.screenToWorldTransform.clone()
		});

		window.vext.SendMessage(new MoveObjectMessage(gameObjectTransferData));
	}

	public onPreviewDragStop() {
		this.previewBlueprint = null;
		this.isPreviewBlueprintSpawned = false;
	}

	public onPreviewStart() {
		if (this.previewBlueprint == null) {
			LogError('EditorCore.js:onPreviewStart(): this.previewBlueprint was null.');
			return;
		}

		const gameObjectTransferData = new GameObjectTransferData({
			guid: editor.config.PreviewGameObjectGuid,
			blueprintCtrRef: this.previewBlueprint.getCtrRef(),
			transform: this.screenToWorldTransform.clone(),
			variation: this.previewBlueprint.getDefaultVariation()
		});

		window.vext.SendMessage(new PreviewSpawnMessage(gameObjectTransferData));
		this.isPreviewBlueprintSpawned = true;
	}

	public onPreviewStop() {
		const gameObjectTransferData = new GameObjectTransferData({ guid: editor.config.PreviewGameObjectGuid });
		window.vext.SendMessage(new PreviewDestroyMessage(gameObjectTransferData));
		this.isPreviewBlueprintSpawned = false;
	}

	public CopySingleSelectedObjectTo(copyToLinearTransform: LinearTransform): SpawnGameObjectCommand {
		const childGameObject = editor.selectionGroup.selectedGameObjects[0];
		const gameObjectTransferData = childGameObject.getSpawnData().copy(copyToLinearTransform);
		// One member alone is no use of the prefab.
		gameObjectTransferData.prefab = undefined;
		const bp = editor.blueprintManager.getBlueprintByGuid(gameObjectTransferData.blueprintCtrRef.instanceGuid);
		// Make sure the variation is valid, otherwise set default one.
		if (bp) {
			if (!bp.isVariationValid(gameObjectTransferData.variation)) {
				gameObjectTransferData.variation = bp.getDefaultVariation();
			}
		}
		const spawnGameObjectCommand = new SpawnGameObjectCommand(gameObjectTransferData);
		return spawnGameObjectCommand;
	}

	public CopySelectedObjects(): SpawnGameObjectCommand[] {
		return this.CopyObjects(editor.selectionGroup.selectedGameObjects);
	}

	public CopyObjects(gameObjects: GameObject[]): SpawnGameObjectCommand[] {
		const commands: SpawnGameObjectCommand[] = [];
		const copied = new Set(gameObjects);
		// A copy is a use of the prefab only when all members of the use are copied.
		const partialUses = new Set<string>();
		editor.gameObjects.values().forEach((gameObject: GameObject) => {
			if (gameObject.prefab && !copied.has(gameObject)) {
				partialUses.add(gameObject.prefab.instanceId);
			}
		});

		gameObjects.forEach((childGameObject: GameObject) => {
			const gameObjectTransferData = childGameObject.getSpawnData().copy();
			if (childGameObject.prefab && partialUses.has(childGameObject.prefab.instanceId)) {
				gameObjectTransferData.prefab = undefined;
			}
			const bp = editor.blueprintManager.getBlueprintByGuid(gameObjectTransferData.blueprintCtrRef.instanceGuid);
			// Make sure the variation is valid, otherwise set default one.
			if (bp) {
				if (!bp.isVariationValid(gameObjectTransferData.variation)) {
					gameObjectTransferData.variation = bp.getDefaultVariation();
				}
			}
			const spawnGameObjectCommand = new SpawnGameObjectCommand(gameObjectTransferData);
			commands.push(spawnGameObjectCommand);
			console.log(spawnGameObjectCommand);
		});
		return commands;
	}

	/**
	 * Copies the selected objects count times. Each copy stands one step further than the one before it, along the axes
	 * of the gizmo. The angles are in degrees.
	 */
	public CopySelectedObjectsInRow(count: number, distance: Vec3, angles: Vec3): SpawnGameObjectCommand[] {
		const commands: SpawnGameObjectCommand[] = [];
		const gizmo = editor.threeManager.gizmoMatrix();
		const inverse = gizmo.clone().invert();

		for (let i = 1; i <= count; i++) {
			const rotation = angles.clone().multiplyScalar(i * DEG2RAD);
			const step = new Matrix4()
				.makeRotationFromEuler(new Euler(rotation.x, rotation.y, rotation.z))
				.setPosition(distance.clone().multiplyScalar(i));
			const move = step.premultiply(gizmo).multiply(inverse);

			const copy = this.CopySelectedObjects().map(({ gameObjectTransferData }) => {
				const matrix = gameObjectTransferData.transform.toMatrix().premultiply(move);
				return new SpawnGameObjectCommand(
					gameObjectTransferData.copy(new LinearTransform().setFromMatrix(matrix))
				);
			});
			this.renewPrefabUses(copy);
			commands.push(...copy);
		}
		return commands;
	}

	/** The History's name for a paste of copy. All members of one use of a prefab have the name of the prefab. */
	private copyName(copy: SpawnGameObjectCommand[]) {
		const [first] = copy.map((command) => command.gameObjectTransferData);
		const isOneUse =
			first?.prefab &&
			copy.every((command) => command.gameObjectTransferData.prefab?.instanceId === first.prefab!.instanceId);

		if (isOneUse) {
			return 'Copy ' + first.prefab!.name;
		}
		return copy.length === 1 ? 'Copy ' + getFilename(first.name) : `Copy ${copy.length} objects`;
	}

	/** Makes each use of a prefab in copy a use of its own. */
	private renewPrefabUses(copy: SpawnGameObjectCommand[]) {
		const newUses = new Map<string, string>();
		copy.forEach(({ gameObjectTransferData }) => {
			const { prefab } = gameObjectTransferData;
			if (prefab) {
				const instanceId = newUses.get(prefab.instanceId) || Guid.create().toString();
				newUses.set(prefab.instanceId, instanceId);
				gameObjectTransferData.prefab = { ...prefab, instanceId };
			}
		});
	}

	/** Spawns the copy and runs the other commands in the same history step. */
	public PasteObjects(copy: SpawnGameObjectCommand[], name = this.copyName(copy), others: Command[] = []) {
		const scope = this;
		// Nothing copied (or the copy produced no commands) -> paste is a no-op. Bail before
		// building an empty BulkCommand, whose constructor would dereference commands[0].
		if (copy !== null && copy.length > 0) {
			this.renewPrefabUses(copy);
			copy.forEach(({ gameObjectTransferData }) => {
				scope.setPendingSelection(gameObjectTransferData.guid);
			});
			editor.execute(new BulkCommand([...copy, ...others], name));
		}
	}

	public onPreviewDrop() {
		if (this.previewBlueprint === null || !this.isPreviewBlueprintSpawned) {
			return;
		}
		editor.SpawnBlueprint(
			this.previewBlueprint,
			this.screenToWorldTransform,
			this.previewBlueprint.getDefaultVariation()
		);

		const gameObjectTransferData = new GameObjectTransferData({ guid: editor.config.PreviewGameObjectGuid });
		window.vext.SendMessage(new PreviewDestroyMessage(gameObjectTransferData));
		this.isPreviewBlueprintSpawned = false;
		this.previewBlueprint = null;
	}

	public select(guid: Guid, multiSelection: boolean, scrollTo: boolean = false) {
		// When selecting nothing, deselect all if its not multi selection.
		if (guid.isEmpty()) {
			if (!multiSelection) {
				editor.selectionGroup.deselectAll();
				editor.threeManager.hideGizmo();
			}
			return;
		}

		const gameObject = editor.gameObjects.getValue(guid) as GameObject;

		if (!gameObject) {
			LogError("Couldn't find gameobject with guid " + guid.toString());
			return false;
		}

		if (editor.selectionGroup.selectedGameObjects.length === 0) {
			editor.threeManager.showGizmo();
		}
		this.unhighlight(gameObject.guid);
		editor.selectionGroup.select(gameObject, multiSelection, scrollTo);
		editor.threeManager.setPendingRender();
	}

	public deselect(guid: Guid) {
		const scope = editor;
		const gameObject = scope.gameObjects.getValue(guid);
		if (gameObject === undefined) {
			return;
		}
		editor.selectionGroup.deselect(gameObject);
		if (scope.selectionGroup.selectedGameObjects.length === 0) {
			scope.threeManager.hideGizmo();
		}
	}

	public highlight(guid: Guid, multiple = false) {
		// Ignore if already highlighted
		if (this.highlightedObjects.containsKey(guid)) {
			return;
		}
		const gameObject = editor.gameObjects.getValue(guid) as GameObject;

		if (!gameObject) {
			LogError("Couldn't find gameobject with guid " + guid.toString());
			return false;
		}

		if (!multiple) {
			this.unhighlight();
			editor.threeManager.setPendingRender();
		}

		// Ignore if selected
		if (gameObject.selected) {
			return;
		}

		gameObject.onHighlight();
		this.highlightedObjects.setValue(guid, gameObject);
		editor.threeManager.setPendingRender();
	}

	public unhighlight(guid?: Guid) {
		if (guid !== undefined) {
			const gameObject = editor.gameObjects.getValue(guid) as GameObject;

			if (!gameObject) {
				LogError("Couldn't find gameobject with guid " + guid.toString());
				return false;
			}

			if (!gameObject.selected) {
				gameObject.onUnhighlight();
				this.highlightedObjects.remove(guid);
			}
		} else {
			for (const gameObject of this.highlightedObjects.values()) {
				if (!gameObject.selected) {
					gameObject.onUnhighlight();
					this.highlightedObjects.remove(gameObject.guid);
				}
			}
		}
		editor.threeManager.setPendingRender();
	}

	public getGameObjectFromInstanceId(instanceId: number): GameObject {
		const entityId = InstanceManager.getInstance().getEntityId(instanceId);
		if (!entityId) {
			console.error("Couldn't find entityId of instance. Index: " + instanceId);
		}
		const spatialGE = editor.spatialGameEntities.get(entityId);

		if (!spatialGE) {
			console.error("Couldn't find entity with entityId: " + entityId);
		}

		if (!spatialGE.parent) {
			console.error('Found spatial entity without a parent, this should never happen');
		}

		return spatialGE.parent as GameObject;
	}
}
