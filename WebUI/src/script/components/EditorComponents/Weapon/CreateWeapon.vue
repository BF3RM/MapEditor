<template>
	<WindowComponent
		class="compact"
		title="New weapon"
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
				<div v-else-if="!rows" class="muted">Loading weapons...</div>
				<div
					v-for="item in shown"
					:key="item.row.partition + item.row.instance"
					class="source"
					:class="{ on: isSource(item.row) }"
					@click="source = item.row"
				>
					<div class="source-head">
						<strong>{{ item.title }}</strong>
						<span class="muted">{{ item.note }}</span>
					</div>
				</div>
				<div v-if="rows && filter && !shown.length" class="muted">No weapon matches.</div>
				<div v-if="filter && found.length > shown.length" class="muted">
					Showing {{ shown.length }} of {{ found.length }}.
				</div>
				<div v-if="!filter && missing.length" class="muted missing">
					To start from {{ missing.join(' or ') }}, load a level that has
					{{ missing.length > 1 ? 'them' : 'it' }}.
				</div>
			</div>
			<div v-if="gameplay.errors[newWeapon]" class="note">{{ gameplay.errors[newWeapon] }}</div>
			<div class="line footer">
				<div class="muted grow">
					{{ source ? 'Starts with everything of ' + source.name + ', which stays as it is.' : '' }}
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
import { clearError, createWeapon, gameplay, loadCatalog, newWeapon, showGameplay } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { signals } from '@/script/modules/Signals';
import { errorText, matcher } from '@/script/modules/Utils';
import { enumLabel } from '@/script/modules/WeaponData';

const templates = [
	{ label: 'Assault rifle', weapon: 'AK-74M', path: 'ak74m/ak74' },
	{ label: 'Shotgun', weapon: '870', path: 'remington870/remington870mcs' },
	{ label: 'Launcher', weapon: 'RPG-7', path: 'rpg7/rpg7' },
	{ label: 'Grenade', weapon: 'M67', path: 'm67/m67' }
];

const listLimit = 100;

interface Source {
	row: GameplayRow;
	title: string;
	note: string;
}

// Makes a new weapon from one of the loaded level.
@Component({ components: { WindowComponent, Search } })
export default class CreateWeapon extends Vue {
	gameplay = gameplay;
	newWeapon = newWeapon;
	visible = false;
	name = '';
	filter = '';
	// Frozen, so Vue does not observe the rows. Only the weapons a soldier can hold.
	rows: readonly GameplayRow[] | null = null;
	source: GameplayRow | null = null;
	error = '';
	creating = false;
	private disconnect: { disconnect(): void } | null = null;

	get templates(): Source[] {
		return templates.flatMap(({ label, path }) => {
			const row = this.templateRow(path);
			return row ? [{ row, title: label, note: row.name }] : [];
		});
	}

	get missing() {
		if (!this.rows) return [];
		return templates.filter((template) => !this.templateRow(template.path)).map((template) => template.weapon);
	}

	get found(): Source[] {
		const matches = matcher(this.filter);
		return (this.rows || [])
			.map((row) => ({
				row,
				title: row.name,
				note: [row.category, row.fireMode && enumLabel(row.fireMode)].filter(Boolean).join(', ')
			}))
			.filter((item) => matches(item.title + ' ' + item.note + ' ' + item.row.path));
	}

	get shown(): Source[] {
		if (this.filter.trim()) return this.found.slice(0, listLimit);
		// A weapon that is duplicated is not always one of the templates.
		const { source, templates } = this;
		if (!source || templates.some((item) => this.isSource(item.row))) return templates;
		return [{ row: source, title: source.name, note: source.category || '' }, ...templates];
	}

	get ready() {
		return !!this.name.trim() && !!this.source && !this.creating;
	}

	mounted() {
		this.disconnect = signals.newWeapon.connect(this.open);
	}

	beforeDestroy() {
		this.disconnect?.disconnect();
	}

	templateRow(path: string) {
		return this.rows?.find((row) => row.origin !== 'project' && row.path.toLowerCase().endsWith('/' + path));
	}

	// The row of a duplicated weapon is not the one in the list.
	isSource(row: GameplayRow) {
		return row.partition === this.source?.partition && row.instance === this.source?.instance;
	}

	async open(source?: GameplayRow) {
		this.visible = true;
		this.name = '';
		this.filter = '';
		this.rows = null;
		this.source = source || null;
		this.error = '';
		clearError(newWeapon);
		// Gameface ignores focus on an input until a frame has shown its window.
		requestAnimationFrame(() => requestAnimationFrame(() => (this.$refs.name as HTMLInputElement)?.focus()));
		try {
			const { rows } = await loadCatalog('weapon');
			this.rows = Object.freeze(rows.filter((row) => row.unlock));
		} catch (error) {
			this.error = 'Could not list the weapons: ' + errorText(error);
			return;
		}
		if (!this.source && this.templates.length) this.source = this.templates[0].row;
	}

	close() {
		this.visible = false;
	}

	@Watch('filter')
	filterChanged() {
		if (this.filter.trim() && this.found.length && !this.found.some((item) => this.isSource(item.row)))
			this.source = this.found[0].row;
	}

	async create() {
		if (!this.ready) return;
		this.creating = true;
		try {
			const target = await createWeapon(this.source!, this.name.trim());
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
@import './controls';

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
