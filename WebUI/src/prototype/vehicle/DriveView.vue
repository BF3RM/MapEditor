<template>
	<div class="play" :class="{ full: prototype.play === 'game' }" @mousedown.stop="mouseDown">
		<canvas ref="canvas"></canvas>
		<div v-if="hud.gun" class="cross"></div>
		<div class="hud">
			<div class="hud-name">{{ own.name }}{{ original ? ' (original)' : '' }}</div>
			<div v-if="source.move !== 'fixed'" class="speed">{{ hud.speed }} <span>km/h</span></div>
			<div v-if="flies">{{ hud.height }} m up</div>
			<div v-if="hud.gun">{{ hud.gun }}</div>
		</div>
		<div class="seats">
			<div v-for="(seat, i) in own.seats" :key="seat.id" :class="{ on: i === hud.seat }">
				F{{ i + 1 }} {{ seat.name }}
			</div>
		</div>
		<div v-if="hud.hit" class="hit">{{ hud.hit }}</div>
		<div class="keys">
			<template v-if="prototype.play === 'game'">
				{{ controls }} C changes the view, R goes back to the start, Q compares with the original. Shift+F1 to
				edit, Esc to stop.
			</template>
			<template v-else>{{ status }}</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import * as THREE from 'three';
import { assemble } from './assembly';
import type { Parts } from './assembly';
import type { Values } from './data';
import { addLights } from './models';
import { push } from './simulation';
import { gunOf, gunValue, prototype, resumePlay, sourceOf, stockVehicle, vehicle } from './state';

interface Shot {
	mesh: THREE.Object3D;
	velocity: THREE.Vector3;
	left: number;
	damage: number;
}

const start = { side: 0, forward: 0 };
const targetPlaces = [
	[-14, 60],
	[0, 90],
	[18, 70],
	[-30, 130],
	[34, 150]
];

// Stands in for Play in the loaded level: a small field where the author sits in the vehicle at once.
@Component
export default class DriveView extends Vue {
	prototype = prototype;
	original = false;
	hud = { speed: 0, height: 0, seat: 0, gun: '', hit: '' };

	private world = Object.freeze({
		scene: new THREE.Scene(),
		camera: new THREE.PerspectiveCamera(55, 1, 0.2, 900),
		body: new THREE.Group(),
		grid: new THREE.Group(),
		targets: [] as THREE.Mesh[]
	});
	private run = Object.freeze({
		value: {
			renderer: null as THREE.WebGLRenderer | null,
			parts: null as Parts | null,
			shots: [] as Shot[],
			keys: {} as Record<string, boolean>,
			frame: 0,
			last: 0,
			speed: 0,
			up: 0,
			heading: 0,
			steer: 0,
			look: { yaw: 0, pitch: 0 },
			behind: true,
			firing: false,
			wait: 0,
			hitTimer: 0
		}
	});

	get source() {
		return sourceOf();
	}

	get own() {
		return this.original ? stockVehicle() : vehicle();
	}

	get values() {
		return { ...this.source.values, ...this.own.values };
	}

	get flies() {
		return this.source.move === 'helicopter' || this.source.move === 'jet';
	}

	get controls() {
		if (this.source.move === 'fixed') return 'Move the mouse to aim, click to fire.';
		return this.flies ? 'W and S fly, A and D turn, Space climbs, Ctrl sinks.' : 'W and S drive, A and D steer.';
	}

	get status() {
		const { putBack, keepsDriving } = prototype;
		if (putBack.length) {
			return (
				putBack.join(', ') + ' changed, so the vehicle went back to the start. Click here to control it again.'
			);
		}
		const now = keepsDriving ? 'It keeps driving. ' : '';
		return now + 'Changes apply right away. Click here to control it again.';
	}

