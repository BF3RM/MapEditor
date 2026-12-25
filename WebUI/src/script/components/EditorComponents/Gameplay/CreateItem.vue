<template>
	<WindowComponent
		class="compact"
		:title="'New ' + noun"
		:visible="visible"
		:isDestructible="true"
		@update:visible="close"
	>
		<div class="dialog" @keydown.esc.stop="close">
			<div class="line">
				<div class="label">Name</div>
				<input ref="name" v-model="name" class="text-input grow" @keydown.enter="create" />
			</div>
			<div class="line">
				<div class="label">Start from</div>
				<Search v-model="filter" class="grow" />
			</div>
			<div class="sources">
				<div v-if="error" class="note">{{ error }}</div>
				<div v-else-if="!rows" class="muted">Loading {{ noun }}s...</div>
				<div
					v-for="item in shown"
					:key="rowKey(item.row)"
					class="source"
					:class="{ on: isSource(item.row) }"
					@click="source = item.row"
				>
					<div class="source-head">
						<strong>{{ item.title }}</strong>
						<span class="muted">{{ item.note }}</span>
					</div>
				</div>
				<div v-if="rows && filter && !shown.length" class="muted">No {{ noun }} matches.</div>
				<div v-if="filter && found.length > shown.length" class="muted">
					Showing {{ shown.length }} of {{ found.length }}.
				</div>
				<div v-if="!filter && missing.length" class="muted missing">
					To start from {{ missing.join(' or ') }}, load a level that has
					{{ missing.length > 1 ? 'them' : 'it' }}.
				</div>
			</div>
			<div v-if="gameplay.errors[newItem]" class="note">{{ gameplay.errors[newItem] }}</div>
			<div class="line footer">
				<div class="muted grow">
					{{ hint }}
				</div>
				<div class="button" @click="close">Cancel</div>
				<div class="button primary" :class="{ off: !ready }" @click="create">Create</div>
			</div>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import WindowComponent from '@/script/components/WindowComponents/WindowComponent.vue';
import Search from '@/script/components/widgets/Search.vue';
import { clearError, gameplay, loadCatalog, newItem, rowKey, showGameplay } from '@/script/modules/Gameplay';
import { close as closeAssetSession, connect as connectAssetSession } from '@/script/modules/AssetSession';
import { creations } from '@/script/modules/Creations';
import type { CreatedKind } from '@/script/modules/Creations';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import { afterLayout, errorText, matcher } from '@/script/modules/Utils';

const listLimit = 100;
const searchDelay = 300;

interface Source {
	row: GameplayRow;
	title: string;
	note: string;
}

// Makes a new item from one of the loaded level or of the whole game.
@Component({ components: { WindowComponent, Search } })
export default class CreateItem extends Vue {
	gameplay = gameplay;
	newItem = newItem;
	rowKey = rowKey;
	visible = false;
	kind: CreatedKind = 'weapon';
	name = '';
	filter = '';
	// Frozen, so Vue does not observe the rows.
	rows: readonly GameplayRow[] | null = null;
	// What the level does not have, found in the whole game.
	others: readonly GameplayRow[] = [];
	source: GameplayRow | null = null;
	error = '';
	creating = false;
	private searchTimer = 0;
	private disconnect: { disconnect(): void } | null = null;

	get creation() {
		return creations[this.kind];
	}

	get noun() {
		return this.creation.noun;
	}

	get hint() {
		if (!this.source) return '';
		if (this.creating && this.source.installed) return 'Getting it from the game...';
		return 'Starts with everything of ' + this.source.name + ', which stays as it is.';
	}

	get all() {
		return (this.rows || []).concat(this.others);
	}

	get templates(): Source[] {
		return this.creation.templates.flatMap(({ label, path }) => {
			const row = this.templateRow(path);
			return row ? [{ row, title: label, note: row.name }] : [];
		});
	}

	get missing() {
		if (!this.rows) return [];
		return this.creation.templates.filter(({ path }) => !this.templateRow(path)).map(({ name }) => name);
	}

	get found(): Source[] {
		const matches = matcher(this.filter);
		return this.all
			.map((row) => ({
				row,
				title: row.name,
				note: this.creation.note(row)
			}))
			.filter((item) => matches([item.title, item.note, item.row.assetName, item.row.path].join(' ')));
	}

