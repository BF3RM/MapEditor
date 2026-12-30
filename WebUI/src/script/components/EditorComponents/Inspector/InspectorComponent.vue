<template>
	<div class="EditorComponent panel inspector-component">
		<div class="panel-body">
			<div v-if="!target && !multiSelection" class="empty">
				{{
					isFixedPart ? "This is a fixed part of the level. You can't select or move it." : 'Nothing selected'
				}}
			</div>
			<template v-else>
				<div class="head">
					<img class="type-icon" :class="{ disabled: target && !enabled }" :src="typeIconSrc" alt="" />
					<div class="head-text">
						<input
							v-if="target"
							class="name-input"
							:value="displayName"
							@blur="onNameChange"
							@keydown.enter="$event.target.blur()"
						/>
						<div v-else class="name">{{ nOfObjectsInGroup }} objects</div>
						<div v-if="multiSelection && !target" class="subtitle">
							Transform of {{ pivotName }}, the first selected
						</div>
						<div v-if="target" class="subtitle">
							<span class="type">{{ target.blueprintCtrRef.typeName || 'No type' }}</span>
							<span
								class="link"
								:title="'Show ' + blueprintPath + ' in the Content Browser'"
								@click="onReveal"
							>
								{{ blueprintPath }}
							</span>
						</div>
					</div>
				</div>

				<div class="filter">
					<Search v-model="filter.text" placeholder="Filter properties" />
				</div>

				<div v-if="shows('Transform', ['Position', 'Rotation', 'Scale', 'Mirror', 'Size'])" class="section">
					<div class="section-head" @click="toggle('transform')">
						<span class="fx-caret" :class="{ open: !collapsed.transform }"></span>
						Transform
						<span class="section-note">{{ isPinnedAway ? 'world' : worldSpace }}</span>
					</div>
					<div v-if="!collapsed.transform" class="section-body transform-container">
						<div v-if="isModeGroup" class="hint">
							If you move, copy or delete this, players see it after Save and Reload.
						</div>
						<linear-transform-control
							v-if="isPinnedAway"
							:hideLabel="false"
							:value="target.transform"
							@input="onPinnedInput"
							@dragend="onPinnedEnd"
							@blur="onPinnedEnd"
						/>
						<linear-transform-control
							v-else-if="worldSpace === 'local'"
							:hideLabel="false"
							:value="localTransform"
							@input="onLocalInput"
							@dragend="onEndDrag"
							@blur="onEndDrag"
						/>
						<linear-transform-control
							v-else
							:hideLabel="false"
							:value="transform"
							@input="onInput"
							@dragend="onEndDrag"
							@blur="onEndDrag"
						/>
						<div v-if="!isPinnedAway && !hasVehicle" class="mirror">
							<span class="size-label">Mirror</span>
							<div
								v-for="axis in ['x', 'y', 'z']"
								:key="axis"
								class="action"
								:title="'Mirrors along the ' + axis.toUpperCase() + ' axis of the object'"
								@click="onMirror(axis)"
							>
								{{ axis.toUpperCase() }}
							</div>
						</div>
						<div v-if="target" class="size" title="Width, height and length of the object">
							<span class="size-label">Size</span>
							{{ sizeText() }}
						</div>
					</div>
				</div>

				<template v-if="target">
					<div
						v-if="
							shows('Behavior', [
								'Open Blueprint',
								opening ? opening.label : '',
								'Enabled',
								'Variation',
								variationNames
							])
						"
						class="section"
					>
						<div class="section-head" @click="toggle('behavior')">
							<span class="fx-caret" :class="{ open: !collapsed.behavior }"></span>
							Behavior
						</div>
						<div v-if="!collapsed.behavior" class="section-body">
							<div v-if="opening" class="action" @click="opening.open()">{{ opening.label }}</div>
							<div class="action" @click="onOpenBlueprint">Open Blueprint</div>
							<div class="field">
								<span class="label">Enabled</span>
								<!-- Native checkbox does not toggle reliably in Gameface. -->
								<div class="fx-checkbox" :class="{ checked: enabled }">
									<span class="fx-checkbox-box" @click="onToggleEnable">
										<span class="fx-check"></span>
									</span>
								</div>
							</div>
							<div v-if="variations.length > 0 || missingVariation" class="field top">
								<span class="label">Variation</span>
								<div class="variations">
									<div class="variation-list">
										<div
											v-if="missingVariation"
											class="variation-option active"
											@click="onMissingVariationClick"
										>
											{{ missingNameOf(missingVariation) }}, not in this level
										</div>
										<div
											v-for="variation of variations"
											:key="variation.hash"
											class="variation-option"
											:class="{ active: target.variation === variation.hash }"
											:title="variation.name"
											@click="onVariationClick(variation.hash)"
										>
											{{ variation.name ? getFilename(variation.name) : 'Default variation' }}
										</div>
										<div v-if="othersToImport.length > 0" class="muted">From other levels</div>
										<div
											v-for="other of othersToImport"
											:key="other.hash"
											class="variation-option"
											:title="`${other.name}, from ${other.level}`"
											@click="onOtherVariationClick(other)"
										>
											{{ other.name }}
										</div>
									</div>
									<div v-if="others.importing" class="muted">Importing {{ others.importing }}...</div>
									<div v-if="others.isSearching" class="muted">
										Looking in other levels... The first time can take a minute.
									</div>
									<div
										v-else-if="!others.variations"
										class="link"
										title="Shows variations that this level doesn't have. The one you choose is imported into your project."
										@click="searchOtherLevels"
									>
										Show from other levels
									</div>
									<div v-else-if="othersToImport.length === 0" class="muted">
										Other levels have no more variations.
									</div>
									<div v-if="others.error" class="error">{{ others.error }}</div>
								</div>
							</div>
						</div>
					</div>

					<div v-if="prefab && shows('Prefab', [prefab.name])" class="section">
						<div class="section-head" @click="toggle('prefab')">
							<span class="fx-caret" :class="{ open: !collapsed.prefab }"></span>
							Prefab
						</div>
						<div v-if="!collapsed.prefab" class="section-body">
							<div class="field">
								<span class="label">Part of</span>
								<span class="value">{{ prefab.name }} v{{ prefab.version }}</span>
							</div>
							<div class="actions">
								<div class="action" @click="onOpenPrefab">Open prefab</div>
							</div>
						</div>
					</div>

					<div v-if="shows('Materials', ['Open material'])" class="section">
						<div class="section-head" @click="toggle('materials')">
							<span class="fx-caret" :class="{ open: !collapsed.materials }"></span>
							Materials
						</div>
						<div v-if="!collapsed.materials" class="section-body">
							<div class="action" @click="onOpenMaterial">Open material</div>
							<Promised v-if="!target.variation" :promise="partition">
								<template v-slot:pending><div class="hint">Loading materials...</div></template>
								<template v-slot:rejected="error"
									><div class="error">{{ error.message }}</div></template
								>
								<template v-slot="data">
									<material-inspector
										v-if="data && data.primaryInstance && data.primaryInstance.fields.object"
										:key="objectGuid"
										:blueprint="data"
										:overrides="target.EBXOverrides"
										@input="onEBXInput($event)"
									/>
								</template>
							</Promised>
						</div>
					</div>

					<div
						v-if="hasDestruction && shows('Destruction', ['Health', 'Destroyed', 'Can be destroyed'])"
						class="section"
					>
						<div class="section-head" @click="toggle('destruction')">
							<span class="fx-caret" :class="{ open: !collapsed.destruction }"></span>
							Destruction
						</div>
						<div v-if="!collapsed.destruction" class="section-body">
							<Promised :promise="partition">
								<template v-slot:pending><div class="hint">Loading...</div></template>
								<template v-slot:rejected="error"
									><div class="error">{{ error.message }}</div></template
								>
								<template v-slot="data">
									<destruction-inspector
										v-if="data && data.primaryInstance"
										:key="objectGuid"
										:blueprint="data"
										:gameObject="target"
										:overrides="target.EBXOverrides"
										@input="onRecords"
										@remove="onRecordsRemoved"
									/>
								</template>
							</Promised>
						</div>
					</div>

					<div class="section">
						<div class="section-head" @click="toggle(propertiesSection)">
							<span class="fx-caret" :class="{ open: !collapsed[propertiesSection] }"></span>
							Properties
							<span class="section-note" title="Some changes here may not work in the game"
								>experimental</span
							>
						</div>
						<div v-if="!collapsed[propertiesSection]" class="section-body ebx-wrapper">
							<div v-if="holdsLevelObjects" class="hint">
								This only groups other objects. Select one of them in the Outliner.
							</div>
							<Promised v-else :promise="partition">
								<template v-slot:pending>
									<div class="hint">Loading...</div>
								</template>
								<template v-slot="data">
									<div>
										<div v-if="vehicleProblem" class="error">{{ vehicleProblem }}</div>
										<div v-if="vehicleTarget" class="hint">{{ vehicleHint }}</div>
										<reference-property
											v-if="data && !readsVehicle && blueprint && blueprint.fields.object"
											:overrides="target.EBXOverrides"
											:gameObject="target"
											@input="onEBXInput($event)"
											:autoOpen="true"
											:currentPath="data.name"
											:field="blueprint.fields.object"
											:reference="blueprint.fields.object.value"
											:partition="data"
											:instance="blueprint"
										></reference-property>
										<array-property
											v-else-if="
												data && blueprint && blueprint.fields && blueprint.fields.objects
											"
											:overrides="target.EBXOverrides"
											:gameObject="target"
											@input="onEBXInput($event, true)"
											:autoOpen="blueprint.fields.objects.value.length < 6"
											:currentPath="data.name"
											:field="blueprint.fields.objects"
											:instance="blueprint"
											:reference="blueprint"
											:partition="data"
										></array-property>
									</div>
								</template>
								<template v-slot:rejected="error">
									<div class="error">Error: {{ error.message }}</div>
								</template>
							</Promised>
						</div>
					</div>

					<div v-if="shows('Advanced', advancedLabels)" class="section">
						<div class="section-head" @click="toggle('advanced')">
							<span class="fx-caret" :class="{ open: !collapsed.advanced }"></span>
							Advanced
						</div>
						<div v-if="!collapsed.advanced" class="section-body">
							<div v-for="item of advancedFields" :key="item.label" class="field">
								<span class="label">{{ item.label }}</span>
								<input :value="item.value" readonly @click="$event.target.select()" />
							</div>
						</div>
					</div>
				</template>
			</template>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Watch } from 'vue-property-decorator';
