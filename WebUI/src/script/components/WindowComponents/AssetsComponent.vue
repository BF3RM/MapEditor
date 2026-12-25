<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<!-- A click on a sound places it: it becomes an asset with this one sound. -->
		<template v-if="mode === 'sound'">
			<div class="container prompt">
				<div class="alert">
					Click a sound to place it at the viewport cursor. How far and how loud it plays comes from the
					sound.
				</div>
				<input placeholder="Search sounds" v-model="soundSearch" class="input-large" ref="nameInput" />
				<ul class="asset-list sounds">
					<li v-for="sound in shownSounds" :key="sound.partitionGuid" @click="PlaceSound(sound)">
						<span class="a-name">{{ sound.name }}</span>
					</li>
				</ul>
				<div class="alert">{{ soundCount }}</div>
			</div>
			<div class="footer">
				<button @click="mode = 'list'" class="btn btn-lg btn-dark">Cancel</button>
			</div>
		</template>

		<!-- Name prompt for new / from-selection / variant. -->
		<template v-else-if="mode !== 'list'">
			<div class="container prompt">
				<div class="alert">{{ promptText }}</div>
				<input
					placeholder="Asset name"
					v-model="newName"
					class="input-large"
					ref="nameInput"
					@keyup.enter="Confirm"
				/>
				<div class="alert warn" v-if="nameTaken">
					An asset named <b>{{ newName.trim() }}</b> exists.
				</div>
			</div>
			<div class="footer">
				<button @click="mode = 'list'" class="btn btn-lg btn-dark">Cancel</button>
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
							<select v-model="addType">
								<option v-for="t in componentTypes" :key="t" :value="t">{{ t }}</option>
							</select>
							<button class="btn btn-sm" :disabled="!addType" @click="AddComponent">Add component</button>
						</div>
						<div class="row">
							<input
								placeholder="Blueprint name (child object)"
								v-model="addBlueprint"
								@input="SearchBlueprint"
							/>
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
							<select v-model="addNested">
								<option v-for="a in nestable" :key="a" :value="a">{{ a }}</option>
							</select>
							<button class="btn btn-sm" :disabled="!addNested" @click="AddNested">Nest asset</button>
						</div>
					</div>

					<div class="section">
						<div class="row header">Set a field</div>
						<div class="row">
							<select v-model="fieldMember">
								<option v-for="m in members" :key="m.key" :value="m.key">{{ MemberLabel(m) }}</option>
							</select>
							<input placeholder="field (e.g. radius)" v-model="fieldName" class="short" />
							<select v-model="fieldType" class="short">
								<option v-for="t in fieldTypes" :key="t" :value="t">{{ t }}</option>
							</select>
							<input placeholder="value" v-model="fieldValue" class="short" />
							<button class="btn btn-sm" :disabled="!fieldMember || !fieldName" @click="SetField">
								Set
							</button>
						</div>
					</div>

					<div class="section">
						<div class="row header">Connections</div>
						<div class="row member" v-for="c in connections" :key="c.id">
							<span class="m-name"
								>{{ c.kind }}: {{ ShortMember(c.source) }}.{{ c.sourceField }} &rarr;
								{{ ShortMember(c.target) }}.{{ c.targetField }}</span
							>
							<button class="btn btn-sm btn-danger" @click="Op({ op: 'disconnect', id: c.id })">
								Remove
							</button>
						</div>
						<div class="row">
							<select v-model="conn.kind" class="short">
								<option value="event">event</option>
								<option value="property">property</option>
								<option value="link">link</option>
							</select>
							<select v-model="conn.source">
								<option v-for="m in members" :key="m.key" :value="m.key">{{ MemberLabel(m) }}</option>
							</select>
							<input placeholder="source field/event" v-model="conn.sourceField" class="short" />
							<select v-model="conn.target">
								<option v-for="m in members" :key="m.key" :value="m.key">{{ MemberLabel(m) }}</option>
							</select>
							<input placeholder="target field/event" v-model="conn.targetField" class="short" />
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
					title="A new GameObject from nothing, placed at the cursor"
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
	ListSoundsMessage,
	PlaceAssetMessage,
	ReparentToAssetMessage,
	UnparentFromAssetMessage
} from '@/script/messages/MessagesIndex';
import { IAssetConnection, IAssetMember, IAssetRecipe, IAssetsPayload, signals } from '@/script/modules/Signals';
import { Log } from '@/script/modules/Logger';
import { ILoadedSound, searchSounds, soundAsset, soundMember } from '@/script/modules/SoundAssets';
import { LOGLEVEL } from '@/script/types/Enums';

type AssetsMode = 'list' | 'new' | 'selection' | 'variant' | 'sound';

const MAX_SHOWN_SOUNDS = 200;

