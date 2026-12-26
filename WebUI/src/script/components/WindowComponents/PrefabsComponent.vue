<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<!-- Save the selection as a prefab (name prompt). -->
		<template v-if="mode === 'save'">
			<div class="container save-container">
				<div class="alert" v-if="hint">{{ hint }}</div>
				<div class="alert" v-else>
					{{ selectionCount }} selected object{{ selectionCount === 1 ? '' : 's' }}. The first selected object
					is the pivot; the others are stored relative to it, with their variations and per-instance
					overrides.
				</div>
				<input
					placeholder="Prefab name"
					v-model="newName"
					class="input-large"
					ref="nameInput"
					@keyup.enter="Save"
				/>
				<div class="alert warn" v-if="existing(newName)">
					A prefab named <b>{{ newName }}</b> exists (v{{ existing(newName).version }}): saving writes a new
					version.
				</div>
			</div>
			<div class="footer">
				<button @click="mode = 'list'" class="btn btn-lg btn-dark">Cancel</button>
				<button
					@click="Save"
					:disabled="!canSave"
					:class="{ disabled: !canSave }"
					class="btn btn-lg btn-success"
				>
					Save prefab
				</button>
			</div>
		</template>

		<!-- The library. -->
		<template v-else>
			<div class="container">
				<div class="list-wrapper">
					<ul class="prefab-list">
						<li v-if="prefabs.length === 0" class="empty">
							No prefabs yet. Select objects and use Save selection.
						</li>
						<li
							v-else
							v-for="prefab in prefabs"
							:key="prefab.name"
							@click="selectedName = prefab.name"
							:class="{ selected: selectedName === prefab.name }"
						>
							<span class="p-name">{{ prefab.name }}</span>
							<span class="p-meta">v{{ prefab.version }}</span>
							<span class="p-meta">{{ prefab.members }} member{{ prefab.members === 1 ? '' : 's' }}</span>
							<span class="p-meta p-time">{{ FormatTime(prefab.timestamp) }}</span>
						</li>
					</ul>
				</div>
				<div class="alert alert-success info-bar" v-if="hint">{{ hint }}</div>
				<div class="alert info-bar" v-else-if="selectedPrefab">
					<span
						><b>{{ selectedPrefab.name }}</b> v{{ selectedPrefab.version }}</span
					>
					<span>Place puts the pivot where the camera looks (same as clicking a blueprint).</span>
				</div>
				<div class="alert info-bar instance-bar" v-if="selectedPrefab && olderCopies > 0">
					<span>
						{{ olderCopies }} placed {{ olderCopies === 1 ? 'copy has' : 'copies have' }} an older version.
						Updating drops the changes made to {{ olderCopies === 1 ? 'it' : 'them' }}.
					</span>
					<button class="btn btn-sm btn-dark" @click="UpdateCopies">Update all copies</button>
				</div>
				<div class="alert info-bar instance-bar" v-if="selectedInstance">
					<span>
						Selected object belongs to <b>{{ selectedInstance.name }}</b> v{{
							selectedInstance.version
						}}
						(instance {{ String(selectedInstance.instanceId).slice(0, 8) }})
					</span>
					<button
						class="btn btn-sm btn-dark"
						@click="SelectInstance"
						title="Select all members, to move, copy or delete the placed prefab as one"
					>
						Select all
					</button>
					<button
						class="btn btn-sm btn-dark"
						@click="UpdateFromInstance"
						title="Write this placed instance back as a new version"
					>
						Update from instance
					</button>
					<button
						class="btn btn-sm btn-dark"
						@click="RevertInstance"
						title="Rebuild this placed instance from the definition"
					>
						Revert instance
					</button>
				</div>
			</div>
			<div class="footer">
				<button @click="Close" class="btn btn-lg btn-dark">Close</button>
				<button @click="Refresh" class="btn btn-lg btn-dark" title="Ask the server for the list again">
					Refresh
				</button>
				<button
					:disabled="!selectedPrefab"
					:class="{ disabled: !selectedPrefab }"
					@click="Delete"
					class="btn btn-lg btn-danger"
				>
					{{ confirmDelete ? 'Really delete?' : 'Delete' }}
				</button>
				<button
					@click="BeginSave"
					:disabled="selectionCount === 0"
					:class="{ disabled: selectionCount === 0 }"
					class="btn btn-lg btn-dark"
					title="Save the current selection as a new prefab (or a new version of an existing one)"
				>
					Save selection
				</button>
				<button
					:disabled="!selectedPrefab"
					:class="{ disabled: !selectedPrefab }"
					@click="Place"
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
	DeletePrefabMessage,
	ListPrefabsMessage,
	PlacePrefabMessage,
	RevertPrefabMessage,
	SavePrefabMessage,
	UpdatePrefabCopiesMessage,
	UpdatePrefabMessage
} from '@/script/messages/MessagesIndex';
import { IPrefabHeader, signals } from '@/script/modules/Signals';
import { Log } from '@/script/modules/Logger';
import { LOGLEVEL } from '@/script/types/Enums';
import { IPrefabTag } from '@/script/types/GameObjectTransferData';

