<template>
	<div class="prefab-uses">
		<div class="row">
			<span class="name">{{ usesText }}</span>
			<span class="action" :class="{ disabled: uses === 0 }" @click="SelectUses">Select uses</span>
		</div>
		<div class="row" v-if="holders.length > 0">
			<span class="name" :title="holders.join(', ')">Part of {{ holders.join(', ') }}</span>
		</div>
		<div class="versions">
			<div class="row" v-for="version in versions" :key="version.version" :title="TitleOf(version)">
				<span class="number">v{{ version.version }}</span>
				<span class="name">{{ version.change || 'Change' }}</span>
				<span class="date">{{ ShortDateOf(version.timestamp) }}</span>
				<span class="action" v-if="version.version !== recipe.version" @click="GoBack(version.version)">
					Go back
				</span>
			</div>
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
			this.$emit('uses', this.uses);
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
		/** The time of a version of today, or else the day without the year. */
		ShortDateOf(timestamp: number): string {
			const [day, time] = this.DateOf(timestamp).split(' ');
			return day === this.DateOf(Date.now()).split(' ')[0] ? time : day.slice(5);
		},
		TitleOf(version: IAssetVersion): string {
			return `${version.change || 'Change'}\n${version.author} ${this.DateOf(version.timestamp)}`;
		},
		GoBack(version: number) {
			goBackToVersion(this.recipe, version);
		}
	}
});
</script>
<style lang="scss" scoped>
.prefab-uses {
	margin-top: 6px;
}

.versions {
	display: flex;
	flex-direction: column;
	max-height: 110px;
	overflow-y: auto;
	background: #1b1e22;
	margin-top: 4px;

	.row {
		padding: 0 6px;
	}
}

.row {
	display: flex;
	flex-direction: row;
	align-items: center;
	flex: 0 0 auto;
	height: 22px;
}

.number {
	flex: 0 0 34px;
	color: #abb3bd;
}

.name {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}

.date {
	flex: 0 0 auto;
	margin-left: 8px;
	color: #abb3bd;
	white-space: nowrap;
}

.action {
	flex: 0 0 auto;
	margin-left: 8px;
	color: #65b5ed;
	cursor: pointer;
	white-space: nowrap;

	&.disabled {
		color: #abb3bd;
		cursor: default;
		opacity: 0.5;
		pointer-events: none;
	}
}
</style>
