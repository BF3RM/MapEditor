<template>
	<div class="EditorComponent panel inspector-component scrollable">
		<div class="panel-header">Inspector</div>
		<div class="panel-body">
			<div class="header">
				<!-- Icon beside the name, not a 48px square above it. The icon was an <img> with no
				     src, drawn by a `.Icon-<type>` CSS background that Gameface never paints, so
				     in-game it was an empty box taking a row of its own. Real src, like the
				     Explorer's type icons. -->
				<div class="title-row">
					<div id="IconAndEnable" :class="enabled ? 'enabled' : ''">
						<img class="type-icon" :src="typeIconSrc" alt="" />
					</div>
					<input
						class="name-input"
						:class="{ disabled: multiSelection }"
						:value="displayName"
						:disabled="multiSelection"
						id="name"
						@blur="onNameChange"
					/>
				</div>
				<div id="NameAndVariation">
					<div class="type-row">
						<span class="blueprint-type" v-if="!multiSelection">
							{{ blueprintType ? blueprintType : 'No type' }}
						</span>
						<span class="blueprint-type" v-else> Multiselection </span>
						<!-- Gameface port: native checkbox doesn't toggle reliably -> plain
						     clickable div (same enable()/disable() path). -->
						<div class="fx-checkbox" :class="{ checked: enabled, disabled: multiSelection }">
							<span class="fx-checkbox-box" @click="onToggleEnable">
								<span class="fx-check"></span>
							</span>
							<span class="fx-checkbox-label" @click="onToggleEnable">Enabled</span>
						</div>
					</div>
					<!-- Editor prefab membership (ext PrefabManager tag). Update writes this placed
					     instance back as a new version; Revert rebuilds it from the definition. -->
					<div v-if="!multiSelection && prefabTag" class="prefab-badge">
						<span class="prefab-label" :title="'instance ' + prefabTag.instanceId">
							Prefab <b>{{ prefabTag.name }}</b> v{{ prefabTag.version }} &middot; member
							{{ prefabTag.member }}
						</span>
						<span
							class="prefab-btn"
							title="Select all members, to move, copy or delete the placed prefab as one"
							@click="onPrefabSelect"
						>
							Select all
						</span>
						<span
							class="prefab-btn"
							title="Write the current state of this placed instance (all members) back into the prefab as a new version"
							@click="onPrefabUpdate"
						>
							Update prefab
						</span>
						<span
							class="prefab-btn"
							title="Rebuild this placed instance from the prefab's definition (same instance, fresh objects)"
							@click="onPrefabRevert"
						>
							Revert instance
						</span>
					</div>
				</div>
				<div
					v-if="!multiSelection"
					class="details"
					:class="{ collapsed: toggleState.info }"
					style="width: 100%; min-width: 0"
				>
					<div @click="toggleState.info = !toggleState.info" class="toggle">
						<span class="fx-caret" :class="{ open: !toggleState.info }"></span>
						Details
					</div>
					<div class="details-grid">
						<div>
							<label for="bp-instance-guid">Instance Guid</label>
							<input
								id="bp-instance-guid"
								:value="blueprintGuid"
								readonly
								@click="$event.target.select()"
							/>
						</div>
						<div>
							<label for="bp-partition-guid">Partition Guid</label>
							<input
								id="bp-partition-guid"
								:value="blueprintPartitionGuid"
								readonly
								@click="$event.target.select()"
							/>
						</div>
						<div>
							<label for="bp-guid">Guid</label>
							<input id="bp-guid" :value="gameObjectGuid" readonly @click="$event.target.select()" />
						</div>
						<div>
							<label for="bp-partition-type">Type</label>
							<input id="bp-type" :value="blueprintType" readonly @click="$event.target.select()" />
						</div>
						<div class="block">
							<label for="bp-name">Full name</label>
							<input id="bp-name" :value="blueprintName" readonly @click="$event.target.select()" />
						</div>
					</div>
				</div>
				<div
					v-if="!multiSelection"
					class="variations"
					:class="{ collapsed: toggleState.variations }"
					style="width: 100%; min-width: 0"
				>
					<div @click="toggleState.variations = !toggleState.variations" class="toggle">
						<span class="fx-caret" :class="{ open: !toggleState.variations }"></span>
						Variations
					</div>
					<div class="variations-grid">
						<div id="Variation" class="variation" v-if="!multiSelection">
							<!-- Gameface port: variation options listed directly (no dropdown). -->
							<div class="variation-list">
								<div
									v-for="variation of blueprintVariations"
									:key="variation.hash"
									class="variation-option"
									:class="{ active: selectedVariation === variation.hash }"
									@click="onVariationClick(variation.hash)"
								>
									{{ variation.name ? variation.name : 'Default variation' }}
								</div>
							</div>
						</div>
					</div>
				</div>
			</div>
			<div class="inner">
				<div class="transform-container">
					<linear-transform-control
						v-if="worldSpace === 'local'"
						class="lt-control"
						:hideLabel="false"
						:value="localTransform"
						@input="onLocalInput"
						@dragend="onEndDrag"
						@blur="onEndDrag"
					/>
					<linear-transform-control
						v-else
						class="lt-control"
						:hideLabel="false"
						:value="transform"
						@input="onInput"
						@dragend="onEndDrag"
						@blur="onEndDrag"
					/>
				</div>
				<div class="container ebx-container" v-if="selectedGameObject && !multiSelection">
					<!-- Was a full-width red "Experimental features, use with caution!" banner: a
					     section title with a small tag says the same without the space. -->
					<div class="section-title">
						<span>Blueprint data</span>
						<span class="experimental-tag" title="Editing blueprint EBX is experimental: use with caution"
							>experimental</span
						>
					</div>
					<Promised :promise="partition">
						<template v-slot:pending>
							<div class="ebx-loading">Loading...</div>
						</template>
						<template v-slot="data">
							<div class="ebx-wrapper">
								<div
									v-if="collisionField(data)"
									class="fx-checkbox collision-box"
									:class="{ checked: hasCollision() }"
									title="Off: players, vehicles and bullets go through this object. It cannot be clicked in the world then, select it in Scene Instances."
									@click="onToggleCollision(collisionField(data))"
								>
									<span class="fx-checkbox-box"><span class="fx-check"></span></span>
									<span class="fx-checkbox-label">Collision</span>
								</div>
								<sound-inspector
									v-for="sound in sounds(data)"
									:key="gameObjectGuid + sound.path.join('.')"
									:path="sound.path"
									:reference="sound.reference"
									:overrides="overridesAt(sound.path)"
									@input="onSoundInput(data, $event)"
								/>
								<div v-if="data && data.primaryInstance && data.primaryInstance.fields.object">
									<reference-property
										:overrides="selectedGameObject.EBXOverrides"
										:gameObject="selectedGameObject"
										@input="onEBXInput($event)"
										:autoOpen="true"
										:currentPath="data.name"
										:field="data.primaryInstance && data.primaryInstance.fields.object"
										:reference="data.primaryInstance.fields.object.value"
										:partition="data"
									></reference-property>
								</div>
								<div
									v-else-if="
										data &&
										data.primaryInstance &&
										data.primaryInstance.fields &&
										data.primaryInstance.fields.objects
									"
								>
									<array-property
										:overrides="selectedGameObject.EBXOverrides"
										:gameObject="selectedGameObject"
										@input="onEBXInput($event, true)"
										:autoOpen="data.primaryInstance.fields.objects.value.length < 6"
										:currentPath="data.name"
										:field="data.primaryInstance.fields.objects"
										:instance="data.primaryInstance"
										:reference="data.primaryInstance"
										:partition="data"
									></array-property>
								</div>
							</div>
						</template>
						<template v-slot:rejected="error">
							<div class="ebx-error">Error: {{ error.message }}</div>
						</template>
					</Promised>
				</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Ref } from 'vue-property-decorator';
