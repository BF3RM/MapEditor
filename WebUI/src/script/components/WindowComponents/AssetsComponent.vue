<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<!-- Name prompt for new / from-selection / variant. -->
		<template v-if="mode !== 'list'">
			<div class="container prompt">
				<div class="alert">{{ promptText }}</div>
				<InputPlaceholder class="asset-name" :value="newName" text="Asset name">
					<input v-model="newName" class="input-large" ref="nameInput" @keyup.enter="Confirm" />
				</InputPlaceholder>
				<div class="alert warn" v-if="nameTaken">
					{{ 'An asset named ' + newName.trim() + ' exists.' }}
				</div>
			</div>
			<div class="info-bar" :class="{ error: lastError }" v-if="status">{{ status }}</div>
			<div class="footer">
				<button @click="Cancel" class="btn btn-lg btn-dark">Cancel</button>
				<button
					@click="Confirm"
					:disabled="!canConfirm"
					:class="{ disabled: !canConfirm }"
					class="btn btn-lg btn-success"
				>
					{{ confirmLabel }}
				</button>
			</div>
		</template>

		<template v-else>
			<div class="container columns">
				<!-- Library -->
				<div class="library">
					<ul class="asset-list">
						<li v-if="assets.length === 0" class="empty">
							No assets yet. Create an empty object to start.
						</li>
						<li
							v-for="asset in assets"
							:key="asset.name"
							@click="Select(asset.name)"
							:class="{ selected: selectedName === asset.name }"
						>
							<span class="a-name">{{ asset.name }}</span>
							<span class="a-meta" v-if="asset.base">variant of {{ asset.base }}</span>
							<span class="a-meta">v{{ asset.version }}</span>
						</li>
					</ul>
				</div>

				<!-- Selected asset: members (components / children), connections, variant overrides -->
				<div class="detail" v-if="selected">
					<div class="section-title">
						{{ selected.name }} <span class="a-meta">v{{ selected.version }}</span>
						<span class="a-meta" v-if="selected.base">overrides over {{ selected.base }}</span>
					</div>

					<div class="row" v-if="selected.effectiveError">
						<i>{{ selected.effectiveError }}</i>
					</div>

					<div class="section" v-if="!selected.base">
						<div class="row header">Components and children</div>
						<div class="row" v-if="members.length === 0"><i>Empty object: no components yet.</i></div>
						<div class="row member" v-for="(m, i) in members" :key="m.key">
							<span class="m-index">{{ i + 1 }}</span>
							<span class="m-name" :title="m.key">{{ MemberLabel(m) }}</span>
							<button
								class="btn btn-sm"
								:disabled="i === 0"
								@click="Op({ op: 'moveMember', key: m.key, index: i })"
							>
								Up
							</button>
							<button
								class="btn btn-sm"
								:disabled="i === members.length - 1"
								@click="Op({ op: 'moveMember', key: m.key, index: i + 2 })"
							>
								Down
							</button>
							<button class="btn btn-sm btn-danger" @click="Op({ op: 'removeMember', key: m.key })">
								Remove
							</button>
						</div>
					</div>

					<div class="section" v-else>
						<div class="row header">
							Overrides over {{ selected.base }} (the base can change under them)
						</div>
						<div class="row" v-if="!selected.ops || selected.ops.length === 0">
							<i>No overrides: identical to the base.</i>
						</div>
						<div class="row member" v-for="(o, i) in selected.ops || []" :key="i">
							<span class="m-name">{{ OverrideLabel(o) }}</span>
							<button class="btn btn-sm" @click="Op({ op: 'revertOverride', index: i + 1 })">
								Revert
							</button>
						</div>
						<div class="row header">Effective members (from the base)</div>
						<div class="row member" v-for="m in members" :key="m.key">
							<span class="m-name" :title="m.key">{{ MemberLabel(m) }}</span>
							<button class="btn btn-sm btn-danger" @click="Op({ op: 'removeMember', key: m.key })">
								Remove
							</button>
						</div>
					</div>

					<div class="section">
						<div class="row header">Add</div>
						<div class="row">
							<SelectMenu
								v-model="addType"
								:options="componentTypeOptions"
								placeholder="Component type"
							/>
							<button class="btn btn-sm" :disabled="!addType" @click="AddComponent">Add component</button>
						</div>
						<div class="row">
							<InputPlaceholder :value="addBlueprint" text="Blueprint name (child object)">
								<input v-model="addBlueprint" @input="SearchBlueprint" />
							</InputPlaceholder>
							<button class="btn btn-sm" :disabled="!blueprintMatch" @click="AddBlueprint">
								Add child
							</button>
						</div>
						<div class="row suggestions" v-if="suggestions.length > 0 && !blueprintMatch">
							<span
								v-for="bp in suggestions"
								:key="bp.name"
								class="suggestion"
								@click="
									addBlueprint = bp.name;
									suggestions = [];
								"
								>{{ bp.name }}</span
							>
						</div>
						<div class="row">
							<SelectMenu v-model="addNested" :options="nestableOptions" placeholder="Asset" />
							<button class="btn btn-sm" :disabled="!addNested" @click="AddNested">Nest asset</button>
						</div>
					</div>

					<div class="section">
						<div class="row header">Set a field</div>
						<div class="row">
							<SelectMenu v-model="fieldMember" :options="memberOptions" />
							<InputPlaceholder :value="fieldName" text="field (e.g. radius)">
								<input v-model="fieldName" />
							</InputPlaceholder>
							<SelectMenu v-model="fieldType" class="short" :options="fieldTypes" />
							<InputPlaceholder class="short" :value="fieldValue" text="value">
								<input v-model="fieldValue" />
							</InputPlaceholder>
							<button class="btn btn-sm" :disabled="!fieldMember || !fieldName" @click="SetField">
								Set
							</button>
						</div>
					</div>

					<div class="section">
						<div class="row header">Connections</div>
						<div class="row member" v-for="c in connections" :key="c.id">
							<span class="m-name"
								>{{ c.kind }}: {{ ShortMember(c.source) }}.{{ c.sourceField }} to
								{{ ShortMember(c.target) }}.{{ c.targetField }}</span
							>
							<button class="btn btn-sm btn-danger" @click="Op({ op: 'disconnect', id: c.id })">
								Remove
							</button>
						</div>
						<div class="row">
							<SelectMenu v-model="conn.kind" class="short" :options="connectionKinds" />
							<SelectMenu v-model="conn.source" :options="memberOptions" />
							<InputPlaceholder :value="conn.sourceField" text="field or event">
								<input v-model="conn.sourceField" />
							</InputPlaceholder>
							<SelectMenu v-model="conn.target" :options="memberOptions" />
							<InputPlaceholder :value="conn.targetField" text="field or event">
								<input v-model="conn.targetField" />
							</InputPlaceholder>
							<button class="btn btn-sm" :disabled="!canConnect" @click="Connect">Connect</button>
						</div>
					</div>
				</div>
			</div>
			<div class="info-bar" :class="{ error: lastError }" v-if="status">{{ status }}</div>
			<div class="footer">
				<button @click="Close" class="btn btn-lg btn-dark">Close</button>
				<button
					@click="Begin('new')"
					class="btn btn-lg btn-dark"
					title="A new GameObject from nothing, placed in the middle of the view"
				>
					New empty object
				</button>
				<button
					@click="Begin('selection')"
					:disabled="selectionCount === 0"
					:class="{ disabled: selectionCount === 0 }"
					class="btn btn-lg btn-dark"
					title="Group the selected objects under a new root asset"
				>
					Group selection
				</button>
				<button
					v-if="parentCandidate"
					@click="Reparent"
					class="btn btn-lg btn-dark"
					title="The other selected objects become children of the last selected asset instance (every instance of that asset gets them)"
				>
					Parent under instance
				</button>
				<button
					v-if="unparentCandidate"
					@click="Unparent"
					class="btn btn-lg btn-dark"
					title="Take this child out of its asset; a standalone copy stays where it is"
				>
					Unparent
				</button>
				<button
					@click="Begin('variant')"
					:disabled="!selected"
					:class="{ disabled: !selected }"
					class="btn btn-lg btn-dark"
				>
					Variant
				</button>
				<button
					@click="Delete"
					:disabled="!selected"
					:class="{ disabled: !selected }"
					class="btn btn-lg btn-danger"
				>
					{{ confirmDelete ? 'Really delete?' : 'Delete' }}
				</button>
				<button
					@click="Place"
					:disabled="!selected"
					:class="{ disabled: !selected }"
					class="btn btn-lg btn-success"
				>
					Place
				</button>
			</div>
		</template>
	</WindowComponent>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import WindowComponent from './WindowComponent.vue';
