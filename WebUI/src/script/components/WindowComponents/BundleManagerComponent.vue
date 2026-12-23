<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<div class="container">
			<div class="alert alert-danger" v-if="error">{{ error }}</div>
			<div class="alert alert-success" v-else-if="message">{{ message }}</div>

			<div class="row info">
				<span>Level <b>{{ shortName(status.level) || '?' }}</b> {{ status.gameMode || '' }}</span>
				<span v-if="status.project">Project <b>{{ status.project.name }}</b></span>
				<span v-else class="muted">No project loaded</span>
			</div>
			<div class="alert">
				Content packs and extra bundles load <b>with the level</b>, on the server and every client, and
				are saved with the project. <span v-if="status.project">Apply saves your edits and bundle choices as a new revision, then reloads the level.</span><span v-else>Save a project first to keep your edits when the level reloads.</span>
			</div>

			<div class="section-title">Content packs</div>
			<ul class="list">
				<li v-if="availablePacks.length === 0" class="empty">This MapEditor carries no content packs.</li>
				<li v-for="pack in availablePacks" :key="pack">
					<label class="check">
						<input type="checkbox" :checked="pending.packs.indexOf(pack) !== -1" @change="TogglePack(pack)" />
						{{ pack }}
						<span class="muted" v-if="loadedPack(pack)">loaded</span>
					</label>
				</li>
			</ul>

			<div class="muted" v-if="pending.packBundles && pending.packBundles.length">
				Loading {{ pending.packBundles.length }} project bundles from the selected packs.
				<button class="btn btn-sm btn-dark" @click="pending.packBundles = []">Load full packs</button>
			</div>

			<div class="section-title">Extra bundles ({{ pendingBundleCount }})</div>
			<ul class="list">
				<li v-if="pending.mounts.length === 0" class="empty">None. Add bundles from the catalog below.</li>
				<template v-for="mount in pending.mounts">
					<li v-for="bundle in mount.bundles" :key="bundle" class="b-row">
						<span class="b-name" :title="bundle">{{ bundle }}</span>
						<span class="muted" v-if="loadedBundle(bundle)">loaded</span>
						<span class="warn" v-if="isLevelMain(bundle)" :title="mainWarning">main bundle</span>
						<button class="btn btn-sm btn-dark" @click="RemoveBundle(mount.superBundle, bundle)">Remove</button>
					</li>
				</template>
			</ul>

			<div class="section-title">Catalog</div>
			<div class="row">
				<input placeholder="search bundles (e.g. xp1_002, conquest, ab01)" v-model="search" />
				<button class="btn btn-sm btn-dark" @click="RequestCatalog">Reload</button>
			</div>
			<ul class="list catalog">
				<li v-if="superBundles.length === 0" class="empty">Loading the catalog...</li>
				<template v-if="search.length >= 2">
					<li v-if="searchResults.length === 0" class="empty">Nothing matches.</li>
					<li v-for="hit in searchResults" :key="hit.bundle" class="b-row">
						<span class="b-name" :title="hit.bundle">{{ hit.bundle }}</span>
						<span class="warn" v-if="isLevelMain(hit.bundle)" :title="mainWarning">main bundle</span>
						<button class="btn btn-sm btn-dark" :disabled="isPending(hit.bundle)" @click="AddBundle(hit.superBundle, hit.bundle)">
							{{ isPending(hit.bundle) ? 'Added' : 'Add' }}
						</button>
					</li>
					<li v-if="searchTruncated" class="empty">More matches: narrow the search.</li>
				</template>
				<template v-else>
					<li v-for="sb in superBundles" :key="sb">
						<div class="sb-head" @click="ToggleSuperBundle(sb)">
							{{ expanded === sb ? '▾' : '▸' }} {{ sb }}
							<span class="muted">{{ (catalog[sb] || []).length }}</span>
						</div>
						<ul class="sub" v-if="expanded === sb">
							<li v-for="bundle in catalog[sb]" :key="bundle" class="b-row">
								<span class="b-name" :title="bundle">{{ bundle }}</span>
								<span class="warn" v-if="isLevelMain(bundle)" :title="mainWarning">main bundle</span>
								<button class="btn btn-sm btn-dark" :disabled="isPending(bundle)" @click="AddBundle(sb, bundle)">
									{{ isPending(bundle) ? 'Added' : 'Add' }}
								</button>
							</li>
						</ul>
					</li>
				</template>
			</ul>

			<div class="section-title">Players</div>
			<ul class="list">
				<li v-if="clients.length === 0" class="empty">No player has reported this level's content yet.</li>
				<li v-for="c in clients" :key="c.name">
					{{ c.name }}:
					<span v-if="c.matches">loaded the same content as the server</span>
					<span v-else class="warn">loaded different content; rejoining fixes it</span>
				</li>
			</ul>
		</div>
		<div class="footer">
			<button @click="Close" class="btn btn-lg btn-dark">Close</button>
			<button @click="Revert" class="btn btn-lg btn-dark" :disabled="!dirty">Revert</button>
			<button @click="Apply" class="btn btn-lg btn-dark" :disabled="!dirty || applying">Apply and reload level</button>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import WindowComponent from './WindowComponent.vue';
