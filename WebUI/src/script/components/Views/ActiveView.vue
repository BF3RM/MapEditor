<template>
	<div class="screen-container">
		<EditorView class="screen" v-show="activeViewName === viewEnum.EDITOR" />
		<!-- PlayingView kept out during bisection (passive view). -->
		<LoadingView class="screen" v-show="activeViewName === viewEnum.LOADING" />
		<TestBuildHint v-show="activeViewName === viewEnum.PLAYING" />
		<WeaponPlayHint />
		<VehiclePlayHint />
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import { VIEW } from '../../types/Enums';
import { signals } from '@/script/modules/Signals';
import EditorView from '@/script/components/Views/EditorView.vue';
// DIAG: PlayingView kept out during bisection.
import LoadingView from '@/script/components/Views/LoadingView.vue';
import TestBuildHint from '@/script/components/Views/TestBuildHint.vue';
import VehiclePlayHint from '@/script/components/EditorComponents/Vehicle/VehiclePlayHint.vue';
import WeaponPlayHint from '@/script/components/EditorComponents/Weapon/WeaponPlayHint.vue';

export default defineComponent({
	name: 'ActiveView',
	components: {
		EditorView,
		LoadingView,
		TestBuildHint,
		VehiclePlayHint,
		WeaponPlayHint
	},
	data() {
		return {
			activeViewName: VIEW.EDITOR,
			viewEnum: VIEW
		};
	},
	mounted() {
		signals.setActiveView.connect(this.onSetActiveView.bind(this));
	},
	methods: {
		onSetActiveView(newActiveView: VIEW) {
			this.activeViewName = newActiveView;
		}
	}
});
</script>

<style>
.screen-container {
	position: relative;
	width: 100%;
	height: 100%;
}
.screen {
	position: absolute;
	width: 100%;
	height: 100%;
	top: 0;
}
</style>