import EditorComponent from '../EditorComponent.vue';
import { signals } from '@/script/modules/Signals';
import SetObjectNameCommand from '@/script/commands/SetObjectNameCommand';
import SetVariationCommand from '@/script/commands/SetVariationCommand';
import EnableGameObjectCommand from '@/script/commands/EnableGameObjectCommand';
import DisableGameObjectCommand from '@/script/commands/DisableGameObjectCommand';
import { SetTransformCommand } from '@/script/commands/SetTransformCommand';
import SetEBXFieldCommand, { dropEdit, IEbxEdit, recordEdit } from '@/script/commands/SetEBXFieldCommand';
import { describe, IEbxRecordDraft, withId, withSteps } from '@/script/modules/StructuralOverrides';
import LinearTransformControl from '@/script/components/controls/LinearTransformControl.vue';
import { gameplayKind } from '@/script/types/Blueprint';
import { readInstance } from '@/script/modules/Gameplay';
import { openingOf, vehicleOf } from '@/script/modules/OpenObject';
import { RecordSource } from '@/script/modules/RecordSource';
import { GameObject } from '@/script/types/GameObject';
import Instance from '@/script/types/ebx/Instance';
import type { CommandActionResult } from '@/script/types/CommandActionResult';
import { missingNameOf, missingVariationOf, missingVariations } from '@/script/modules/MissingVariations';
import { importVariation, OtherVariation, variationsInGame } from '@/script/modules/OtherVariations';
import { errorText, getFilename } from '@/script/modules/Utils';
import DestructionInspector from './DestructionInspector.vue';
import MaterialInspector from './MaterialInspector.vue';
import ArrayProperty from './EBXComponents/ArrayProperty.vue';
import ReferenceProperty from './EBXComponents/ReferenceProperty.vue';
import Search from '@/script/components/widgets/Search.vue';
import { Promised } from 'vue-promised';
import { Vector3 } from 'three';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { WORLD_SPACE } from '@/script/types/Enums';
import { assetNameOf, prefabAbove, recipeOf } from '@/script/modules/BlueprintAssets';

