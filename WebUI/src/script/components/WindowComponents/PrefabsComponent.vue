<template>
	<div class="prefab-editor">
		<div class="pe-section">
			<div class="pe-head">
				<span class="pe-title pe-grow">Prefabs</span>
				<span class="pe-meta">{{ recipes.length }}</span>
			</div>
			<div class="pe-list">
				<div v-if="recipes.length === 0" class="pe-empty">
					No prefabs yet. Select objects and make one of them below.
				</div>
				<div
					v-for="item in recipes"
					:key="item.name"
					class="pe-row"
					:class="{ selected: selectedName === item.name }"
					@click="SelectPrefab(item.name)"
				>
					<span class="pe-name" :title="item.name">{{ item.name }}</span>
					<span class="pe-meta" v-if="item.base">variant of {{ item.base }}</span>
					<span class="pe-meta">v{{ item.version }}</span>
				</div>
			</div>
		</div>

		<div class="pe-section" v-if="recipe">
			<div class="pe-head">
				<span class="pe-title pe-name" :title="recipe.name">{{ recipe.name }}</span>
				<span class="pe-meta" v-if="recipe.base">variant of {{ recipe.base }}</span>
				<span class="pe-meta">v{{ recipe.version }}</span>
			</div>
			<div class="pe-note warn" v-if="recipe.effectiveError">{{ recipe.effectiveError }}</div>
			<div class="pe-note">{{ useText }}</div>

			<div class="pe-list pe-members">
				<div v-if="rows.length === 0" class="pe-empty">No parts yet. Select objects and add them.</div>
				<div
					v-for="row in rows"
					:key="row.id"
					class="pe-row"
					:class="{ selected: row.id === selectedRow, removed: row.isRemoved }"
					:title="row.name"
					@click="SelectRow(row, $event)"
					@dblclick="Frame"
				>
					<span class="pe-marker" :class="{ changed: row.change }"></span>
					<span class="pe-name">{{ row.name }}</span>
					<span class="pe-meta pe-changes changed" v-if="row.change" :title="row.words">{{ row.words }}</span>
				</div>
			</div>

			<div class="pe-actions">
				<span
					class="pe-action primary"
					:class="{ disabled: !canApply }"
					title="Put this local change into the prefab. All uses get it"
					@click="Apply([row.change])"
				>
					Apply
				</span>
				<span
					class="pe-action"
					:class="{ disabled: !row || !row.change }"
					title="Give this part the state that the prefab has"
					@click="Reset([row.change])"
				>
					Reset
				</span>
				<span class="pe-grow"></span>
				<template v-if="!recipe.base">
					<span class="pe-action" :class="{ disabled: !CanMove(-1) }" @click="Move(-1)">Up</span>
					<span class="pe-action" :class="{ disabled: !CanMove(1) }" @click="Move(1)">Down</span>
				</template>
				<span
					class="pe-action"
					:class="{ disabled: !canTakeOut }"
					title="Take this part out of the prefab. Here it stays as an object of its own"
					@click="TakeOut"
				>
					Take out
				</span>
				<span
					class="pe-action danger"
					:class="{ disabled: !row || !row.member }"
					title="Delete this part from the prefab and all its uses"
					@click="Remove"
				>
					Remove
				</span>
			</div>
			<div class="pe-actions" v-if="hasUse">
				<span
					class="pe-action primary"
					:class="{ disabled: applicable.length === 0 }"
					title="Put all local changes of this use into the prefab"
					@click="Apply(applicable)"
				>
					Apply all
				</span>
				<span
					class="pe-action"
					:class="{ disabled: state.changes.length === 0 }"
					title="Take all local changes back"
					@click="Reset(state.changes)"
				>
					Reset all
				</span>
				<span class="pe-grow"></span>
				<span
					class="pe-action"
					:class="{ disabled: addable.length === 0 }"
					title="Make the other selected objects parts of this prefab"
					@click="AddSelection"
				>
					Add selection{{ addable.length > 0 ? ' (' + addable.length + ')' : '' }}
				</span>
			</div>

			<template v-if="overrides.length > 0">
				<div class="pe-note">Different from {{ recipe.base }}</div>
				<div class="pe-list">
					<div class="pe-row" v-for="(text, i) in overrides" :key="i">
						<span class="pe-name" :title="text">{{ text }}</span>
						<span class="pe-action" @click="RevertOverride(i + 1, text)">Revert</span>
					</div>
				</div>
			</template>

			<PrefabUses :recipe="recipe" @uses="uses = $event" />

			<div class="pe-actions">
				<span
					class="pe-action danger"
					:class="{ disabled: uses > 0 }"
					:title="uses > 0 ? 'Delete its uses in the level first' : 'Delete this prefab from the library'"
					@click="Delete"
				>
					Delete
				</span>
				<span class="pe-grow"></span>
				<span
					class="pe-action"
					:class="{ disabled: uses === 0 }"
					title="Components and wires of the prefab. It needs a use in the level"
					@click="OpenBlueprint"
				>
					Open Blueprint
				</span>
				<span class="pe-action primary" title="Place it in the middle of the view" @click="Place">Place</span>
			</div>
		</div>

		<div class="pe-section">
			<div class="pe-head">
				<span class="pe-title pe-grow">New prefab</span>
				<span class="pe-meta">{{ plural(selectionCount, 'object') }} selected</span>
			</div>
			<div class="pe-save">
				<InputPlaceholder :value="newName" text="Name of the new prefab">
					<input class="pe-input" v-model="newName" />
				</InputPlaceholder>
			</div>
			<div class="pe-note warn" v-if="isNameTaken">{{ newName.trim() }} exists already.</div>
			<div
				class="pe-option"
				role="checkbox"
				tabindex="0"
				:aria-checked="leaveObjects"
				@click="leaveObjects = !leaveObjects"
				@keydown.space.prevent="leaveObjects = !leaveObjects"
			>
				<span class="pe-check" :class="{ checked: leaveObjects }">{{ leaveObjects ? 'x' : '' }}</span>
				<span class="pe-grow">Leave the objects of the level in place</span>
			</div>
			<div class="pe-actions">
				<span
					class="pe-action primary"
					:class="{ disabled: !canCreate || selectionCount === 0 }"
					title="The first selected object is the pivot"
					@click="Create('selection')"
				>
					From selection
				</span>
				<span class="pe-action" :class="{ disabled: !canCreate }" @click="Create('empty')">Empty</span>
				<span
					class="pe-action"
					v-if="recipe"
					:class="{ disabled: !canCreate }"
					:title="'Follows ' + recipe.name + ' and keeps its own changes on top'"
					@click="Create('variant')"
				>
					Variant
				</span>
				<span
					class="pe-action"
					v-if="hasUse"
					:class="{ disabled: !canCreate }"
					title="A prefab of its own with the local changes of this use, which then belongs to it"
					@click="Create('use')"
				>
					From this use
				</span>
			</div>
		</div>

		<div class="pe-status" :class="{ error: isError }" v-if="status">{{ status }}</div>
	</div>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import DeleteAssetCommand from '@/script/commands/DeleteAssetCommand';
