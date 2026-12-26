<template>
	<div class="flight">
		<div v-if="error" class="hint">{{ error }}</div>
		<div v-else-if="!shot" class="hint">Reading launch data...</div>
		<template v-else>
			<div class="controls">
				<div class="title">
					<span
						class="explained"
						title="For a level shot at full power by a shooter who stands still. Without attachments, spread, obstacles and random fuse time. Heights are measured from the launch point and have their own scale. The chart ends at the normal lifetime of the projectile."
						>Bullet flight</span
					>
				</div>
				<span>{{ source }}, {{ format(shot.speed) }} m/s</span>
				<div v-if="canUseWeapon" class="action" @click="standalone = !standalone">
					{{ standalone ? 'Use weapon speed' : 'Use ammunition speed' }}
				</div>
			</div>
			<div v-if="otherAmmunition" class="hint">
				{{ launcher.name }} now fires other ammunition, so the chart uses the speed of the ammunition.
			</div>
			<div v-if="!(shot.forward > 0)" class="hint">This shot has no forward speed.</div>
			<template v-else>
				<canvas
					ref="plot"
					title="Click or drag to pick a distance"
					width="960"
					height="360"
					@mousedown="pick"
					@mousemove="drag"
				></canvas>
				<div class="controls">
					<div v-if="!shot.instant" class="action" @click="togglePlay">{{ playing ? 'Pause' : 'Play' }}</div>
					<label class="distance">
						<span>Distance</span>
						<input
							type="number"
							min="0"
							:max="shot.range"
							:value="format(distance)"
							@change="setDistance($event.target)"
							@keydown.enter="$event.target.blur()"
						/>
						<span>m</span>
					</label>
					<span v-if="shot.instant">Instant hit</span>
					<span v-else>Time {{ format(point.time) }} s</span>
					<span>{{ point.y <= 0 ? 'Drop' : 'Rise' }} {{ format(Math.abs(point.y)) }} m</span>
					<span v-if="shot.side"
						>{{ point.side > 0 ? 'Left' : 'Right' }} {{ format(Math.abs(point.side)) }} m</span
					>
				</div>
			</template>
		</template>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { GameplayLink } from '@/script/modules/Gameplay';
import { currentValue, follow, readLink, sameInstance } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { launchVelocity } from '@/script/modules/Ammunition';
import { chartLeft, chartRight, drawChart } from '@/script/modules/Chart';

interface Shot {
	// Launch velocity in m/s: forward along the aim, up, and to the left.
	forward: number;
	up: number;
	side: number;
	speed: number;
	instant: boolean;
	gravity: number;
	lifetime: number;
	// FirstFrameTravelDistance as seconds of flight at the launch speed.
	first: number;
	// Forward distance at the end of the lifetime.
	range: number;
}

function launch(data: Owner, gun: Owner | null): Shot {
	const velocity = gun
		? launchVelocity((field) => currentValue(gun, field))
		: { forward: Number(currentValue(data, 'InitialSpeed')), up: 0, side: 0 };
	const { forward, up, side } = velocity;
	const speed = Math.sqrt(forward * forward + up * up + side * side);
	const instant = !!currentValue(data, 'InstantHit');
	const gravity = Number(currentValue(data, 'Gravity')) || 0;
	const timeToLive = Number(currentValue(data, 'TimeToLive'));
	// A bullet without a lifetime flies this many seconds.
	const lifetime = timeToLive > 0.000001 ? timeToLive : 1024;
	const extra = instant ? 0 : Number(currentValue(data, 'FirstFrameTravelDistance')) || 0;
	const first = speed > 0 ? extra / speed : 0;
	return { forward, up, side, speed, instant, gravity, lifetime, first, range: forward * (lifetime + first) };
}

// A bullet moves under constant gravity over the elapsed time, after FirstFrameTravelDistance along the
// launch velocity at time 0. An instant hit is one ray without gravity.
function sample(shot: Shot, distance: number) {
	const travel = distance / shot.forward;
	const time = shot.instant ? 0 : Math.max(0, travel - shot.first);
	const fall = 0.5 * shot.gravity * time * time;
	return { time, y: shot.up * travel + fall, side: shot.side * travel };
}

const curveSamples = 200;

@Component
export default class BulletFlight extends Vue {
	// The ammunition data when the document is ammunition. A weapon document follows its primary fire instead.
	@Prop() projectile?: Owner;
	@Prop() launcher?: GameplayLink;
	primary: Owner | null = null;
	bullet: Owner | null = null;
	standalone = false;
	requested = 100;
	error = '';
	playing = false;
	playTime = 0;
	playClock = 0;
	playTimer = 0;

	@Watch('launcher', { immediate: true })
	async load() {
		const launcher = this.launcher;
		this.error = '';
		this.standalone = false;
		this.primary = null;
		this.bullet = null;
		if (!launcher) return;
		try {
			const primary = await readLink(launcher);
			if (launcher !== this.launcher) return;
			this.primary = primary;
			if (!primary) this.error = 'The primary fire of ' + launcher.name + " isn't loaded.";
		} catch (error) {
			if (launcher === this.launcher) this.error = String(error);
		}
	}