/** What the Variation list knows about the other levels, for one blueprint. */
interface OtherLevels {
	/** Every variation that the game has, once the author asked. */
	variations: OtherVariation[] | null;
	isSearching: boolean;
	/** The name of the variation that is on its way. */
	importing: string;
	error: string;
}

const NOT_ASKED: OtherLevels = { variations: null, isSearching: false, importing: '', error: '' };

@Component({
	components: {
		LinearTransformControl,
		ArrayProperty,
		ReferenceProperty,
		DestructionInspector,
		MaterialInspector,
		Promised,
		Search
	},
	provide() {
		const inspector = this as InspectorComponent;
		return {
			// Read by InstanceProperty at every depth of the EBX tree.
			inspectorFilter: inspector.filter,
			vehicleAccess: {
				get isVehicle() {
					return !!inspector.vehicleTarget;
				},
				get source() {
					return inspector.vehicle;
				}
			},
			recordAccess: {
				get overridesOf() {
					return inspector.vehicle && inspector.sharesValues ? inspector.vehicle.overridesBehind : null;
				},
				get sharedOf() {
					return inspector.vehicle && inspector.vehicle.sharedBehind;
				}
			}
		};
	}
})
export default class InspectorComponent extends EditorComponent {
	// Shown instead of the selection while set, for a pinned Details tab.
	@Prop({ default: null }) readonly pinnedObject!: GameObject | null;

