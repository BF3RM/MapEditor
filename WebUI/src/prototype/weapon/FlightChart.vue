<template>
	<div class="flight">
		<div class="plot">
			<div class="caption">Flight when fired level, standing still</div>
			<canvas ref="flight" width="900" height="250"></canvas>
		</div>
		<div v-if="hasDamage" class="plot">
			<div class="caption">Damage per projectile</div>
			<canvas ref="damage" width="900" height="250"></canvas>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import { drawChart } from '@/script/modules/Chart';
import { currentAmmo, flight, get, num } from './state';

@Component
export default class FlightChart extends Vue {
	get points(): [number, number][] {
		return flight(num('speed'), num('up'), num('gravity'), num('life')).map((point) => [
			point.distance,
			point.height
		]);
	}

	get hasDamage() {
		return get('damage') !== undefined;
	}

	get damage(): [number, number][] {
		const reach = this.points[this.points.length - 1][0];
		const near = num('damage');
		if (currentAmmo().kind !== 'bullet')
			return [
				[0, near],
				[reach, near]
			];
		const start = num('falloffStart');
		const end = Math.max(start + 0.1, num('falloffEnd'));
		return [
			[0, near],
			[start, near],
			[end, num('damageFar')],
			[end * 1.4, num('damageFar')]
		];
	}

	mounted() {
		this.draw();
	}

	@Watch('points')
	@Watch('damage')
	draw() {
		this.$nextTick(() => {
			drawChart(this.$refs.flight as HTMLCanvasElement, {
				xMax: this.points[this.points.length - 1][0],
				points: this.points,
				yMin: 0,
				yUnit: ' m'
			});
			if (!this.hasDamage) return;
			drawChart(this.$refs.damage as HTMLCanvasElement, {
				xMax: this.damage[this.damage.length - 1][0],
				points: this.damage,
				yMin: 0
			});
		});
	}
}
</script>
<style lang="scss" scoped>
.flight {
	display: flex;
	height: 100%;
	padding: 6px 12px;
	box-sizing: border-box;
}
.plot {
	flex: 1 1 0;
	display: flex;
	flex-direction: column;
	min-width: 0;
	margin-right: 8px;
}
.caption {
	flex: 0 0 22px;
	color: #abb3bd;
}
canvas {
	flex: 1 1 auto;
	width: 100%;
	min-height: 0;
}
</style>