	mounted() {
		document.body.appendChild(this.$el);
		const run = this.run.value;
		run.renderer = new THREE.WebGLRenderer({ canvas: this.$refs.canvas as HTMLCanvasElement, antialias: true });
		this.buildField();
		this.spawn();
		window.addEventListener('keydown', this.keyDown, true);
		window.addEventListener('keyup', this.keyUp, true);
		window.addEventListener('mousemove', this.look);
		window.addEventListener('mouseup', this.mouseUp);
		window.addEventListener('resize', this.place);
		this.capture();
		run.last = performance.now();
		run.frame = requestAnimationFrame(this.tick);
	}

	beforeDestroy() {
		cancelAnimationFrame(this.run.value.frame);
		this.run.value.renderer!.dispose();
		window.removeEventListener('keydown', this.keyDown, true);
		window.removeEventListener('keyup', this.keyUp, true);
		window.removeEventListener('mousemove', this.look);
		window.removeEventListener('mouseup', this.mouseUp);
		window.removeEventListener('resize', this.place);
		if (document.pointerLockElement) document.exitPointerLock();
		this.$el.remove();
	}

	buildField() {
		const { scene, body, grid, targets } = this.world;
		scene.background = new THREE.Color(0x9db4c6);
		scene.fog = new THREE.Fog(0x9db4c6, 150, 700);
		addLights(scene);
		const water = this.source.move === 'boat';
		const ground = new THREE.Mesh(
			new THREE.PlaneGeometry(3000, 3000),
			new THREE.MeshStandardMaterial({ color: water ? 0x2f5262 : 0x5f5d4e, roughness: 1 })
		);
		ground.rotation.x = -Math.PI / 2;
		const line = water ? 0x41697b : 0x48473c;
		grid.add(new THREE.GridHelper(600, 60, line, line));
		scene.add(ground, grid, body);
		for (const [side, forward] of targetPlaces) {
			const target = new THREE.Mesh(
				new THREE.BoxGeometry(2, 2, 2),
				new THREE.MeshStandardMaterial({ color: 0xc8553d, roughness: 0.8 })
			);
			target.position.set(side, 1, forward);
			targets.push(target);
			scene.add(target);
		}
	}

	@Watch('prototype.spawned')
	spawn() {
		const run = this.run.value;
		const { body } = this.world;
		Object.assign(run, { speed: 0, up: 0, heading: 0, steer: 0, look: { yaw: 0, pitch: 0 } });
		body.position.set(start.side, this.flies ? 12 : 0, start.forward);
		if (this.hud.seat >= this.own.seats.length) this.hud.seat = 0;
		this.build();
	}

	@Watch('original')
	build() {
		const run = this.run.value;
		const { body } = this.world;
		body.clear();
		run.parts = assemble(this.own);
		body.add(run.parts.root);
		this.enter(Math.min(this.hud.seat, this.own.seats.length - 1));
	}

	enter(index: number) {
		const seat = this.own.seats[index];
		if (!seat) return;
		const run = this.run.value;
		this.hud.seat = index;
		run.look = { yaw: 0, pitch: 0 };
		run.behind = !!(seat.values.behind ?? seat.base.behind);
		const gun = seat.guns.find((item) => item.gun !== 'horn');
		this.hud.gun = gun ? gunOf(gun).name : '';
		// The player's own body would be in the way of the view.
		const figure = run.parts!.root.getObjectByName('seat:' + seat.id);
		run.parts!.root.children.forEach((item) => item.name.startsWith('seat:') && (item.visible = true));
		if (figure && !run.behind) figure.visible = false;
	}

	@Watch('prototype.play')
	place() {
		const element = this.$el as HTMLElement;
		const area = document.querySelector('.vehicle-viewport')!.getBoundingClientRect();
		const full = prototype.play === 'game';
		element.style.left = (full ? 0 : area.left) + 'px';
		element.style.top = (full ? 0 : area.top) + 'px';
		element.style.width = (full ? window.innerWidth : area.width) + 'px';
		element.style.height = (full ? window.innerHeight : area.height) + 'px';
	}

	capture() {
		this.place();
		const canvas = this.$refs.canvas as HTMLCanvasElement;
		// Browsers can refuse the pointer lock. Mouse movement still turns the view without it.
		Promise.resolve(canvas.requestPointerLock() as unknown).catch(() => undefined);
	}