	selectedGameObject: GameObject | null = null;
	nOfObjectsInGroup = 0;
	isFixedPart = false;
	pivotName = '';
	/** VU can turn a vehicle over, but not mirror it. */
	hasVehicle = false;
	enabled = true;
	partition: Promise<any> | null = null;
	/** A new vehicle is in the partition of the vehicle that it was made from. */
	blueprint: Instance | null = null;
	/** The blueprint that partition is of. */
	partitionBlueprint = '';
	worldSpace: WORLD_SPACE = WORLD_SPACE.local;
	transform: LinearTransform = new LinearTransform();
	localTransform: LinearTransform = new LinearTransform();
	pendingTransform: LinearTransform | null = null;
	filter = { text: '' };
	/** Changes when a blueprint can have got another variation. */
	blueprintUpdates = 0;
	/** By the instance guid of the blueprint, once the author asked. */
	otherLevels: Record<string, OtherLevels> = {};

	missingNameOf = missingNameOf;
	getFilename = getFilename;
	vehicle: RecordSource | null = null;
	vehicleProblem = '';

	collapsed: { [section: string]: boolean } = {
		transform: false,
		behavior: false,
		prefab: false,
		materials: false,
		destruction: true,
		properties: false,
		vehicleProperties: true,
		advanced: true
	};

	private connections: { disconnect(): void }[] = [];

	mounted() {
		this.connections = [
			signals.blueprintsRegistered.connect(() => this.blueprintUpdates++),
			signals.selectionGroupChanged.connect(this.onSelectionGroupChanged.bind(this)),
			signals.pickedFixedPart.connect((isFixed) => (this.isFixedPart = isFixed)),
			signals.selectedGameObject.connect(this.onSelection.bind(this)),
			signals.deselectedGameObject.connect(this.onSelection.bind(this)),
			signals.objectChanged.connect(this.onObjectChanged.bind(this)),
			signals.worldSpaceChanged.connect(this.onWorldSpaceUpdated.bind(this)),
			// Re-render after an EBX edit is echoed (FrostbiteDataManager applies the override to the
			// GameObject just before us) so EBXOverrides re-fans the accumulated value into the field
			// controls. Without this a Vec3 control keeps cloning the base value and only the last
			// channel edit survives.
			signals.setEBXField.connect(this.onEBXFieldEchoed.bind(this)),
			signals.setBlueprintOverrides.connect(this.onEBXFieldEchoed.bind(this)),
			signals.spawnedGameObject.connect(this.onSpawnedGameObject.bind(this))
		];

		// The tab can open after the selection was made, so read the current state.
		this.worldSpace = window.editor.threeManager.worldSpace;
		this.onSelection();
		this.readSelectionTransform();
	}

	beforeDestroy() {
		for (const connection of this.connections) {
			connection.disconnect();
		}
	}

	get target(): GameObject | null {
		if (this.pinnedObject) {
			return this.pinnedObject;
		}

		return this.nOfObjectsInGroup === 1 ? this.selectedGameObject : null;
	}

	get isPinnedAway(): boolean {
		return this.pinnedObject !== null && this.target !== this.selectedGameObject;
	}

	get multiSelection() {
		return this.nOfObjectsInGroup > 1;
	}

	get objectGuid(): string {
		return this.target ? this.target.guid.toString() : '';
	}

	get displayName(): string {
		if (!this.target) {
			return '';
		}

		const splitName = this.target.name.split('/');
		return splitName[splitName.length - 1];
	}

	get blueprintPath(): string {
		return this.target ? this.target.blueprintCtrRef.name.toString() : '';
	}

	/** A base, flag, spawn or Rush station of a new map. The server puts its changes into the level when that loads. */
	get isModeGroup(): boolean {
		return /^Levels\/EditorMap\/\w+\/(base_|flag_|.*_spawn_\d+$|.*_station_\w$)/.test(this.blueprintPath);
	}

	get holdsLevelObjects(): boolean {
		return ['WorldPartData', 'SubWorldData'].includes(this.target!.blueprintCtrRef.typeName);
	}

	get hasDestruction(): boolean {
		return this.target!.blueprintCtrRef.typeName === 'ObjectBlueprint';
	}

	get variations(): { hash: number; name: string }[] {
		if (!this.target || this.blueprintUpdates < 0) {
			return [];
		}

		const bp = window.editor.blueprintManager.getBlueprintByGuid(this.target.blueprintCtrRef.instanceGuid);
		return bp ? bp.variations : [];
	}

	get others(): OtherLevels {
		return this.otherLevels[this.blueprintRecord().instance] || NOT_ASKED;
	}