import {
	CreateAssetFromSelectionMessage,
	CreateAssetMessage,
	CreateAssetVariantMessage,
	DeleteAssetMessage,
	EditAssetMessage,
	ListAssetsMessage,
	ReparentToAssetMessage,
	UnparentFromAssetMessage
} from '@/script/messages/MessagesIndex';
import { IAssetConnection, IAssetMember, IAssetRecipe, IAssetsPayload, signals } from '@/script/modules/Signals';
import DeleteGameObjectCommand from '@/script/commands/DeleteGameObjectCommand';
import { assetNameOf, effectiveOf, placeAssetCommand, store } from '@/script/modules/BlueprintAssets';
import { Log } from '@/script/modules/Logger';
import { afterLayout, plural } from '@/script/modules/Utils';
import { LOGLEVEL } from '@/script/types/Enums';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';

/**
 * Editor-authored blueprint assets (ext/Server/AssetManager.lua): create a GameObject from nothing,
 * add / remove / order its components and children, wire connections between them, nest assets,
 * derive variants, group placed objects under a new root. Every edit is a new version on the server,
 * and placed instances move onto it; this window only shows the recipes the server published.
 */
export default defineComponent({
	name: 'AssetsComponent',
	components: { InputPlaceholder, SelectMenu, WindowComponent },
	data() {
		return {
			title: 'Assets',
			mode: 'list' as 'list' | 'new' | 'selection' | 'variant',
			// Whether this opening of the window has shown the list, which Cancel then goes back to.
			listShown: false,
			selectedName: '',
			newName: '',
			// The asset that Confirm asked for, until the server answers.
			creating: '',
			status: '',
			lastError: false,
			confirmDelete: false,
			selectionCount: 0,
			hiddenCount: 0,
			parentCandidate: '' as string,
			childrenToParent: [] as string[],
			unparentCandidate: '' as string,
			addType: '',
			addBlueprint: '',
			suggestions: [] as { name: string }[],
			addNested: '',
			fieldMember: '',
			fieldName: '',
			fieldType: 'Float32',
			fieldValue: '',
			fieldTypes: ['Float32', 'Int32', 'UInt32', 'Boolean', 'CString', 'Vec3', 'Vec4'],
			connectionKinds: ['event', 'property', 'link'],
			conn: { kind: 'event', source: '', sourceField: '', target: '', targetField: '' } as any,
			state: { visible: false }
		};
	},
	computed: {
		recipes(): { [name: string]: IAssetRecipe } {
			return store.recipes;
		},
		assets(): IAssetRecipe[] {
			return Object.values(this.recipes).sort((a, b) => String(a.name).localeCompare(String(b.name)));
		},
		selected(): IAssetRecipe | null {
			return this.recipes[this.selectedName] || null;
		},
		members(): IAssetMember[] {
			return this.selected ? effectiveOf(this.selected).members : [];
		},
		connections(): IAssetConnection[] {
			return this.selected ? effectiveOf(this.selected).connections : [];
		},
		memberOptions(): SelectOption[] {
			return this.members.map((m) => ({ value: m.key, label: this.MemberLabel(m) }));
		},
		componentTypeOptions(): string[] {
			const cfg = window.editor && window.editor.config;
			return cfg && Array.isArray(cfg.assetMemberAllowed) ? cfg.assetMemberAllowed : [];
		},
		nestableOptions(): string[] {
			return this.assets.filter((a) => a.name !== this.selectedName).map((a) => a.name);
		},
		blueprintMatch(): any {
			return window.editor ? window.editor.blueprintManager.findByName(this.addBlueprint) : null;
		},
		nameTaken(): boolean {
			return !!this.recipes[this.newName.trim()];
		},
		canConfirm(): boolean {
			return this.newName.trim().length > 0 && !this.nameTaken;
		},
		canConnect(): boolean {
			return !!(this.conn.source && this.conn.target && this.conn.sourceField && this.conn.targetField);
		},
		promptText(): string {
			if (this.mode === 'new') {
				return 'A new empty GameObject (a prefab asset with no components), placed in the middle of the view. Add components and children to it afterwards.';
			}
			if (this.mode === 'selection') {
				const hidden = this.hiddenCount
					? ' A child cannot be hidden, so ' + plural(this.hiddenCount, 'hidden object') + ' will show again.'
					: '';
				return (
					this.selectionCount +
					' selected object(s) become children of a new root asset, relative to the first one; the selection is replaced by one instance of it.' +
					hidden
				);
			}
			return (
				'A variant of ' +
				this.selectedName +
				': it starts identical, records only what you change, and follows every later change of ' +
				this.selectedName +
				'.'
			);
		},
		confirmLabel(): string {
			return this.mode === 'variant' ? 'Create variant' : this.mode === 'selection' ? 'Group' : 'Create';
		}
	},
	watch: {
		// Pickers default to existing members as soon as there are some (a fresh asset has none when
		// it is selected), and drop a member that no longer exists.
		members(list: IAssetMember[]) {
			const has = (key: string) => list.some((m) => m.key === key);
			if (!has(this.fieldMember)) {
				this.fieldMember = list.length ? list[0].key : '';
			}
			if (!has(this.conn.source)) {
				this.conn.source = list.length ? list[0].key : '';
			}
			if (!has(this.conn.target)) {
				this.conn.target = list.length ? list[list.length > 1 ? 1 : 0].key : '';
			}
		}
	},
	mounted() {
		signals.setAssets.connect(this.onSetAssets.bind(this));
		signals.assetResult.connect(this.onAssetResult.bind(this));
		signals.selectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.deselectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.selectionGroupChanged.connect(this.onSelectionChanged.bind(this));
		signals.menuRegistered.emit(['Assets', 'Asset library'], () => this.Open('list'));
		signals.menuRegistered.emit(['Assets', 'New empty object...'], () => this.Open('new'));
		signals.menuRegistered.emit(['Assets', 'Group selection under new root...'], () => this.Open('selection'));
	},
	methods: {
		Open(mode: 'list' | 'new' | 'selection' | 'variant') {
			this.onSelectionChanged();
			this.state.visible = true;
			this.listShown = false;
			this.Begin(mode);
			window.vext.SendMessage(new ListAssetsMessage());
		},
		Begin(mode: 'list' | 'new' | 'selection' | 'variant') {
			this.mode = mode;
			this.status = '';
			this.confirmDelete = false;
			this.title =
				mode === 'list'
					? 'Assets'
					: mode === 'new'
					? 'New empty object'
					: mode === 'selection'
					? 'Group selection'
					: 'New variant';
			this.newName = mode === 'variant' && this.selectedName ? this.selectedName + ' Variant' : '';
			if (mode === 'list') {
				this.listShown = true;
			} else {
				afterLayout(() => (this.$refs.nameInput as HTMLInputElement)?.focus());
			}
		},
		Close() {
			this.state.visible = false;
		},
		Cancel() {
			if (this.listShown) {
				this.Begin('list');
			} else {
				this.Close();
			}
		},
		Select(name: string) {
			this.selectedName = name;
			this.confirmDelete = false;
			const first = this.members[0];
			this.fieldMember = first ? first.key : '';
			this.conn.source = first ? first.key : '';
			this.conn.target = first ? first.key : '';
		},
		onSetAssets(payload: IAssetsPayload) {
			// The published recipe IS the acknowledgement of an edit.
			if (!this.lastError && (payload.recipes || []).some((r) => r.name === this.selectedName)) {
				this.status = '';
			}
			if (this.selectedName && !this.recipes[this.selectedName]) {
				this.selectedName = '';
			}
		},
		onAssetResult(result: { ok: boolean; result: any }) {
			this.lastError = !result.ok;
			this.status = result.ok ? 'Done.' : String(result.result);
			const name = result.ok && result.result && result.result.name;
			if (name) {
				this.Select(name);
			}
			if (name && name === this.creating) {
				this.onCreated();
			}
			this.creating = '';
		},
		onCreated() {
			const mode = this.mode;
			this.Begin('list');

			if (mode === 'new') {
				this.Place();
			} else if (mode === 'selection') {
				this.ReplaceSelection();
				this.Close();
			}
		},
		onSelectionChanged() {
			const group = window.editor && window.editor.selectionGroup;
			const selected = group ? group.selectedGameObjects : [];
			this.selectionCount = selected.length;
			this.hiddenCount = selected.filter((gameObject) => !gameObject.enabled).length;
			// Parent: the LAST selected object that is an asset instance; the others become its children.
			const parent = selected.slice().reverse().find(assetNameOf);
			this.parentCandidate = parent && selected.length > 1 ? parent.guid.toString() : '';
			this.childrenToParent = parent
				? selected.filter((go) => go !== parent).map((go) => go.guid.toString())
				: [];
			// Unparent: one selected object whose parent is an asset instance.
			let unparent = '';
			if (selected.length === 1 && selected[0].parentData && selected[0].parentData.guid) {
				const p = window.editor.getGameObjectByGuidStr(selected[0].parentData.guid.toString());
				unparent = p && assetNameOf(p) ? selected[0].guid.toString() : '';
			}
			this.unparentCandidate = unparent;
			// Selecting a placed instance opens its asset (Unity: select an instance, edit its prefab).
			const last = selected[selected.length - 1];
			const name = last ? assetNameOf(last) : '';
			if (this.recipes[name]) {
				this.Select(name);
			}
		},
		Reparent() {
			if (this.parentCandidate && this.childrenToParent.length) {
				window.vext.SendMessage(new ReparentToAssetMessage(this.childrenToParent, this.parentCandidate));
				this.status = 'Moving ' + this.childrenToParent.length + ' object(s) into the asset...';
				this.lastError = false;
			}
		},
		Unparent() {
			if (this.unparentCandidate) {
				window.vext.SendMessage(new UnparentFromAssetMessage(this.unparentCandidate));
				this.status = 'Taking the object out of its asset...';
				this.lastError = false;
			}
		},
		Confirm() {
			if (!this.canConfirm) {
				return;
			}
			const name = this.newName.trim();
			if (this.mode === 'new') {
				window.vext.SendMessage(new CreateAssetMessage(name));
			} else if (this.mode === 'selection') {
				const group = window.editor.selectionGroup;
				const guids = group ? group.selectedGameObjects.map((go) => go.guid.toString()) : [];
				window.vext.SendMessage(new CreateAssetFromSelectionMessage(name, guids));
			} else if (this.mode === 'variant') {
				window.vext.SendMessage(new CreateAssetVariantMessage(name, this.selectedName));
			}
			Log(LOGLEVEL.INFO, 'Asset ' + this.mode + ': ' + name);
			this.creating = name;
			this.status = 'Creating ' + name + '...';
			this.lastError = false;
		},
		Op(op: any) {
			if (!this.selected) {
				return;
			}
			this.status = 'Saving ' + this.selected.name + '...';
			this.lastError = false;
			window.vext.SendMessage(new EditAssetMessage(this.selected.name, [op]));
		},
		AddComponent() {
			this.Op({ op: 'addMember', member: { typeName: this.addType } });
		},
		SearchBlueprint() {
			this.suggestions = window.editor.blueprintManager.search(this.addBlueprint);
		},
		AddBlueprint() {
			const bp = this.blueprintMatch;
			if (!bp) {
				return;
			}
			this.Op({
				op: 'addMember',
				member: {
					typeName: 'ReferenceObjectData',
					label: bp.name,
					blueprint: {
						instanceGuid: bp.instanceGuid.toString(),
						partitionGuid: bp.partitionGuid.toString(),
						name: bp.name
					}
				}
			});
			this.addBlueprint = '';
			this.suggestions = [];
		},
		AddNested() {
			this.Op({
				op: 'addMember',
				member: { typeName: 'ReferenceObjectData', label: this.addNested, blueprint: { asset: this.addNested } }
			});
		},
		SetField() {
			let value: any = this.fieldValue;
			if (this.fieldType === 'Vec3' || this.fieldType === 'Vec4') {
				const parts = String(value).split(/[ ,]+/).map(Number);
				value = { x: parts[0], y: parts[1], z: parts[2], w: parts[3] };
			}
			this.Op({ op: 'setField', key: this.fieldMember, field: this.fieldName, type: this.fieldType, value });
		},
		Connect() {
			this.Op({ op: 'connect', connection: { ...this.conn } });
		},
		Place() {
			if (!this.selected) {
				return;
			}
			const { editorCore } = window.editor;
			window.editor.DeselectAll();
			editorCore.PasteObjects(
				[placeAssetCommand(this.selected, editorCore.getRaycastTransform())],
				'Place ' + this.selected.name
			);
		},
		/** Puts an instance of the selected asset in the place of the selected objects, as one step in History. */
		ReplaceSelection() {
			if (!this.selected) {
				return;
			}
			const { editorCore, selectionGroup } = window.editor;
			const instance = placeAssetCommand(this.selected, selectionGroup.transform.clone());
			const deletes = selectionGroup.selectedGameObjects.map(
				(gameObject) => new DeleteGameObjectCommand(gameObject.getSpawnData())
			);
			window.editor.DeselectAll();
			editorCore.PasteObjects([instance], 'Group as ' + this.selected.name, deletes);
		},
		Delete() {
			if (!this.selected) {
				return;
			}
			if (!this.confirmDelete) {
				this.confirmDelete = true;
				return;
			}
			window.vext.SendMessage(new DeleteAssetMessage(this.selected.name));
			this.confirmDelete = false;
		},
		MemberLabel(m: IAssetMember): string {
			if (m.blueprint && m.blueprint.asset) {
				return 'Asset ' + m.blueprint.asset;
			}
			if (m.blueprint && m.blueprint.name) {
				return String(m.label || m.blueprint.name)
					.split('/')
					.pop() as string;
			}
			return m.label || m.typeName;
		},
		ShortMember(key: string): string {
			const same = (x: IAssetMember) => String(x.key).toUpperCase() === String(key).toUpperCase();
			let m = this.members.find(same);
			// A member a variant removed is no longer effective: name it from the base.
			const base = this.selected && this.selected.base ? this.recipes[this.selected.base] : null;
			if (!m && base) {
				m = effectiveOf(base).members.find(same);
			}
			return m ? this.MemberLabel(m) : String(key).slice(0, 8);
		},
		OverrideLabel(o: any): string {
			if (o.op === 'add') {
				return 'added ' + this.MemberLabel(o.member);
			}
			if (o.op === 'remove') {
				return 'removed ' + this.ShortMember(o.key);
			}
			if (o.op === 'set') {
				return this.ShortMember(o.key) + '.' + o.field + ' = ' + JSON.stringify(o.value);
			}
			if (o.op === 'transform') {
				return 'moved ' + this.ShortMember(o.key);
			}
			return o.op;
		}
	}
});
</script>
<style lang="scss" scoped>
.container {
	display: flex;
	flex: 1 1 auto;
	min-height: 0;
	gap: 10px;

	&.prompt {
		flex-direction: column;
		gap: 7px;

		.asset-name {
			flex: none;
		}

		.alert.warn {
			color: #e0b64e;
		}
	}
}