	get ammunitionRef() {
		const ref = this.primary && (currentValue(this.primary, 'Shot.ProjectileData') as RefValue | null);
		return ref ? ref.partition + '/' + ref.instance : '';
	}

	@Watch('ammunitionRef', { immediate: true })
	async loadBullet() {
		const primary = this.primary;
		if (!primary || this.projectile) return;
		const ref = this.ammunitionRef;
		try {
			const data = await follow(primary, 'Shot.ProjectileData');
			if (ref !== this.ammunitionRef || primary !== this.primary) return;
			this.bullet = data;
			this.error = data?.instance.typeName === 'BulletEntityData' ? '' : 'The primary shot has no loaded bullet.';
		} catch (error) {
			this.error = String(error);
		}
	}

	// An ammunition document opened from a weapon, whose primary fire was then pointed at other ammunition.
	get otherAmmunition() {
		return (
			!!this.projectile &&
			!!this.primary &&
			!sameInstance(currentValue(this.primary, 'Shot.ProjectileData'), this.projectile)
		);
	}

	get canUseWeapon() {
		return !!this.projectile && !!this.primary && !this.otherAmmunition;
	}

	get gun() {
		return this.primary && !this.standalone && !this.otherAmmunition ? this.primary : null;
	}

	get source() {
		return this.gun ? this.launcher!.name + ' primary fire' : 'Ammunition default';
	}

	get shot() {
		const data = this.projectile || this.bullet;
		if (!data || (this.launcher && !this.primary)) return null;
		return launch(data, this.gun);
	}

	get distance() {
		return Math.min(this.requested, this.shot?.range || 0);
	}

	get point() {
		const shot = this.shot;
		return shot ? sample(shot, this.distance) : { time: 0, y: 0, side: 0 };
	}

	format(value: number) {
		return Number(value.toFixed(3));
	}

	setDistance(input: HTMLInputElement) {
		const value = Number(input.value);
		if (input.value && Number.isFinite(value)) this.requested = Math.max(0, Math.min(this.shot!.range, value));
		input.value = String(this.format(this.distance));
	}

	pick(event: MouseEvent) {
		const canvas = this.$refs.plot as HTMLCanvasElement;
		const rect = canvas.getBoundingClientRect();
		const x = ((event.clientX - rect.left) / rect.width) * canvas.width;
		this.pause();
		this.requested =
			this.shot!.range * Math.max(0, Math.min(1, (x - chartLeft) / (canvas.width - chartLeft - chartRight)));
	}

	drag(event: MouseEvent) {
		if (event.buttons === 1) this.pick(event);
	}

	togglePlay() {
		if (this.playing) {
			this.pause();
			return;
		}
		const shot = this.shot!;
		this.playTime = this.distance >= shot.range ? 0 : this.point.time;
		this.playClock = Date.now();
		this.playing = true;
		this.playTimer = window.setInterval(this.advance, 33);
		this.advance();
	}

	pause() {
		this.playing = false;
		window.clearInterval(this.playTimer);
	}

	// Moves the marker at the real flight time.
	advance() {
		const shot = this.shot;
		if (!shot || !(shot.forward > 0)) {
			this.pause();
			return;
		}
		const now = Date.now();
		this.playTime += (now - this.playClock) / 1000;
		this.playClock = now;
		this.requested = Math.min(shot.range, shot.forward * (this.playTime + shot.first));
		if (this.requested >= shot.range) this.pause();
	}

	@Watch('shot')
	@Watch('distance')
	draw() {
		this.$nextTick(() => {
			const canvas = this.$refs.plot as HTMLCanvasElement;
			const shot = this.shot;
			if (!canvas || !shot || !(shot.forward > 0)) return;
			const points: [number, number][] = [];
			for (let i = 0; i <= curveSamples; i++) {
				const distance = (shot.range * i) / curveSamples;
				points.push([distance, sample(shot, distance).y]);
			}
			drawChart(canvas, {
				xMax: shot.range,
				points,
				yUnit: ' m',
				marker: [this.distance, this.point.y]
			});
		});
	}

	mounted() {
		this.draw();
	}

	beforeDestroy() {
		this.pause();
	}
}
</script>
<style scoped>
.flight {
	padding: 14px 18px;
}
.controls {
	display: flex;
	align-items: center;
	flex-wrap: wrap;
	min-height: 36px;
}
.controls > * {
	margin-right: 22px;
}
canvas {
	display: block;
	width: 100%;
	max-width: 1152px;
	margin: 8px 0;
	background-color: #1a1d21;
	cursor: crosshair;
}
.title {
	font-weight: 500;
}
.action,
input {
	background: #1e2125;
	border: 1px solid #15181b;
	color: #dfe4ea;
	padding: 4px 8px;
}
.action {
	cursor: pointer;
}
input {
	width: 88px;
}
.distance {
	display: flex;
	align-items: center;
	white-space: nowrap;
}
.distance input {
	margin: 0 6px;
}
.hint {
	color: #abb3bd;
	margin-top: 6px;
}
</style>
