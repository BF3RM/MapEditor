<template>
	<div v-if="state && state.settings.length" class="drive">
		<div class="left">
			<div v-if="drive" class="button" @click="stopTestDrive">Stop</div>
			<div v-else class="button primary" :class="{ off: isBusy }" @click="start">Test drive</div>
			<template v-if="drive">
				<div class="muted small">{{ drive.step || 'Starting...' }}</div>
				<div class="progress"><div class="done" :style="{ width: drive.share * 100 + '%' }"></div></div>
			</template>
			<template v-else>
				<div v-for="line in results" :key="line.label" class="result">
					<span class="grow cut muted">{{ line.label }}</span>
					<strong :class="{ own: line.differs }">{{ line.value }}</strong>
				</div>
				<div v-if="error" class="note">{{ error }}</div>
				<div v-else class="muted small">{{ remark }}</div>
				<template v-if="state.fit && state.fit !== 'closest'">
					<div
						class="button"
						title="Adjusts the vehicle until it reaches your numbers"
						@click="correctHandling(row)"
					>
						Make it fit
					</div>
				</template>
			</template>
		</div>
		<div v-if="state.points.length || state.stockPoints.length" class="plot">
			<div class="caption">
				<span>Speed at full throttle in km/h,</span>
				<span class="this">this vehicle</span>
				<span>and</span>
				<span class="stock">the original</span>
			</div>
			<canvas ref="chart" width="600" height="210"></canvas>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { drawChart } from '@/script/modules/Chart';
import { recordKey } from '@/script/modules/Gameplay';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import {
	correctHandling,
	handling,
	handlingOf,
	handlingSetting,
	handlingText,
	isHandlingChanged,
	startTestDrive,
	stopTestDrive
} from '@/script/modules/VehicleHandling';

// Drives the vehicle by itself in the level and shows what it reached, beside the original.
@Component
export default class VehicleTestDrive extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	correctHandling = correctHandling;
	stopTestDrive = stopTestDrive;

	get row() {
		return this.document.asset.row;
	}

	get state() {
		return handlingOf(this.row);
	}

	get drive() {
		return handling.drive?.vehicle === recordKey(this.row) ? handling.drive : null;
	}

	// Another vehicle drives.
	get isBusy() {
		return !!handling.drive;
	}

	get error() {
		return handling.failed === recordKey(this.row) ? handling.driveError : '';
	}

	get main() {
		return this.state!.settings.filter((item) => handlingSetting(item)?.isMain);
	}

	get isChanged() {
		return this.state!.settings.some(isHandlingChanged);
	}

	get results() {
		return this.main.map((item) => {
			const { label } = handlingSetting(item)!;
			const reached = item.measured ?? item.value;
			return {
				label,
				value: handlingText(item, reached),
				differs: isHandlingChanged({ ...item, value: reached })
			};
		});
	}

	get remark() {
		if (this.state!.fit === 'closest') return 'This is as close as the vehicle gets.';
		if (this.state!.isMeasured) return 'Measured with these settings.';
		return this.isChanged || !this.state!.isExact
			? 'Calculated. Start a test drive to measure it.'
			: 'Same as the original.';
	}

	start() {
		if (!this.isBusy) startTestDrive(this.row);
	}

	mounted() {
		this.draw();
	}

	@Watch('state')
	async draw() {
		await this.$nextTick();
		const canvas = this.$refs.chart as HTMLCanvasElement | undefined;
		if (!canvas) return;
		const { points, stockPoints } = this.state!;
		drawChart(canvas, {
			xMax: Math.max(...[...points, ...stockPoints].map(([time]) => time), 1),
			xUnit: ' s',
			points,
			compare: stockPoints,
			yMin: 0
		});
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.drive {
	display: flex;
	height: 100%;
	padding: 8px 12px 0;
	box-sizing: border-box;
	overflow: hidden;
}
.left {
	flex: 0 0 200px;
	margin-right: 14px;
}
.left .button {
	justify-content: center;
	margin-bottom: 6px;
}
.result {
	display: flex;
	align-items: center;
	min-height: 22px;
}
.own {
	color: #65b5ed;
}
.progress {
	height: 4px;
	background-color: #15181b;
}
.done {
	height: 100%;
	background-color: #65b5ed;
}
.plot {
	flex: 1 1 auto;
	display: flex;
	flex-direction: column;
	min-width: 0;
	padding-bottom: 8px;
}
.caption {
	display: flex;
	flex: 0 0 auto;
	flex-wrap: wrap;
	min-height: 22px;
	color: #abb3bd;
	white-space: nowrap;
}
.caption > span {
	margin-right: 4px;
}
.this {
	color: #65b5ed;
}
.stock {
	color: #e08a4f;
}
canvas {
	flex: 1 1 auto;
	width: 100%;
	min-height: 0;
}
</style>