	get shown(): Source[] {
		if (this.filter.trim()) return this.found.slice(0, listLimit);
		// An item that is duplicated is not always one of the templates.
		const { source, templates } = this;
		if (!source || templates.some((item) => this.isSource(item.row))) return templates;
		return [{ row: source, title: source.name, note: this.creation.note(source) }, ...templates];
	}

	get ready() {
		return !!this.name.trim() && !!this.source && !this.creating;
	}

	mounted() {
		this.disconnect = signals.createItem.connect(this.open);
	}

	beforeDestroy() {
		this.disconnect?.disconnect();
	}

	templateRow(path: string) {
		return this.all.find(
			(row) => row.origin !== 'project' && !row.variant && row.path.toLowerCase().endsWith('/' + path)
		);
	}

	// The row of a duplicated item is not the one in the list.
	isSource(row: GameplayRow) {
		return !!this.source && rowKey(row) === rowKey(this.source);
	}

	async open(kind: CreatedKind, source?: GameplayRow) {
		this.kind = kind;
		this.visible = true;
		this.name = '';
		this.filter = '';
		this.rows = null;
		this.others = [];
		this.source = source || null;
		this.error = '';
		clearError(newItem);
		// Gameface ignores focus on an input until a frame has shown its window.
		afterLayout(() => (this.$refs.name as HTMLInputElement)?.focus());
		try {
			const { rows } = await loadCatalog(kind);
			if (kind !== this.kind) return;
			this.rows = Object.freeze(rows.filter(this.creation.canStartFrom));
		} catch (error) {
			if (kind === this.kind) this.error = `Could not list the ${this.noun}s: ` + errorText(error);
			return;
		}
		if (!this.source && this.templates.length) this.source = this.templates[0].row;
		for (const { path } of this.creation.templates.filter((item) => !this.templateRow(item.path)))
			this.search(path);
	}

	close() {
		window.clearTimeout(this.searchTimer);
		this.visible = false;
	}

	@Watch('visible')
	visibleChanged() {
		if (this.visible) connectAssetSession();
		else closeAssetSession();
	}

	// Adds what the whole game has. Without its files the list has only what the level has.
	async search(text: string) {
		const { kind, creation } = this;
		if (!creation.search) return;
		const rows = await creation.search(text).catch(() => []);
		if (kind !== this.kind || !this.rows) return;
		const known = new Set(this.all.map((row) => row.partition.toLowerCase()));
		this.others = Object.freeze(this.others.concat(rows.filter((row) => !known.has(row.partition.toLowerCase()))));
	}

	@Watch('filter')
	filterChanged() {
		window.clearTimeout(this.searchTimer);
		const text = this.filter.trim();
		if (text) this.searchTimer = window.setTimeout(() => this.search(text), searchDelay);
	}

	@Watch('found')
	foundChanged() {
		if (this.filter.trim() && this.found.length && !this.found.some((item) => this.isSource(item.row)))
			this.source = this.found[0].row;
	}

	async create() {
		if (!this.ready) return;
		this.creating = true;
		try {
			const target = await this.creation.create(this.source!, this.name.trim());
			this.close();
			showGameplay(target);
		} catch {
			// The window shows the reason.
		} finally {
			this.creating = false;
		}
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.dialog {
	color: #d4d8dd;
	font-size: 13px;
}
.line {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
}
.label {
	flex: 0 0 92px;
	color: #abb3bd;
}
.sources {
	height: 250px;
	margin: 0 0 12px 92px;
	overflow-y: auto;
}
.source {
	margin-bottom: 4px;
	padding: 8px 10px;
	background-color: #22262a;
	border: 1px solid #15181b;
	border-radius: 3px;
	line-height: 18px;
	cursor: pointer;
}
.source:hover,
.source.on {
	border-color: #65b5ed;
}
.source.on {
	background-color: #2f4b63;
}
.source-head {
	display: flex;
	justify-content: space-between;
}
.missing {
	margin-top: 8px;
}
.footer {
	margin: 0;
}
.footer .button {
	margin-left: 8px;
}
</style>
