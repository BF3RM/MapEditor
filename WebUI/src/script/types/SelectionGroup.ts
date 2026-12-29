import { GameObject } from '@/script/types/GameObject';
import * as THREE from 'three';
import { signals } from '@/script/modules/Signals';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { GameObjectTransferData } from '@/script/types/GameObjectTransferData';
import { SetTransformCommand } from '@/script/commands/SetTransformCommand';
import { moveVehicle } from '@/script/modules/VehicleCopies';
import BulkCommand from '@/script/commands/BulkCommand';
import EnableGameObjectCommand from '@/script/commands/EnableGameObjectCommand';
import DisableGameObjectCommand from '@/script/commands/DisableGameObjectCommand';

export class SelectionGroup extends THREE.Object3D {
	public selectedGameObjects: GameObject[] = [];
	public transform: LinearTransform = new LinearTransform();

	constructor() {
		super();
		this.type = 'SelectionGroup';
		this.name = 'Selection Group';
		this.visible = true;
		// signals.objectChanged.connect(this.onObjectChanged.bind(this));
	}

	public onClientOnlyMove() {
		// Calculate the matrices of the selected objects.
		this.updateSelectedGameObjects();

		editor.threeManager.nextFrame(() => {
			signals.selectionGroupChanged.emit(this, 'transform', this.transform);
		});
	}

	public onClientOnlyMoveEnd() {
		this.updateMatrixWorld(true);
		const commands = [];
		for (const gameObject of this.selectedGameObjects) {
			if (!gameObject.hasMoved()) {
				// `continue`, NOT `return`: this used to abort the WHOLE batch, so if the first
				// object of a multi-selection happened not to move (e.g. it was already at the
				// snapped position) no SetTransformCommand was created for ANY of the others and
				// their moves were silently dropped.
				continue; // No position change for this object
			}
			const transform = gameObject.getLinearTransform();
			if (moveVehicle(gameObject, transform)) continue;
			const command = new SetTransformCommand(
				new GameObjectTransferData({
					guid: gameObject.guid,
					name: gameObject.name,
					transform: gameObject.transform
				}),
				transform
			);
			commands.push(command);
			// The next change starts here, also when the server has not answered yet.
			gameObject.transform = transform;
		}

		if (commands.length === 0) {
			return;
		}
		if (commands.length === 1) {
			editor.execute(commands[0]);
		} else {
			editor.execute(new BulkCommand(commands));
		}
	}

	/**
	 * Rotates the whole selection by `degrees` around `axis` (a world-space direction), pivoting on
	 * the selection group's own origin — the same pivot the rotate gizmo uses.
	 *
	 * This deliberately mirrors the gizmo drag path (THREEManager.updateGizmoDrag ->
	 * endGizmoDrag): premultiply the delta quaternion onto the group, push the result out to the
	 * selected objects with onClientOnlyMove(), then commit with onClientOnlyMoveEnd() so the
	 * result lands in the history as an undoable SetTransformCommand instead of a client-only nudge.
	 */
	public rotateBy(axis: THREE.Vector3, degrees: number) {
		if (this.selectedGameObjects.length === 0) {
			return;
		}

		const delta = new THREE.Quaternion().setFromAxisAngle(
			axis.clone().normalize(),
			THREE.MathUtils.degToRad(degrees)
		);
		this.quaternion.premultiply(delta).normalize();
		this.commitMove();
	}

	/** Mirrors the selection along an axis of the first selected object, which stays in its place. */
	public mirror(axis: 'x' | 'y' | 'z') {
		this.scale[axis] *= -1;
		this.commitMove();
	}

	private commitMove() {
		this.onClientOnlyMove();
		editor.editorCore.RequestUpdate();
		this.onClientOnlyMoveEnd();

		// Keep the natively-drawn gizmo on the (unchanged) pivot and repaint.
		editor.threeManager.pushGizmoCenter();
		editor.threeManager.setPendingRender();
	}

	/**
	 * Moves all selected objects relative to the selection group. As SelectionGroup doesn't add the selected objects as
	 * children, we have to manually calculate their new matrices. First we calc the SelectionGroup's transformation
	 * matrix with the new and old SelectionGroup's matrices. Then we calc each GameObject transform relative to SelectionGroup
	 * so we can now apply the transformation matrix to get their new matrices.
	 */
	public updateSelectedGameObjects(oldMatrix = this.transform.toMatrix(), newMatrix = this.matrixWorld) {
		this.updateMatrixWorld(true);
		const selectionGroupWorld = oldMatrix;
		const selectionGroupWorldNew = newMatrix;

		const selectionOldMatrixInverse = new THREE.Matrix4().copy(selectionGroupWorld).invert();
		const transformMatrix = new THREE.Matrix4().multiplyMatrices(selectionGroupWorldNew, selectionOldMatrixInverse);
		const childLocal = new THREE.Matrix4();
		const childLocalNew = new THREE.Matrix4();
		const childWorldNew = new THREE.Matrix4();
		// Negative on the axes that got another sign.
		const signChange = this.scale.clone().multiply(this.transform.scale);

		for (const go of this.selectedGameObjects) {
			go.updateMatrixWorld(true);
			childLocal.multiplyMatrices(go.matrixWorld, selectionOldMatrixInverse); // calculates go's matrix relative to selection group
			childLocalNew.multiplyMatrices(transformMatrix, childLocal); // calculates go's new matrix with transformation matrix
			childWorldNew.multiplyMatrices(childLocalNew, selectionGroupWorld); // local to world transform
			go.scale.multiply(signChange);
			go.setWorldMatrix(childWorldNew, false);
			go.updateMatrixWorld(true);
			signals.objectChanged.emit(go, 'transform', go.transform);
		}
		// Save new matrix.
		this.transform = new LinearTransform().setFromMatrix(selectionGroupWorldNew, this.scale);
	}

