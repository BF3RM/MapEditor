<template>
	<div class="prefab-editor">
		<div class="pe-section pe-library">
			<div class="pe-head">
				<span class="pe-title">Prefabs</span>
				<span class="pe-meta pe-grow">{{ prefabs.length }}</span>
				<span class="pe-action" @click="Refresh" title="Ask the server for the list again">Refresh</span>
			</div>
			<div class="pe-list">
				<div v-if="prefabs.length === 0" class="pe-empty">
					No prefabs yet. Select objects and save them below.
				</div>
				<div
					v-for="prefab in prefabs"
					:key="prefab.name"
					class="pe-row"
					:class="{ selected: selectedName === prefab.name }"
					@click="SelectPrefab(prefab.name)"
				>
					<span class="pe-name" :title="prefab.name">{{ prefab.name }}</span>
					<span class="pe-meta">v{{ prefab.version }}</span>
					<span class="pe-meta" :title="plural(placementCount(prefab.name), 'use') + ' in this level'">
						{{ plural(placementCount(prefab.name), 'use') }}
					</span>
				</div>
			</div>
		</div>

		<div class="pe-confirm" v-if="confirmation">
			<div class="pe-note">{{ confirmation.message }}</div>
			<div
				v-if="confirmation.option"
				class="pe-option"
				role="checkbox"
				tabindex="0"
				:aria-checked="confirmation.optionChecked"
				@click="confirmation.optionChecked = !confirmation.optionChecked"
				@keydown.space.prevent="confirmation.optionChecked = !confirmation.optionChecked"
			>
				<span class="pe-check" :class="{ checked: confirmation.optionChecked }">
					{{ confirmation.optionChecked ? 'x' : '' }}
				</span>
				<span class="pe-grow">{{ confirmation.option }}</span>
			</div>
			<div class="pe-actions">
				<span class="pe-grow"></span>
				<span class="pe-action" @click="confirmation = null">Cancel</span>
				<span class="pe-action danger" @click="Confirm">{{ confirmation.label }}</span>
			</div>
		</div>

		<div class="pe-section pe-current" v-if="definitionName">
			<div class="pe-head">
				<span class="pe-title pe-name" :title="definitionName">{{ definitionName }}</span>
				<span class="pe-meta" v-if="libraryHeader">v{{ libraryHeader.version }}</span>
				<span class="pe-meta" :title="'Placed uses of this prefab in the level'">
					{{ plural(placementCount(definitionName), 'use') }}
				</span>
			</div>
			<div class="pe-subhead">
				<template v-if="placement">
					<span class="pe-grow"> This placement - v{{ placement.version }} </span>
					<span class="pe-changed" v-if="changedCount > 0">{{ plural(changedCount, 'local change') }}</span>
					<span v-else>No local changes</span>
					<span class="pe-link" @click="OpenDefinition" title="Show the shared definition of this prefab">
						Open prefab
					</span>
				</template>
				<template v-else>
					<span class="pe-grow">Definition</span>
					<span v-if="libraryHeader && !use">Saved {{ FormatTime(libraryHeader.timestamp) }}</span>
					<span class="pe-link" v-if="use" @click="EditUse" title="Edit the selected use of this prefab">
						Edit selected use
					</span>
				</template>
			</div>

			<div class="pe-note warn" v-if="placement && libraryHeader && libraryHeader.version > placement.version">
				This use is at v{{ placement.version }}, the library has v{{ libraryHeader.version }}. Changes are not
				compared against a newer version. Reset rebuilds it from v{{ libraryHeader.version }}.
			</div>
			<div class="pe-note warn" v-else-if="placement && !libraryHeader">
				{{ placement.name }} is no longer in the library. Reset is not possible.
			</div>
			<div
				class="pe-note warn"
				v-else-if="!placement && use && libraryHeader && libraryHeader.version > use.version"
			>
				The selected use is at v{{ use.version }}. This is v{{ libraryHeader.version }}.
			</div>

			<div class="pe-list pe-members">
				<div v-if="!definition" class="pe-empty">Loading definition...</div>
				<div v-else-if="definition.missing && !placement" class="pe-empty">
					{{ definition.name }} is no longer in the library.
				</div>
				<div
					v-for="member in members"
					:key="member.index"
					class="pe-row"
					:class="{
						selected: member.index === selectedMember,
						disabled: !member.enabled,
						removed: member.removed
					}"
					:title="member.name + (member.offset ? '\nOffset from pivot: ' + member.offset : '')"
					@click="SelectMember(member, $event)"
					@dblclick="OpenDetails"
				>
					<span class="pe-marker" :class="{ changed: member.changed }"></span>
					<span class="pe-indent" v-if="member.index !== 1 && hasPivot"></span>
					<span class="pe-name">{{ member.shortName || 'Member ' + member.index }}</span>
					<span class="pe-meta" v-if="member.index === 1">pivot</span>
					<span class="pe-meta pe-changes" :class="{ changed: member.changed }">{{ member.changes }}</span>
				</div>
			</div>

			<template v-if="placement">
				<div class="pe-note" v-if="placementNote">{{ placementNote }}</div>
				<div class="pe-actions">
					<span
						class="pe-action"
						:class="{ disabled: addableObjects.length === 0 }"
						@click="AddSelection"
						title="Make the selected plain objects members of this use. The prefab changes when you apply"
					>
						Add selection{{ addableObjects.length > 0 ? ' (' + addableObjects.length + ')' : '' }}
					</span>
					<span
						class="pe-action danger"
						:class="{ disabled: !canRemoveMember }"
						@click="RemoveMember"
						title="Take this member out of the use. The object stays in the level"
					>
						Remove
					</span>
					<span class="pe-grow"></span>
					<span
						class="pe-action"
						:class="{ disabled: !canResetMember }"
						@click="ResetMember"
						title="Rebuild this member from the definition"
					>
						Reset
					</span>
					<span
						class="pe-action primary"
						:class="{ disabled: !canApplyMember }"
						@click="ApplyMember"
						title="Save only this member into the next version of the prefab"
					>
						{{ selectedRow && selectedRow.removed ? 'Apply removal' : 'Apply member' }}
					</span>
				</div>
				<div class="pe-actions">
					<span class="pe-action" @click="SelectAllMembers">Select all</span>
					<span class="pe-action" @click="FramePlacement">Frame</span>
					<span class="pe-grow"></span>
					<span
						class="pe-action"
						:class="{ disabled: !libraryHeader }"
						@click="Reset"
						title="Rebuild this use from the library definition at its current pivot"
					>
						Reset to v{{ libraryHeader ? libraryHeader.version : placement.version }}
					</span>
					<span
						class="pe-action primary"
						@click="Apply"
						title="Save every member of this use as the next version of the prefab"
					>
						Apply to prefab
					</span>
				</div>
			</template>

			<document-preview class="pe-preview" v-if="native && previewGuids.length > 0" :guids="previewGuids" />

			<div class="pe-actions" v-if="libraryHeader">
				<span
					class="pe-action"
					@click="SelectPlacements"
					:class="{ disabled: placementCount(libraryHeader.name) === 0 }"
					title="Select every placed member of this prefab"
				>
					Select uses
				</span>
				<span class="pe-action danger" @click="Delete">Delete</span>
				<span class="pe-grow"></span>
				<span
					class="pe-action primary"
					@click="Place"
					title="Place the pivot at the last viewport cursor position, like a blueprint spawn"
				>
					Place
				</span>
			</div>
		</div>

		<div class="pe-section pe-create">
			<div class="pe-head">
				<span class="pe-title pe-grow">New from selection</span>
				<span class="pe-meta">{{ plural(selectionCount, 'object') }}</span>
			</div>
			<div class="pe-save">
				<InputPlaceholder :value="newName" text="Prefab name">
					<input class="pe-input" v-model="newName" @keyup.enter="Save" />
				</InputPlaceholder>
				<span class="pe-action primary" :class="{ disabled: !canSave }" @click="Save">Save</span>
			</div>
			<div class="pe-note warn" v-if="existing">
				{{ existing.name }} exists at v{{ existing.version }}. Saving writes v{{ existing.version + 1 }}.
				{{ plural(placementCount(existing.name), 'use') }} keep their version until reset.
			</div>
			<div class="pe-note" v-else>The first selected object becomes the pivot.</div>
		</div>

		<div class="pe-status" :class="{ error: hintError }" v-if="hint">{{ hint }}</div>
	</div>