import DeleteGameObjectCommand from '@/script/commands/DeleteGameObjectCommand';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import PrefabUses from '@/script/components/WindowComponents/PrefabUses.vue';
import {
	CreateAssetFromSelectionMessage,
	CreateAssetMessage,
	CreateAssetVariantMessage
} from '@/script/messages/MessagesIndex';
import {
	addSelection,
	applyChanges,
	assetNameOf,
	effectiveOf,
	instancesOf,
	memberName,
	moveAssetMember,
	partAbove,
	placeAsset,
	placeAssetCommand,
	prefabAbove,
	PrefabChange,
	PrefabState,
	recipeOf,
	removeAssetMembers,
	requestAssets,
	resetChanges,
	revertOverride,
	store,
	takeOut
} from '@/script/modules/BlueprintAssets';
import { IAssetMember, IAssetRecipe, signals } from '@/script/modules/Signals';
import { getFilename, plural } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import { GameObject } from '@/script/types/GameObject';

interface Row {
	id: string;
	name: string;
	/** Nothing for a value of the prefab itself. */
	member?: IAssetMember;
	change?: PrefabChange;
	words: string;
	isRemoved: boolean;
}

type Source = 'selection' | 'empty' | 'variant' | 'use';

interface Creation {
	name: string;
	source: Source;
	/** The guids of the objects that the new prefab replaces. The first one is where it goes. */
	replaced: string[];
	/** The local changes of the use that the new prefab cannot take. */
	leftOut: PrefabChange[];
}

