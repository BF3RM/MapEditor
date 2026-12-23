<template>
	<WindowComponent
		class="compact"
		title="Duplicate in a row"
		:visible="visible"
		:isDestructible="true"
		@update:visible="close"
	>
		<div class="dialog" @keydown.esc.stop="close">
			<div class="line">
				<div class="label">Copies</div>
				<input
					ref="count"
					v-model="count"
					type="number"
					class="text-input count"
					min="1"
					:max="maxCount"
					@keydown.enter="submit"
				/>
			</div>
			<div class="line">
				<div class="label">Distance</div>
				<Vec3Control class="grow" :value="distance" @input="distance = $event" />
				<div class="unit">m</div>
			</div>
			<div class="line">
				<div class="label">Rotation</div>
				<Vec3Control class="grow" :value="angles" :step="0.5" @input="angles = $event" />
				<div class="unit">°</div>
			</div>
			<div class="hint" :class="countProblem ? 'wrong' : 'muted'">{{ countProblem || hint }}</div>
			<div class="line footer">
				<div class="grow"></div>
				<div class="button" @click="close">Cancel</div>
				<div class="button primary" :class="{ off: !!countProblem }" @click="submit">Duplicate</div>
			</div>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import WindowComponent from './WindowComponent.vue';
import Vec3Control from '@/script/components/controls/Vec3Control.vue';
import { signals } from '@/script/modules/Signals';
import { afterLayout } from '@/script/modules/Utils';
import { Vec3 } from '@/script/types/primitives/Vec3';

const maxCount = 200;

/** Copies the selected objects several times at the same distance. */
@Component({ components: { WindowComponent, Vec3Control } })
export default class DuplicateInRowComponent extends Vue {
	maxCount = maxCount;
	visible = false;
	count: number | string = 5;
	distance = new Vec3(5, 0, 0);
	angles = new Vec3();
	hint = '';

	get countProblem() {
		const count = +this.count;
		return Number.isInteger(count) && count >= 1 && count <= maxCount ? '' : `From 1 to ${maxCount} copies.`;
	}

	mounted() {
		signals.duplicateInRowRequested.connect(this.open);
	}

	open() {
		const axes = window.editor.threeManager.isGizmoLocal() ? 'axes of the object' : 'axes of the level';
		this.hint = `Each copy stands one step further than the one before it, along the ${axes}.`;
		this.visible = true;
		// Gameface ignores focus on an input until a frame has shown its window.
		afterLayout(() => (this.$refs.count as HTMLInputElement)?.focus());
	}

	close() {
		this.visible = false;
	}

	submit() {
		if (this.countProblem) return;
		window.editor.DuplicateInRow(+this.count, this.distance, this.angles);
		this.close();
	}
}
</script>
<style lang="scss" scoped>
@import '../EditorComponents/Weapon/controls';

.dialog {
	color: #d4d8dd;
	font-size: 13px;
}
.line {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
}
.label {
	flex: 0 0 92px;
	color: #abb3bd;
}
.count {
	flex: 0 0 70px;
}
.unit {
	flex: 0 0 18px;
	margin-left: 6px;
	color: #abb3bd;
}
.hint {
	margin: 0 0 12px 92px;
	line-height: 17px;
}
.hint.wrong {
	color: #e8a33d;
}
.footer {
	margin: 0;
}
.footer .button {
	margin-left: 8px;
}
</style>