	keyDown(event: KeyboardEvent) {
		const run = this.run.value;
		const playing = prototype.play === 'game';
		const seat = playing && !event.shiftKey && /^F([1-8])$/.exec(event.key);
		if (event.key === 'F1' && event.shiftKey) {
			prototype.keepsDriving = Math.abs(run.speed) > 2;
			prototype.play = 'edit';
			run.keys = {};
			run.firing = false;
			if (document.pointerLockElement) document.exitPointerLock();
		} else if (event.key === 'Escape') {
			prototype.play = '';
		} else if (!playing) {
			return;
		} else if (seat) {
			this.enter(Number(seat[1]) - 1);
		} else if (event.code === 'KeyC') {
			run.behind = !run.behind;
			const figure = run.parts!.root.getObjectByName('seat:' + this.own.seats[this.hud.seat]?.id);
			if (figure) figure.visible = run.behind;
		} else if (event.code === 'KeyR') {
			this.spawn();
		} else if (event.code === 'KeyQ' && !event.repeat) {
			this.original = !this.original;
		} else {
			run.keys[event.code] = true;
		}
		event.preventDefault();
		event.stopImmediatePropagation();
	}

	keyUp(event: KeyboardEvent) {
		this.run.value.keys[event.code] = false;
	}

	mouseDown(event: MouseEvent) {
		event.preventDefault();
		if (prototype.play === 'edit') {
			resumePlay();
			this.capture();
			return;
		}
		if (event.button === 0) this.run.value.firing = true;
	}

	mouseUp() {
		this.run.value.firing = false;
	}

	look(event: MouseEvent) {
		if (prototype.play !== 'game') return;
		const { look } = this.run.value;
		const seat = this.own.seats[this.hud.seat];
		if (!seat) return;
		const limit = (key: string) => (Number(seat.values[key] ?? seat.base[key]) * Math.PI) / 180;
		const round = limit('left') >= Math.PI && limit('right') >= Math.PI;
		look.yaw -= event.movementX * 0.0022;
		if (!round) look.yaw = Math.max(-limit('right'), Math.min(limit('left'), look.yaw));
		look.pitch = Math.max(-limit('down'), Math.min(limit('up'), look.pitch - event.movementY * 0.0022));
	}

	drive(delta: number) {
		if (this.source.move === 'fixed') return;
		const run = this.run.value;
		const { body } = this.world;
		const { keys } = run;
		const { move } = this.source;
		const values = this.values as Values;
		const read = (key: string) => Number(values[key]) || 0;
		const held = prototype.play === 'edit' && prototype.keepsDriving;
		const gas = held ? 1 : (keys.KeyW ? 1 : 0) - (keys.KeyS ? 1 : 0);
		const wheel = held ? 0.7 : (keys.KeyA ? 1 : 0) - (keys.KeyD ? 1 : 0);
		run.steer += (wheel - run.steer) * Math.min(1, delta * 6);

		const top = read('topSpeed') / 3.6;
		const { real } = push(move, values as Record<string, number>, this.own.axles);
		const limit = gas < 0 ? (read('reverse') || 40) / 3.6 : top;
		const brakes = ((read('brakes') || 40) / 100) * 7;
		if (gas && Math.sign(gas) !== -Math.sign(Math.round(run.speed))) {
			run.speed += gas * real * delta * Math.max(0, 1 - Math.pow(Math.abs(run.speed) / limit, 6));
		} else {
			const slows = (gas ? brakes : 1.5) * delta;
			run.speed = Math.abs(run.speed) < slows ? 0 : run.speed - Math.sign(run.speed) * slows;
		}
		if (Math.abs(run.speed) > limit) run.speed -= Math.sign(run.speed) * 6 * delta;

		if (move === 'wheels' || move === 'boat') {
			const grip = ((read('grip') || 100) / 100) * 8;
			const radius = Math.max(read('turning') / 2, run.speed ** 2 / grip);
			run.heading += (run.steer * run.speed * delta) / radius;
		} else {
			const turn = ((read('spin') || read('yawRate')) * Math.PI) / 180;
			run.heading += run.steer * turn * delta;
		}
		if (this.flies) {
			const climbs = (keys.Space ? 1 : 0) - (keys.ControlLeft ? 1 : 0);
			run.up += (climbs * read('climb') - run.up) * Math.min(1, delta / Math.max(0.1, read('answer')));
			body.position.y = Math.max(0, body.position.y + run.up * delta);
		} else if (move === 'boat') {
			body.position.y = -read('floats') / 100 - 0.1;
		}
		body.position.x += Math.sin(run.heading) * run.speed * delta;
		body.position.z += Math.cos(run.heading) * run.speed * delta;
		// The lines follow in steps of their distance, so they never end.
		this.world.grid.position.set(
			Math.round(body.position.x / 10) * 10,
			0.06,
			Math.round(body.position.z / 10) * 10
		);
		const lean = this.flies ? 0.35 : 0.05;
		body.rotation.set(
			this.flies ? (run.speed / Math.max(1, top)) * 0.25 : 0,
			run.heading,
			-run.steer * lean * Math.min(1, Math.abs(run.speed) / 10),
			'YXZ'
		);

		for (const item of run.parts!.wheels) {
			if (item.steers) item.object.rotation.y = run.steer * 0.5;
			item.object.children[0].rotation.x += (run.speed * delta) / 0.45;
		}
		run.parts!.rotors.forEach((rotor, i) => (i ? rotor.rotateX(delta * 30) : (rotor.rotation.y += delta * 22)));
	}