/**
 * Editor prefab library (ext/Server/PrefabManager.lua through the Save/List/Place/Update/Revert/
 * DeletePrefabMessage wiring). The server answers every change with the whole list (`SetPrefabs`),
 * so the window never keeps state the server does not have; Refresh just asks again.
 */
export default defineComponent({
	name: 'PrefabsComponent',
	components: {
		WindowComponent
	},
	data() {
		return {
			title: 'Prefabs',
			mode: 'list' as 'list' | 'save',
			prefabs: [] as IPrefabHeader[],
			selectedName: '',
			newName: '',
			hint: '',
			confirmDelete: false,
			selectionCount: 0,
			olderCopies: 0,
			selectedInstance: undefined as IPrefabTag | undefined,
			state: {
				visible: false
			}
		};
	},
	computed: {
		selectedPrefab(): IPrefabHeader | null {
			return this.prefabs.find((p: IPrefabHeader) => p.name === this.selectedName) || null;
		},
		canSave(): boolean {
			return this.newName.trim().length > 0 && this.selectionCount > 0;
		}
	},
	watch: {
		selectedName() {
			this.countOlderCopies();
		}
	},
	mounted() {
		signals.setPrefabs.connect(this.onSetPrefabs.bind(this));
		signals.selectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.deselectedGameObject.connect(this.onSelectionChanged.bind(this));
		signals.selectionGroupChanged.connect(this.onSelectionChanged.bind(this));

		signals.menuRegistered.emit(['Prefabs', 'Prefab library'], () => {
			this.Open('list');
		});
		signals.menuRegistered.emit(['Prefabs', 'Save selection as prefab...'], () => {
			this.Open('save');
		});
	},
	methods: {
		Open(mode: 'list' | 'save') {
			this.onSelectionChanged();
			this.hint = '';
			this.confirmDelete = false;
			this.mode = mode;
			this.title = mode === 'save' ? 'Save selection as prefab' : 'Prefabs';
			this.state.visible = true;
			this.Refresh();
			if (mode === 'save') {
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
			this.confirmDelete = false;
		},
		Refresh() {
			window.vext.SendMessage(new ListPrefabsMessage());
		},
		onSetPrefabs(prefabs: IPrefabHeader[]) {
			this.prefabs = (prefabs || []).slice().sort((a, b) => String(a.name).localeCompare(String(b.name)));
			if (this.selectedName && !this.prefabs.find((p) => p.name === this.selectedName)) {
				this.selectedName = '';
			}
			if (!this.selectedName && this.prefabs.length > 0) {
				this.selectedName = this.prefabs[0].name;
			}
			this.confirmDelete = false;
			if (this.hint) {
				// The list arriving IS the acknowledgement of whatever we just asked for.
				this.hint = '';
			}
			this.countOlderCopies();
			// A Save tags the selected source objects (SetPrefabTags arrives just before this list),
			// so the selection may have just become an instance: re-read it.
			this.onSelectionChanged();
		},
		onSelectionChanged() {
			const group = window.editor.selectionGroup;
			const selected = group ? group.selectedGameObjects : [];
			this.selectionCount = selected.length;
			// One selected prefab member is enough to offer Update/Revert on its placed instance.
			const tagged = selected.find((go) => go.prefab !== undefined);
			this.selectedInstance = tagged ? tagged.prefab : undefined;
		},
		// Not a computed: the objects are not reactive. The list arrives after every change of a prefab.
		countOlderCopies() {
			const prefab = this.selectedPrefab;
			const older = new Set<string>();
			for (const { prefab: tag } of prefab ? window.editor.gameObjects.values() : []) {
				if (tag && prefab && tag.name === prefab.name && tag.version !== prefab.version) {
					older.add(String(tag.instanceId));
				}
			}
			this.olderCopies = older.size;
		},
		selectedGuids(): string[] {
			const group = window.editor.selectionGroup;
			return group ? group.selectedGameObjects.map((go) => go.guid.toString()) : [];
		},
		existing(name: string): IPrefabHeader | undefined {
			return this.prefabs.find((p) => p.name === name.trim());
		},
		BeginSave() {
			this.onSelectionChanged();
			if (this.selectionCount === 0) {
				return;
			}
			this.newName = this.selectedInstance ? this.selectedInstance.name : '';
			this.Open('save');
		},
		Save() {
			if (!this.canSave) {
				return;
			}
			const name = this.newName.trim();
			const guids = this.selectedGuids();
			window.vext.SendMessage(new SavePrefabMessage(name, guids));
			Log(LOGLEVEL.INFO, 'Saving prefab ' + name + ' (' + guids.length + ' objects)');
			this.selectedName = name;
			this.mode = 'list';
			this.title = 'Prefabs';
			this.hint = 'Saving ' + name + '...';
		},
		Place() {
			if (!this.selectedPrefab) {
				return;
			}
			// Where a clicked blueprint spawns too: the point the camera looks at. The cursor is on this
			// window, so it says nothing about where the prefab should go.
			const transform = window.editor.editorCore.getRaycastTransform();
			window.vext.SendMessage(new PlacePrefabMessage(this.selectedPrefab.name, transform.toTable()));
			Log(LOGLEVEL.INFO, 'Placing prefab ' + this.selectedPrefab.name);
			this.Close();
		},
		Delete() {
			if (!this.selectedPrefab) {
				return;
			}
			if (!this.confirmDelete) {
				this.confirmDelete = true;
				return;
			}
			window.vext.SendMessage(new DeletePrefabMessage(this.selectedPrefab.name));
			this.hint = 'Deleting ' + this.selectedPrefab.name + '...';
			this.confirmDelete = false;
		},
		SelectInstance() {
			if (this.selectedInstance) {
				window.editor.SelectPrefabInstance(this.selectedInstance.instanceId);
				this.Close();
			}
		},
		UpdateCopies() {
			if (!this.selectedPrefab) {
				return;
			}
			window.vext.SendMessage(new UpdatePrefabCopiesMessage(this.selectedPrefab.name));
			Log(LOGLEVEL.INFO, 'Updating the copies of prefab ' + this.selectedPrefab.name);
			this.Close();
		},
		UpdateFromInstance() {
			if (!this.selectedInstance) {
				return;
			}
			window.vext.SendMessage(new UpdatePrefabMessage(String(this.selectedInstance.instanceId)));
			this.hint = 'Updating ' + this.selectedInstance.name + ' from the selected instance...';
		},
		RevertInstance() {
			if (!this.selectedInstance) {
				return;
			}
			window.vext.SendMessage(new RevertPrefabMessage(String(this.selectedInstance.instanceId)));
			Log(LOGLEVEL.INFO, 'Reverting prefab instance ' + this.selectedInstance.instanceId);
			this.Close();
		},
		FormatTime(unixTimestamp: number) {
			if (!unixTimestamp) {
				return '';
			}
			// The ext stores seconds (os.time); the WebUI's project headers use milliseconds.
			const ms = unixTimestamp < 1e12 ? unixTimestamp * 1000 : unixTimestamp;
			const date = new Date(ms);
			const minutes = '0' + date.getMinutes();
			return date.toDateString() + ' ' + date.getHours() + ':' + minutes.substr(-2);
		}
	}
});
</script>
<style lang="scss" scoped>
.container {
	display: flex;
	flex-direction: column;
	flex: 1 1 auto;
	min-height: 0;

	&.save-container {
		gap: 7px;

		.alert {
			margin-bottom: 0;
		}

		.alert.warn {
			color: #e0b64e;
		}
	}

	.list-wrapper {
		flex: 0 0 auto;
		height: 260px;
		overflow-y: auto;
		background: #161924;
		padding: 7px;
		border-radius: 6px;
	}

	.prefab-list {
		li {
			display: flex;
			font-family: sans-serif;
			flex-direction: row;
			align-items: center;
			gap: 10px;
			height: 25px;
			color: #dfe4ea;
			background-color: transparent;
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

			.p-name {
				flex: 1 1 auto;
				min-width: 0;
				overflow: hidden;
				text-overflow: ellipsis;
				white-space: nowrap;
			}

			.p-meta {
				flex: 0 0 auto;
				color: #8da1b6;
				font-size: 12px;
			}

			.p-time {
				min-width: 150px;
				text-align: right;
			}
		}
	}

	.info-bar {
		margin-top: 7px;
		display: flex;
		flex-direction: row;
		align-items: center;
		gap: 12px;
		flex-wrap: wrap;
	}

	.instance-bar {
		.btn-sm {
			height: 26px;
			padding: 0 10px;
			border-radius: 6px;
			cursor: pointer;
		}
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
		padding: 0 16px;
		display: flex;
		align-items: center;
		justify-content: center;
		border-radius: 6px;
		cursor: pointer;
		white-space: nowrap;
	}
}
</style>