import EditorComponent from '../EditorComponent.vue';
import 'vue-virtual-scroller/dist/vue-virtual-scroller.css';
import { signals } from '@/script/modules/Signals';
import { collisionChange, collisionField, hasCollision } from '@/script/modules/Collision';
import { soundEntities } from '@/script/modules/SoundFields';
import BulkCommand from '@/script/commands/BulkCommand';
import SetObjectNameCommand from '@/script/commands/SetObjectNameCommand';
import LinearTransformControl from '@/script/components/controls/LinearTransformControl.vue';
import { GameObject } from '@/script/types/GameObject';
import SetVariationCommand from '@/script/commands/SetVariationCommand';
import Partition from './EBXComponents/Partition.vue';
import Reference from '@/script/types/ebx/Reference';
import ArrayProperty from './EBXComponents/ArrayProperty.vue';
import ReferenceProperty from '@/script/components/EditorComponents/Inspector/EBXComponents/ReferenceProperty.vue';
import SoundInspector from './SoundInspector.vue';
import { Promised } from 'vue-promised';
import { Matrix4 } from 'three';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { WORLD_SPACE } from '@/script/types/Enums';
import SetEBXFieldCommand, { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';
import { IPrefabTag } from '@/script/types/GameObjectTransferData';
import { RevertPrefabMessage, UpdatePrefabMessage } from '@/script/messages/MessagesIndex';

@Component({
	components: {
		LinearTransformControl,
		EditorComponent,
		Partition,
		ArrayProperty,
		ReferenceProperty,
		SoundInspector,
		Promised
	}
})
export default class InspectorComponent extends EditorComponent {
	data() {
		return {
			partition: undefined
		};
	}

	selectedGameObject: GameObject | null = null;

	enabled = true;
	gameObjectGuid: string = '';
	gameObjectName: string = '';
	blueprintName: string = '';
	blueprintType: string = '';
	blueprintGuid: string = '';
	blueprintPartitionGuid: string = '';
	blueprintVariations: { hash: number; name: string }[] = [];
	selectedVariation = 0;
	variationMenuOpen = false;
	private boundCloseVariationMenu = () => {
		this.variationMenuOpen = false;
	};
	objectType = '';
	nOfObjectsInGroup = 0;
	partition: any;
	worldSpace: WORLD_SPACE = WORLD_SPACE.local;
	transform: LinearTransform = new LinearTransform();
	localTransform: LinearTransform = new LinearTransform();

	toggleState = {
		info: true,
		variations: true
	};

	getInstance(reference: Reference) {
		return window.editor.fbdMan.getInstance(reference.partitionGuid, reference.instanceGuid);
	}

	@Ref('enableInput')
	enableInput: HTMLInputElement;

	mounted() {
		signals.selectionGroupChanged.connect(this.onSelectionGroupChanged.bind(this));
		signals.selectedGameObject.connect(this.onSelection.bind(this));
		signals.deselectedGameObject.connect(this.onSelection.bind(this));
		signals.objectChanged.connect(this.onObjectChanged.bind(this));
		signals.worldSpaceChanged.connect(this.onWorldSpaceUpdated.bind(this));
		// Re-render after an EBX edit is echoed (FrostbiteDataManager applies the override to the
		// GameObject just before us) so EBXOverrides re-fans the ACCUMULATED value into the field
		// controls. Without this, a Vec3 control keeps cloning the base value, so editing one
		// colour channel resets the others — only the last edit survives (0,0,0 -> "1,1,1" ended
		// up 0,0,1). $nextTick guards against handler-order surprises.
		signals.setEBXField.connect(this.onEBXFieldEchoed.bind(this));
		signals.commandsFailed.connect(this.onCommandsFailed.bind(this));
		document.addEventListener('click', this.boundCloseVariationMenu);
	}

	onEBXFieldEchoed() {
		this.$nextTick(() => this.$forceUpdate());
	}

	/** Show the object's own name, variation and enabled state again instead of the refused input. */
	onCommandsFailed() {
		this.onSelection();
		this.onSelectionGroupChanged();
		this.$forceUpdate();
	}

	get prefabTag(): IPrefabTag | undefined {
		return this.selectedGameObject ? this.selectedGameObject.prefab : undefined;
	}

	onPrefabSelect() {
		const tag = this.prefabTag;
		if (tag) {
			window.editor.SelectPrefabInstance(tag.instanceId);
		}
	}

	onPrefabUpdate() {
		const tag = this.prefabTag;
		if (tag) {
			window.vext.SendMessage(new UpdatePrefabMessage(String(tag.instanceId)));
		}
	}

	onPrefabRevert() {
		const tag = this.prefabTag;
		if (tag) {
			window.vext.SendMessage(new RevertPrefabMessage(String(tag.instanceId)));
		}
	}

	beforeDestroy() {
		document.removeEventListener('click', this.boundCloseVariationMenu);
	}

	get selectedVariationLabel(): string {
		const v = this.blueprintVariations.find((x) => x.hash === this.selectedVariation);
		return v && v.name ? v.name : 'Default variation';
	}

	onVariationClick(hash: number) {
		this.variationMenuOpen = false;
		this.selectedVariation = hash;
		this.onChangeVariation(hash);
	}

	private onWorldSpaceUpdated(ws: WORLD_SPACE) {
		this.worldSpace = ws;
	}

	private onObjectChanged(gameObject: GameObject, field: string, value: any) {
		if (!gameObject) {
			return;
		}
		if (field === 'enabled' && gameObject.selected && this.nOfObjectsInGroup === 1) {
			this.enabled = value;
		}
	}

	onChangeVariation(newVariation: number) {
		console.log(newVariation);
		if (window.editor.selectionGroup.selectedGameObjects.length !== 1) {
			return;
		}
		const command = new SetVariationCommand(
			window.editor.selectionGroup.selectedGameObjects[0].getGameObjectTransferData(),
			newVariation
		);
		window.editor.execute(command);
	}

	onEBXInput(value: IEBXFieldData, addObjectsField = false) {
		if (this.selectedGameObject) {
			// Legacy stamp of the object guid on the first chain node. NOT on a structural op: a
			// `remove` op names the ELEMENT it drops in `guid`, and stamping over it sent the
			// object's own guid to the ext (measured in the standalone smoke test). The command
			// payload below carries the object guid at its top level, which is what is read.
			if (!(value as any).op) {
				value.guid = this.selectedGameObject.guid;
			}
			const field = addObjectsField ? 'objects' : 'object';

			// The blueprint ROOT reference (fields.object) renders a ReferenceProperty directly,
			// bypassing Property, so its pick arrives here unwrapped. `object` IS the field being
			// repointed in that case, so the ref marker belongs on this node rather than a nested
			// one — otherwise the ext descends into a {partitionGuid, instanceGuid} table that has
			// no `field` and the edit is dropped.
			if ((value as any).__ref === true && !addObjectsField) {
				window.editor.execute(
					new SetEBXFieldCommand({
						guid: this.selectedGameObject.guid,
						reference: this.selectedGameObject.originalRef,
						field,
						type: 'GameObjectData',
						ref: true,
						value: {
							partitionGuid: (value as any).partitionGuid,
							instanceGuid: (value as any).instanceGuid
						},
						oldValue: (value as any).__refOld
					} as any)
				);
				return;
			}
			const payload = {
				guid: this.selectedGameObject.guid,
				reference: this.selectedGameObject.originalRef,
				field,
				type: 'GameObjectData',
				value: value
			};
			// Apply the override to the local GameObject IMMEDIATELY (same shape the ext echo would
			// store), instead of waiting for the round-trip. This is what makes multi-component
			// edits accumulate: a Vec2/3/4 control clones its current value + sets one axis, so the
			// other axes must already reflect the prior edits. Then re-render so the controls read
			// the fresh value. The ext echo re-applies the same path idempotently.
			const command = new SetEBXFieldCommand(payload);
			this.selectedGameObject.setOverride({ field, type: 'GameObjectData', value: value } as IEBXFieldData);
			this.$forceUpdate();
			window.editor.execute(command);
		}
	}

	collisionField(partition: any): any {
		return collisionField(partition);
	}

	hasCollision(): boolean {
		return hasCollision(this.selectedGameObject && this.selectedGameObject.EBXOverrides);
	}

	onToggleCollision(field: any) {
		this.onEBXInput(collisionChange(field, !this.hasCollision()));
	}

	/** The sounds of the object. None on a networked blueprint, which is never built anew from an edited copy. */
	sounds(partition: any) {
		const primary = partition && partition.primaryInstance;
		if (!primary || (primary.fields.needNetworkId && primary.fields.needNetworkId.value)) {
			return [];
		}
		return soundEntities(primary, (ref) => partition.instances[String(ref.instanceGuid).toLowerCase()]);
	}

	overridesAt(path: string[]): any {
		const overrides: any = this.selectedGameObject && this.selectedGameObject.EBXOverrides;
		return path.reduce((node, field) => node && node[field], overrides);
	}

	/** One input of a sound changes several fields: one step in the history. */
	onSoundInput(partition: any, changes: IEBXFieldData[]) {
		const gameObject = this.selectedGameObject;
		if (!gameObject) return;
		const field = partition.primaryInstance.fields.object ? 'object' : 'objects';
		const commands = changes.map((value) => {
			const change = { field, type: 'GameObjectData', value };
			const command = new SetEBXFieldCommand({
				guid: gameObject.guid,
				reference: gameObject.originalRef,
				...change
			});
			gameObject.setOverride(change);
			return command;
		});
		this.$forceUpdate();
		window.editor.execute(new BulkCommand(commands));
	}

	onInput(newTrans: LinearTransform) {
		const group = window.editor.selectionGroup;
		if (group !== null) {
			// Move selection group to the new position.
			group.position.set(newTrans.position.x, newTrans.position.y, newTrans.position.z);
			group.scale.set(newTrans.scale.x, newTrans.scale.y, newTrans.scale.z);
			group.rotation.setFromQuaternion(newTrans.rotation);

			group.onClientOnlyMove();
			window.editor.editorCore.RequestUpdate();
		}
	}

	onLocalInput(newTrans: LinearTransform) {
		const group = window.editor.selectionGroup;
		if (group !== null) {
			// The fields are relative to the parent of the object, the group moves in the world.
			const world = new Matrix4().compose(newTrans.position, newTrans.rotation, newTrans.scale);
			const parent = group.selectedGameObjects[0]?.parent;
			if (parent) {
				world.premultiply(parent.matrixWorld);
			}
			world.decompose(group.position, group.quaternion, group.scale);

			group.onClientOnlyMove();
			window.editor.editorCore.RequestUpdate();
		}
	}

	private onSelection() {
		const group = window.editor.selectionGroup;
		this.nOfObjectsInGroup = group.selectedGameObjects.length;
		if (this.multiSelection || this.isEmpty || !group) {
			return;
		}
		const selectedGameObject = group.selectedGameObjects[0];
		if (!selectedGameObject) return;
		this.blueprintGuid = selectedGameObject.blueprintCtrRef.instanceGuid.toString();
		this.blueprintPartitionGuid = selectedGameObject.blueprintCtrRef.partitionGuid.toString();
		this.blueprintName = selectedGameObject.blueprintCtrRef.name.toString();
		this.gameObjectGuid = selectedGameObject.guid.toString();
		const splitName = selectedGameObject.name.split('/');
		this.gameObjectName = splitName[splitName.length - 1];
		this.blueprintType = selectedGameObject.blueprintCtrRef.typeName.toString();
		const bp = window.editor.blueprintManager.getBlueprintByGuid(selectedGameObject.blueprintCtrRef.instanceGuid);
		if (bp) {
			this.blueprintVariations = bp.variations;
		} else {
			this.blueprintVariations = [{ hash: 0, name: 'default' }];
		}
		this.selectedVariation = selectedGameObject.variation;
		this.objectType = selectedGameObject.blueprintCtrRef.typeName;

		this.selectedGameObject = selectedGameObject;
		this.$data.partition = this.selectedGameObject.partition;
	}

	// Same per-type icon set as the Explorer and Hierarchy (a real <img src>; see the template).
	get typeIconSrc(): string {
		const type = this.multiSelection ? 'MultiSelection' : this.objectType || 'Default';
		try {
			// eslint-disable-next-line @typescript-eslint/no-var-requires
			return require('@/icons/types/new/' + type + '.svg');
		} catch (e) {
			// eslint-disable-next-line @typescript-eslint/no-var-requires
			return require('@/icons/types/new/Default.svg');
		}
	}

	get isEmpty() {
		return this.nOfObjectsInGroup === 0;
	}

	get multiSelection() {
		return this.nOfObjectsInGroup > 1;
	}

	get displayName() {
		if (this.isEmpty) {
			return '';
		}
		return this.multiSelection ? 'Multiselection' : this.gameObjectName;
	}

	onEndDrag() {
		const group = window.editor.selectionGroup;
		window.editor.setUpdating(false);
		if (group) {
			group.onClientOnlyMoveEnd();
		}
	}

	private onSelectionGroupChanged() {
		const group = window.editor.selectionGroup;

		// Update inspector transform.
		this.transform = group.transform;

		if (group.selectedGameObjects.length > 0) {
			this.enabled = group.selectedGameObjects[0].enabled;

			this.localTransform = group.selectedGameObjects[0].localTransform;
			console.log('localTransform updated');
		}

		window.editor.editorCore.RequestUpdate();
	}

	onToggleEnable() {
		if (this.multiSelection) {
			return;
		}
		this.enabled = !this.enabled;
		this.onEnableChange();
	}

	onEnableChange() {
		// TODO Fool: Enabling and disabling should work for multi-selection too.
		this.$nextTick(() => {
			const group = window.editor.selectionGroup;

			if (!group) {
				return;
			}

			if (this.enabled) {
				group.enable();
			} else {
				group.disable();
			}
		});
	}

	onNameChange(e: InputEvent) {
		const group = window.editor.selectionGroup;

		if (!group || this.isEmpty) {
			return;
		}
		if ((e.target as any).value) {
			window.editor.execute(
				new SetObjectNameCommand(
					group.selectedGameObjects[0].getGameObjectTransferData(),
					(e.target as any).value
				)
			);
		}
	}
}
</script>
<style lang="scss">
/* Gameface port: NOT scoped. InspectorComponent's root is <EditorComponent> (and it
   extends it), which broke Vue 2 scoped-attribute matching -> none of these rules
   applied and the content overflowed out of the panel. Prefixed with
   .inspector-component so it still only affects the inspector. */
.inspector-component .transformControls input {
	width: 100%;
}

/* Prefab-override panel: a compact list of the fields that diverge from the base blueprint,
   each showing original -> new, with an Apply-to-Blueprint action. Gameface-safe (flexbox,
   no grid / :not / pseudo-classes). */
.inspector-component .override-panel {
	margin: 8px 0 4px;
	padding: 8px 9px;
	background-color: rgba(3, 127, 255, 0.06);
	border: 1px solid rgba(3, 127, 255, 0.25);
	border-left: 2px solid #037fff;
	border-radius: 5px;
}

.inspector-component .override-panel-head {
	display: flex;
	align-items: center;
	justify-content: space-between;
	margin-bottom: 6px;
}

.inspector-component .override-panel-head label {
	color: #4ea3ff;
	font-size: 12px;
	font-weight: 700;
	text-transform: uppercase;
	letter-spacing: 0.03em;
}

.inspector-component .override-apply {
	background-color: #037fff;
	color: #fff;
	border: 0;
	border-radius: 4px;
	padding: 4px 10px;
	font-size: 11px;
	font-weight: 700;
	cursor: pointer;
}

.inspector-component .override-apply:hover {
	background-color: #2a95ff;
}

.inspector-component .override-row {
	display: flex;
	align-items: center;
	justify-content: space-between;
	padding: 3px 0;
	border-top: 1px solid rgba(255, 255, 255, 0.06);
}

.inspector-component .override-field {
	font-family: 'Consolas', 'Menlo', monospace;
	font-size: 11px;
	color: #cdd6e0;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
	flex: 0 1 auto;
	min-width: 0;
	margin-right: 8px;
}

.inspector-component .override-values {
	display: flex;
	align-items: center;
	flex: 0 0 auto;
	font-family: 'Consolas', 'Menlo', monospace;
	font-size: 11px;
}

.inspector-component .override-old {
	color: #7a8797;
	text-decoration: line-through;
	max-width: 90px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

.inspector-component .override-arrow {
	color: #5f6f80;
	margin: 0 6px;
}

.inspector-component .override-new {
	color: #57d18a;
	max-width: 110px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

/* CSS triangle caret — unicode arrows (▸/▾) render as tofu boxes in Gameface. */
.fx-caret {
	display: inline-block;
	width: 0;
	height: 0;
	border-left: 5px solid #8da1b6;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
	margin-right: 7px;
	vertical-align: middle;
}
.fx-caret.open {
	transform: rotate(90deg);
}

.inspector-component .collision-box {
	margin: 4px 0 8px;
}

/* Gameface port: plain-div Enable/Disable checkbox (native checkbox unreliable). */
.fx-checkbox {
	display: flex;
	align-items: center;
	font-size: 13px;
	color: #fff;
	user-select: none;
}
.fx-checkbox.disabled {
	opacity: 0.5;
	pointer-events: none;
}
.fx-checkbox-label {
	margin-left: 6px;
	cursor: pointer;
}
.fx-checkbox-box {
	position: relative;
	flex: 0 0 18px;
	width: 18px;
	height: 18px;
	border-radius: 3px;
	/* Dark, outlined when off (was a bright #eee square). This rule is global, so it is also what
	   the EBX tree's BoolControl boxes get in Gameface. */
	box-sizing: border-box;
	background-color: rgba(255, 255, 255, 0.06);
	border: 1px solid #5c6f84;
	cursor: pointer;
}
.fx-checkbox.checked .fx-checkbox-box {
	background-color: #037fff;
	border-color: #037fff;
}
.fx-check {
	display: none;
}
.fx-checkbox.checked .fx-check {
	display: block;
	position: absolute;
	left: 5px;
	top: 0px;
	width: 6px;
	height: 11px;
	border: solid #fff;
	border-width: 0 3px 3px 0;
	-webkit-transform: rotate(45deg);
	transform: rotate(45deg);
}

/* Variation options shown directly as a clickable list. */
.variation-list {
	display: flex;
	flex-direction: column;
	max-height: 180px;
	overflow-y: auto;
}
.variation-option {
	margin-bottom: 2px;
	padding: 4px 10px;
	font-size: 12px;
	color: #dfe4ea;
	background: #1f2633;
	border: 1px solid #05070b;
	border-radius: 4px;
	cursor: pointer;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}
.variation-option:hover {
	background: #2a3242;
}
.variation-option.active {
	background: #037fff;
	color: #fff;
}

.EditorComponent.inspector-component {
	/* Keep every inspector control within the panel width. Higher specificity than
	   EditorComponent's own `.EditorComponent.panel > .panel-body { overflow:auto }`
	   and `.EditorComponent .header { display:flex }`, which otherwise win. */
	&.panel > .panel-body {
		overflow-x: hidden;
	}

	input {
		max-width: 100%;
		box-sizing: border-box;
	}

	.ebx-container {
		overflow-x: auto;
		max-width: 100%;
	}

	.inner {
		padding: 8px 10px;
		min-width: 0;
	}

	/* Flex column, no grid: Gameface has no CSS Grid. Spacing by margins, not `gap`. */
	.header {
		display: flex;
		flex-direction: column;
		padding: 10px 12px 6px;
		background-color: rgba(50, 58, 74, 0.4);
	}

	.title-row {
		display: flex;
		flex-direction: row;
		align-items: center;
		min-width: 0;
	}

	#IconAndEnable {
		flex: 0 0 30px;
		width: 30px;
		height: 30px;
		margin-right: 8px;
		padding: 5px;
		box-sizing: border-box;
		background-color: #161924;
		border-radius: 4px;
		opacity: 0.5;

		.type-icon {
			display: block;
			width: 100%;
			height: 100%;
		}

		&.enabled {
			opacity: 1;
		}
	}

	.name-input {
		flex: 1 1 auto;
		min-width: 0;
		height: 30px;
		font-size: 14px;
	}

	#NameAndVariation {
		width: 100%;
		min-width: 0;

		.type-row {
			display: flex;
			flex-direction: row;
			align-items: center;
			min-width: 0;
			margin: 6px 0 4px;
		}

		span.blueprint-type {
			flex: 1 1 auto;
			min-width: 0;
			overflow: hidden;
			white-space: nowrap;
			text-overflow: ellipsis;
			margin-right: 8px;
			font-size: 12px;
			font-weight: 500;
			color: #8da1b6;
		}

		.fx-checkbox {
			flex: 0 0 auto;
			font-size: 12px;
		}

		/* Prefab membership badge + its two actions. */
		.prefab-badge {
			display: flex;
			flex-direction: row;
			flex-wrap: wrap;
			align-items: center;
			margin: 2px 0 4px 0;
			padding: 5px 7px;
			font-size: 12px;
			color: #dfe4ea;
			background-color: rgba(3, 127, 255, 0.08);
			border: 1px solid rgba(3, 127, 255, 0.35);
			border-radius: 6px;

			.prefab-label {
				flex: 1 1 100%;
				min-width: 0;
				margin-bottom: 4px;
				overflow: hidden;
				text-overflow: ellipsis;
				white-space: nowrap;
			}

			.prefab-btn {
				flex: 0 0 auto;
				display: flex;
				align-items: center;
				height: 22px;
				box-sizing: border-box;
				margin-right: 6px;
				padding: 0 8px;
				color: #dfe4ea;
				background-color: #313848;
				border: 1px solid rgba(255, 255, 255, 0.15);
				border-radius: 4px;
				cursor: pointer;
				white-space: nowrap;

				&:hover {
					color: #037fff;
					border-color: #037fff;
				}
			}
		}
	}

	.variations,
	.details {
		width: 100%;

		.toggle {
			i {
				margin-right: 4px;
			}
		}

		.guid-input {
			margin-top: 7px;
		}

		/* Gameface has no CSS Grid -> flexbox. */
		.details-grid {
			margin: 4px 0 6px;
			display: flex;
			flex-direction: column;

			> div {
				width: 100%;
				min-width: 0;
				margin-bottom: 6px;
			}

			label {
				margin-bottom: 3px;
				display: block;
				font-size: 11px;
				color: #8da1b6;
			}

			input {
				width: 100%;
				box-sizing: border-box;
				height: 24px;
				font-size: 11px;
			}
		}

		.variations-grid {
			display: flex;
			flex-direction: column;
			margin: 4px 0 6px;

			.el-select {
				margin-top: 12px;
				width: 100%;
			}
		}
	}

	.transform-container {
		margin-bottom: 8px;

		/* Gameface has no CSS Grid -> flexbox column. */
		.transformControls {
			display: flex;
			flex-direction: column;
		}
	}

	.ebx-container {
		margin-top: 2px;

		.section-title {
			display: flex;
			flex-direction: row;
			align-items: center;
			font-size: 11px;
			font-weight: 500;
			letter-spacing: 0.4px;
			text-transform: uppercase;
			color: #8fa6c0;
		}

		.experimental-tag {
			margin-left: 8px;
			padding: 0 5px;
			font-size: 9px;
			line-height: 14px;
			letter-spacing: 0.3px;
			color: #ff9b9b;
			background-color: rgba(255, 138, 138, 0.14);
			border: 1px solid rgba(255, 45, 45, 0.45);
			border-radius: 3px;
		}

		.ebx-loading {
			padding: 12px 0;
			text-align: center;
			color: #7a8797;
		}

		.ebx-error {
			margin-top: 8px;
			padding: 6px 9px;
			font-size: 12px;
			color: #ffb3b3;
			background-color: rgba(255, 138, 138, 0.14);
			border-left: 2px solid rgba(255, 45, 45, 0.8);
			border-radius: 3px;
		}
	}

	/* The recursive EBX field tree — comfortable, consistent inspector sizing. */
	.ebx-wrapper {
		margin-top: 6px;
		font-size: 12px;
		line-height: 1.45;

		/* Gameface (Cohtml) flex items don't shrink below their content width without an
		   explicit min-width:0 at EVERY level. Without this the recursive EBX tree grew
		   wider at each nesting level (a reference chip measured 692px in a ~320px panel)
		   and expanded-reference field rows laid out far off-screen to the right (x≈1673)
		   — the fields were in the DOM but painted outside the inspector, so the panel
		   looked empty. Constraining the whole subtree keeps every level within the panel.
		   !important is required to beat the flex-item default min-width:auto and the
		   per-row width rules; without it the tree still blows out. (Harmless in the
		   browser, which already shrank these correctly.) */
		* {
			min-width: 0 !important;
		}

		.ReferenceBox {
			max-width: 100% !important;
			width: auto !important;
			box-sizing: border-box !important;
		}

		.table,
		.table-container,
		.field-value,
		.field-spacer {
			max-width: 100% !important;
		}

		/* Vector / transform value fields: a row-wide value column was collapsing to the
		   axis-label width, cramming the X/Y/Z inputs — and the blanket `* { min-width:0 }`
		   above let the first axis collapse to nothing. Force the value column + vector
		   controls to fill the row, and give each axis a real minimum (more specific than
		   the blanket, so it wins) so none disappears. */
		.row-wide > .field-value,
		.field-spacer {
			width: 100%;
		}
		.Vec2Control,
		.Vec3Control,
		.Vec4Control {
			width: 100%;
			flex: 1 1 auto;
		}
		.Vec2Control .vue-draggable-number-container,
		.Vec3Control .vue-draggable-number-container,
		.Vec4Control .vue-draggable-number-container {
			flex-grow: 1 !important;
			flex-shrink: 1 !important;
			flex-basis: auto !important;
			min-width: 30px !important;
		}

		/* A blueprint transform deep in the tree has a third of the panel's width; spend it on
		   the values. Copy/paste stays on the object transform at the top. */
		.transformControls .actions {
			display: none;
		}

		/* Keep number/text inputs on-theme and compact throughout the tree. */
		input {
			height: 24px;
			font-size: 12px;
		}
	}

	/* Divider above the EBX property tree so it reads as its own section under
	   the transform block. */
	.transform-container {
		padding-bottom: 8px;
		border-bottom: 1px solid rgba(255, 255, 255, 0.08);
	}

	/* Collapse = hide the content grid, keep the full toggle row visible (the old
	   height:14px clipped the "Details"/"Variations" label). */
	.details.collapsed .details-grid,
	.variations.collapsed .variations-grid {
		display: none;
	}

	.details .toggle,
	.variations .toggle {
		cursor: pointer;
		display: flex;
		align-items: center;
		font-size: 12px;
		padding: 2px 0;
	}
}
</style>
