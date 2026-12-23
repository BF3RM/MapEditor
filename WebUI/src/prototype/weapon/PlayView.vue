<template>
	<div class="play" :class="{ full: prototype.play === 'game' }" @mousedown.stop="mouseDown">
		<canvas ref="canvas"></canvas>
		<div class="cross-h"></div>
		<div class="cross-v"></div>
		<div class="hud">
			<div class="hud-name">{{ original ? weapon.source.name + ' (original)' : weapon.name }}</div>
			<div class="hud-ammo">
				{{ hud.loaded }} <span>/ {{ hud.reserve }}</span>
			</div>
		</div>
		<div v-if="hud.hit" class="hit">{{ hud.hit }}</div>
		<div class="keys">
			<template v-if="prototype.play === 'game'">
				Click to fire, R to reload, right mouse to aim, Q to compare with the original. Shift+F1 to edit, Esc to
				stop.
			</template>
			<template v-else>
				{{ waiting }}
			</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import * as THREE from 'three';
import { addLights, buildAttachments, buildModel, handPosition, stackTop } from './models';
import { FiringSimulation, damageAt } from './simulation';
import type { Setup } from './simulation';
import type { ModelKind } from './data';
import { ammoById, currentAmmo, get, modelFor, num, prototype, resumePlay, shownAttachments, weapon } from './state';

interface Shot {
	mesh: THREE.Object3D;
	velocity: THREE.Vector3;
	age: number;
	from: THREE.Vector3;
	setup: Setup;
	spin: number;
}

const targetDistances = [10, 20, 35];

// Stands in for Play in the loaded level: a small range that runs the draft's settings.
@Component
export default class PlayView extends Vue {
	prototype = prototype;
	original = false;
	hud = { loaded: 0, reserve: 0, hit: '' };

	private world = Object.freeze({
		scene: new THREE.Scene(),
		camera: new THREE.PerspectiveCamera(55, 1, 0.01, 300),
		hand: new THREE.Group(),
		targets: [] as THREE.Mesh[],
		walls: [] as THREE.Object3D[],
		marks: [] as THREE.Mesh[]
	});
	private run = Object.freeze({
		value: {
			renderer: null as THREE.WebGLRenderer | null,
			simulation: null as FiringSimulation | null,
			shots: [] as Shot[],
			frame: 0,
			last: 0,
			yaw: 0,
			pitch: 0,
			kick: 0,
			aim: 0,
			aiming: false,
			drawn: '',
			model: null as THREE.Object3D | null,
			loose: null as THREE.Object3D | null,
			hitTimer: 0
		}
	});

	get weapon() {
		return weapon();
	}

	get waiting() {
		if (!prototype.waiting.length) return 'Changes apply right away. Click here to continue playing.';
		return prototype.waiting.join(', ') + ' changed. Click here to continue with a fresh weapon.';
	}

	get setup(): Setup {
		if (this.original) {
			const source = weapon().source;
			const ammo = ammoById(source.ammo);
			return { ...source.values, ...ammo.values, ammoKind: ammo.kind } as unknown as Setup;
		}
		const keys = ['rate', 'preDelay', 'release', 'pump', 'burst', 'minHold', 'capacity', 'magazines', 'reloadTime'];
		keys.push('reloadPartial', 'transfer', 'emptyDelay', 'pellets', 'speed', 'up', 'gravity', 'life', 'damage');
		keys.push('damageFar', 'falloffStart', 'falloffEnd', 'spread', 'recoilUp');
		const setup: Record<string, unknown> = {};
		for (const key of keys) setup[key] = num(key);
		setup.mode = get('mode');
		setup.reloadKind = get('reloadKind');
		setup.autoReload = get('autoReload');
		setup.ammoKind = currentAmmo().kind;
		return setup as unknown as Setup;
	}

	model(): { kind: ModelKind; showsRounds?: boolean } {
		if (this.original) return { kind: weapon().source.model };
		return modelFor(this.run.value.aim > 0.5 ? 'aiming' : 'held')!;
	}

