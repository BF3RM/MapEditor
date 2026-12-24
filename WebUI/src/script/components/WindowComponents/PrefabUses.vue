<template>
	<div class="prefab-uses">
		<div class="row">
			<span class="name">{{ usesText }}</span>
			<button class="btn btn-sm" :disabled="uses === 0" @click="SelectUses">Select uses</button>
		</div>
		<div class="row" v-if="holders.length > 0">
			<span class="name">Part of {{ holders.join(', ') }}</span>
		</div>
		<div class="row header">Versions</div>
		<div class="row" v-for="version in versions" :key="version.version">
			<span class="number">v{{ version.version }}</span>
			<span class="name" :title="version.change">{{ version.change || 'Change' }}</span>
			<span class="date">{{ version.author }} {{ DateOf(version.timestamp) }}</span>
			<span class="date" v-if="version.version === recipe.version">Now</span>
			<button v-else class="btn btn-sm" title="Go back to this version" @click="GoBack(version.version)">
				Go back
			</button>
		</div>
	</div>
</template>
<script lang="ts">
import { defineComponent, PropType } from '@vue/composition-api';
import { ListAssetVersionsMessage } from '@/script/messages/MessagesIndex';
import { effectiveOf, goBackToVersion, instancesOf, store } from '@/script/modules/BlueprintAssets';
import { IAssetRecipe, IAssetVersion, signals } from '@/script/modules/Signals';
import { plural } from '@/script/modules/Utils';

/** Where a prefab is used, and its older versions. */
export default defineComponent({
	name: 'PrefabUses',
	props: {
		recipe: { type: Object as PropType<IAssetRecipe>, required: true }
	},
	data() {
		return {
			uses: 0,
			timer: 0,
			connections: [] as { disconnect: () => void }[]
		};
	},
	computed: {
		versions(): IAssetVersion[] {
			return store.versions[this.recipe.name] || [];
		},
		holders(): string[] {
			return Object.values(store.recipes)
				.filter(
					(holder) =>
						holder.base === this.recipe.name ||
						effectiveOf(holder).members.some((member) => member.blueprint?.asset === this.recipe.name)
				)
				.map((holder) => holder.name + (holder.base === this.recipe.name ? ' (variant)' : ''))
				.sort();
		},
		usesText(): string {
			return plural(this.uses, 'use') + ' in this level';
		}
	},
	watch: {
		recipe: {
			immediate: true,
			handler() {
				this.CountUses();
				window.vext.SendMessage(new ListAssetVersionsMessage(this.recipe.name));
			}
		}
	},
	mounted() {
		this.connections = [
			signals.spawnedGameObject.connect(() => this.CountSoon()),
			signals.deletedGameObject.connect(() => this.CountSoon())
		];
	},
	beforeDestroy() {
		window.clearTimeout(this.timer);
		this.connections.forEach((connection) => connection.disconnect());
	},
	methods: {
		/** Counts once for a load that spawns many objects. */
		CountSoon() {
			window.clearTimeout(this.timer);
			this.timer = window.setTimeout(this.CountUses, 100);
		},
		CountUses() {
			this.uses = instancesOf(this.recipe.name).length;
		},
		SelectUses() {
			window.editor.DeselectAll();
			window.editor.SelectMultiple(instancesOf(this.recipe.name).map((gameObject) => gameObject.guid));
		},
		DateOf(timestamp: number): string {
			const date = new Date(Number(timestamp));
			const two = (value: number) => String(value).padStart(2, '0');
			const day = [date.getFullYear(), two(date.getMonth() + 1), two(date.getDate())].join('-');

			return `${day} ${two(date.getHours())}:${two(date.getMinutes())}`;
		},
		GoBack(version: number) {
			goBackToVersion(this.recipe, version);
		}
	}
});
</script>
<style lang="scss" scoped>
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
}

.number {
	flex: 0 0 34px;
	color: #8da1b6;
}

.name {
	display: block;
	flex: 1 1 auto;
	line-height: 16px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

.date {
	flex: 0 0 auto;
	color: #8da1b6;
	font-size: 12px;
}

.btn-sm {
	height: 24px;
	padding: 0 8px;
	border-radius: 6px;
	cursor: pointer;
}
</style>
