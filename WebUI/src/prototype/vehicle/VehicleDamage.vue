<template>
	<div>
		<div class="line">
			<div class="grow">Hits until it</div>
			<div class="button" :class="{ on: until === 'burns' }" @click="until = 'burns'">Burns</div>
			<div class="button gap" :class="{ on: until === 'wreck' }" @click="until = 'wreck'">Is a wreck</div>
		</div>
		<div class="line muted">
			<div class="cells">
				<div v-for="side in shownSides" :key="side" class="cell">{{ columns[side] }}</div>
			</div>
		</div>
		<div
			v-for="round in rounds"
			:key="round.id"
			class="line weapon"
			:class="{ on: prototype.hit.round === round.id }"
			@click="prototype.hit.round = round.id"
		>
			<div class="round cut" :title="round.name">{{ round.name }}</div>
			<div class="cells">
				<div v-for="side in shownSides" :key="side" class="cell" @click="prototype.hit.side = side">
					<template v-if="count(round, side) === Infinity"><span class="muted">None</span></template>
					<template v-else>
						<div v-if="until === 'burns'" class="step" @click="change(round, side, -1)">-</div>
						<span class="count" :class="{ own: isHitChanged(round, side) }">{{ count(round, side) }}</span>
						<div v-if="until === 'burns'" class="step" @click="change(round, side, 1)">+</div>
					</template>
				</div>
			</div>
		</div>
		<div class="muted small">
			Straight hits from near.
			<template v-if="shownSides.length > 1">More hits in front change the health, the sides follow.</template>
			<template v-else>More hits change the health.</template>
		</div>
		<TakeFrom kind="damage" label="As tough as ..." />
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import TakeFrom from './TakeFrom.vue';
import { rounds } from './data';
import type { Round } from './data';
import { hasSides, hits, isHitChanged, prototype, setHits, sides } from './state';
import type { Side } from './state';

@Component({ components: { TakeFrom } })
export default class VehicleDamage extends Vue {
	prototype = prototype;
	rounds = rounds;
	isHitChanged = isHitChanged;
	until: 'burns' | 'wreck' = 'burns';

	get shownSides() {
		return hasSides() ? sides : (['front'] as Side[]);
	}

	get columns(): Record<Side, string> {
		return { front: hasSides() ? 'Front' : 'Hits', side: 'Side', back: 'Back' };
	}

	count(round: Round, side: Side) {
		return hits(round, side, this.until);
	}

	change(round: Round, side: Side, by: number) {
		setHits(round, side, hits(round, side) + by);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.gap {
	margin-left: 6px;
}
.weapon {
	flex-wrap: wrap;
	padding-left: 6px;
	border-radius: 3px;
	cursor: pointer;
}
.weapon:hover {
	background-color: #30353b;
}
.weapon.on {
	background-color: #2f4b63;
}
.round {
	flex: 1 1 90px;
}
.cells {
	flex: 0 0 auto;
	display: flex;
	margin-left: auto;
}
.cell {
	width: 64px;
	display: flex;
	align-items: center;
	justify-content: center;
}
.step {
	width: 18px;
	height: 18px;
	background-color: #1e2125;
	border-radius: 3px;
	line-height: 17px;
	text-align: center;
	cursor: pointer;
}
.step:hover {
	color: #fff;
	background-color: #2566a8;
}
.count {
	flex: 0 0 26px;
	text-align: center;
}
.count.own {
	color: #65b5ed;
}
</style>