	get canAim() {
		return this.original ? weapon().source.values.aim : get('aim');
	}

	mounted() {
		document.body.appendChild(this.$el);
		const run = this.run.value;
		run.renderer = new THREE.WebGLRenderer({ canvas: this.$refs.canvas as HTMLCanvasElement, antialias: true });
		this.buildRange();
		this.equip();
		window.addEventListener('keydown', this.key, true);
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
		window.removeEventListener('keydown', this.key, true);
		window.removeEventListener('mousemove', this.look);
		window.removeEventListener('mouseup', this.mouseUp);
		window.removeEventListener('resize', this.place);
		if (document.pointerLockElement) document.exitPointerLock();
		this.$el.remove();
	}

	buildRange() {
		const { scene, camera, hand, targets, walls } = this.world;
		scene.background = new THREE.Color(0x9db4c6);
		scene.fog = new THREE.Fog(0x9db4c6, 60, 160);
		addLights(scene);
		const ground = new THREE.Mesh(
			new THREE.PlaneGeometry(240, 240),
			new THREE.MeshStandardMaterial({ color: 0x7d7a68, roughness: 1 })
		);
		ground.rotation.x = -Math.PI / 2;
		const wall = new THREE.Mesh(
			new THREE.BoxGeometry(40, 8, 0.5),
			new THREE.MeshStandardMaterial({ color: 0x8c8478, roughness: 0.95 })
		);
		wall.position.set(0, 4, -50);
		scene.add(ground, wall, new THREE.GridHelper(240, 48, 0x6c6a5b, 0x6c6a5b));
		walls.push(ground, wall);
		targetDistances.forEach((distance, i) => {
			const target = new THREE.Mesh(
				new THREE.BoxGeometry(0.5, 1.8, 0.2),
				new THREE.MeshStandardMaterial({ color: 0xc8553d, roughness: 0.8 })
			);
			target.position.set((i - 1) * 2.4, 0.9, -distance);
			targets.push(target);
			scene.add(target);
		});
		camera.add(hand);
		scene.add(camera);
	}

