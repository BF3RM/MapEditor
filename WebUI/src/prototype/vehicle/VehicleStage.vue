<template>
	<div class="stage" @mousedown="press" @wheel.prevent="zoom">
		<canvas ref="canvas"></canvas>
		<div v-if="prototype.view === 'seat'" class="centre"></div>
		<template v-if="prototype.view !== 'seat'">
			<div
				v-for="marker in markers"
				:key="marker.id"
				class="marker"
				:class="[marker.kind, { on: marker.on }]"
				:style="{ left: marker.x + 'px', top: marker.y + 'px' }"
				:title="marker.title"
				@mousedown.stop="grab($event, marker)"
			>
				{{ marker.label }}
			</div>
		</template>
		<div v-if="hint" class="hint">{{ hint }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import * as THREE from 'three';
import { assemble } from './assembly';
import { rounds } from './data';
import type { Place } from './data';
import { addLights } from './models';
import {
	currentSeat,
	gunOf,
	hasSides,
	hits,
	modelOf,
	movePlace,
	moveSeat,
	openPart,
	openSeat,
	plural,
	prototype,
	setAxle,
	sideFactor,
	sides,
	sourceOf,
	vehicle
} from './state';
import type { Side } from './state';

interface Marker {
	id: string;
	kind: 'seat' | 'gun' | 'eye' | 'wheel' | 'side';
	label: string;
	title: string;
	on: boolean;
	x: number;
	y: number;
	at: Place;
	open: () => void;
	move?: (change: Partial<Place>) => void;
}

const axes = ['side', 'up', 'forward'] as const;
const sideNames: Record<Side, string> = { front: 'Front', side: 'Side', back: 'Back' };

function point(place: Place) {
	return new THREE.Vector3(place.side, place.up, place.forward);
}

// The vehicle in the document's viewport, from outside, from the chosen seat or from behind.
@Component
export default class VehicleStage extends Vue {
	private renderer!: THREE.WebGLRenderer;
	private three = Object.freeze({
		scene: new THREE.Scene(),
		camera: new THREE.PerspectiveCamera(40, 1, 0.05, 400),
		content: new THREE.Group()
	});
	private observer!: ResizeObserver;
	private drag = Object.freeze({
		now: {
			marker: null as Marker | null,
			plane: new THREE.Plane(),
			start: new THREE.Vector3(),
			from: null as Place | null
		}
	});
	prototype = prototype;
	markers: Marker[] = [];
	yaw = 0.75;
	pitch = 0.3;
	distance = 1;
	look = { yaw: 0, pitch: 0 };

	get size() {
		const sizes: Record<string, number> = {
			helicopter: 6.4,
			jet: 8.5,
			tank: 4.6,
			boat: 4.4,
			truck: 4,
			hull: 4.4,
			launcher: 1.8,
			carpet: 2.6
		};
		return sizes[modelOf('body')?.shape || sourceOf().shape] || 2.9;
	}

	// Everything that the picture shows. JSON, because places change inside their objects.
	get shape() {
		const { part, seat, view } = prototype;
		return JSON.stringify([vehicle(), part, seat, view, prototype.hit]);
	}

	get seat() {
		return currentSeat() || vehicle().seats[0];
	}

	get hint() {
		if (prototype.view === 'seat') {
			return this.seat ? this.seat.name + ' sees this. Drag to look around.' : 'This vehicle has no seat.';
		}
		if (prototype.view !== 'outside') return '';
		if (prototype.part === 'seats') return 'Drag a number to move the seat. Turn the view to move it sideways.';
		if (prototype.part === 'handling' && vehicle().axles.length) return 'Drag a pair of wheels to move it.';
		return '';
	}

	mounted() {
		this.renderer = Object.freeze({
			value: new THREE.WebGLRenderer({
				canvas: this.$refs.canvas as HTMLCanvasElement,
				antialias: true,
				alpha: true
			})
		}).value;
		const { scene, content } = this.three;
		addLights(scene);
		const grid = new THREE.GridHelper(40, 40, 0x59616b, 0x4a5159);
		scene.add(content, grid);
		this.observer = new ResizeObserver(() => this.draw());
		this.observer.observe(this.$el);
		this.rebuild();
	}

	beforeDestroy() {
		this.observer.disconnect();
		this.renderer.dispose();
		this.release();
	}

	@Watch('seat.id')
	@Watch('prototype.view')
	lookAhead() {
		this.look = { yaw: 0, pitch: 0 };
	}

	@Watch('shape')
	rebuild() {
		const { content } = this.three;
		content.clear();
		const inside = prototype.view === 'seat';
		const parts = assemble(vehicle(), prototype.part === 'seats' ? prototype.seat : '', !inside);
		content.add(parts.root);
		if (inside && this.seat) {
			for (const gun of parts.guns.filter((item) => item.seat === this.seat.id)) {
				gun.object.rotation.set(-this.look.pitch, this.look.yaw, 0, 'YXZ');
			}
		}
		if (prototype.part === 'damage' && !inside) content.add(this.sectors());
		if (prototype.part === 'seats' && prototype.view === 'outside' && currentSeat()) content.add(this.looks());
		this.draw();
	}

	// How far the chosen seat can look to the left and to the right.
	looks() {
		const { eye, base, values } = currentSeat()!;
		const angle = (key: string) => THREE.MathUtils.degToRad(Number(values[key] ?? base[key]));
		const area = new THREE.Mesh(
			new THREE.CircleGeometry(this.size * 0.8, 48, Math.PI / 2 - angle('left'), angle('left') + angle('right')),
			new THREE.MeshBasicMaterial({
				color: 0x65b5ed,
				transparent: true,
				opacity: 0.16,
				side: THREE.DoubleSide,
				depthWrite: false
			})
		);
		area.rotation.x = Math.PI / 2;
		area.position.copy(point(eye));
		return area;
	}

	// Around the vehicle: how much each side takes, red where few hits are enough.
	sectors() {
		const group = new THREE.Group();
		const round = rounds.find((item) => item.id === prototype.hit.round)!;
		const { size } = this;
		const add = (side: Side, start: number) => {
			const count = hits(round, side);
			const color = new THREE.Color().setHSL(
				count === Infinity ? 0.33 : Math.min(0.33, (count - 1) * 0.08),
				0.55,
				0.45
			);
			const opacity = prototype.hit.side === side ? 0.85 : 0.4;
			const ring = new THREE.Mesh(
				new THREE.RingGeometry(size * 0.95, size * 1.12, 40, 1, start + 0.03, Math.PI / 2 - 0.06),
				new THREE.MeshBasicMaterial({ color, transparent: true, opacity, side: THREE.DoubleSide })
			);
			ring.rotation.x = Math.PI / 2;
			ring.position.y = 0.03;
			group.add(ring);
		};
		if (!hasSides()) {
			for (let i = 0; i < 4; i++) add('front', (i * Math.PI) / 2);
			return group;
		}
		add('front', Math.PI / 4);
		add('side', -Math.PI / 4);
		add('side', (Math.PI * 3) / 4);
		add('back', (Math.PI * 5) / 4);
		return group;
	}

	placeCamera() {
		const { camera } = this.three;
		const { view } = prototype;
		if (view === 'seat' && this.seat) {
			const { eye, base, values } = this.seat;
			camera.fov = Number(values.view ?? base.view);
			camera.position.copy(point(eye));
			camera.rotation.set(this.look.pitch, this.look.yaw + Math.PI, 0, 'YXZ');
			return;
		}
		const target = new THREE.Vector3(0, this.size * 0.3, 0);
		camera.fov = 35;
		let reach = this.size * (prototype.part === 'damage' ? 3.9 : 3.1) * this.distance;
		let { yaw, pitch } = this;
		if (view === 'behind') {
			const { base, values } = this.seat || { base: { distance: 9 }, values: {} };
			reach = Number(values.distance ?? base.distance) + this.size * 0.6;
			camera.fov = 55;
			yaw = Math.PI;
			pitch = 0.2;
		}
		const flat = Math.cos(pitch) * reach;
		camera.position.set(Math.sin(yaw) * flat, Math.sin(pitch) * reach, Math.cos(yaw) * flat).add(target);
		camera.lookAt(target);
	}

	draw() {
		const { clientWidth: width, clientHeight: height } = this.$el;
		if (!width || !height) return;
		const { camera, scene } = this.three;
		this.renderer.setPixelRatio(window.devicePixelRatio);
		this.renderer.setSize(width, height, false);
		camera.aspect = width / height;
		this.placeCamera();
		camera.updateProjectionMatrix();
		camera.updateMatrixWorld();
		this.renderer.render(scene, camera);
		this.markers = prototype.view === 'outside' ? this.collectMarkers(width, height) : [];
	}

	collectMarkers(width: number, height: number): Marker[] {
		const { part } = prototype;
		const markers: Omit<Marker, 'x' | 'y'>[] = [];
		if (part === 'vehicle' || part === 'seats') {
			vehicle().seats.forEach((seat, i) => {
				const on = seat.id === prototype.seat;
				markers.push({
					id: seat.id,
					kind: 'seat',
					label: String(i + 1),
					title: seat.name,
					on,
					at: { ...seat.place, up: seat.place.up + 1.05 },
					open: () => openSeat(seat.id),
					move: (change) =>
						moveSeat(seat, { ...change, ...(change.up !== undefined && { up: change.up - 1.05 }) })
				});
				if (!on) return;
				markers.push({
					id: seat.id + '/eye',
					kind: 'eye',
					label: 'Sees from here',
					title: 'Drag to move the view',
					on,
					at: seat.eye,
					open: () => undefined,
					move: (change) => movePlace('View of ' + seat.name, seat.eye, change)
				});
				for (const mounted of seat.guns.filter((item) => item.gun !== 'horn')) {
					const { name } = gunOf(mounted);
					markers.push({
						id: seat.id + '/' + mounted.id,
						kind: 'gun',
						label: name,
						title: 'Drag to move the gun',
						on,
						at: mounted.place,
						open: () => undefined,
						move: (change) => movePlace(name, mounted.place, change)
					});
				}
			});
		}
		if (part === 'handling') {
			for (const axle of vehicle().axles) {
				markers.push({
					id: axle.id,
					kind: 'wheel',
					label: axle.name,
					title: 'Drag to move this pair',
					on: false,
					at: { side: axle.width / 2, up: 0.4, forward: axle.forward },
					open: () => undefined,
					move: ({ forward }) => forward !== undefined && setAxle(axle, { forward })
				});
			}
		}
		if (part === 'damage') {
			const round = rounds.find((item) => item.id === prototype.hit.round)!;
			const far = this.size * 1.03;
			const at: Record<Side, Place> = {
				front: { side: 0, up: 0.05, forward: far },
				side: { side: far, up: 0.05, forward: 0 },
				back: { side: 0, up: 0.05, forward: -far }
			};
			for (const side of hasSides() ? sides : (['front'] as Side[])) {
				const count = hits(round, side);
				markers.push({
					id: side,
					kind: 'side',
					label:
						(hasSides() ? sideNames[side] + ': ' : '') +
						(count === Infinity ? 'no damage' : plural(count, 'hit')),
					title: Math.round(sideFactor(side) * 100) + ' % damage',
					on: prototype.hit.side === side,
					at: at[side],
					open: () => (prototype.hit.side = side)
				});
			}
		}
		return markers.map((marker) => {
			const screen = point(marker.at).project(this.three.camera);
			return { ...marker, x: ((screen.x + 1) / 2) * width, y: ((1 - screen.y) / 2) * height };
		});
	}

	private rayAt(event: MouseEvent) {
		const rect = this.$el.getBoundingClientRect();
		const x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
		const y = 1 - ((event.clientY - rect.top) / rect.height) * 2;
		const ray = new THREE.Raycaster();
		ray.setFromCamera(new THREE.Vector2(x, y), this.three.camera);
		return ray.ray;
	}

	// Moves along the vehicle and up seen from the side, along and across it seen from above, across and up from ahead.
	grab(event: MouseEvent, marker: Marker) {
		if (event.button !== 0) return;
		event.preventDefault();
		marker.open();
		if (!marker.move) return;
		const facing = this.three.camera.getWorldDirection(new THREE.Vector3());
		let normal = new THREE.Vector3(1, 0, 0);
		if (Math.abs(facing.y) > 0.8 || marker.kind === 'wheel') normal = new THREE.Vector3(0, 1, 0);
		else if (Math.abs(facing.z) > Math.abs(facing.x) * 1.6) normal = new THREE.Vector3(0, 0, 1);
		const { now } = this.drag;
		now.plane.setFromNormalAndCoplanarPoint(normal, point(marker.at));
		if (!this.rayAt(event).intersectPlane(now.plane, now.start)) return;
		now.marker = marker;
		now.from = { ...marker.at };
		window.addEventListener('mousemove', this.dragging);
		window.addEventListener('mouseup', this.release);
	}

	dragging(event: MouseEvent) {
		const { marker, plane, start, from } = this.drag.now;
		const at = this.rayAt(event).intersectPlane(plane, new THREE.Vector3());
		if (!at || !marker || !from) return;
		const moved = { side: at.x - start.x, up: at.y - start.y, forward: at.z - start.z };
		const change: Partial<Place> = {};
		for (const axis of axes) {
			if (Math.abs(moved[axis]) < 0.001) continue;
			const value = Math.round((from[axis] + moved[axis]) * 100) / 100;
			change[axis] = axis === 'side' && Math.abs(value) < 0.04 ? 0 : value;
		}
		if (Object.keys(change).length) marker.move!(change);
	}

	press(event: MouseEvent) {
		if (event.button !== 0) return;
		if (prototype.part === 'damage') openPart('damage');
		window.addEventListener('mousemove', this.orbit);
		window.addEventListener('mouseup', this.release);
	}

	orbit(event: MouseEvent) {
		if (prototype.view === 'seat') {
			if (!this.seat) return;
			const { base, values } = this.seat;
			const limit = (key: string) => (Number(values[key] ?? base[key]) * Math.PI) / 180;
			const round = limit('left') >= Math.PI && limit('right') >= Math.PI;
			const yaw = this.look.yaw - event.movementX * 0.004;
			this.look = {
				yaw: round ? yaw : Math.max(-limit('right'), Math.min(limit('left'), yaw)),
				pitch: Math.max(-limit('down'), Math.min(limit('up'), this.look.pitch - event.movementY * 0.004))
			};
			this.rebuild();
			return;
		}
		if (prototype.view !== 'outside') return;
		this.yaw -= event.movementX * 0.01;
		this.pitch = Math.max(-0.1, Math.min(1.5, this.pitch + event.movementY * 0.01));
		this.draw();
	}

	release() {
		this.drag.now.marker = null;
		window.removeEventListener('mousemove', this.dragging);
		window.removeEventListener('mousemove', this.orbit);
		window.removeEventListener('mouseup', this.release);
	}

	zoom(event: WheelEvent) {
		this.distance = Math.max(0.3, Math.min(3, this.distance * (event.deltaY > 0 ? 1.1 : 0.9)));
		this.draw();
	}
}
</script>
<style lang="scss" scoped>
.stage {
	position: relative;
	width: 100%;
	height: 100%;
	overflow: hidden;
	background-color: #3a4048;
}
canvas {
	position: absolute;
	top: 0;
	left: 0;
	width: 100%;
	height: 100%;
}
.centre {
	position: absolute;
	top: 50%;
	left: 50%;
	width: 6px;
	height: 6px;
	margin: -3px 0 0 -3px;
	border-radius: 3px;
	background-color: #f2b354;
	pointer-events: none;
}
.marker {
	position: absolute;
	padding: 2px 7px;
	transform: translate(-50%, -50%);
	background-color: rgba(30, 33, 37, 0.88);
	border: 1px solid #65b5ed;
	border-radius: 10px;
	color: #fff;
	font-size: 12px;
	white-space: nowrap;
	cursor: pointer;
}
.marker:hover,
.marker.on {
	background-color: #2566a8;
}
.marker.eye,
.marker.gun {
	background-color: rgba(30, 33, 37, 0.88);
	border-color: #8d96a0;
	cursor: move;
}
.marker.wheel {
	cursor: ew-resize;
}
.hint {
	position: absolute;
	bottom: 8px;
	left: 50%;
	padding: 4px 8px;
	transform: translateX(-50%);
	background-color: rgba(30, 33, 37, 0.85);
	border-radius: 3px;
	color: #abb3bd;
	white-space: nowrap;
	pointer-events: none;
}
</style>