	aim() {
		const run = this.run.value;
		const seat = this.own.seats[this.hud.seat];
		if (!seat) return;
		for (const gun of run.parts!.guns.filter((item) => item.seat === seat.id)) {
			gun.object.rotation.set(-run.look.pitch, run.look.yaw, 0, 'YXZ');
		}
	}

	fire(delta: number) {
		const run = this.run.value;
		run.wait -= delta;
		const seat = this.own.seats[this.hud.seat];
		const gun = seat?.guns.find((item) => item.gun !== 'horn');
		if (!run.firing || !gun || run.wait > 0) return;
		run.wait = 60 / Number(gunValue(gun, 'rate'));
		const { scene, camera } = this.world;
		const mount = run.parts!.guns.find((item) => item.seat === seat.id && item.object.name.endsWith('/' + gun.id));
		const from = mount!.object.localToWorld(new THREE.Vector3(0, 0, 1.3));
		const big = Number(gunValue(gun, 'blast')) > 0;
		const mesh = new THREE.Mesh(
			new THREE.SphereGeometry(big ? 0.12 : 0.05, 8, 6),
			new THREE.MeshBasicMaterial({ color: 0xffe2a0 })
		);
		mesh.position.copy(from);
		scene.add(mesh);
		const aimed = camera.position.clone().add(camera.getWorldDirection(new THREE.Vector3()).multiplyScalar(120));
		const velocity = aimed
			.sub(from)
			.normalize()
			.multiplyScalar(Number(gunValue(gun, 'speed')));
		const damage = Number(gunValue(gun, 'damage')) + (Number(gunValue(gun, 'blast')) || 0);
		run.shots.push({ mesh, velocity, left: 3, damage });
	}

	moveShots(delta: number) {
		const run = this.run.value;
		const { scene, targets } = this.world;
		const ray = new THREE.Raycaster();
		run.shots = run.shots.filter((shot) => {
			const step = shot.velocity.clone().multiplyScalar(delta);
			ray.set(shot.mesh.position, step.clone().normalize());
			ray.far = step.length();
			const hit = ray.intersectObjects(targets, false)[0];
			shot.left -= delta;
			shot.mesh.position.add(step);
			if (hit) {
				const before = run.hitTimer > 0 ? parseInt(this.hud.hit, 10) : 0;
				this.hud.hit = before + shot.damage + ' damage';
				run.hitTimer = 0.9;
			}
			if (!hit && shot.left > 0 && shot.mesh.position.y > 0) return true;
			scene.remove(shot.mesh);
			return false;
		});
		run.hitTimer -= delta;
		if (run.hitTimer <= 0) this.hud.hit = '';
	}

