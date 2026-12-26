<template>
	<div>
		<div v-for="group in shown" :key="group.title">
			<div class="section" :title="group.hint">{{ group.title }}</div>
			<div
				v-for="item in group.items"
				:key="rowKey(item.row)"
				class="vehicle"
				:class="{ selected: item.row === selected }"
				:title="item.row.path"
				@click="$emit('open', item.row)"
			>
				<span class="dot" :class="{ on: modified.has(pathKey(item.row)) }"></span>
				<AssetThumbnail class="picture" :asset="pictureOf(item.row)" />
				<div class="names">
					<div class="name">{{ item.row.name }}</div>
					<div class="muted">{{ item.note }}</div>
				</div>
				<div class="muted places">{{ item.places }}</div>
			</div>
		</div>
		<div v-if="!shown.length" class="muted section">No vehicle matches.</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { gameplay, rowKey } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { plural } from '@/script/modules/Utils';
import { className, isDriven } from '@/script/modules/VehicleModel';
import { placesOf, refreshPlaces } from '@/script/modules/VehiclePlaces';
import { Guid } from '@/script/types/Guid';
import AssetThumbnail from '../AssetThumbnail.vue';

interface Item {
	row: GameplayRow;
	note: string;
	places: string;
}

// The vehicles that the level has: the author's own first, then those that stand on the map.
@Component({ components: { AssetThumbnail } })
export default class VehicleStart extends Vue {
	@Prop({ required: true }) rows!: readonly GameplayRow[];
	// The keys of the vehicles that the project changes.
	@Prop({ required: true }) modified!: Set<string>;
	@Prop({ default: null }) selected!: GameplayRow | null;

	rowKey = rowKey;

	get items(): Item[] {
		return this.rows.map((row) => {
			const { length } = placesOf(row);
			const places = length ? plural(length, 'place') : '';
			return { row, places, note: row.source ? 'From ' + row.source.name : className(row) };
		});
	}

	get shown() {
		const isOwn = ({ row }: Item) => row.origin === 'project';
		const drives = this.items.filter((item) => isDriven(item.row) && !isOwn(item));
		return [
			{ title: 'Your vehicles', hint: '', items: this.items.filter(isOwn) },
			{ title: 'In this level', hint: '', items: drives.filter(({ places }) => places) },
			{
				title: 'Not in this game mode',
				hint: "These don't spawn in this game mode, but you can start a new vehicle from them.",
				items: drives.filter(({ places }) => !places)
			},
			{
				title: 'Brought by soldiers',
				hint: 'Soldiers or other vehicles bring these. They have no place of their own.',
				items: this.items.filter((item) => !isDriven(item.row) && !isOwn(item))
			}
		].filter(({ items }) => items.length);
	}

	get changes() {
		return gameplay.changes;
	}

	@Watch('rows', { immediate: true })
	@Watch('changes')
	readPlaces() {
		refreshPlaces();
	}

	pathKey({ kind, path }: GameplayRow) {
		return kind + ':' + path.toLowerCase();
	}

	pictureOf(row: GameplayRow) {
		const { instance } = row.source || row;
		return window.editor.blueprintManager.getBlueprintByGuid(new Guid(instance));
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.vehicle {
	display: flex;
	align-items: center;
	height: 48px;
	padding: 0 8px;
	border-radius: 3px;
	cursor: pointer;
}
.vehicle:hover {
	background-color: #30353b;
}
.vehicle.selected {
	background-color: #2f4b63;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 8px;
	border-radius: 3px;
}
.dot.on {
	background-color: #65b5ed;
}
.picture {
	flex: 0 0 44px;
	width: 44px;
	height: 44px;
	margin-right: 10px;
}
.names {
	flex: 1 1 auto;
	min-width: 0;
	line-height: 18px;
}
.name {
	color: #f2f6fb;
}
.places {
	flex: 0 0 auto;
	margin-left: 10px;
}
</style>