</template>
<script lang="ts">
import { defineComponent, PropType } from '@vue/composition-api';
import { SignalConnection } from 'typed-signals';
import {
	AddPrefabMembersMessage,
	ApplyPrefabMemberMessage,
	DeletePrefabMessage,
	GetPrefabMessage,
	ListPrefabsMessage,
	PlacePrefabMessage,
	RemovePrefabMembersMessage,
	ResetPrefabMemberMessage,
	RevertPrefabMessage,
	SavePrefabMessage,
	UpdatePrefabMessage
} from '@/script/messages/MessagesIndex';
import { IPrefabDefinition, IPrefabHeader, IPrefabMember, IPrefabResult, signals } from '@/script/modules/Signals';
import { Log } from '@/script/modules/Logger';
import { LOGLEVEL } from '@/script/types/Enums';
import { IPrefabTag } from '@/script/types/GameObjectTransferData';
import { GameObject } from '@/script/types/GameObject';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import { Matrix4, Vector3 } from 'three';
import DocumentPreview from '@/script/components/EditorComponents/DocumentPreview.vue';
import { plural } from '@/script/modules/Utils';
import { inEngine } from '@/script/modules/VEXT';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

interface IMemberRow {
	guid: string | undefined;
	index: number;
	name: string;
	shortName: string;
	offset: string;
	changes: string;
	changed: boolean;
	removed: boolean;
	enabled: boolean;
}

interface IConfirmation {
	message: string;
	label: string;
	run: (optionChecked: boolean) => void;
	/** A checkbox shown above the buttons, off by default, or ''. */
	option: string;
	optionChecked: boolean;
}

/** Other uses of the prefab being applied, by whether they match the current definition. */
interface IOtherUses {
	unchanged: string[];
	changed: number;
}

/** JSON with sorted object keys, so values from Lua and from the WebUI compare equal. */
function Canonical(value: any): string {
	if (value === null || typeof value !== 'object') {
		return JSON.stringify(value);
	}

	if (Array.isArray(value)) {
		return '[' + value.map(Canonical).join(',') + ']';
	}

	const keys = Object.keys(value).sort();
	return '{' + keys.map((key) => JSON.stringify(key) + ':' + Canonical(value[key])).join(',') + '}';
}

/** The ext encodes an empty override table as []. */
function OverrideMap(overrides: any): any {
	return Array.isArray(overrides) && overrides.length === 0 ? {} : overrides || {};
}

