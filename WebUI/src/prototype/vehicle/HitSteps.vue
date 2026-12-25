<template>
	<div class="hits">
		<div class="caption">Hits of {{ round.name }}{{ sided ? ', ' + where : '' }}. Health after each hit.</div>
		<div v-if="steps.length === 1" class="muted">It does no damage.</div>
		<div v-else class="steps">
			<div v-for="(step, i) in shown" :key="i" class="step">
				<div class="number">{{ step.left }}</div>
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
				<div>A wreck after {{ plural(steps.length - 1, 'hit') }}.</div>
				<div v-if="burns > 0 && burns < steps.length - 1" class="muted">
					A fire destroys it in {{ seconds }} s if nobody repairs it.
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { rounds } from './data';
import { hasSides, hitSteps, num, plural, prototype } from './state';

@Component
export default class HitSteps extends Vue {
	plural = plural;

	get round() {
		return rounds.find((item) => item.id === prototype.hit.round)!;
	}

	get sided() {
		return hasSides();
	}

	get where() {
		return { front: 'in front', side: 'from the side', back: 'from the back' }[prototype.hit.side];
	}

	get steps() {
		return hitSteps();
	}

	get shown() {
		return this.steps.slice(0, 14);
	}

	get burns() {
		return this.steps.findIndex((step) => step.state === 'burns');
	}

	get seconds() {
		const rate = num('burnRate');
		return rate ? Math.round(this.steps[this.burns].left / rate) : 0;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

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