const noChanges: PrefabState = { parts: {}, changes: [] };

/**
 * The library of prefabs (ext/Server/AssetManager.lua) and the parts of the selected one. For a placed prefab the parts
 * show what is different in this use, which goes into the prefab with Apply and away with Reset.
 */
export default defineComponent({
	name: 'PrefabsComponent',
	components: { InputPlaceholder, PrefabUses },
	props: {
		/** The prefab of a panel that shows only one ('me:prefab'), or ''. */
		prefabName: {
			type: String,
			default: ''
		}
	},
	data() {
		return {
			selectedName: '',
			// The guid of the placed prefab that the panel shows. The game objects themselves are not observed.
			use: '',
			state: noChanges,
			stateTimer: 0,
			selectedRow: '',
			selectionCount: 0,
			/** The guids of the selected objects that are not in the use. */
			addable: [] as string[],
			uses: 0,
			newName: '',
			leaveObjects: false,
			/** What Create asked for, until the server answers. */
			creating: null as Creation | null,
			status: '',
			isError: false,
			connections: [] as { disconnect: () => void }[]
		};
	},
	computed: {
		recipes(): IAssetRecipe[] {
			return Object.values(store.recipes).sort((a, b) => a.name.localeCompare(b.name));
		},
		recipe(): IAssetRecipe | null {
			return recipeOf(this.selectedName);
		},
		hasUse(): boolean {
			return this.use !== '';
		},
		useText(): string {
			if (!this.hasUse) return 'Select a use in the level to see its local changes.';

			const count = this.state.changes.length;
			return count === 0
				? 'The selected use has no local changes.'
				: `The selected use has ${plural(count, 'local change')}.`;
		},
		rows(): Row[] {
			const { changes } = this.state;
			const seen: Record<string, number> = {};
			const rows = effectiveOf(this.recipe!).members.map((member): Row => {
				const change = changes.find(({ key, record }) => key === member.key && !record);
				const name = change ? change.name : memberName(member);
				seen[name] = (seen[name] || 0) + 1;

				return {
					id: member.key,
					name: seen[name] > 1 ? name + ' ' + seen[name] : name,
					member,
					change,
					words: change ? change.words.join(', ') : '',
					isRemoved: change !== undefined && change.op?.op === 'removeMember'
				};
			});
			const values = changes
				.filter(({ record }) => record)
				.map(
					(change): Row => ({
						id: change.record!,
						name: change.name,
						change,
						words: change.words.join(', '),
						isRemoved: false
					})
				);

			return [...rows, ...values];
		},
		row(): Row | undefined {
			return this.rows.find(({ id }) => id === this.selectedRow);
		},
		applicable(): PrefabChange[] {
			return this.state.changes.filter(({ op }) => op);
		},
		canApply(): boolean {
			return !!this.row?.change?.op;
		},
		canTakeOut(): boolean {
			return this.hasUse && !!this.row?.member && !this.row.isRemoved;
		},
		overrides(): string[] {
			return (this.recipe?.base && this.recipe.ops ? this.recipe.ops : []).map((op) => this.OverrideText(op));
		},
		isNameTaken(): boolean {
			return store.recipes[this.newName.trim()] !== undefined;
		},
		canCreate(): boolean {
			return this.newName.trim() !== '' && !this.isNameTaken && !this.creating;
		}
	},
	watch: {
		prefabName: {
			immediate: true,
			handler(name: string) {
				if (name) this.SelectPrefab(name);
			}
		},
		recipe() {
			this.ReadStateSoon();
		}
	},
	mounted() {
		this.connections = [
			signals.assetResult.connect(this.onAssetResult.bind(this)),
			signals.selectedGameObject.connect(() => this.onSelectionChanged()),
			signals.deselectedGameObject.connect(() => this.onSelectionChanged()),
			signals.selectionGroupChanged.connect(() => this.onSelectionChanged()),
			signals.spawnedGameObject.connect(() => this.ReadStateSoon()),
			signals.deletedGameObject.connect(() => this.ReadStateSoon()),
			signals.objectChanged.connect(() => this.ReadStateSoon()),
			signals.commandRefused.connect(({ type, reason }) => {
				if (type === 'SpawnGameObjectCommand') this.Show(reason, true);
			}),
			signals.openPrefab.connect((name) => {
				if (name && name === this.prefabName) this.SelectPrefab(name);
			})
		];
		requestAssets();
		this.onSelectionChanged();
	},
	beforeDestroy() {
		window.clearTimeout(this.stateTimer);
		this.connections.forEach((connection) => connection.disconnect());
	},
	methods: {
		plural,
		Selected(): GameObject[] {
			return window.editor.selectionGroup ? window.editor.selectionGroup.selectedGameObjects : [];
		},
		Use(): GameObject {
			return window.editor.getGameObjectByGuidStr(this.use)!;
		},
		/** The last selected placed prefab is the one that the panel shows. It stays while only other objects are selected. */
		onSelectionChanged() {
			const selected = this.Selected();
			const last = selected
				.slice()
				.reverse()
				.find((gameObject) => {
					const use = prefabAbove(gameObject);
					return use && (!this.prefabName || assetNameOf(use) === this.prefabName);
				});

			if (last) {
				const use = prefabAbove(last)!;
				this.use = use.guid.toString();
				this.selectedName = assetNameOf(use);
				this.SelectRowOf(use, last);
				this.ReadStateSoon();
			}

			this.selectionCount = selected.length;
			this.addable = selected
				.filter((gameObject) => prefabAbove(gameObject)?.guid.toString() !== this.use)
				.map((gameObject) => gameObject.guid.toString());
		},
		SelectRowOf(use: GameObject, gameObject: GameObject) {
			if (gameObject === use) return;

			const part = partAbove(use, gameObject.guid, gameObject.parentData.guid);
			const key = Object.keys(this.state.parts).find((name) => this.state.parts[name] === part);
			if (key) this.selectedRow = key;
		},
		/** Reads once for an edit that changes many objects. */
		ReadStateSoon() {
			window.clearTimeout(this.stateTimer);
			this.stateTimer = window.setTimeout(this.ReadState, 100);
		},
		async ReadState() {
			const use = this.use && this.Use();

			if (!use || assetNameOf(use) !== this.selectedName) {
				this.use = '';
				this.state = noChanges;
				return;
			}

			const guid = this.use;
			const reply = await window.vext.request('PrefabState', { guid });
			if (guid !== this.use) return;

			this.state = {
				parts: reply.parts,
				changes: asList(reply.changes).map((change) => ({
					...change,
					name: getFilename(change.name),
					words: asList(change.words)
				}))
			};

			const [selected] = this.Selected();
			if (selected && prefabAbove(selected) === this.Use()) this.SelectRowOf(this.Use(), selected);
		},
		SelectPrefab(name: string) {
			this.selectedName = name;
			this.selectedRow = '';
			this.ReadStateSoon();
		},
		SelectRow(row: Row, event: MouseEvent) {
			this.selectedRow = row.id;

			const part = window.editor.getGameObjectByGuidStr(this.state.parts[row.id] || '');
			if (part) window.editor.Select(part.guid, event.ctrlKey, true);
		},
		Frame() {
			window.editor.threeManager.focus();
		},
		Apply(changes: PrefabChange[]) {
			applyChanges(this.recipe!, this.Use(), changes);
		},
		Reset(changes: PrefabChange[]) {
			resetChanges(this.Use(), changes);
		},
		CanMove(step: number): boolean {
			const { members } = effectiveOf(this.recipe!);
			const index = members.findIndex(({ key }) => key === this.selectedRow);
			return index !== -1 && members[index + step] !== undefined;
		},
		Move(step: number) {
			const { member } = this.row!;
			moveAssetMember(this.recipe!, member!, effectiveOf(this.recipe!).members.indexOf(member!) + 1 + step);
		},
		TakeOut() {
			const { member } = this.row!;
			const part = window.editor.getGameObjectByGuidStr(this.state.parts[member!.key])!;
			takeOut(this.recipe!, this.Use(), member!, part);
		},
		Remove() {
			removeAssetMembers(this.recipe!, [this.row!.member!]);
		},
		async AddSelection() {
			const objects = this.addable.map((guid) => window.editor.getGameObjectByGuidStr(guid)!);

			try {
				await addSelection(this.recipe!, this.Use(), objects);
			} catch (error) {
				this.Show((error as Error).message, true);
			}
		},
		RevertOverride(index: number, text: string) {
			revertOverride(this.recipe!, index, text);
		},
		Delete() {
			window.editor.execute(new DeleteAssetCommand(this.selectedName));
		},
		OpenBlueprint() {
			signals.openDocument.emit('blueprint', this.hasUse ? this.Use() : instancesOf(this.selectedName)[0]);
		},
		Place() {
			this.Show('');
			placeAsset(this.recipe!);
		},
		Create(source: Source) {
			const name = this.newName.trim();
			const guids = this.Selected().map((gameObject) => gameObject.guid.toString());
			const replaced = source === 'use' ? [this.use] : source === 'selection' && !this.leaveObjects ? guids : [];
			const leftOut = source === 'use' ? this.state.changes.filter(({ op }) => !op) : [];
			this.creating = { name, source, replaced, leftOut };
			this.Show('Creating ' + name + '...');

			if (source === 'selection') {
				window.vext.SendMessage(new CreateAssetFromSelectionMessage(name, guids));
			} else if (source === 'variant') {
				window.vext.SendMessage(new CreateAssetVariantMessage(name, this.selectedName));
			} else if (source === 'use') {
				const { members, connections } = effectiveOf(this.recipe!);
				const ops = this.applicable.map(({ op }) => op);
				window.vext.SendMessage(new CreateAssetMessage(name, members, connections, ops));
			} else {
				window.vext.SendMessage(new CreateAssetMessage(name));
			}
		},
		onAssetResult({ ok, result }: { ok: boolean; result: any }) {
			this.Show(ok ? result?.note || '' : String(result), !ok);

			const { creating } = this;
			if (!creating || (ok && result?.name !== creating.name)) return;

			this.creating = null;
			if (ok) this.onCreated(creating);
		},
		onCreated({ name, source, replaced, leftOut }: Creation) {
			const recipe = recipeOf(name)!;
			this.newName = '';

			if (source === 'empty') {
				placeAsset(recipe);
			} else if (replaced.length > 0) {
				const objects = replaced.map((guid) => window.editor.getGameObjectByGuidStr(guid)!);
				const place = placeAssetCommand(recipe, objects[0].transform.clone());
				const deletes = objects.map((gameObject) => new DeleteGameObjectCommand(gameObject.getSpawnData()));
				const step = source === 'use' ? 'Make ' + name + ' from this use' : 'Group as ' + name;

				// One step in the history.
				window.editor.DeselectAll();
				window.editor.editorCore.PasteObjects([place], step, deletes);
			}

			if (leftOut.length > 0) {
				const texts = leftOut.map((change) => `${change.name} (${change.words.join(', ')})`).join(', ');
				this.Show(
					name + ' does not have these local changes: ' + texts + '. Only the Blueprint editor can make them.'
				);
			}

			this.SelectPrefab(name);
		},
		Show(text: string, isError = false) {
			this.status = text;
			this.isError = isError;
		},
		MemberText(key: string): string {
			const isSame = (member: IAssetMember) => member.key.toUpperCase() === String(key).toUpperCase();
			// The base still has a member that the variant removed.
			const base = recipeOf(this.recipe!.base!);
			const member =
				effectiveOf(this.recipe!).members.find(isSame) || (base && effectiveOf(base).members.find(isSame));
			return member ? memberName(member) : String(key).slice(0, 8);
		},
		OverrideText(op: any): string {
			if (op.op === 'add') return 'added ' + memberName(op.member);
			if (op.op === 'remove') return 'removed ' + this.MemberText(op.key);
			if (op.op === 'member') return 'changed ' + this.MemberText(op.key);
			if (op.op === 'transform') return 'moved ' + this.MemberText(op.key);
			if (op.op === 'set') return `${this.MemberText(op.key)}.${op.field} = ${JSON.stringify(op.value)}`;
			return op.op;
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

.pe-grow {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}

.pe-list {
	display: flex;
	flex-direction: column;
	max-height: 132px;
	overflow-y: auto;
	background: #1b1e22;
	margin-top: 4px;

	&.pe-members {
		max-height: 264px;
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

.pe-name {
	display: block;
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
	display: block;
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
		pointer-events: none;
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