	get othersToImport(): OtherVariation[] {
		const hashes = this.variations.map(({ hash }) => hash);
		return (this.others.variations || []).filter(({ hash }) => !hashes.includes(hash));
	}

	async searchOtherLevels() {
		const blueprint = this.blueprintRecord();
		const others = { ...NOT_ASKED, isSearching: true };
		this.$set(this.otherLevels, blueprint.instance, others);

		try {
			others.variations = await variationsInGame(blueprint);
		} catch (error) {
			others.error = errorText(error);
		} finally {
			others.isSearching = false;
		}
	}

	async onOtherVariationClick(other: OtherVariation) {
		const { others } = this;
		if (others.importing) return;

		const target = this.target!;
		// An object that waits for this variation gets it from the server.
		const isWaiting = target.variation === other.hash;
		others.importing = other.name;
		others.error = '';

		try {
			await importVariation(this.blueprintRecord(), other);

			if (!isWaiting) {
				window.editor.execute(new SetVariationCommand(target.getGameObjectTransferData(), other.hash));
			}
		} catch (error) {
			others.error = `${other.name}: ${errorText(error)}`;
			window.LogError(others.error);
		} finally {
			others.importing = '';
		}
	}

	private blueprintRecord() {
		const { partitionGuid, instanceGuid } = this.target!.blueprintCtrRef;
		return { partition: partitionGuid.toString(), instance: instanceGuid.toString() };
	}

	get missingVariation() {
		return this.target ? missingVariationOf(this.objectGuid) : undefined;
	}

	onMissingVariationClick() {
		missingVariations.open = true;
	}

	get variationNames(): string {
		return this.variations.map((v) => v.name).join(' ');
	}

	/** The placed prefab that the object is or is in. */
	get prefab() {
		const use = this.target ? prefabAbove(this.target) : null;
		return use && recipeOf(assetNameOf(use));
	}

	get advancedFields(): { label: string; value: string }[] {
		if (!this.target) {
			return [];
		}

		const ref = this.target.blueprintCtrRef;
		return [
			{ label: 'Blueprint', value: ref.name.toString() },
			{ label: 'Type', value: ref.typeName.toString() },
			{ label: 'Instance Guid', value: ref.instanceGuid.toString() },
			{ label: 'Partition Guid', value: ref.partitionGuid.toString() },
			{ label: 'Object Guid', value: this.objectGuid },
			{ label: 'Variation', value: String(this.target.variation) }
		];
	}

	get advancedLabels(): string[] {
		return this.advancedFields.map((item) => item.label);
	}

	// Same per-type icon set as the Explorer and Hierarchy.
	get typeIconSrc(): string {
		const type = this.target ? this.target.blueprintCtrRef.typeName || 'Default' : 'MultiSelection';
		try {
			// eslint-disable-next-line @typescript-eslint/no-var-requires
			return require('@/icons/types/new/' + type + '.svg');
		} catch (e) {
			// eslint-disable-next-line @typescript-eslint/no-var-requires
			return require('@/icons/types/new/Default.svg');
		}
	}

	@Watch('target', { immediate: true })
	onTargetChanged() {
		this.readPartition();
		this.enabled = this.target ? this.target.enabled : true;
		this.pendingTransform = null;
	}

	shows(section: string, labels: string[]): boolean {
		const text = this.filter.text.trim().toLowerCase();
		if (!text) {
			return true;
		}

		return [section].concat(labels).some((label) => label.toLowerCase().indexOf(text) !== -1);
	}

	toggle(section: string) {
		this.collapsed[section] = !this.collapsed[section];
	}

	onReveal() {
		signals.reveal.emit(this.blueprintPath);
	}

	// The inner values of a vehicle are on the pages of its document.
	get propertiesSection() {
		const { target } = this;
		return target && gameplayKind(target.blueprintCtrRef.typeName) === 'vehicle'
			? 'vehicleProperties'
			: 'properties';
	}

	get vehicleTarget() {
		return this.target ? vehicleOf(this.target) : undefined;
	}

	// The game makes the vehicle of a place again and again, and values of its own would be lost.
	get sharesValues() {
		return !!this.vehicleTarget && this.target!.isMadeInPlay;
	}

	get readsVehicle() {
		return !!this.vehicleTarget && !this.vehicle && !this.vehicleProblem;
	}

	get vehicleHint() {
		if (this.readsVehicle) return 'Loading...';
		return this.sharesValues
			? 'Changes all vehicles of this kind.'
			: 'Changes only this vehicle. Use Test Build to see it.';
	}