function SameMatrix(a: Matrix4, b: Matrix4): boolean {
	return a.elements.every((value, i) => Math.abs(value - b.elements[i]) < 0.001);
}

function SameBlueprint(a: any, b: any): boolean {
	return (
		String(a.partitionGuid).toUpperCase() === String(b.partitionGuid).toUpperCase() &&
		String(a.instanceGuid).toUpperCase() === String(b.instanceGuid).toUpperCase()
	);
}

/**
 * Prefab library, definition and placement editing over ext/Server/PrefabManager.lua. The server
 * stores flat snapshots (members with a local transform relative to member 1, the pivot), answers
 * every change with the whole header list, answers the sender with a PrefabResult and sends one
 * definition on GetPrefabMessage. Members are edited in the Level viewport and Details through the
 * regular commands; this panel shows how a placed use differs from its definition and writes it back.
 *
 * The panel shows either the definition or one placement. Selecting a use in the level opens that
 * placement. A library pick, Open Prefab or a panel opened for one prefab shows the definition and
 * keeps the selected use (and its member) as the link back.
 */
export default defineComponent({
	name: 'PrefabEditor',
	components: { InputPlaceholder, DocumentPreview },
	props: {
		target: {
			type: Object as PropType<GameObject>,
			required: false
		},
		/** The definition to show when the panel is opened for one prefab ('me:prefab'), or ''. */
		prefabName: {
			type: String,
			default: ''
		}
	},
	data() {
		return {
			prefabs: [] as IPrefabHeader[],
			selectedName: '',
			newName: '',
			hint: '',
			hintError: false,
			confirmation: null as IConfirmation | null,
			selectionCount: 0,
			addableObjects: [] as GameObject[],
			// The selected (or last selected) use of the shown prefab, and whether the definition is in front.
			use: undefined as IPrefabTag | undefined,
			showDefinition: false,
			placement: undefined as IPrefabTag | undefined,
			previewGuids: [] as string[],
			// The placement last taken from the selection, so a library pick is not overridden by it.
			adoptedInstance: '',
			members: [] as IMemberRow[],
			definition: undefined as IPrefabDefinition | undefined,
			selectedMember: 0,
			placementCounts: {} as { [name: string]: number },
			connections: [] as SignalConnection[]
		};
	},
	computed: {
		libraryHeader(): IPrefabHeader | undefined {
			const name = this.definitionName;
			return this.prefabs.find((p: IPrefabHeader) => p.name === name);
		},
		existing(): IPrefabHeader | undefined {
			const name = this.newName.trim();
			return this.prefabs.find((p: IPrefabHeader) => p.name === name);
		},
		canSave(): boolean {
			return this.newName.trim().length > 0 && this.selectionCount > 0;
		},
		native(): boolean {
			return inEngine;
		},
		definitionName(): string {
			return this.placement ? this.placement.name : this.selectedName;
		},
		hasPivot(): boolean {
			return this.members.some((m: IMemberRow) => m.index === 1);
		},
		changedCount(): number {
			return this.members.filter((m: IMemberRow) => m.changed).length;
		},
		selectedRow(): IMemberRow | undefined {
			return this.members.find((m: IMemberRow) => m.index === this.selectedMember);
		},
		/** Why per-member apply and reset are refused, or '' (same rules as PrefabManager:MemberContext). */
		placementNote(): string {
			const header = this.libraryHeader;

			if (!this.placement || !header || !this.definition || this.definition.missing) {
				return 'The prefab is not in the library. Apply to prefab saves it again.';
			}

			if (!this.liveMembers().every((go) => (go.prefab as IPrefabTag).version === header.version)) {
				return 'Only a use at v' + header.version + ' can apply or reset one member. Reset it first.';
			}

			if (this.members.some((m: IMemberRow) => m.index === 1 && m.removed)) {
				return 'The pivot member was deleted from this use. Reset rebuilds the whole use.';
			}

			return '';
		},
		canResetMember(): boolean {
			const row = this.selectedRow;
			return this.placementNote === '' && row !== undefined && this.IsStored(row.index);
		},
		/** A removed row applies its removal. The pivot cannot be removed (placementNote covers it). */
		canApplyMember(): boolean {
			const row = this.selectedRow;
			return this.placementNote === '' && row !== undefined;
		},
		canRemoveMember(): boolean {
			const row = this.selectedRow;
			return row !== undefined && row.index !== 1 && row.guid !== undefined;
		}
	},
	watch: {
		target() {
			this.Rebuild();
		},
		definitionName() {
			this.definition = undefined;
			this.confirmation = null;
			this.RequestDefinition();
			this.Rebuild();
		},
		prefabName: {
			handler(name: string) {
				if (name) {
					this.SelectPrefab(name);
				}
			},
			immediate: true
		}
	},
	mounted() {
		this.connections = [
			signals.setPrefabs.connect(this.onSetPrefabs.bind(this)),
			signals.setPrefab.connect(this.onSetPrefab.bind(this)),
			signals.prefabResult.connect(this.onPrefabResult.bind(this)),
			signals.selectedGameObject.connect(this.Rebuild.bind(this)),
			signals.deselectedGameObject.connect(this.Rebuild.bind(this)),
			signals.selectionGroupChanged.connect(this.Rebuild.bind(this)),
			signals.spawnedGameObject.connect(this.Rebuild.bind(this)),
			signals.deletedGameObject.connect(this.Rebuild.bind(this)),
			signals.objectChanged.connect(this.onObjectChanged.bind(this)),
			signals.openPrefab.connect(this.onOpenPrefab.bind(this))
		];
		this.Rebuild();
		this.Refresh();
	},
	beforeDestroy() {
		this.connections.forEach((connection: SignalConnection) => connection.disconnect());
	},
	methods: {
		Refresh() {
			window.vext.SendMessage(new ListPrefabsMessage());
		},
		onSetPrefabs(prefabs: IPrefabHeader[]) {
			this.prefabs = (prefabs || []).slice().sort((a, b) => String(a.name).localeCompare(String(b.name)));

			if (!this.prefabs.find((p) => p.name === this.selectedName)) {
				this.selectedName = this.prefabs.length > 0 ? this.prefabs[0].name : '';
			}

			// The list acknowledges a pending request. A failure stays visible until the next action.
			if (!this.hintError) {
				this.hint = '';
			}

			// A save or apply retags objects just before the list arrives, and may write a new version.
			this.Rebuild();
			this.RequestDefinition();
		},
		onPrefabResult(result: IPrefabResult) {
			if (!result.ok) {
				this.Status('Could not ' + result.op + ': ' + result.result, true);
			} else if (typeof result.result === 'number') {
				this.Status('Saved v' + result.result + (result.note ? '. ' + result.note : ''));
			} else {
				this.Status('');
			}
		},
		Status(text: string, error = false) {
			this.hint = text;
			this.hintError = error;
		},
		/** Open Prefab on a panel already showing that prefab brings its definition to the front. */
		onOpenPrefab(name: string) {
			if (this.prefabName && name === this.prefabName) {
				this.SelectPrefab(name);
			}
		},
		RequestDefinition() {
			if (this.definitionName) {
				window.vext.SendMessage(new GetPrefabMessage(this.definitionName));
			}
		},
		onSetPrefab(prefab: IPrefabDefinition) {
			if (prefab.name !== this.definitionName) {
				return;
			}

			this.definition = prefab;
			this.Rebuild();
		},
		definitionMembers(): IPrefabMember[] {
			const data = this.definition && !this.definition.missing ? this.definition.data : undefined;
			const members: any = data ? data.members : [];
			return Array.isArray(members) ? members : Object.values(members || {});
		},
		IsStored(index: number): boolean {
			return this.definitionMembers().some((m) => m.member === index);
		},
		liveMembers(): GameObject[] {
			const placement = this.placement;

			if (!placement) {
				return [];
			}

			return this.allGameObjects().filter(
				(go) => go.prefab !== undefined && go.prefab.instanceId === placement.instanceId
			);
		},
		onObjectChanged(gameObject: GameObject) {
			if (this.placement && gameObject.prefab && gameObject.prefab.instanceId === this.placement.instanceId) {
				this.Rebuild();
			}
		},
		allGameObjects(): GameObject[] {
			return window.editor.gameObjects.values();
		},
		selectedGameObjects(): GameObject[] {
			const group = window.editor.selectionGroup;
			return group ? group.selectedGameObjects : [];
		},
		/** The most recently selected prefab member: it decides the use and the member row. */
		SelectionSource(): GameObject | undefined {
			const target = this.target as GameObject | undefined;

			if (target && target.prefab) {
				return target;
			}

			return this.selectedGameObjects()
				.slice()
				.reverse()
				.find((go) => go.prefab !== undefined);
		},
		Rebuild() {
			const selected = this.selectedGameObjects();
			this.selectionCount = selected.length;
			this.addableObjects = selected.filter((go) => go.prefab === undefined);

			const source = this.SelectionSource();
			let sourceTag = source ? (source.prefab as IPrefabTag) : undefined;

			// A panel opened for one prefab only follows uses of that prefab.
			if (sourceTag && this.prefabName && sourceTag.name !== this.prefabName) {
				sourceTag = undefined;
			}

			// A newly selected use takes over the panel as a placement. A library pick shows the
			// definition until then. A panel opened for one prefab keeps its definition in front.
			if (sourceTag && String(sourceTag.instanceId) !== this.adoptedInstance) {
				this.adoptedInstance = String(sourceTag.instanceId);
				this.selectedName = sourceTag.name;
				this.showDefinition = !!this.prefabName;
			} else if (!sourceTag) {
				this.adoptedInstance = '';
			}

			// The use stays open while nothing of it is selected, for example after Remove.
			const current = this.use;
			const kept = current
				? this.allGameObjects().find(
						(go) => go.prefab !== undefined && go.prefab.instanceId === current.instanceId
				  )
				: undefined;
			const tag = sourceTag || (kept ? kept.prefab : undefined);

			this.use = tag && tag.name === this.selectedName ? tag : undefined;
			this.placement = this.showDefinition ? undefined : this.use;

			// The member selected in the level stays selected in the definition too.
			if (sourceTag && this.use) {
				this.selectedMember = sourceTag.member;
			}

			const counts: { [name: string]: Set<string> } = {};
			const memberObjects: GameObject[] = [];
			const previewObjects: GameObject[] = [];
			const previewInstance = this.use ? String(this.use.instanceId) : this.FirstInstance(this.definitionName);

			this.allGameObjects().forEach((go) => {
				if (!go.prefab) {
					return;
				}

				if (!counts[go.prefab.name]) {
					counts[go.prefab.name] = new Set<string>();
				}

				counts[go.prefab.name].add(String(go.prefab.instanceId));

				if (this.placement && go.prefab.instanceId === this.placement.instanceId) {
					memberObjects.push(go);
				}

				if (String(go.prefab.instanceId) === previewInstance) {
					previewObjects.push(go);
				}
			});

			// DocumentPreview re-sends on a new array: keep it while the members stay the same.
			const previewGuids = previewObjects.map((go) => go.guid.toString()).sort();

			if (previewGuids.join() !== this.previewGuids.join()) {
				this.previewGuids = previewGuids;
			}

			const placementCounts: { [name: string]: number } = {};
			Object.keys(counts).forEach((name) => {
				placementCounts[name] = counts[name].size;
			});
			this.placementCounts = placementCounts;

			this.MemberRows(memberObjects);
		},
		/**
		 * One row per member index: the definition's member, the placed object, or both. Placement
		 * changes are only compared when the placement uses the definition's version.
		 */
		MemberRows(memberObjects: GameObject[]) {
			const definitionMembers = this.definitionMembers();
			const placement = this.placement;
			const inLibrary = this.definition !== undefined && !this.definition.missing;
			const comparable =
				placement !== undefined &&
				inLibrary &&
				(this.definition as IPrefabDefinition).version === placement.version;

			// The server stores each member relative to member 1. Without it there is no pivot to compare against.
			const pivot = memberObjects.find((go) => (go.prefab as IPrefabTag).member === 1);
			const pivotInverse = pivot ? new Matrix4().copy(pivot.transform.toMatrix()).invert() : undefined;

			const indices: number[] = [];
			definitionMembers.forEach((m) => indices.push(m.member));
			memberObjects.forEach((go) => indices.push((go.prefab as IPrefabTag).member));

			const rows: IMemberRow[] = [];

			indices
				.filter((index, i) => indices.indexOf(index) === i)
				.sort((a, b) => a - b)
				.forEach((index) => {
					const stored = definitionMembers.find((m) => m.member === index);
					const go = memberObjects.find((o) => (o.prefab as IPrefabTag).member === index);
					const storedLocal = stored
						? LinearTransform.setFromTable(stored.localTransform).toMatrix()
						: undefined;
					const liveLocal =
						go && pivotInverse
							? new Matrix4().multiplyMatrices(pivotInverse, go.transform.toMatrix())
							: undefined;
					const local = liveLocal || storedLocal;
					const position = local ? new Vector3().setFromMatrixPosition(local) : undefined;
					const name = String((go && (go.name || go.blueprintCtrRef.name)) || (stored && stored.name) || '');

					let changes = '';

					if (placement && !go) {
						changes = 'removed';
					} else if (placement && !stored && inLibrary) {
						changes = 'added';
					} else if (comparable && go && stored) {
						changes = this.MemberChanges(go, stored, liveLocal, storedLocal).join(', ');
					}

					rows.push({
						guid: go ? go.guid.toString() : undefined,
						index: index,
						name: name,
						shortName: name.split('/').pop() || name,
						offset: position
							? [position.x, position.y, position.z].map((v) => v.toFixed(2)).join(', ')
							: '',
						changes: changes,
						changed: changes !== '',
						removed: placement !== undefined && !go,
						enabled: go ? go.enabled : !stored || stored.isEnabled !== false
					});
				});

			this.members = rows;
		},
		MemberChanges(
			go: GameObject,
			stored: IPrefabMember,
			liveLocal: Matrix4 | undefined,
			storedLocal: Matrix4 | undefined
		): string[] {
			const changes: string[] = [];

			if (liveLocal && storedLocal && !SameMatrix(liveLocal, storedLocal)) {
				changes.push('moved');
			}

			if ((go.variation || 0) !== (stored.variation || 0)) {
				changes.push('variation');
			}

			if (go.enabled !== (stored.isEnabled !== false)) {
				changes.push(go.enabled ? 'enabled' : 'disabled');
			}

			const live: any = go.overrides || {};
			const saved = OverrideMap(stored.overrides);

			if (Array.isArray(saved)) {
				// A legacy array payload has no paths to compare by.
				if (saved.length !== Object.keys(live).length) {
					changes.push('overrides');
				}

				return changes;
			}

			const paths = Object.keys(live).concat(Object.keys(saved).filter((path) => live[path] === undefined));
			const changedPaths = paths.filter((path) => Canonical(live[path]) !== Canonical(saved[path]));

			if (changedPaths.length > 0) {
				changes.push(changedPaths.length + (changedPaths.length === 1 ? ' override' : ' overrides'));
			}

			return changes;
		},
		/** Some placed use of prefab `name`, for the preview when none is selected, or ''. */
		FirstInstance(name: string): string {
			const go = this.allGameObjects().find((o) => o.prefab !== undefined && o.prefab.name === name);
			return go ? String((go.prefab as IPrefabTag).instanceId) : '';
		},
		/** The object of the selected use that holds member `index`. */
		UseObject(index: number): GameObject | undefined {
			const use = this.use;

			if (!use) {
				return undefined;
			}

			return this.allGameObjects().find(
				(go) => go.prefab !== undefined && go.prefab.instanceId === use.instanceId && go.prefab.member === index
			);
		},
		placementCount(name: string): number {
			return this.placementCounts[name] || 0;
		},
		/** Other uses of the edited placement's prefab, split like PrefabManager:PlacementDifference decides. */
		OtherUseStates(): IOtherUses {
			const placement = this.placement as IPrefabTag;
			const uses: { [instanceId: string]: GameObject[] } = {};

			this.allGameObjects().forEach((go) => {
				if (
					go.prefab !== undefined &&
					go.prefab.name === placement.name &&
					String(go.prefab.instanceId) !== String(placement.instanceId)
				) {
					const id = String(go.prefab.instanceId);
					uses[id] = (uses[id] || []).concat(go);
				}
			});

			const ids = Object.keys(uses);
			const unchanged = ids.filter((id) => this.IsUnchangedUse(uses[id]));

			return { unchanged, changed: ids.length - unchanged.length };
		},
		/** Whether these objects of one use match the shown definition exactly. The server checks again. */
		IsUnchangedUse(objects: GameObject[]): boolean {
			const definition = this.definition;
			const header = this.libraryHeader;

			if (!definition || definition.missing || !header || definition.version !== header.version) {
				return false;
			}

			const stored = this.definitionMembers();
			const indices = objects.map((go) => (go.prefab as IPrefabTag).member);
			const pivot = objects.find((go) => (go.prefab as IPrefabTag).member === 1);

			if (
				!pivot ||
				objects.some((go) => (go.prefab as IPrefabTag).version !== header.version) ||
				new Set(indices).size !== indices.length ||
				stored.length !== objects.length ||
				!stored.every((m) => indices.indexOf(m.member) !== -1)
			) {
				return false;
			}

			const pivotInverse = new Matrix4().copy(pivot.transform.toMatrix()).invert();

			return objects.every((go) => {
				const member = stored.find((m) => m.member === (go.prefab as IPrefabTag).member) as IPrefabMember;
				const liveLocal = new Matrix4().multiplyMatrices(pivotInverse, go.transform.toMatrix());
				const storedLocal = LinearTransform.setFromTable(member.localTransform).toMatrix();

				return (
					go.name === member.name &&
					SameBlueprint(go.blueprintCtrRef, member.blueprintCtrRef) &&
					this.MemberChanges(go, member, liveLocal, storedLocal).length === 0
				);
			});
		},
		OtherUsesText(uses: IOtherUses): string {
			if (uses.unchanged.length + uses.changed === 0) {
				return '';
			}

			return (
				'Other uses: ' +
				uses.unchanged.length +
				' unchanged, ' +
				uses.changed +
				' with local changes. Uses that are not updated keep their version until reset.'
			);
		},
		/** The checkbox that also updates the unchanged other uses, or '' when there are none. */
		UpdateUsesOption(uses: IOtherUses, version: number): string {
			return uses.unchanged.length > 0
				? 'Also update ' + plural(uses.unchanged.length, 'unchanged use') + ' to v' + version
				: '';
		},
		Ask(message: string, label: string, run: (optionChecked: boolean) => void, option = '') {
			this.confirmation = { message, label, run, option, optionChecked: false };
		},
		Confirm() {
			const confirmation = this.confirmation;
			this.confirmation = null;

			if (confirmation) {
				confirmation.run(confirmation.optionChecked);
			}
		},
		SelectPrefab(name: string) {
			// The use already selected in the level no longer takes over the panel.
			const source = this.SelectionSource();
			this.adoptedInstance = source ? String((source.prefab as IPrefabTag).instanceId) : '';
			this.selectedName = name;
			this.showDefinition = true;
			this.confirmation = null;
			this.Rebuild();
		},
		OpenDefinition() {
			this.showDefinition = true;
			this.confirmation = null;
			this.Rebuild();
		},
		EditUse() {
			this.showDefinition = false;
			this.confirmation = null;
			this.Rebuild();
		},
		SelectMember(member: IMemberRow, event: MouseEvent) {
			this.selectedMember = member.index;
			const go = member.guid
				? this.allGameObjects().find((o) => o.guid.toString() === member.guid)
				: this.UseObject(member.index);

			if (go) {
				window.editor.Select(go.guid, event.ctrlKey, true, true);
			}
		},
		OpenDetails() {
			if (this.placement) window.editor.threeManager.focus();
			signals.openPanel.emit('details');
		},
		SelectAllMembers() {
			const guids = this.members.map((m) => m.guid).filter((guid) => guid !== undefined);
			const objects = this.allGameObjects().filter((go) => guids.indexOf(go.guid.toString()) !== -1);

			window.editor.DeselectAll();
			window.editor.SelectMultiple(objects.map((go) => go.guid));
		},
		FramePlacement() {
			this.SelectAllMembers();
			window.editor.threeManager.focus();
		},
		SelectPlacements() {
			const name = this.definitionName;
			const objects = this.allGameObjects().filter((go) => go.prefab !== undefined && go.prefab.name === name);

			if (objects.length === 0) {
				return;
			}

			window.editor.DeselectAll();
			window.editor.SelectMultiple(objects.map((go) => go.guid));
		},
		Save() {
			if (!this.canSave) {
				return;
			}

			const name = this.newName.trim();
			const selected = this.selectedGameObjects();
			const guids = selected.map((go) => go.guid.toString());
			const members = selected.filter((go) => go.prefab !== undefined);

			if (members.length === 0) {
				this.SendSave(name, guids, false);
				return;
			}

			const uses = new Set(members.map((go) => String((go.prefab as IPrefabTag).instanceId))).size;
			// A pivot that leaves while other members of its use stay behind.
			const losesPivot = members.some(
				(go) =>
					(go.prefab as IPrefabTag).member === 1 &&
					this.allGameObjects().some(
						(other) =>
							other.prefab !== undefined &&
							String(other.prefab.instanceId) === String((go.prefab as IPrefabTag).instanceId) &&
							selected.indexOf(other) === -1
					)
			);

			this.Ask(
				plural(members.length, 'selected object') +
					' belong to ' +
					plural(uses, 'prefab use') +
					' and move into ' +
					name +
					'. ' +
					(losesPivot ? 'A use loses its pivot member: only Reset works on it afterwards. ' : '') +
					'Existing prefab definitions stay as they are.',
				'Move and save',
				() => this.SendSave(name, guids, true)
			);
		},
		SendSave(name: string, guids: string[], moveFromUses: boolean) {
			window.vext.SendMessage(new SavePrefabMessage(name, guids, moveFromUses));
			Log(LOGLEVEL.INFO, 'Saving prefab ' + name + ' (' + guids.length + ' objects)');
			this.selectedName = name;
			this.newName = '';
			this.Status('Saving ' + name + '...');
		},
		Place() {
			const header = this.libraryHeader;

			if (!header) {
				return;
			}

			const transform = window.editor.editorCore.screenToWorldTransform.clone();
			window.vext.SendMessage(new PlacePrefabMessage(header.name, transform.toTable()));
			Log(LOGLEVEL.INFO, 'Placing prefab ' + header.name);
			this.Status('Placing ' + header.name + '...');
		},
		Delete() {
			const header = this.libraryHeader;

			if (!header) {
				return;
			}

			const uses = this.placementCount(header.name);

			this.Ask(
				'Delete ' +
					header.name +
					' from the library? ' +
					(uses > 0 ? plural(uses, 'use') + ' stay in the level as plain objects.' : 'It has no uses.'),
				'Delete',
				() => {
					window.vext.SendMessage(new DeletePrefabMessage(header.name));
					this.Status('Deleting ' + header.name + '...');
				}
			);
		},
		AddSelection() {
			const placement = this.placement;

			if (!placement || this.addableObjects.length === 0) {
				return;
			}

			const guids = this.addableObjects.map((go) => go.guid.toString());
			window.vext.SendMessage(new AddPrefabMembersMessage(String(placement.instanceId), guids));
			this.Status('Adding ' + plural(guids.length, 'object') + ' to this use...');
		},
		RemoveMember() {
			const placement = this.placement;
			const row = this.selectedRow;

			if (!placement || !row || !this.canRemoveMember) {
				return;
			}

			this.Ask(
				'Remove ' + (row.shortName || 'member ' + row.index) + ' from this use? The object stays in the level.',
				'Remove',
				() => {
					window.vext.SendMessage(
						new RemovePrefabMembersMessage(String(placement.instanceId), [row.guid as string])
					);
					this.Status('Removing member ' + row.index + '...');
				}
			);
		},
		Apply() {
			const placement = this.placement;

			if (!placement) {
				return;
			}

			const uses = this.OtherUseStates();
			const base = this.libraryHeader ? this.libraryHeader.version : 0;
			// A use placed from an older version replaces what later versions changed.
			const replaces =
				placement.version < base
					? 'This use was placed from v' + placement.version + ' and replaces the changes of v' + base + '. '
					: '';

			this.Ask(
				'Write this use as v' +
					(base + 1) +
					' of ' +
					placement.name +
					'? ' +
					replaces +
					this.OtherUsesText(uses),
				'Apply',
				(updateUses) => {
					// The server refuses if the library moved past `base` meanwhile.
					window.vext.SendMessage(
						new UpdatePrefabMessage(String(placement.instanceId), base, updateUses ? uses.unchanged : [])
					);
					this.Status('Applying this use to ' + placement.name + '...');
				},
				this.UpdateUsesOption(uses, base + 1)
			);
		},
		ApplyMember() {
			const placement = this.placement;
			const member = this.selectedMember;

			if (!placement || !this.canApplyMember || !this.libraryHeader) {
				return;
			}

			const uses = this.OtherUseStates();
			const version = this.libraryHeader.version + 1;
			const removal = this.selectedRow !== undefined && this.selectedRow.removed;

			this.Ask(
				(removal ? 'Remove member ' + member + ' from v' : 'Write member ' + member + ' into v') +
					version +
					' of ' +
					placement.name +
					'? ' +
					this.OtherUsesText(uses),
				'Apply',
				(updateUses) => {
					window.vext.SendMessage(
						new ApplyPrefabMemberMessage(
							String(placement.instanceId),
							member,
							updateUses ? uses.unchanged : []
						)
					);
					this.Status('Applying member ' + member + ' to ' + placement.name + '...');
				},
				this.UpdateUsesOption(uses, version)
			);
		},
		ResetMember() {
			const placement = this.placement;
			const member = this.selectedMember;

			if (!placement || !this.canResetMember) {
				return;
			}

			this.Ask('Rebuild member ' + member + ' from the definition and drop its local changes?', 'Reset', () => {
				window.vext.SendMessage(new ResetPrefabMemberMessage(String(placement.instanceId), member));
				this.Status('Resetting member ' + member + '...');
			});
		},
		Reset() {
			const placement = this.placement;
			const header = this.libraryHeader;

			if (!placement || !header) {
				return;
			}

			this.Ask('Rebuild this use from v' + header.version + ' and drop all its local changes?', 'Reset', () => {
				window.vext.SendMessage(new RevertPrefabMessage(String(placement.instanceId)));
				Log(LOGLEVEL.INFO, 'Resetting prefab placement ' + placement.instanceId);
				this.Status('Resetting this use...');
			});
		},
		plural,
		FormatTime(unixTimestamp: number): string {
			if (!unixTimestamp) {
				return '';
			}

			// The ext stores seconds (os.time).
			const ms = unixTimestamp < 1e12 ? unixTimestamp * 1000 : unixTimestamp;
			const date = new Date(ms);
			const minutes = '0' + date.getMinutes();
			return date.toDateString() + ' ' + date.getHours() + ':' + minutes.substr(-2);
		}
	}
});
</script>
<style lang="scss" scoped>
.prefab-editor {
	display: flex;
	flex-direction: column;
	flex: 1 1 auto;
	height: 100%;
	min-height: 0;
	overflow-y: auto;
	background: #292d32;
	color: #dfe4ea;
	font-family: 'Roboto', sans-serif;
	font-size: 13px;
}