/**
 * Editor-authored blueprint assets (ext/Server/AssetManager.lua): create a GameObject from nothing,
 * add / remove / order its components and children, wire connections between them, nest assets,
 * derive variants, group placed objects under a new root. Every edit is a new version on the server,
 * and placed instances move onto it; this window only shows the recipes the server published.
 */
export default defineComponent({
	name: 'AssetsComponent',
	components: { WindowComponent },
	data() {
		return {
			title: 'Assets',
			mode: 'list' as AssetsMode,
			recipes: {} as { [name: string]: IAssetRecipe },
			selectedName: '',
			newName: '',
			status: '',
			lastError: false,
			confirmDelete: false,
			selectionCount: 0,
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
			sounds: [] as ILoadedSound[],
			soundSearch: '',
			conn: { kind: 'event', source: '', sourceField: '', target: '', targetField: '' } as any,
			state: { visible: false }
		};
	},
	computed: {
		assets(): IAssetRecipe[] {
			return Object.values(this.recipes).sort((a, b) => String(a.name).localeCompare(String(b.name)));
		},
		selected(): IAssetRecipe | null {
			return this.recipes[this.selectedName] || null;
		},
		members(): IAssetMember[] {
			return this.selected ? this.Effective(this.selected).members : [];
		},
		connections(): IAssetConnection[] {
			return this.selected ? this.Effective(this.selected).connections : [];
		},
		componentTypes(): string[] {
			const cfg = window.editor && window.editor.config;
			return cfg && Array.isArray(cfg.assetMemberAllowed) ? cfg.assetMemberAllowed : [];
		},
		nestable(): string[] {
			return this.assets.map((a) => a.name).filter((n) => n !== this.selectedName);
		},
		blueprintMatch(): any {
			return window.editor ? window.editor.blueprintManager.findByName(this.addBlueprint) : null;
		},
		foundSounds(): ILoadedSound[] {
			return searchSounds(this.sounds, this.soundSearch);
		},
		shownSounds(): ILoadedSound[] {
			return this.foundSounds.slice(0, MAX_SHOWN_SOUNDS);
		},
		soundCount(): string {
			return this.foundSounds.length > MAX_SHOWN_SOUNDS
				? 'The first ' + MAX_SHOWN_SOUNDS + ' of ' + this.foundSounds.length + ' sounds. Search for more.'
				: this.foundSounds.length + ' of ' + this.sounds.length + ' loaded sounds';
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
				return 'A new empty GameObject (a prefab asset with no components), placed at the viewport cursor. Add components and children to it afterwards.';
			}
			if (this.mode === 'selection') {
				return (
					this.selectionCount +
					' selected object(s) become children of a new root asset, relative to the first one; the selection is replaced by one instance of it.'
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
		signals.setSounds.connect((sounds) => (this.sounds = sounds));
		signals.assetResult.connect(this.onAssetResult.bind(this));
		signals.selectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.deselectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.selectionGroupChanged.connect(this.onSelectionChanged.bind(this));
		signals.menuRegistered.emit(['Assets', 'Asset library'], () => this.Open('list'));
		signals.menuRegistered.emit(['Assets', 'New empty object...'], () => this.Open('new'));
		signals.menuRegistered.emit(['Assets', 'Group selection under new root...'], () => this.Open('selection'));
		signals.menuRegistered.emit(['Assets', 'Place sound...'], () => this.Open('sound'));
	},
	methods: {
		Open(mode: AssetsMode) {
			this.onSelectionChanged();
			this.state.visible = true;
			this.Begin(mode);
			window.vext.SendMessage(new ListAssetsMessage());
			if (mode === 'sound') {
				window.vext.SendMessage(new ListSoundsMessage());
			}
		},
		Begin(mode: AssetsMode) {
			this.mode = mode;
			this.confirmDelete = false;
			this.title =
				mode === 'list'
					? 'Assets'
					: mode === 'new'
					? 'New empty object'
					: mode === 'selection'
					? 'Group selection'
					: mode === 'sound'
					? 'Place sound'
					: 'New variant';
			this.newName = mode === 'variant' && this.selectedName ? this.selectedName + ' Variant' : '';
			if (mode !== 'list') {
				this.$nextTick(() => {
					const input = this.$refs.nameInput as HTMLInputElement | undefined;
					if (input && input.focus) {
						input.focus();
					}
				});
			}
		},
		Close() {
			this.state.visible = false;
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
			const next = { ...this.recipes };
			for (const name of payload.removed || []) {
				delete next[name];
			}
			for (const recipe of payload.recipes || []) {
				next[recipe.name] = recipe;
			}
			this.recipes = next;
			// The published recipe IS the acknowledgement of an edit.
			if (!this.lastError && (payload.recipes || []).some((r) => r.name === this.selectedName)) {
				this.status = '';
			}
			if (this.selectedName && !next[this.selectedName]) {
				this.selectedName = '';
			}
		},
		onAssetResult(result: { ok: boolean; result: any }) {
			this.lastError = !result.ok;
			this.status = result.ok ? 'Done.' : String(result.result);
			if (result.ok && result.result && result.result.name) {
				this.Select(result.result.name);
			}
		},
		onSelectionChanged() {
			const group = window.editor && window.editor.selectionGroup;
			const selected = group ? group.selectedGameObjects : [];
			this.selectionCount = selected.length;
			const isAsset = (go: any) =>
				go && go.blueprintCtrRef && String(go.blueprintCtrRef.name || '').indexOf('MapEditor/Assets/') === 0;
			// Parent: the LAST selected object that is an asset instance; the others become its children.
			const parent = selected.slice().reverse().find(isAsset);
			this.parentCandidate = parent && selected.length > 1 ? parent.guid.toString() : '';
			this.childrenToParent = parent
				? selected.filter((go) => go !== parent).map((go) => go.guid.toString())
				: [];
			// Unparent: one selected object whose parent is an asset instance.
			let unparent = '';
			if (selected.length === 1 && selected[0].parentData && selected[0].parentData.guid) {
				const p = window.editor.getGameObjectByGuidStr(selected[0].parentData.guid.toString());
				unparent = isAsset(p) ? selected[0].guid.toString() : '';
			}
			this.unparentCandidate = unparent;
			// Selecting a placed instance opens its asset (Unity: select an instance, edit its prefab).
			const last = selected[selected.length - 1];
			if (last && isAsset(last)) {
				const name = String(last.blueprintCtrRef.name).slice('MapEditor/Assets/'.length);
				if (this.recipes[name]) {
					this.Select(name);
				}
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
		/** The point the camera looks at, where a clicked blueprint spawns too. */
		placement() {
			return window.editor.editorCore.getRaycastTransform().toTable();
		},
		Confirm() {
			if (!this.canConfirm) {
				return;
			}
			const name = this.newName.trim();
			if (this.mode === 'new') {
				window.vext.SendMessage(new CreateAssetMessage(name, [], [], this.placement()));
			} else if (this.mode === 'selection') {
				const group = window.editor.selectionGroup;
				const guids = group ? group.selectedGameObjects.map((go) => go.guid.toString()) : [];
				window.vext.SendMessage(new CreateAssetFromSelectionMessage(name, guids, true));
			} else if (this.mode === 'variant') {
				window.vext.SendMessage(new CreateAssetVariantMessage(name, this.selectedName));
			}
			Log(LOGLEVEL.INFO, 'Asset ' + this.mode + ': ' + name);
			this.status = 'Creating ' + name + '...';
			this.lastError = false;
			this.selectedName = name;
			this.Begin('list');
		},
		PlaceSound(sound: ILoadedSound) {
			const { name, exists } = soundAsset(sound, this.recipes);
			window.vext.SendMessage(
				exists
					? new PlaceAssetMessage(name, this.placement())
					: new CreateAssetMessage(name, [soundMember(sound)], [], this.placement())
			);
			this.status = 'Placing ' + name + '...';
			this.lastError = false;
			this.selectedName = name;
			this.Begin('list');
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
			window.vext.SendMessage(new PlaceAssetMessage(this.selected.name, this.placement()));
			Log(LOGLEVEL.INFO, 'Placing asset ' + this.selected.name);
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
		/** Mirror of AssetFactory:Effective for display: base members + the variant's recorded ops. */
		Effective(recipe: IAssetRecipe, depth = 0): { members: IAssetMember[]; connections: IAssetConnection[] } {
			if (!recipe.base || depth > 8) {
				return { members: recipe.members || [], connections: recipe.connections || [] };
			}
			const base = this.recipes[recipe.base];
			const eff = base ? this.Effective(base, depth + 1) : { members: [], connections: [] };
			let members = eff.members.map((m) => ({ ...m }));
			let connections = eff.connections.slice();
			for (const o of recipe.ops || []) {
				if (o.op === 'add') {
					members.push(o.member);
				} else if (o.op === 'remove') {
					members = members.filter((m) => String(m.key).toUpperCase() !== String(o.key).toUpperCase());
				} else if (o.op === 'connect') {
					connections.push(o.connection);
				} else if (o.op === 'disconnect') {
					connections = connections.filter((c) => c.id !== o.id);
				}
			}
			return { members, connections };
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
				m = this.Effective(base).members.find(same);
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

.sounds {
	height: 320px;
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
		flex: 1 1 auto;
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
			flex: 1 1 auto;
			overflow: hidden;
			text-overflow: ellipsis;
			white-space: nowrap;
		}

		input,
		select {
			flex: 1 1 auto;
			min-width: 0;
			height: 24px;

			&.short {
				flex: 0 1 110px;
			}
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
