<template>
	<div class="chart">
		<div class="line">
			<template v-if="other">
				<span class="key" :style="{ backgroundColor: curveColor }"></span>
				<span>{{ name }}</span>
				<span class="key" :style="{ backgroundColor: compareColor }"></span>
				<span>{{ nameOf(otherRow) }}, fired from this weapon</span>
			</template>
			<span v-else>{{ name }}</span>
		</div>
		<Picker
			class="compare"
			label="Compare with"
			:current="otherRow ? nameOf(otherRow) : 'Nothing'"
			:value="otherKey"
			:options="otherOptions"
			@input="compare"
		/>
		<div v-if="ammunition.tick && round" class="plots">
			<div class="plot">
				<div v-show="flights.length" class="muted">Fired level by {{ shooter }}, without obstacles</div>
				<canvas v-show="flights.length" ref="flight" width="900" height="250"></canvas>
				<div v-for="text in outcomes" :key="text">{{ text }}</div>
			</div>
			<div class="plot">
				<div v-show="damages.length" class="muted">{{ damageCaption }}</div>
				<canvas v-show="damages.length" ref="damage" width="900" height="250"></canvas>
				<div v-for="text in explosions" :key="text">{{ text }}</div>
			</div>
		</div>
		<div v-else class="muted">Reading the ammunition...</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { compareColor, curveColor, drawChart } from '@/script/modules/Chart';
import {
	ammunition,
	flightOf,
	hitDamage,
	launchVelocity,
	pointAt,
	readAmmunition,
	roundOf,
	roundType,
	unpredictable
} from '@/script/modules/Ammunition';
import type { Flight } from '@/script/modules/Ammunition';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { currentValue, follow, readLink, referenceAt } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';

interface Round {
	projectile: Owner;
	explosion: Owner | null;
}

type Curve = [number, number][];

function short(value: number) {
	return String(Number(value.toFixed(value < 10 ? 2 : 1)));
}

async function withExplosion(projectile: Owner): Promise<Round> {
	return Object.freeze({ projectile, explosion: await follow(projectile, 'Explosion') });
}

// The flight and damage of the round that a gun fires, beside those of one other round.
@Component({ components: { Picker } })
export default class AmmunitionChart extends Vue {
	@Prop({ required: true }) projectile!: Owner | null;
	// The record that says whether the gun steers its projectiles.
	@Prop({ required: true }) gun!: Owner;
	// Reads a field of the firing function.
	@Prop({ required: true }) value!: (field: string) => unknown;
	// How far above the ground the round starts.
	@Prop({ required: true }) height!: number;
	@Prop({ required: true }) shooter!: string;
	@Prop({ type: Function, default: (row: GameplayRow) => row.name }) nameOf!: (row: GameplayRow) => string;

	ammunition = ammunition;
	curveColor = curveColor;
	compareColor = compareColor;
	round: Round | null = null;
	// The launcher steers its projectiles.
	steers = false;
	otherKey = '';
	other: Round | null = null;

	get explosionReference() {
		return this.projectile && JSON.stringify(currentValue(this.projectile, 'Explosion'));
	}

	@Watch('projectile', { immediate: true })
	@Watch('explosionReference')
	async readRound() {
		const { projectile } = this;
		if (!projectile) {
			this.round = null;
			return;
		}
		if (!roundOf(projectile) || !ammunition.tick) readAmmunition().catch(() => undefined);
		const round = await withExplosion(projectile);
		const launcher = await follow(this.gun, 'CustomWeaponType');
		if (projectile !== this.projectile) return;
		this.round = round;
		this.steers =
			!!launcher &&
			!!referenceAt(launcher, 'LockingController') &&
			['IsHoming', 'IsGuided', 'IsGuidedWhenZoomed'].some((field) => currentValue(launcher, field));
	}

	get name() {
		const row = roundOf(this.projectile!);
		return row ? this.nameOf(row) : 'This ammunition';
	}

	get otherRow() {
		return ammunition.rounds?.find((row) => row.instance === this.otherKey);
	}

	get otherOptions(): PickerOption[] | null {
		const rows = ammunition.rounds?.map((row) => ({ key: row.instance, label: this.nameOf(row), title: row.path }));
		return rows ? [{ key: '', label: 'Nothing' }, ...rows] : null;
	}

	async compare(key: string) {
		this.otherKey = key;
		this.other = null;
		const row = this.otherRow;
		if (!row) return;
		const projectile = await readLink({
			role: '',
			name: row.name,
			path: row.path,
			partition: row.dataPartition || row.partition,
			instance: row.data || row.instance
		});
		const other = projectile && (await withExplosion(projectile));
		if (key === this.otherKey) this.other = other;
	}

	get rounds() {
		return [this.round, this.other].filter(Boolean) as Round[];
	}

	get velocity() {
		return launchVelocity(this.value);
	}

	reason(round: Round) {
		if (this.steers && roundType(round.projectile) === 'missile') return 'This weapon steers it to a target.';
		return unpredictable(round.projectile);
	}

	get predicted(): (Flight | null)[] {
		const { tick } = ammunition;
		return this.rounds.map((round) =>
			!tick || this.reason(round) ? null : flightOf(round.projectile, this.velocity, tick, this.height)
		);
	}

