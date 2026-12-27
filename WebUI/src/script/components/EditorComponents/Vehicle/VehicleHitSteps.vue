<template>
	<div v-if="group.length" class="hits">
		<div class="caption">Shots of {{ name }}{{ where }}. Health after each shot.</div>
		<div v-if="steps.length === 1" class="muted">It does no damage.</div>
		<div v-else class="steps" :class="{ many: shown.length > 12 }">
			<div v-for="(step, i) in shown" :key="i" class="step">
				<div class="number">{{ Math.round(step.left) }}</div>
				<div class="column">
					<div
						class="bar"
						:class="step.state"
						:style="{ height: (step.left / steps[0].left) * 100 + '%' }"
					></div>
				</div>
				<div class="muted">{{ i || 'New' }}</div>
			</div>
			<div class="end">
				<div v-if="burns > 0">Burns after {{ plural(burns, 'hit') }}.</div>
				<div v-if="isWreck">A wreck after {{ plural(steps.length - 1, 'hit') }}.</div>
				<div v-else>More than {{ steps.length - 1 }} hits until it is a wreck.</div>
				<div v-if="burns > 0 && seconds" class="muted">
					The fire destroys it in {{ seconds }} if nobody repairs it.
				</div>
				<div v-if="flatter" class="muted">{{ flatter }}</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { plural } from '@/script/modules/Utils';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { attackerNames, burnSeconds, chosenGroup, hasSides, hitSteps, shownHit, valuesOf } from './VehicleDamage';

const columns = 14;
const flatAngle = 75;

// The health of the vehicle after each hit of the weapon that is chosen on the Damage page.
@Component
export default class VehicleHitSteps extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	Math = Math;
	plural = plural;

	get owner() {
		return this.document.model!.data;
	}

	get values() {
		return valuesOf(this.owner);
	}

	get group() {
		return chosenGroup(this.owner);
	}

	get name() {
		return attackerNames(this.group)[0];
	}

	get where() {
		if (!hasSides(this.values)) return '';
		return {
			front: ' from the front',
			side: ' from the side',
			back: ' from the back',
			top: ' from straight above'
		}[shownHit.side];
	}

	get steps() {
		return hitSteps(this.group[0], this.owner, shownHit.side, this.values);
	}

	get shown() {
		return this.steps.slice(0, columns);
	}

	get isWreck() {
		return this.steps[this.steps.length - 1].state === 'wreck';
	}

	get burns() {
		return this.steps.findIndex((step) => step.state === 'burns');
	}

	get seconds() {
		return this.secondsOf(this.steps[this.burns].left);
	}

	secondsOf(health: number) {
		const seconds = burnSeconds(health, this.values).map(Math.round);
		return Array.from(new Set(seconds)).join(' to ') + (seconds.length ? ' s' : '');
	}

	// Players seldom hit quite straight, and then the last hit can leave some health.
	get flatter() {
		if (!this.isWreck) return '';
		const count = this.steps.length - 1;
		const flat = hitSteps(this.group[0], this.owner, shownHit.side, this.values, flatAngle);
		if (flat.length - 1 <= count) return '';
		const { left, state } = flat[count];
		const seconds = state === 'burns' && this.secondsOf(left);
		const start = `At an angle of ${flatAngle} degrees `;
		if (seconds) return `${start}it burns after ${plural(count, 'hit')}, and the fire destroys it in ${seconds}.`;
		return `${start}it takes ${plural(flat.length - 1, 'hit')}.`;
	}
}
</script>
<style lang="scss" scoped>
@use '../controls';

.hits {
	display: flex;
	flex-direction: column;
	height: 100%;
	padding: 8px 12px;
	box-sizing: border-box;
}
.caption {
	flex: 0 0 24px;
	color: #abb3bd;
}
.steps {
	flex: 1 1 auto;
	display: flex;
	min-height: 0;
}
.step {
	flex: 0 1 46px;
	display: flex;
	flex-direction: column;
	align-items: center;
	margin-right: 6px;
}
.number {
	font-size: 12px;
}
.many .number {
	font-size: 10px;
}
.column {
	flex: 1 1 auto;
	display: flex;
	align-items: flex-end;
	width: 100%;
	margin: 3px 0;
	background-color: #22262a;
}
.bar {
	width: 100%;
	background-color: #5d9f6a;
}
.bar.burns {
	background-color: #d9822b;
}
.end {
	flex: 1 0 150px;
	margin-left: 14px;
	align-self: center;
	line-height: 20px;
}
</style>
