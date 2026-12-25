<template>
	<div>
		<div v-for="(from, use) in source.sounds" :key="use" class="line">
			<div class="label">{{ labels[use] }}</div>
			<SelectMenu
				class="grow"
				:value="vehicle.sounds[use] || from"
				:options="options(use, from)"
				@input="setSound(use, $event)"
			/>
		</div>
		<TakeFrom kind="sound" label="Sounds like ..." />
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import TakeFrom from './TakeFrom.vue';
import { sources } from './data';
import type { SoundUse } from './data';
import { setSound, sourceOf, vehicle } from './state';

@Component({ components: { SelectMenu, TakeFrom } })
export default class VehicleSounds extends Vue {
	setSound = setSound;
	labels: Record<SoundUse, string> = {
		engine: 'Engine',
		horn: 'Horn',
		exhaust: 'Exhaust smoke',
		explosion: 'Explosion'
	};

	get vehicle() {
		return vehicle();
	}

	get source() {
		return sourceOf();
	}

	options(use: SoundUse, from: string) {
		const names = sources.map((item) => item.sounds[use]).filter(Boolean) as string[];
		return names.map((name) => ({ value: name, label: name + (name === from ? ' (original)' : '') }));
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
