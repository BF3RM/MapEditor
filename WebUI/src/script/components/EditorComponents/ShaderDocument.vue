<template>
	<div class="shader-document">
		<GameInspection
			ref="inspection"
			:shader-only="shaderOnly"
			:target="target"
			:surface="surface"
			:entry="entry"
			:left="238"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import GameInspection from './GameInspection.vue';
import { connect, close } from '@/script/modules/AssetSession';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import type { GameObject } from '@/script/types/GameObject';

@Component({ components: { GameInspection } })
export default class ShaderDocument extends Vue {
	@Prop({ default: true }) shaderOnly!: boolean;
	@Prop({ default: null }) target!: GameObject | null;
	@Prop({ default: '' }) surface!: string;
	@Prop({ default: null }) entry!: MaterialEntry | null;

	mounted() {
		connect();
		window.addEventListener('resize', this.resized);
		this.resized();
		this.$emit('ready', (this.$refs.inspection as GameInspection).inspection);
	}

	beforeDestroy() {
		this.$emit('ready', null);
		window.removeEventListener('resize', this.resized);
		close();
	}

	resized() {
		(this.$refs.inspection as GameInspection).resized();
	}
}
</script>
<style scoped>
.shader-document {
	display: flex;
	flex-direction: column;
	height: 100%;
	min-height: 0;
}
</style>