	// Its components belong to the document of the vehicle.
	@Watch('vehicleTarget')
	@Watch('collapsed.vehicleProperties')
	async readVehicle() {
		const { target, vehicleTarget } = this;
		// The rows stay while the same vehicle is read again.
		if (this.vehicle?.id !== vehicleTarget?.instance?.toLowerCase()) this.vehicle = null;
		this.vehicleProblem = '';
		if (!vehicleTarget || this.collapsed.vehicleProperties) return;
		try {
			const vehicle = await RecordSource.read(vehicleTarget, target);
			if (target === this.target) this.vehicle = vehicle;
		} catch (error) {
			if (target === this.target) this.vehicleProblem = errorText(error);
		}
	}

	// Edits of this editor, another one, undo or redo.
	get shownVehicle() {
		return { vehicle: this.vehicle, state: this.vehicle && this.vehicle.state() };
	}

	@Watch('shownVehicle')
	refreshVehicle(now: { vehicle: unknown; state: unknown }, before: { vehicle: unknown; state: unknown }) {
		if (now.vehicle === before.vehicle && now.state !== before.state) this.vehicle!.refresh();
	}

	get opening() {
		return this.target && openingOf(this.target);
	}

	onOpenBlueprint() {
		if (this.target) signals.openDocument.emit('blueprint', this.target);
	}

	onOpenMaterial() {
		if (this.target) signals.openDocument.emit('shader', this.target);
	}

	onOpenPrefab() {
		signals.openPanel.emit('prefab');
	}

	onEBXFieldEchoed() {
		this.$nextTick(() => this.$forceUpdate());
	}

	/** An object that is placed again keeps its guid. A prefab has another blueprint when it changed. */
	private onSpawnedGameObject({ gameObjectTransferData }: CommandActionResult) {
		if (!this.target?.guid.equals(gameObjectTransferData.guid)) return;

		if (this.target.blueprintCtrRef.instanceGuid.toString() !== this.partitionBlueprint) this.readPartition();
		this.$forceUpdate();
	}

	private readPartition() {
		this.partition = this.target ? this.readBlueprint(this.target) : null;
		this.partitionBlueprint = this.target ? this.target.blueprintCtrRef.instanceGuid.toString() : '';
	}

	private async readBlueprint(target: GameObject) {
		const partition = await target.partition;
		const { partitionGuid, instanceGuid } = target.blueprintCtrRef;
		const found = vehicleOf(target) && (await readInstance(String(partitionGuid), String(instanceGuid)));
		if (target === this.target) this.blueprint = found || (partition && partition.primaryInstance);
		return partition;
	}

	private onWorldSpaceUpdated(ws: WORLD_SPACE) {
		this.worldSpace = ws;
	}

	private onObjectChanged(gameObject: GameObject, field: string, value: any) {
		if (!gameObject || gameObject !== this.target) {
			return;
		}

		if (field === 'enabled') {
			this.enabled = value;
		}

		this.$forceUpdate();
	}

	private onSelection() {
		this.isFixedPart = false;
		const group = window.editor.selectionGroup;
		this.nOfObjectsInGroup = group.selectedGameObjects.length;
		this.selectedGameObject = this.nOfObjectsInGroup === 1 ? group.selectedGameObjects[0] : null;
		this.pivotName = group.selectedGameObjects[0]?.getCleanName() ?? '';
		this.hasVehicle = group.selectedGameObjects.some(
			({ blueprintCtrRef }) => blueprintCtrRef.typeName === 'VehicleBlueprint'
		);
	}

	private onSelectionGroupChanged() {
		this.readSelectionTransform();
		window.editor.editorCore.RequestUpdate();
	}

	private readSelectionTransform() {
		const group = window.editor.selectionGroup;
		this.transform = group.transform;

		if (group.selectedGameObjects.length > 0) {
			this.localTransform = group.selectedGameObjects[0].localTransform;
		}
	}

	onInput(newTrans: LinearTransform) {
		const group = window.editor.selectionGroup;
		if (group !== null) {
			group.position.set(newTrans.position.x, newTrans.position.y, newTrans.position.z);
			group.scale.set(newTrans.scale.x, newTrans.scale.y, newTrans.scale.z);
			group.rotation.setFromQuaternion(newTrans.rotation);

			group.onClientOnlyMove();
			window.editor.editorCore.RequestUpdate();
		}
	}

	onLocalInput(newTrans: LinearTransform) {
		const group = window.editor.selectionGroup;
		const { parent } = group.selectedGameObjects[0];
		const matrix = newTrans.toMatrix();
		// Below a mirrored parent the scale has other signs in the level. An axis that changes its sign does so in both.
		const signs = group.scale.clone().multiply(this.localTransform.scale).multiply(newTrans.scale);

		if (parent) {
			matrix.premultiply(parent.matrixWorld);
		}
		this.onInput(new LinearTransform().setFromMatrix(matrix, signs));
	}

