<template>
	<div class="drive">
		<div class="left">
			<div class="button primary" :class="{ off: driving }" @click="start">
				{{ driving ? 'Driving ...' : 'Test drive' }}
			</div>
			<div v-for="line in results" :key="line.label" class="result">
				<span class="muted">{{ line.label }}</span>
				<strong :class="{ own: line.differs }">{{ line.value }}</strong>
			</div>
			<div class="muted small">{{ remark }}</div>
		</div>
		<div v-if="showsCircle" class="turn">
			<div class="caption">Turning circle</div>
			<div class="circles">
				<div class="circle stock" :style="circle(stock.turning)"></div>
				<div v-if="own" class="circle this" :style="circle(own.turning)"></div>
			</div>
		</div>
		<div class="plot">
			<div class="caption">
				Speed at full throttle in km/h, <span class="this">this vehicle</span> and
				<span class="stock">the {{ source.name }}</span>
			</div>
			<canvas ref="chart" width="600" height="210"></canvas>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import { drawChart } from '@/script/modules/Chart';
import { roadLength } from './simulation';
import type { Drive } from './simulation';
import {
	changedRows,
	isMeasured,
	originalDrive,
	partChanged,
	prototype,
	runTestDrive,
	sourceOf,
	structureChanges,
	vehicle
} from './state';

const drivingTime = 1200;

// Drives the vehicle by itself and shows what it reached, beside the stock vehicle.
@Component
export default class TestDrive extends Vue {
	driving = false;
	private timer = 0;

	get source() {
		return sourceOf();
	}

	// Everything of the stock vehicle that changes how it drives is unchanged.
	get isStock() {
		const structure = structureChanges().some((item) => item.part === 'handling' || item.text.startsWith('Body'));
		return !structure && !partChanged('handling') && !changedRows().some((row) => row.part === 'handling');
	}

	get stockDrive() {
		return originalDrive();
	}

	get stock() {
		return this.source.measured;
	}

	get drive(): Drive | null {
		if (this.isStock) return this.stockDrive;
		return isMeasured() ? prototype.drive : null;
	}

	get own() {
		if (this.isStock) return this.stock;
		return this.drive?.measured;
	}

	get showsCircle() {
		return this.source.move === 'wheels' || this.source.move === 'boat';
	}

	get results() {
		const lines = [{ key: 'topSpeed' as const, label: 'Top speed', unit: ' km/h' }].concat(
			this.source.values.toFifty
				? ([
						{ key: 'toFifty', label: '0 to 50 km/h', unit: ' s' },
						{ key: 'braking', label: 'Stops from 50', unit: ' m' }
				  ] as never[])
				: []
		);
		return lines.map(({ key, label, unit }) => ({
			label,
			value: this.own ? this.own[key] + unit : '?',
			differs: !!this.own && this.own[key] !== this.stock[key]
		}));
	}

	get remark() {
		if (this.driving) return '';
		if (this.isStock) return 'As in the game.';
		return this.drive ? 'Measured with these settings.' : 'Changed since the last test drive.';
	}

	circle(size: number) {
		const scale = 104 / Math.max(this.stock.turning, this.own?.turning || 0);
		const pixels = Math.round(size * scale) + 'px';
		return { width: pixels, height: pixels };
	}

	mounted() {
		this.draw();
	}

	beforeDestroy() {
		window.clearTimeout(this.timer);
	}

	start() {
		if (this.driving) return;
		this.driving = true;
		this.timer = window.setTimeout(() => {
			this.driving = false;
			if (prototype.vehicle === vehicle()) runTestDrive();
		}, drivingTime);
	}

	@Watch('drive')
	@Watch('source')
	draw() {
		this.$nextTick(() => {
			const { move } = this.source;
			drawChart(this.$refs.chart as HTMLCanvasElement, {
				xMax: Math.min(roadLength(move) / 2, this.stockDrive.points[this.stockDrive.points.length - 1][0]),
				points: this.drive ? this.drive.points : [],
				compare: this.stockDrive.points,
				yMin: 0
			});
		});
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.drive {
	display: flex;
	flex-wrap: wrap;
	height: 100%;
	padding: 8px 12px 0;
	box-sizing: border-box;
	overflow: hidden;
}
.left {
	flex: 0 0 180px;
	margin-right: 14px;
}
// In a narrow panel the graph wraps below and is hidden as a whole.
.left,
.turn {
	height: 100%;
}
.left .button {
	justify-content: center;
	margin-bottom: 6px;
}
.result {
	display: flex;
	justify-content: space-between;
	min-height: 22px;
	align-items: center;
}
.own {
	color: #65b5ed;
}
.plot {
	flex: 1 1 260px;
	display: flex;
	flex-direction: column;
	height: 100%;
	padding-bottom: 8px;
	box-sizing: border-box;
}
.caption {
	flex: 0 0 22px;
	color: #abb3bd;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.caption .this {
	color: #65b5ed;
}
.caption .stock {
	color: #e08a4f;
}
canvas {
	flex: 1 1 auto;
	width: 100%;
	min-height: 0;
}
.turn {
	flex: 0 0 120px;
	margin-right: 14px;
}
.circles {
	position: relative;
	height: 116px;
}
.circle {
	position: absolute;
	bottom: 4px;
	left: 4px;
	box-sizing: border-box;
	border: 2px solid;
	border-radius: 50%;
}
.circle.this {
	border-color: #65b5ed;
}
.circle.stock {
	border-color: #e08a4f;
}
</style>
