<template>
	<span v-if="text || waiting" class="waiting">{{ text || 'Waiting for the server...' }}</span>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { gameplay } from '@/script/modules/Gameplay';

// Says that the server has not answered yet. Most answers come at once, so only a longer wait is shown.
@Component
export default class WaitingText extends Vue {
	// What the server waits for, when it says so.
	@Prop({ default: '' }) text!: string;

	waiting = false;
	private timer = 0;

	get busy() {
		return gameplay.busy;
	}

	@Watch('busy')
	busyChanged(busy: number, before: number) {
		if (busy && before) return;
		window.clearTimeout(this.timer);
		this.waiting = false;
		if (busy) this.timer = window.setTimeout(() => (this.waiting = true), 500);
	}

	beforeDestroy() {
		window.clearTimeout(this.timer);
	}
}
</script>
<style scoped>
.waiting {
	margin-right: 12px;
	color: #f2b354;
}
</style>