	get flights() {
		return this.predicted.filter(Boolean) as Flight[];
	}

	label(index: number, text: string) {
		return this.other ? (index ? this.otherRow!.name : this.name) + ': ' + text : text;
	}

	get outcomes() {
		return this.rounds.map((round, i) => {
			const flight = this.predicted[i];
			if (!flight) return this.label(i, 'Check in Play. ' + this.reason(round));
			const last = flight.points[flight.points.length - 1];
			if (roundType(round.projectile) === 'bullet') {
				const time = this.velocity.forward > 0 ? 100 / this.velocity.forward : 0;
				const { height } = pointAt(flight, time);
				return this.label(i, `${height > 0 ? 'Rises' : 'Drops'} ${short(Math.abs(height))} m at 100 m`);
			}
			const where = `after ${short(last.time)} s, ${short(last.distance)} m away`;
			if (flight.end === 'ground') return this.label(i, 'Hits flat ground ' + where);
			if (flight.end === 'rest') {
				const fuse = Number(currentValue(round.projectile, 'TimeToLive'));
				return this.label(i, `Stops on flat ground ${where}. Its time ends after ${short(fuse)} s`);
			}
			return this.label(i, 'Its time ends ' + where);
		});
	}

	get damageCaption() {
		const count = Number(this.value('Shot.NumberOfBulletsPerShell'));
		return count > 1 ? `Damage of a hit by one of the ${count} projectiles` : 'Damage of a hit';
	}

	get damaging() {
		return this.rounds.map(({ projectile }) => hitDamage(projectile, 0) > 0);
	}

	get damageReach() {
		const falloffs = this.rounds
			.filter(({ projectile }) => roundType(projectile) === 'bullet')
			.map(({ projectile }) => Number(currentValue(projectile, 'DamageFalloffEndDistance')) * 1.4);
		return Math.max(10, ...falloffs);
	}

	damageCurve({ projectile }: Round): Curve {
		if (roundType(projectile) !== 'bullet')
			return [0, this.damageReach].map((distance) => [distance, hitDamage(projectile, distance)]);
		const start = Number(currentValue(projectile, 'DamageFalloffStartDistance'));
		const end = Number(currentValue(projectile, 'DamageFalloffEndDistance'));
		return [0, start, Math.max(start, end), this.damageReach].map((distance) => [
			distance,
			hitDamage(projectile, distance)
		]);
	}

	get damages() {
		return this.rounds.filter((_, i) => this.damaging[i]).map((round) => this.damageCurve(round));
	}

	get explosions() {
		return this.rounds.flatMap(({ projectile, explosion }, i) => {
			const texts: string[] = [];
			if (!this.damaging[i]) texts.push(this.label(i, 'No damage from the hit itself'));
			if (explosion) {
				const value = (field: string) => short(Number(currentValue(explosion, field)));
				texts.push(
					this.label(
						i,
						`Explosion: ${value('BlastDamage')} up to ${value('InnerBlastRadius')} m, ` +
							`then less, none from ${value('BlastRadius')} m`
					)
				);
			} else if (roundType(projectile) !== 'bullet') {
				texts.push(this.label(i, 'No explosion'));
			}
			return texts;
		});
	}

	mounted() {
		this.draw();
	}

	@Watch('flights')
	@Watch('damages')
	draw() {
		this.$nextTick(() => {
			const flight = this.$refs.flight as HTMLCanvasElement | undefined;
			if (!flight) return;
			// The first curve is the weapon's own, unless only the other one can be drawn.
			const draw = (canvas: HTMLCanvasElement, curves: Curve[], own: boolean, yMin?: number, yUnit = '') => {
				if (!curves.length) return;
				const [points, compare] = own ? curves : [[], curves[0]];
				const xMax = Math.max(1, ...curves.flat().map((point) => point[0]));
				drawChart(canvas, { xMax, points, compare, yMin, yUnit });
			};
			const paths = this.flights.map(({ points }) => points.map(({ distance, height }) => [distance, height]));
			draw(flight, paths as Curve[], !!this.predicted[0], undefined, ' m');
			draw(this.$refs.damage as HTMLCanvasElement, this.damages, this.damaging[0], 0);
		});
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.chart {
	position: relative;
	display: flex;
	flex-direction: column;
	height: 100%;
	padding: 6px 12px;
	box-sizing: border-box;
	font-size: 13px;
}
.line {
	flex: 0 0 24px;
	display: flex;
	align-items: center;
}
.key {
	width: 14px;
	height: 3px;
	margin: 0 6px 0 0;
}
.line span + .key {
	margin-left: 16px;
}
.compare {
	position: absolute;
	top: 4px;
	right: 12px;
	width: 400px;
	z-index: 1;
}
.compare ::v-deep .list {
	max-height: 100px;
}
.plots {
	flex: 1 1 0;
	display: flex;
	min-height: 0;
}
.plot {
	flex: 1 1 0;
	display: flex;
	flex-direction: column;
	min-width: 0;
	margin-right: 8px;
	line-height: 17px;
}
canvas {
	flex: 1 1 0;
	width: 100%;
	min-height: 0;
}
</style>
