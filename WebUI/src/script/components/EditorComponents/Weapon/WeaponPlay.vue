<template>
	<div class="weapon-play">
		<div v-if="refusal || error" class="refusal">{{ refusal || error }}</div>
		<div v-if="error" class="button" @click="play.error = ''">Close</div>
		<template v-if="playing && play.state === 'editing'">
			<div
				v-if="pending.includes('equip')"
				class="button on"
				:class="{ off: play.busy }"
				title="Gives you a fresh copy of the weapon with full ammunition"
				@click="reequip"
			>
				Re-equip
			</div>
			<span v-else-if="pending.length" class="muted">{{ pendingText }} to see the changes</span>
			<span v-else class="muted">Changes apply right away</span>
			<div class="button" title="Esc" @click="stop">Stop</div>
		</template>
		<div
			class="button primary"
			:class="{ off: refusal || play.busy || play.state === 'starting' }"
			:title="playing ? 'Shift+F1' : 'Alt+P'"
			@click="start"
		>
			{{ playing && play.state === 'editing' ? 'Back to the game' : 'Play' }}
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { showError } from '@/script/modules/Gameplay';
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
import { takeChangedFiles } from './WeaponSounds';

@Component
export default class WeaponPlay extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	play = weaponPlay;
	reequip = reequip;
	stop = stopPlay;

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
		return 'No soldier can carry this weapon here. Load another level or open another weapon.';
	}

	get error() {
		return weaponPlay.failed === this.document ? weaponPlay.error : '';
	}

	async start() {
		if (this.refusal || weaponPlay.state === 'starting') return;
		await takeChangedFiles().catch(showError);
		play(this.document);
	}

	keyDown(event: KeyboardEvent) {
		if (this.visible && event.altKey && event.code === 'KeyP') {
			event.preventDefault();
			this.start();
		}
	}

	mounted() {
		window.addEventListener('keydown', this.keyDown);
	}

	beforeDestroy() {
		window.removeEventListener('keydown', this.keyDown);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.weapon-play {
	display: flex;
	align-items: center;
}
.weapon-play > * {
	margin-left: 8px;
}
.refusal {
	color: #ecd9b4;
}
</style>
