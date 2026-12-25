<template>
	<div v-if="isRunning" class="hint">
		<div>Test of the build: Shift+F1 to edit</div>
		<div class="muted">Return to Editing at the top of the editor ends the test</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';

// Shown over the game during a Test Build, when the editor's panels are hidden.
@Component
export default class TestBuildHint extends Vue {
	isRunning = false;

	created() {
		signals.setProjectTest.connect(({ canReturn }) => (this.isRunning = canReturn === true));
	}
}
</script>
<style lang="scss" scoped>
.hint {
	position: absolute;
	top: 16px;
	left: 16px;
	padding: 6px 10px;
	background-color: rgba(20, 23, 26, 0.7);
	border-radius: 3px;
	color: #d4d8dd;
	font-size: 13px;
	line-height: 19px;
}
.muted {
	color: #8d96a0;
}
</style>
