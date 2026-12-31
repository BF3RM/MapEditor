<template>
	<Promised :promise="names">
		<template v-slot:pending><div class="hint">Loading...</div></template>
		<template v-slot:rejected="error"
			><div class="error">{{ error.message }}</div></template
		>
		<template v-slot="data">
			<div class="texture-parameters">
				<div v-if="!data.length" class="hint">This object has none.</div>
				<!-- Pages have no access to the clipboard, but Ctrl+C works on selected text. -->
				<input
					v-for="name in data"
					:key="name"
					class="name"
					title="Click and press Ctrl+C to copy"
					:value="name"
					readonly
					@click="$event.target.select()"
				/>
			</div>
		</template>
	</Promised>
</template>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { Promised } from 'vue-promised';
import { asList } from '@/script/modules/VEXT';

@Component({ components: { Promised } })
export default class TextureParameters extends Vue {
	@Prop({ required: true }) guid!: string;
	names: Promise<string[]> | null = null;

	created() {
		this.names = window.vext
			.request('TextureParameters', { guid: this.guid })
			.then(({ names }) => asList<string>(names));
	}
}
</script>

<style lang="scss" scoped>
.texture-parameters .name {
	width: 100%;
	background-color: transparent;
	border-color: transparent;
}
</style>
