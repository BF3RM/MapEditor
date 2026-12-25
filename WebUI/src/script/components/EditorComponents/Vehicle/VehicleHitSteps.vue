<template>
	<div v-if="group.length" class="hits">
		<div class="caption">Shots of {{ name }}{{ where }}. Health after each shot.</div>
		<div v-if="steps.length === 1" class="muted">It does no damage.</div>
		<div v-else class="steps">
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
					The fire destroys it in {{ seconds }} s if nobody repairs it.
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { plural } from '@/script/modules/Utils';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { attackerNames, chosenGroup, hasSides, hitSteps, shownHit, valuesOf } from './VehicleDamage';

const columns = 14;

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
		const rate = Number(this.values('DecayRate'));
		return rate && Math.round(Number(this.values('DecayDelay')) + this.steps[this.burns].left / rate);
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
	margin-left: 14px;
	align-self: center;
	line-height: 20px;
}
</style>