import {
	ApplyBundlesMessage,
	IBundleCatalog,
	IBundleManifest,
	IBundleStatus,
	RequestBundleCatalogMessage,
	RequestBundleStatusMessage
} from '@/script/messages/MessagesIndex';
import { signals } from '@/script/modules/Signals';

const MAX_RESULTS = 80;

/** Lua sends an empty table as {} as often as []: every list goes through this. */
function list<T>(value: any): T[] {
	return Array.isArray(value) ? value : [];
}

function cleanManifest(m: any): IBundleManifest {
	return {
		packBundles: list<string>(m && m.packBundles).slice(),
		packs: list<string>(m && m.packs).slice(),
		mounts: list<any>(m && m.mounts).map((mount) => ({
			superBundle: String(mount.superBundle || ''),
			bundles: list<string>(mount.bundles).slice()
		}))
	};
}

function encode(m: IBundleManifest): string {
	return (
		'packs=' + m.packs.join(',') + ';mounts=' + m.mounts.map((x) => x.superBundle + ':' + x.bundles.join(',')).join('|') +
		(m.packBundles && m.packBundles.length ? ';providers=' + m.packBundles.join(',') : '')
	);
}

export default defineComponent({
	name: 'BundleManagerComponent',
	components: {
		WindowComponent
	},
	data() {
		return {
			title: 'Bundle Manager',
			state: { visible: false },
			catalog: {} as IBundleCatalog,
			status: { manifest: { packs: [], mounts: [] }, availablePacks: [], clients: [] } as IBundleStatus,
			pending: { packs: [], mounts: [] } as IBundleManifest,
			search: '',
			expanded: '',
			message: '',
			error: '',
			applying: false,
			mainWarning:
				"A level's main bundle carries that whole level. If it shares a destructible building with this " +
				'level, the server dies loading it. Prefer its sub-level bundles.'
		};
	},
	computed: {
		availablePacks(): string[] {
			return list<string>(this.status.availablePacks);
		},
		clients(): { name: string; matches: boolean }[] {
			return list<any>(this.status.clients);
		},
		superBundles(): string[] {
			return Object.keys(this.catalog).sort();
		},
		dirty(): boolean {
			return encode(this.pending) !== encode(cleanManifest(this.status.manifest));
		},
		pendingBundleCount(): number {
			return this.pending.mounts.reduce((n, m) => n + m.bundles.length, 0);
		},
		allSearchResults(): { superBundle: string; bundle: string }[] {
			const q = this.search.trim().toLowerCase();
			const out: { superBundle: string; bundle: string }[] = [];
			if (q.length < 2) return out;
			for (const sb of this.superBundles) {
				for (const bundle of list<string>(this.catalog[sb])) {
					if (bundle.indexOf(q) !== -1) out.push({ superBundle: sb, bundle });
					if (out.length > MAX_RESULTS) return out;
				}
			}
			return out;
		},
		searchResults(): { superBundle: string; bundle: string }[] {
			return this.allSearchResults.slice(0, MAX_RESULTS);
		},
		searchTruncated(): boolean {
			return this.allSearchResults.length > MAX_RESULTS;
		}
	},
	methods: {
		shortName(name?: string) {
			return name ? name.replace(/.*\//, '') : '';
		},
		isLevelMain(bundle: string) {
			// levels/xp1_002/xp1_002: the bundle named like its level folder.
			const parts = bundle.split('/');
			return parts.length === 3 && parts[0] === 'levels' && parts[1] === parts[2];
		},
		isPending(bundle: string) {
			return this.pending.mounts.some((m) => m.bundles.indexOf(bundle) !== -1);
		},
		loadedBundle(bundle: string) {
			const applied = cleanManifest(this.status.applied);
			return applied.mounts.some((m) => m.bundles.indexOf(bundle) !== -1);
		},
		loadedPack(pack: string) {
			return cleanManifest(this.status.applied).packs.indexOf(pack) !== -1;
		},
		TogglePack(pack: string) {
			this.pending.packBundles = [];
			const i = this.pending.packs.indexOf(pack);
			if (i === -1) this.pending.packs.push(pack);
			else this.pending.packs.splice(i, 1);
		},
		AddBundle(superBundle: string, bundle: string) {
			let mount = this.pending.mounts.find((m) => m.superBundle === superBundle);
			if (!mount) {
				mount = { superBundle, bundles: [] };
				this.pending.mounts.push(mount);
			}
			// A sub-level bundle is a delta on its level's main bundle (levels/x/x): that loads first.
			if (bundle !== superBundle && mount.bundles.indexOf(superBundle) === -1 && this.catalogHas(superBundle, superBundle)) {
				mount.bundles.unshift(superBundle);
				this.message = superBundle + ' added too: ' + bundle + ' needs it.';
			}
			if (mount.bundles.indexOf(bundle) === -1) mount.bundles.push(bundle);
		},
		catalogHas(superBundle: string, bundle: string) {
			return list<string>(this.catalog[superBundle]).indexOf(bundle) !== -1;
		},
		RemoveBundle(superBundle: string, bundle: string) {
			const mount = this.pending.mounts.find((m) => m.superBundle === superBundle);
			if (!mount) return;
			mount.bundles = mount.bundles.filter((b) => b !== bundle);
			if (mount.bundles.length === 0) {
				this.pending.mounts = this.pending.mounts.filter((m) => m !== mount);
			}
		},
		ToggleSuperBundle(sb: string) {
			this.expanded = this.expanded === sb ? '' : sb;
		},
		Revert() {
			this.pending = cleanManifest(this.status.manifest);
		},
		Apply() {
			this.applying = true;
			this.error = '';
			this.message = 'Applying...';
			window.vext.SendMessage(new ApplyBundlesMessage(cleanManifest(this.pending)));
		},
		RequestCatalog() {
			window.vext.SendMessage(new RequestBundleCatalogMessage());
		},
		onCatalog(catalog: any) {
			this.catalog = catalog && typeof catalog === 'object' && !Array.isArray(catalog) ? catalog : {};
		},
		onStatus(status: any) {
			const wasDirty = this.dirty;
			this.status = status || {};
			this.error = status && status.error ? status.error : '';
			this.message = status && status.message ? status.message : this.applying ? this.message : '';
			if (status && (status.error || status.message)) this.applying = false;
			// Keep what the user is editing; follow the server otherwise.
			if (!wasDirty || status.message) this.pending = cleanManifest(this.status.manifest);
		},
		Open() {
			this.state.visible = true;
			this.error = '';
			this.message = '';
			if (this.superBundles.length === 0) this.RequestCatalog();
			window.vext.SendMessage(new RequestBundleStatusMessage());
		},
		Close() {
			this.state.visible = false;
		}
	},
	mounted() {
		signals.bundleCatalog.connect(this.onCatalog.bind(this));
		signals.bundleStatus.connect(this.onStatus.bind(this));
		signals.menuRegistered.emit(['File', 'Bundle Manager'], () => this.Open());
	}
});
</script>

<style lang="scss" scoped>
.container {
	display: flex;
	flex-direction: column;
	gap: 6px;
	min-width: 620px;
	max-height: 75vh;
	overflow-y: auto;
	padding: 8px;
}
.row {
	display: flex;
	gap: 6px;
	align-items: center;
	input {
		flex: 1;
		min-width: 0;
	}
	&.info {
		gap: 18px;
	}
}
.section-title {
	font-weight: bold;
	margin-top: 6px;
}
.muted {
	opacity: 0.6;
}
.warn {
	color: #e0a040;
}
.list {
	list-style: none;
	margin: 0;
	padding: 0;
	border: 1px solid #333;
	max-height: 160px;
	overflow-y: auto;
	&.catalog {
		max-height: 240px;
	}
	li {
		padding: 3px 6px;
		&.empty {
			opacity: 0.6;
		}
	}
	.sub {
		list-style: none;
		margin: 0;
		padding: 0 0 0 14px;
	}
}
.check {
	display: flex;
	gap: 6px;
	align-items: center;
}
.sb-head {
	cursor: pointer;
	display: flex;
	gap: 8px;
}
.b-row {
	display: flex;
	gap: 8px;
	align-items: center;
	.b-name {
		flex: 1;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
}
.footer {
	display: flex;
	gap: 6px;
	justify-content: flex-end;
	padding: 8px;
}
</style>
