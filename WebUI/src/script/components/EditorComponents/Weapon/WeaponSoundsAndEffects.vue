<template>
	<div>
		<div class="pages">
			<div class="button" :class="{ on: soundsAndEffects.page === 'sounds' }" @click="show('sounds')">Sounds</div>
			<div class="button" :class="{ on: soundsAndEffects.page === 'effects' }" @click="show('effects')">
				Effects
			</div>
		</div>
		<WeaponSounds v-show="soundsAndEffects.page === 'sounds'" :document="document" :visible="visible" />
		<WeaponEffects v-if="soundsAndEffects.page === 'effects'" :document="document" :visible="visible" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { soundsAndEffects } from './WeaponEffects';
import WeaponEffects from './WeaponEffects.vue';
import WeaponSounds from './WeaponSounds.vue';

@Component({ components: { WeaponEffects, WeaponSounds } })
export default class WeaponSoundsAndEffects extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	soundsAndEffects = soundsAndEffects;

	show(page: 'sounds' | 'effects') {
		soundsAndEffects.page = page;
	}

	beforeDestroy() {
		soundsAndEffects.attachment = null;
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.pages {
	display: flex;
	margin-bottom: 8px;
}
.pages .button {
	flex: 1 1 0;
	justify-content: center;
}
.pages .button + .button {
	margin-left: 6px;
}
</style>