	onMirror(axis: 'x' | 'y' | 'z') {
		window.editor.selectionGroup.mirror(axis);
	}

	onEndDrag() {
		const group = window.editor.selectionGroup;
		window.editor.setUpdating(false);
		if (group) {
			group.onClientOnlyMoveEnd();
		}
	}

	// A pinned object that is not selected cannot move with the selection group's gizmo path.
	// The edit is sent as one transform command when the gesture ends.
	onPinnedInput(newTrans: LinearTransform) {
		this.pendingTransform = newTrans;
	}

	onPinnedEnd() {
		if (!this.target || !this.pendingTransform) {
			return;
		}

		window.editor.execute(new SetTransformCommand(this.target.getGameObjectTransferData(), this.pendingTransform));
		this.pendingTransform = null;
	}

	// A method: the objects are not reactive, and onObjectChanged renders the panel again.
	sizeText() {
		const { matrixWorld } = this.target!;
		const bounds = window.editor.threeManager.getBounds([this.target!], matrixWorld.clone().invert());
		if (bounds.isEmpty()) return 'Unknown';

		const size = bounds.getSize(new Vector3()).multiply(new Vector3().setFromMatrixScale(matrixWorld));
		return size.toArray().map((length) => length.toFixed(2)).join(' x ') + ' m';
	}

	onToggleEnable() {
		if (!this.target) {
			return;
		}

		const data = this.target.getGameObjectTransferData();
		window.editor.execute(this.enabled ? new DisableGameObjectCommand(data) : new EnableGameObjectCommand(data));
		this.enabled = !this.enabled;
	}

	onVariationClick(hash: number) {
		if (this.target) {
			window.editor.execute(new SetVariationCommand(this.target.getGameObjectTransferData(), hash));
		}
	}

	onNameChange(e: InputEvent) {
		const value = (e.target as HTMLInputElement).value;
		if (this.target && value && value !== this.displayName) {
			window.editor.execute(new SetObjectNameCommand(this.target.getGameObjectTransferData(), value));
		}
	}

	// `draft` is a record whose path starts below the blueprint's root field.
	onEBXInput(draft: IEbxRecordDraft, addObjectsField = false) {
		const target = this.target;
		if (!target) {
			return;
		}
		if (this.sharesValues) {
			this.setVehicleField(draft);
			return;
		}
		const record = withSteps([addObjectsField ? 'objects' : 'object'], draft);
		const name = 'Change ' + describe(withId(record)).label + ' of ' + target.getCleanName();
		window.editor.execute(new SetEBXFieldCommand(target.guid, [recordEdit(target, record)], name));
		this.$forceUpdate();
	}

	private setVehicleField(draft: IEbxRecordDraft) {
		const { vehicle } = this;
		if (!vehicle) return;
		const [root] = vehicle.components;
		this.vehicleProblem = draft.behind ? '' : vehicle.fieldProblem(root);
		if (this.vehicleProblem) return;
		vehicle.setField(root, draft).catch((error) => {
			this.vehicleProblem = errorText(error);
		});
	}

	// Several records of the object as one step. Their paths start at the object of the blueprint.
	onRecords(drafts: IEbxRecordDraft[], name: string) {
		const target = this.target!;
		const edits = drafts.map((draft) => recordEdit(target, withSteps(['object'], draft)));
		this.sendEdits(target, edits, name);
	}

	onRecordsRemoved(drafts: IEbxRecordDraft[], name: string) {
		const target = this.target!;
		const edits = drafts.map((draft) => dropEdit(target, withId(withSteps(['object'], draft)).id));
		this.sendEdits(target, edits, name);
	}