.pe-section {
	display: flex;
	flex-direction: column;
	flex: 0 0 auto;
	padding: 6px 8px;
	border-bottom: 1px solid #15181b;
}

.pe-head {
	display: flex;
	flex-direction: row;
	align-items: center;
	height: 22px;

	.pe-title {
		font-weight: 500;
	}
}

.pe-subhead {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-height: 18px;
	flex-wrap: wrap;
	color: #abb3bd;
}

.pe-grow {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}

.pe-changed {
	color: #e0b64e;
}

.pe-link {
	flex: 0 0 auto;
	margin-left: 8px;
	color: #65b5ed;
	cursor: pointer;
}

.pe-preview {
	flex: 0 0 260px;
	height: 260px;
	margin-top: 4px;
}

.pe-list {
	display: flex;
	flex-direction: column;
	max-height: 132px;
	overflow-y: auto;
	background: #1b1e22;
	margin-top: 4px;

	&.pe-members {
		flex: 0 0 auto;
		max-height: 160px;
		min-height: 44px;
	}
}

.pe-row {
	display: flex;
	flex-direction: row;
	align-items: center;
	flex: 0 0 auto;
	height: 22px;
	padding: 0 6px;
	cursor: pointer;

	&.selected {
		background: #1e2125;
		color: #65b5ed;
	}

	&.disabled {
		color: #abb3bd;
	}

	&.removed .pe-name {
		color: #abb3bd;
		text-decoration: line-through;
	}
}

