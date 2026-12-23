<template>
	<div v-if="play.state === 'game'" class="hint">Shift+F1 to edit, Esc to stop</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { weaponPlay } from '@/script/modules/WeaponPlay';

// Shown over the game during Play, when the editor's panels are hidden.
@Component
export default class WeaponPlayHint extends Vue {
	play = weaponPlay;
}
</script>
<style scoped>
.hint {
	position: absolute;
	top: 16px;
	left: 16px;
	padding: 6px 10px;
	background-color: rgba(20, 23, 26, 0.7);
	border-radius: 3px;
	color: #d4d8dd;
	font-size: 13px;
}
</style>