	private sendEdits(target: GameObject, edits: IEbxEdit[], name: string) {
		const changes = edits.filter(({ record, expect }) => JSON.stringify(record) !== JSON.stringify(expect));
		if (changes.length) {
			window.editor.execute(new SetEBXFieldCommand(target.guid, changes, name + ': ' + target.getCleanName()));
			this.$forceUpdate();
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
	background: #292d32;
	color: #dfe4ea;
	font-size: 13px;

	&.panel > .panel-body {
		overflow-x: hidden;
	}

	input {
		max-width: 100%;
		box-sizing: border-box;
		height: 24px;
		padding: 0 6px;
		font-size: 13px;
		color: #dfe4ea;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
	}

	input:focus {
		border-color: #65b5ed;
	}

	.size {
		display: flex;
		align-items: center;
		margin-top: 4px;
		height: 24px;
		font-size: 12px;
		color: #dfe4ea;
	}

	.mirror {
		display: flex;
		align-items: center;
		margin-top: 4px;

		.action {
			width: 28px;
			margin: 0 4px 0 0;
			padding: 0;
		}
	}

	.size-label {
		width: 20%;
		font-size: 10px;
		text-transform: uppercase;
	}

	.empty,
	.hint {
		padding: 10px;
		font-size: 12px;
		color: #abb3bd;
	}

	.error {
		padding: 6px 10px;
		font-size: 12px;
		color: #ffb3b3;
	}

	.head {
		display: flex;
		flex-direction: row;
		align-items: center;
		padding: 10px 10px 6px;
		min-width: 0;
	}

	.type-icon {
		flex: 0 0 20px;
		width: 20px;
		height: 20px;
		margin-right: 8px;

		&.disabled {
			opacity: 0.4;
		}
	}

	.head-text {
		flex: 1 1 auto;
		min-width: 0;
	}

	.name-input {
		width: 100%;
		height: 26px;
		font-size: 15px;
		font-weight: 500;
		background-color: transparent;
		border-color: transparent;
	}

	.name-input:hover,
	.name-input:focus {
		background-color: #1e2125;
		border-color: #15181b;
	}

	.name {
		font-size: 15px;
		font-weight: 500;
	}

	.subtitle {
		display: flex;
		flex-direction: row;
		min-width: 0;
		padding: 0 6px;
		font-size: 12px;
		color: #abb3bd;

		.type {
			flex: 0 0 auto;
			margin-right: 6px;
		}

		.link {
			display: block;
			flex: 1 1 auto;
			min-width: 0;
			overflow: hidden;
			white-space: nowrap;
			text-overflow: ellipsis;
			color: #65b5ed;
			cursor: pointer;
		}
	}

	.filter {
		padding: 0 10px 8px;
		border-bottom: 1px solid #15181b;
	}

	.section {
		border-bottom: 1px solid #15181b;
	}

	.section-head {
		display: flex;
		flex-direction: row;
		align-items: center;
		height: 28px;
		padding: 0 10px;
		font-weight: 500;
		cursor: pointer;
		user-select: none;
	}

	.section-note {
		margin-left: auto;
		font-size: 12px;
		font-weight: 400;
		color: #abb3bd;
	}

	.section-body {
		padding: 2px 10px 8px;
		min-width: 0;
	}

	.field {
		display: flex;
		flex-direction: row;
		align-items: center;
		min-height: 25px;
		min-width: 0;
		margin: 2px 0;

		&.top {
			align-items: flex-start;
		}

		.label {
			display: block;
			// Gameface keeps a flex-basis in percent when the panel gets narrower.
			flex: 0 0 auto;
			width: 37%;
			min-width: 0;
			overflow: hidden;
			white-space: nowrap;
			text-overflow: ellipsis;
			color: #abb3bd;
		}

		.value,
		input,
		.variations {
			flex: 1 1 auto;
			min-width: 0;
		}

		.variations .link,
		.variations .muted,
		.variations .error {
			padding: 4px 0;
			font-size: 12px;
		}

		.variations .link {
			color: #65b5ed;
			cursor: pointer;
		}

		.variations .link:hover {
			text-decoration: underline;
		}

		.variations .muted {
			color: #abb3bd;
		}
	}

	.actions {
		display: flex;
		flex-direction: row;
		margin-top: 4px;

		.action {
			margin-right: 6px;
		}
	}

	.action {
		display: flex;
		align-items: center;
		justify-content: center;
		height: 24px;
		margin: 2px 0 6px;
		padding: 0 10px;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
		cursor: pointer;
		white-space: nowrap;
	}

	.action:hover {
		border-color: #65b5ed;
	}

	.variation-option {
		background: #1e2125;
		border-color: #15181b;
	}

	.variation-option.active {
		background: #65b5ed;
		color: #15181b;
	}

	.transform-container .transformControls {
		display: flex;
		flex-direction: column;
	}

	.transformControls input {
		width: 100%;
	}

	/* The recursive EBX field tree. */
	.ebx-wrapper {
		font-size: 12px;
		line-height: 1.45;
		overflow-x: auto;

		/* Gameface (Cohtml) flex items do not shrink below their content width without an explicit
		   min-width:0 at every level. Without it the recursive tree grew wider at each nesting level
		   and painted its rows outside the panel. !important beats the flex-item default and the
		   per-row width rules. */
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

		/* The blanket min-width:0 above lets the first vector axis collapse to nothing. */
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
		.Vec3Control > .label {
			min-width: 50px !important;
		}

		/* Copy/paste stays on the object transform at the top. */
		.transformControls .actions {
			display: none;
		}

		input {
			font-size: 12px;
		}
	}
}
</style>