	tick(now: number) {
		const run = this.run.value;
		const delta = Math.min(0.05, (now - run.last) / 1000);
		run.last = now;
		this.drive(delta);
		this.aim();
		this.draw();
		this.fire(delta);
		this.moveShots(delta);
		this.hud.speed = Math.round(Math.abs(run.speed) * 3.6);
		this.hud.height = Math.round(this.world.body.position.y);
		run.frame = requestAnimationFrame(this.tick);
	}

	placeCamera() {
		const run = this.run.value;
		const { camera, body } = this.world;
		const seat = this.own.seats[this.hud.seat] || this.own.seats[0];
		body.updateMatrixWorld();
		const read = (key: string, fallback: number) => Number(seat?.values[key] ?? seat?.base[key] ?? fallback);
		if (seat && !run.behind) {
			camera.fov = read('view', 55);
			camera.position.copy(body.localToWorld(new THREE.Vector3(seat.eye.side, seat.eye.up, seat.eye.forward)));
			camera.rotation.set(run.look.pitch, run.heading + run.look.yaw + Math.PI, 0, 'YXZ');
			return;
		}
		camera.fov = 60;
		const distance = read('distance', 9) * 1.15;
		const yaw = run.heading + run.look.yaw;
		const pitch = Math.max(0.05, 0.25 - run.look.pitch);
		const target = body.position.clone().add(new THREE.Vector3(0, 1.8, 0));
		const back = new THREE.Vector3(Math.sin(yaw), 0, Math.cos(yaw)).multiplyScalar(-Math.cos(pitch) * distance);
		camera.position
			.copy(target)
			.add(back)
			.add(new THREE.Vector3(0, Math.sin(pitch) * distance, 0));
		camera.lookAt(target);
	}

	draw() {
		const run = this.run.value;
		const { scene, camera } = this.world;
		const width = this.$el.clientWidth;
		const height = this.$el.clientHeight;
		if (!width || !height) return;
		const size = run.renderer!.getSize(new THREE.Vector2());
		if (size.x !== width || size.y !== height) run.renderer!.setSize(width, height, false);
		this.placeCamera();
		camera.aspect = width / height;
		camera.updateProjectionMatrix();
		run.renderer!.render(scene, camera);
	}
}
</script>
<style lang="scss" scoped>
.play {
	position: fixed;
	z-index: 900;
	overflow: hidden;
	color: #f2f6fb;
	font-size: 13px;
	user-select: none;
}
.play.full {
	cursor: none;
}
canvas {
	width: 100%;
	height: 100%;
}
.cross {
	position: absolute;
	top: 50%;
	left: 50%;
	width: 6px;
	height: 6px;
	margin: -3px 0 0 -3px;
	border-radius: 3px;
	background-color: rgba(255, 255, 255, 0.85);
}
.hud {
	position: absolute;
	right: 24px;
	bottom: 20px;
	text-align: right;
	text-shadow: 0 1px 3px #000;
}
.hud-name {
	font-size: 14px;
}
.speed {
	font-size: 34px;
	font-weight: 700;
}
.speed span {
	font-size: 18px;
	font-weight: 400;
}
.seats {
	position: absolute;
	top: 16px;
	right: 24px;
	text-align: right;
	line-height: 20px;
	color: #d4d8dd;
	text-shadow: 0 1px 3px #000;
}
.seats .on {
	color: #fff;
	font-weight: 700;
}
.hit {
	position: absolute;
	top: 40%;
	left: 0;
	width: 100%;
	text-align: center;
	font-size: 16px;
	font-weight: 700;
	text-shadow: 0 1px 3px #000;
}
.keys {
	position: absolute;
	left: 16px;
	bottom: 16px;
	max-width: 60%;
	padding: 6px 10px;
	background-color: rgba(20, 23, 26, 0.75);
	border-radius: 3px;
	line-height: 18px;
}
</style>