	// The game stays the size of the document while its panels are in use.
	@Watch('prototype.play')
	place() {
		const element = this.$el as HTMLElement;
		const area = document.querySelector('.viewport')!.getBoundingClientRect();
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

	@Watch('prototype.equipRevision')
	@Watch('original')
	equip() {
		const run = this.run.value;
		run.simulation = new FiringSimulation(this.setup, this.fire);
		run.drawn = '';
	}

	@Watch('setup')
	applySetup() {
		const simulation = this.run.value.simulation!;
		// Capacity, magazines and mode wait for the next equip, as in the game.
		const { capacity, magazines, mode } = simulation.setup;
		simulation.setup = { ...this.setup, capacity, magazines, mode };
	}

	key(event: KeyboardEvent) {
		if (event.key === 'F1' && event.shiftKey) {
			prototype.play = 'edit';
			this.run.value.simulation!.let();
			if (document.pointerLockElement) document.exitPointerLock();
		} else if (event.key === 'Escape') {
			prototype.play = '';
		} else if (prototype.play === 'game' && event.code === 'KeyR') {
			this.run.value.simulation!.reload();
		} else if (prototype.play === 'game' && event.code === 'KeyQ') {
			this.original = !this.original;
		} else if (prototype.play === 'edit') {
			return;
		}
		event.preventDefault();
		event.stopImmediatePropagation();
	}

	mouseDown(event: MouseEvent) {
		event.preventDefault();
		if (prototype.play === 'edit') {
			resumePlay();
			this.capture();
			return;
		}
		if (event.button === 0) this.run.value.simulation!.press();
		if (event.button === 2) this.run.value.aiming = true;
	}

	mouseUp(event: MouseEvent) {
		if (event.button === 0) this.run.value.simulation!.let();
		if (event.button === 2) this.run.value.aiming = false;
	}

	look(event: MouseEvent) {
		if (prototype.play !== 'game') return;
		const run = this.run.value;
		run.yaw -= event.movementX * 0.0022;
		run.pitch = Math.max(-1.4, Math.min(1.4, run.pitch - event.movementY * 0.0022));
	}

	fire() {
		const { scene, camera } = this.world;
		const setup = this.setup;
		const run = this.run.value;
		const visible = setup.ammoKind !== 'bullet' || setup.speed < 60;
		for (let i = 0; i < Math.min(30, setup.pellets); i++) {
			const angle = Math.random() * Math.PI * 2;
			const amount = (Math.sqrt(Math.random()) * setup.spread * Math.PI) / 180;
			const direction = new THREE.Vector3(Math.cos(angle) * amount, Math.sin(angle) * amount, -1).normalize();
			const velocity = direction.multiplyScalar(setup.speed).add(new THREE.Vector3(0, setup.up, 0));
			velocity.applyQuaternion(camera.quaternion);
			const mesh = this.projectile(visible);
			mesh.position.copy(camera.position);
			scene.add(mesh);
			run.shots.push({ mesh, velocity, age: 0, from: camera.position.clone(), setup, spin: visible ? 14 : 0 });
		}
		run.kick += (setup.recoilUp * Math.PI) / 180;
	}

	projectile(visible: boolean) {
		const own = this.original ? undefined : modelFor('projectile');
		if (own) return buildModel(own.kind, 0);
		const radius = visible ? 0.05 : 0.012;
		return new THREE.Mesh(
			new THREE.SphereGeometry(radius, 12, 8),
			new THREE.MeshBasicMaterial({ color: 0xffe2a0 })
		);
	}

	moveShots(delta: number) {
		const { scene, targets, walls } = this.world;
		const run = this.run.value;
		const ray = new THREE.Raycaster();
		run.shots = run.shots.filter((shot) => {
			const before = shot.mesh.position.clone();
			shot.velocity.y += shot.setup.gravity * delta;
			shot.age += delta;
			const move = shot.velocity.clone().multiplyScalar(delta);
			ray.set(before, move.clone().normalize());
			ray.far = move.length();
			const hit = ray.intersectObjects((targets as THREE.Object3D[]).concat(walls), false)[0];
			if (hit) {
				scene.remove(shot.mesh);
				this.mark(hit, shot);
				return false;
			}
			shot.mesh.position.add(move);
			shot.mesh.rotation.y += shot.spin * delta;
			if (shot.age < shot.setup.life) return true;
			scene.remove(shot.mesh);
			return false;
		});
	}

	mark(hit: THREE.Intersection, shot: Shot) {
		const { scene, targets, marks } = this.world;
		const spot = new THREE.Mesh(
			new THREE.SphereGeometry(shot.spin ? 0.06 : 0.025, 10, 8),
			new THREE.MeshBasicMaterial({ color: shot.spin ? 0x5a2f1c : 0x1b1b1b })
		);
		spot.position.copy(hit.point);
		scene.add(spot);
		marks.push(spot);
		if (marks.length > 120) scene.remove(marks.shift()!);
		if (!targets.includes(hit.object as THREE.Mesh)) return;
		const distance = hit.point.distanceTo(shot.from);
		const damage = Math.round(damageAt(shot.setup, distance));
		const run = this.run.value;
		const total = run.hitTimer > 0 ? parseInt(this.hud.hit, 10) + damage : damage;
		this.hud.hit = total + ' damage at ' + Math.round(distance) + ' m';
		run.hitTimer = 0.9;
	}

	tick(now: number) {
		const run = this.run.value;
		const delta = Math.min(0.05, (now - run.last) / 1000);
		run.last = now;
		run.simulation!.update(delta);
		this.moveShots(delta);
		run.hitTimer -= delta;
		if (run.hitTimer <= 0) this.hud.hit = '';
		this.hud.loaded = run.simulation!.loaded;
		this.hud.reserve = run.simulation!.reserve;
		run.kick *= Math.exp(-delta * 9);
		const aimed = run.aiming && this.canAim ? 1 : 0;
		run.aim += (aimed - run.aim) * Math.min(1, delta * 14);
		this.pose();
		this.drawFrame();
		run.frame = requestAnimationFrame(this.tick);
	}

	pose() {
		const run = this.run.value;
		const { hand } = this.world;
		const simulation = run.simulation!;
		const { phase } = simulation;
		const { kind, showsRounds } = this.model();
		const progress = simulation.length ? Math.min(1, simulation.time / simulation.length) : 1;
		// The round being fired has already left the held model.
		const held = showsRounds && (phase === 'throw' || phase === 'hold') ? simulation.loaded - 1 : simulation.loaded;
		const attachments = this.original ? [] : shownAttachments();
		const drawn = kind + (showsRounds ? held : '') + JSON.stringify(attachments);
		if (drawn !== run.drawn) {
			hand.clear();
			run.model = buildModel(kind, held);
			run.model.add(buildAttachments(attachments));
			run.loose = buildModel(modelFor('projectile')?.kind || 'patty', 0);
			hand.add(run.model, run.loose);
			run.drawn = drawn;
		}
		const model = run.model!;
		const loose = run.loose!;
		const rest = handPosition(kind);
		model.position.copy(rest);
		model.position.x *= 1 - run.aim;
		model.position.y += run.aim * 0.085;
		model.position.z += run.kick * 0.6;
		model.rotation.set(run.kick * 1.2, 0, 0);
		loose.visible = !!showsRounds && (phase === 'throw' || phase === 'hold' || phase === 'reload');
		const top = rest.clone().setY(rest.y + stackTop(held));
		if (phase === 'throw' || phase === 'hold') {
			const amount = phase === 'hold' ? 0.3 : progress;
			loose.position.copy(top).lerp(new THREE.Vector3(0, 0.02, -0.6), amount * amount);
			loose.rotation.y = amount * 4;
		} else if (phase === 'reload') {
			loose.position.copy(new THREE.Vector3(-0.3, -0.4, -0.3)).lerp(top, progress);
		}
		if (!showsRounds && simulation.reloading) {
			model.rotation.z = 0.35;
			model.position.y -= 0.03 * Math.sin(progress * Math.PI);
		}
		const pump = model.getObjectByName('pump');
		if (pump) pump.position.z = -0.34 + (phase === 'pump' ? Math.sin(progress * Math.PI) * 0.09 : 0);
		if (kind === 'grenade') model.visible = simulation.loaded > 0;
	}

	drawFrame() {
		const run = this.run.value;
		const { scene, camera } = this.world;
		const width = this.$el.clientWidth;
		const height = this.$el.clientHeight;
		if (!width || !height) return;
		const size = run.renderer!.getSize(new THREE.Vector2());
		if (size.x !== width || size.y !== height) run.renderer!.setSize(width, height, false);
		const zoom = Number(this.original ? weapon().source.values.worldZoom : get('worldZoom'));
		camera.fov = 55 + (zoom - 55) * run.aim;
		camera.aspect = width / height;
		camera.position.set(0, 1.65, 0);
		camera.rotation.set(run.pitch + run.kick, run.yaw, 0, 'YXZ');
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
.cross-h,
.cross-v {
	position: absolute;
	top: 50%;
	left: 50%;
	background-color: rgba(255, 255, 255, 0.85);
}
.cross-h {
	width: 16px;
	height: 2px;
	margin: -1px 0 0 -8px;
}
.cross-v {
	width: 2px;
	height: 16px;
	margin: -8px 0 0 -1px;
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
.hud-ammo {
	font-size: 34px;
	font-weight: 700;
}
.hud-ammo span {
	font-size: 18px;
	font-weight: 400;
}
.hit {
	position: absolute;
	top: 42%;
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
	padding: 6px 10px;
	background-color: rgba(20, 23, 26, 0.75);
	border-radius: 3px;
}
</style>
