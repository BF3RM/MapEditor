<template>
	<div class="map-document">
		<div class="pages">
			<div
				v-for="item in pages"
				:key="item"
				class="page-button"
				:class="{ active: item === page }"
				@click="page = item"
			>
				{{ item }}
			</div>
		</div>
		<div v-if="testing" class="hint">Choose Return to Editing to change the map.</div>
		<MapBorder v-show="page === 'Border'" :class="{ testing }" :visible="shows('Border')" />
		<Minimap v-show="page === 'Minimap'" :class="{ testing }" :visible="shows('Minimap')" />
		<Water v-show="page === 'Water'" :class="{ testing }" :visible="shows('Water')" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';
import MapBorder from './MapBorder.vue';
import Minimap from './Minimap.vue';
import Water from './Water.vue';

const pages = ['Border', 'Minimap', 'Water'];

// What belongs to the whole map. Each page gets visible while the author sees it, and shows its marks in the level then.
@Component({ components: { MapBorder, Minimap, Water } })
export default class MapDocument extends Vue {
	@Prop({ default: false }) visible!: boolean;

	pages = pages;
	page = pages[0];
	testing = false;
	connection: { disconnect(): void } | null = null;

	mounted() {
		this.testing = window.editor.terrainBrush.testing;
		this.connection = signals.setProjectTest.connect(({ canReturn }) => (this.testing = canReturn === true));
	}

	beforeDestroy() {
		this.connection!.disconnect();
	}

	shows(page: string) {
		return this.visible && !this.testing && this.page === page;
	}
}
</script>
<style lang="scss" scoped>
.map-document {
	height: 100%;
	overflow-y: auto;
	box-sizing: border-box;
	padding: 8px 10px;
	user-select: none;
}
.pages {
	display: flex;
	margin-bottom: 8px;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.page-button {
	flex: 1 1 0;
	padding: 5px 0;
	text-align: center;
	background-color: #1e2125;
	cursor: pointer;
}
.page-button:hover {
	background-color: #33383f;
}
.page-button.active {
	background-color: #2c4a62;
}
.hint {
	padding: 4px 0;
	font-size: 12px;
	color: #abb3bd;
}
.testing {
	opacity: 0.5;
	pointer-events: none;
}
</style>
