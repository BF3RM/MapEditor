<template>
	<PlayBar
		:play="weaponPlay"
		:document="document"
		:playing="playing"
		:refusal="refusal"
		:visible="visible"
		@start="play(document)"
		@stop="stop"
	>
		<div
			v-if="pending.includes('equip')"
			class="button on"
			:class="{ off: weaponPlay.busy }"
			title="Get the weapon again with full ammunition"
			@click="reequip"
		>
			Re-equip
		</div>
		<span v-else-if="pending.length" class="muted">{{ pendingText }} to see the changes</span>
	</PlayBar>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import {
	appliesLabels,
	isPlaying,
	pendingActions,
	play,
	reequip,
	stopPlay,
	weaponPlay
} from '@/script/modules/WeaponPlay';
import PlayBar from '../Gameplay/PlayBar.vue';

@Component({ components: { PlayBar } })
export default class WeaponPlay extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	play = play;
	reequip = reequip;
	stop = stopPlay;
	weaponPlay = weaponPlay;

	get playing() {
		return isPlaying(this.document);
	}

	get pending() {
		return pendingActions();
	}

	get pendingText() {
		return this.pending.map((action) => appliesLabels[action]).join(', ');
	}

	get refusal() {
		if (this.document.asset.row.unlock) return '';
		return "Your soldier can't carry this weapon in this level. Load another level or open another weapon.";
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';
</style>