	public followObject(gameObject: GameObject) {
		this.transform = gameObject.getLinearTransform();
		this.position.copy(this.transform.position);
		this.quaternion.copy(this.transform.rotation);
		this.scale.copy(this.transform.scale);
		this.updateMatrix();
		editor.threeManager.nextFrame(() => signals.selectionGroupChanged.emit(this, 'transform', this.transform));
	}

	public setPosition(x: number, y: number, z: number) {
		this.position.set(x, y, z);
		this.updateSelectedGameObjects();
		editor.threeManager.setPendingRender();
		// editor.threeManager.nextFrame(() => signals.selectionGroupChanged.emit(this, 'transform', this.transform));
	}

	public RefreshTransform(): void {
		if (this.selectedGameObjects.length !== 0) {
			this.followObject(this.selectedGameObjects[0]);
		}
	}

	public select(gameObject: GameObject, multiSelection: boolean, scrollTo: boolean) {
		if (!gameObject) {
			return;
		}

		if (!multiSelection) {
			this.deselectAll();
		}

		// Disabled multiselection deselection for now
		if (multiSelection) {
			// If object is already selected and its multiSelection deselect it.
			if (gameObject.selected) {
				// Edge case:
				// Can't deselect a child of a GameObject that is currently selected.
				if (!this.isSelected(gameObject)) {
					// TODO: Maybe add a ui console message?
					return;
				}

				this.deselect(gameObject);
				return;
			}
			// Edge case:
			// Selecting a parent of a selected object(s) should deselect that/those object(s) first.
			if (this.selectedGameObjects.length > 0 && gameObject.children.length > 0) {
				// Find out if each selected objects are descendants of the new object.
				for (const selectedGo of [...this.selectedGameObjects]) {
					if ((selectedGo as GameObject).descendantOf(gameObject)) {
						this.deselect(selectedGo);
					}
				}
			}
		}

		// The first object is the pivot, so the group has its transform.
		if (this.selectedGameObjects.length === 0) {
			this.followObject(gameObject);
		}
		this.selectedGameObjects.push(gameObject);
		gameObject.onSelect();
		this.makeParentsVisible();
		signals.selectedGameObject.emit(gameObject.guid, multiSelection, scrollTo);
	}

	public deselectAll() {
		const selection = this.selectedGameObjects;
		this.makeParentsInvisible();
		this.selectedGameObjects = [];
		for (const go of selection) {
			go.onDeselect();
			signals.deselectedGameObject.emit(go.guid);
		}
	}

	// Find game object, deselect it and remove it from array.
	public deselect(gameObject: GameObject) {
		const index = this.selectedGameObjects.findIndex((go) => go.guid === gameObject.guid);
		if (index === -1) return;
		gameObject.onDeselect();
		this.selectedGameObjects.splice(index, 1);
		if (index === 0) this.RefreshTransform();
		signals.deselectedGameObject.emit(gameObject.guid);
		if (!window.vext.executing) {
			// this.makeParentsInvisible();
			// this.makeParentsVisible();
		}
	}

	public makeParentsInvisible() {
		for (const go of this.selectedGameObjects) {
			go.makeParentsInvisible();
		}
	}

	public makeParentsVisible() {
		for (const go of this.selectedGameObjects) {
			go.makeParentsVisible();
		}
	}

	public selectParent() {
		if (this.selectedGameObjects.length !== 1) {
			return;
		}

		const go = this.selectedGameObjects[0];
		if (go.parent != null && go.parent.constructor === GameObject) {
			this.select(go.parent, false, true);
		}
	}

	public isSelected(go: GameObject) {
		return this.selectedGameObjects.includes(go);
	}

	public enable() {
		const commands = [];

		for (const gameObject of this.selectedGameObjects) {
			commands.push(new EnableGameObjectCommand(gameObject.getGameObjectTransferData()));
		}

		if (commands.length === 0) {
			return;
		}

		if (commands.length === 1) {
			editor.execute(commands[0]);
		} else {
			editor.execute(new BulkCommand(commands));
		}
	}

	public disable() {
		const commands = [];

		for (const gameObject of this.selectedGameObjects) {
			commands.push(new DisableGameObjectCommand(gameObject.getGameObjectTransferData()));
		}

		if (commands.length === 0) {
			return;
		}

		if (commands.length === 1) {
			editor.execute(commands[0]);
		} else {
			editor.execute(new BulkCommand(commands));
		}
	}
}
