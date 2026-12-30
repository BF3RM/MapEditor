<template>
	<div>
		<div v-if="problem" class="note">{{ problem }}</div>
		<template v-if="state">
			<div v-if="png" class="preview">
				<div class="picture" :style="{ backgroundImage: `url(${png})` }"></div>
			</div>
			<div v-else class="text">You haven't made a minimap for this map yet.</div>
			<div v-if="making.id" class="line">
				<div class="track"><div class="fill" :style="{ width: making.done * 100 + '%' }"></div></div>
				<div class="percent">{{ Math.round(making.done * 100) }}%</div>
				<div class="button" @click="cancelMinimap">Cancel</div>
			</div>
			<div v-else class="line">
				<div
					class="button"
					title="Takes a photo of the level as it is now, and draws its houses, roads and water."
					@click="make()"
				>
					Make minimap
				</div>
			</div>
			<AuthorFilePicker
				label="Own picture"
				hint="Replaces the photo. It must show the whole map with north at the top. Only players whose minimap type has a photo see it."
				folder="images"
				:current="state.picture || 'None'"
				@file="make"
			/>
			<SettingRow
				label="Photo"
				hint="How strong the photo is behind the houses and roads. Only players whose minimap type has a photo see it."
				kind="int"
				unit="%"
				slider
				:min="0"
				:max="100"
				:value="Math.round(state.photo * 100)"
				@commit="setLook({ photo: $event / 100 })"
			/>
			<SettingRow
				label="Houses and roads"
				kind="bool"
				:value="state.shapes"
				@commit="setLook({ shapes: $event })"
			/>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SettingRow from '../Gameplay/SettingRow.vue';
import AuthorFilePicker from '../Weapon/AuthorFilePicker.vue';
import type { UploadedFile } from '../Weapon/AuthorFiles';
import { errorOf, gameplay, request, runOp, showError } from '@/script/modules/Gameplay';
import { cancelMinimap, makeMinimap, making } from '@/script/modules/Minimap';
import type { MinimapState } from '@/script/modules/Minimap';
import { signals } from '@/script/modules/Signals';

@Component({ components: { AuthorFilePicker, SettingRow } })
export default class Minimap extends Vue {
	@Prop({ default: false }) visible!: boolean;

	making = making;
	cancelMinimap = cancelMinimap;
	state: MinimapState | null = null;
	png = '';
	connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.levelLoaded.connect(() => this.read());
	}

	beforeDestroy() {
		this.connection!.disconnect();
	}

	get changes() {
		return gameplay.changes;
	}

	get problem() {
		return errorOf('map');
	}

	@Watch('visible', { immediate: true })
	@Watch('changes')
	async read() {
		if (!this.visible) return;
		try {
			const known = this.state?.preview;
			const state = await request<MinimapState>('minimap', { known });
			if (state.png) this.png = 'data:image/png;base64,' + state.png;
			else if (!state.preview) this.png = '';
			this.state = state;
		} catch (error) {
			this.state = null;
			showError(error, 'map');
		}
	}

	make(picture?: string | UploadedFile) {
		if (!making.id) makeMinimap(picture);
	}

	setLook(look: { photo?: number; shapes?: boolean }) {
		runOp('Change the minimap', 'setMinimapLook', { ...look, path: 'map' }).catch(() => undefined);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
@include text;
.text,
.percent {
	color: #abb3bd;
	font-size: 12px;
}
.preview {
	max-width: 320px;
	margin-bottom: 6px;
}
// Gameface gives an image its own size in place of a width in percent, and aspect-ratio does not follow a max-width.
.picture {
	width: 100%;
	aspect-ratio: 1;
	border-radius: 3px;
	background-size: 100% 100%;
}
.track {
	flex: 1 1 auto;
	height: 6px;
	border-radius: 3px;
	background-color: #1b1e22;
}
.fill {
	height: 100%;
	border-radius: 3px;
	background-color: #65b5ed;
}
.percent {
	flex: 0 0 40px;
	margin-left: 8px;
}
</style>