.library {
	flex: 0 0 220px;
	height: 420px;
	overflow-y: auto;
	background: #161924;
	padding: 7px;
	border-radius: 6px;
}

.asset-list li {
	display: flex;
	flex-direction: row;
	align-items: center;
	gap: 8px;
	height: 25px;
	color: #dfe4ea;
	border-radius: 6px;
	padding: 0 7px;
	cursor: pointer;

	&.empty {
		color: #8da1b6;
		cursor: default;
	}

	&.selected {
		background-color: #313848;
		color: #037fff;
	}

	.a-name {
		display: block;
		flex: 1 1 auto;
		line-height: 16px;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
}

.a-meta {
	color: #8da1b6;
	font-size: 12px;
	margin-left: 8px;
}

.detail {
	flex: 1 1 auto;
	height: 420px;
	overflow-y: auto;
	min-width: 0;

	.section-title {
		font-size: 15px;
		color: #dfe4ea;
		margin-bottom: 6px;
	}

	.section {
		background: #161924;
		border-radius: 6px;
		padding: 6px;
		margin-bottom: 8px;
	}

	.row {
		display: flex;
		flex-direction: row;
		align-items: center;
		gap: 6px;
		min-height: 26px;
		color: #dfe4ea;

		&.header {
			color: #8da1b6;
			font-size: 12px;
		}

		&.suggestions {
			flex-wrap: wrap;

			.suggestion {
				cursor: pointer;
				color: #037fff;
				font-size: 12px;
			}
		}

		.m-index {
			width: 18px;
			color: #8da1b6;
		}

		.m-name {
			display: block;
			flex: 1 1 auto;
			line-height: 16px;
			overflow: hidden;
			text-overflow: ellipsis;
			white-space: nowrap;
		}

		input,
		.select-menu {
			flex: 1 1 0px;
			min-width: 0;
			height: 24px;
		}

		.short {
			flex: 0 1 110px;
		}

		.btn-sm {
			height: 24px;
			padding: 0 8px;
			border-radius: 6px;
			cursor: pointer;
		}
	}
}

.info-bar {
	margin-top: 7px;
	padding: 6px 10px;
	border-radius: 6px;
	background: #161924;
	color: #dfe4ea;

	&.error {
		color: #ff6b6b;
	}
}

.footer {
	flex: 0 0 auto;
	display: flex;
	flex-direction: row;
	align-items: center;
	justify-content: flex-end;
	gap: 6px;
	margin-top: 10px;

	.btn {
		flex: 0 0 auto;
		height: 34px;
		padding: 0 14px;
		display: flex;
		align-items: center;
		border-radius: 6px;
		cursor: pointer;
		white-space: nowrap;
	}
}
</style>