.pe-marker {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 6px;

	&.changed {
		background: #e0b64e;
	}
}

.pe-indent {
	flex: 0 0 12px;
	height: 12px;
	margin-right: 4px;
	border-left: 1px solid #3a4047;
	border-bottom: 1px solid #3a4047;
	margin-top: -8px;
}

.pe-name {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

.pe-meta {
	flex: 0 0 auto;
	color: #abb3bd;
	margin-left: 8px;
	white-space: nowrap;
}

.pe-changes {
	max-width: 120px;
	overflow: hidden;
	text-overflow: ellipsis;

	&.changed {
		color: #e0b64e;
	}
}

.pe-actions {
	display: flex;
	flex-wrap: wrap;
	flex-direction: row;
	align-items: center;
	margin-top: 6px;

	.pe-action:first-child {
		margin-left: 0;
	}
}

/* Plain elements, not <button>: Gameface paints a native face on a button. */
.pe-action {
	flex: 0 0 auto;
	height: 22px;
	line-height: 22px;
	padding: 0 5px;
	margin-left: 4px;
	background: #1e2125;
	border: 1px solid #15181b;
	color: #dfe4ea;
	cursor: pointer;
	white-space: nowrap;

	&.primary {
		color: #65b5ed;
	}

	&.danger {
		color: #e07a6e;
	}

	&.disabled {
		color: #abb3bd;
		cursor: default;
		opacity: 0.5;
	}
}

.pe-option {
	display: flex;
	flex-direction: row;
	align-items: center;
	margin-top: 4px;
	cursor: pointer;

	.pe-check {
		flex: 0 0 14px;
		height: 14px;
		line-height: 12px;
		margin-right: 6px;
		text-align: center;
		border: 1px solid #abb3bd;

		&.checked {
			color: #fff;
			background: #27628e;
		}
	}
}

.pe-confirm {
	flex: 0 0 auto;
	padding: 6px 8px;
	background: #1b1e22;
	border-bottom: 1px solid #15181b;
	border-left: 2px solid #e07a6e;

	.pe-note {
		margin-top: 0;
		color: #dfe4ea;
	}
}

.pe-save {
	display: flex;
	flex-direction: row;
	align-items: center;
	margin-top: 4px;

	.pe-input {
		flex: 1 1 auto;
		min-width: 0;
		height: 22px;
		padding: 0 6px;
		background: #1e2125;
		border: 1px solid #15181b;
		color: #dfe4ea;
		font-size: 13px;
	}

	.pe-action {
		margin-left: 4px;
	}
}

.pe-note {
	margin-top: 4px;
	color: #abb3bd;
	line-height: 17px;

	&.warn {
		color: #e0b64e;
	}
}

.pe-empty {
	padding: 6px;
	color: #abb3bd;
}

.pe-status {
	flex: 0 0 auto;
	padding: 4px 8px;
	color: #65b5ed;
	border-top: 1px solid #15181b;

	&.error {
		color: #e07a6e;
	}
}
</style>
