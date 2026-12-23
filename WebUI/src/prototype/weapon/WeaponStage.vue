<template>
	<div class="stage" @mousedown="press" @wheel.prevent="zoom">
		<canvas ref="canvas"></canvas>
		<div v-if="prototype.view === 'aim'" class="centre"></div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import * as THREE from 'three';
import { addLights, buildAttachments, buildModel, buildSoldier, handPosition } from './models';
import {
	aimHeight,
	modelFor,
	num,
	openAttachment,
	placeOf,
	prototype,
	setPlace,
	shownAttachments,
	weapon
} from './state';
import type { Attachment, ModelUse, Place } from './data';

interface Move {
	item: Attachment;
	from: Place;
	plane: THREE.Plane;
	start: THREE.Vector3;
}

// The weapon in the document's viewport: orbiting it, in first person or held by a soldier.
@Component
export default class WeaponStage extends Vue {
	private renderer!: THREE.WebGLRenderer;
	private scene = Object.freeze({ value: new THREE.Scene() });
	private camera = Object.freeze({ value: new THREE.PerspectiveCamera(40, 1, 0.01, 50) });
	private content = Object.freeze({ value: new THREE.Group() });
	private observer!: ResizeObserver;
	private move = Object.freeze({ value: { now: null as Move | null } });
	prototype = prototype;
	yaw = 0.9;
	pitch = 0.25;
	distance = 1;

	get shape() {
		// The game sends other players no count, so they see a full stack.
		const count = prototype.view === 'third' ? num('capacity') : prototype.loaded;
		const use: Record<string, ModelUse> = { third: 'others', aim: 'aiming' };
		return {
			model: modelFor(use[prototype.view] || 'held')!.kind,
			view: prototype.view,
			count,
			fov: num(prototype.view === 'aim' ? 'zoomFov' : 'fov'),
			attachments: shownAttachments(),
			selected: prototype.part === 'attachments' ? prototype.attachment : '',
			aimHeight: aimHeight()
		};
	}

	get modelSize() {
		const sizes: Record<string, number> = {
			burger: 0.13,
			patty: 0.09,
			grenade: 0.09,
			launcher: 0.75,
			rifle: 0.58,
			carbine: 0.5,
			shotgun: 0.62
		};
		return sizes[this.shape.model] || 0.1;
	}

	get radius() {
		return this.shape.view === 'third' ? 1.6 : this.modelSize;
	}

	mounted() {
		this.renderer = Object.freeze({
			value: new THREE.WebGLRenderer({
				canvas: this.$refs.canvas as HTMLCanvasElement,
				antialias: true,
				alpha: true
			})
		}).value;
		addLights(this.scene.value);
		this.scene.value.add(this.content.value);
		this.observer = new ResizeObserver(() => this.draw());
		this.observer.observe(this.$el);
		this.rebuild();
	}

	beforeDestroy() {
		this.observer.disconnect();
		this.renderer.dispose();
		this.endOrbit();
		this.endMove();
	}

	@Watch('shape')
	rebuild() {
		const content = this.content.value;
		content.clear();
		const model = buildModel(this.shape.model, this.shape.count);
		if (this.shape.view === 'third') {
			content.add(buildSoldier());
			model.position.set(0.05, this.modelSize < 0.2 ? 1.27 : 1.2, -0.38);
		} else if (this.shape.view === 'first') {
			model.position.copy(handPosition(this.shape.model));
		} else if (this.shape.view === 'aim') {
			model.position.set(0, -this.shape.aimHeight / 100, -0.32);
		}
		const attachments = buildAttachments(this.shape.attachments);
		model.add(attachments);
		content.add(model);
		const selected = attachments.getObjectByName(this.shape.selected);
		if (this.shape.selected && selected) {
			content.updateMatrixWorld(true);
			content.add(new THREE.BoxHelper(selected, 0x65b5ed));
		}
		this.draw();
	}

	draw() {
		const width = this.$el.clientWidth;
		const height = this.$el.clientHeight;
		if (!width || !height) return;
		const camera = this.camera.value;
		this.renderer.setPixelRatio(window.devicePixelRatio);
		this.renderer.setSize(width, height, false);
		camera.aspect = width / height;
		if (this.shape.view === 'first' || this.shape.view === 'aim') {
			camera.fov = this.shape.fov;
			camera.position.set(0, 0, 0);
			camera.rotation.set(0, 0, 0);
		} else {
			const third = this.shape.view === 'third';
			const target = new THREE.Vector3(0, third ? 1.05 : 0.05, third || this.modelSize < 0.2 ? 0 : -0.2);
			camera.fov = 35;
			const reach = (this.radius / Math.tan((camera.fov * Math.PI) / 360)) * this.distance;
			const flat = Math.cos(this.pitch) * reach;
			camera.position
				.set(Math.sin(this.yaw) * flat, Math.sin(this.pitch) * reach, Math.cos(this.yaw) * flat)
				.add(target);
			camera.lookAt(target);
		}
		camera.updateProjectionMatrix();
		this.renderer.render(this.scene.value, camera);
	}

	private rayAt(event: MouseEvent) {
		const rect = this.$el.getBoundingClientRect();
		const x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
		const y = 1 - ((event.clientY - rect.top) / rect.height) * 2;
		const ray = new THREE.Raycaster();
		ray.setFromCamera(new THREE.Vector2(x, y), this.camera.value);
		return ray;
	}

	private attachmentAt(ray: THREE.Raycaster): Attachment | undefined {
		for (const { object } of ray.intersectObject(this.content.value, true)) {
			let node: THREE.Object3D | null = object;
			while (node) {
				const { name } = node;
				const item = weapon().attachments.find((other) => other.id === name);
				if (item) return item;
				node = node.parent;
			}
			// Lines of the selection box do not cover the attachment behind them.
			if (object instanceof THREE.Mesh) return undefined;
		}
		return undefined;
	}

	press(event: MouseEvent) {
		if (event.button !== 0) return;
		const ray = this.rayAt(event);
		const item = this.attachmentAt(ray);
		if (item) this.startMove(item, ray);
		else this.startOrbit();
	}

	// Moves along the weapon and up seen from the side, sideways and up seen along the barrel.
	startMove(item: Attachment, ray: THREE.Raycaster) {
		openAttachment(item.id);
		const facing = this.camera.value.getWorldDirection(new THREE.Vector3());
		const normal = Math.abs(facing.x) > 0.25 ? new THREE.Vector3(1, 0, 0) : new THREE.Vector3(0, 0, 1);
		const object = this.content.value.getObjectByName(item.id)!;
		const plane = new THREE.Plane().setFromNormalAndCoplanarPoint(
			normal,
			object.getWorldPosition(new THREE.Vector3())
		);
		const start = ray.ray.intersectPlane(plane, new THREE.Vector3());
		if (!start) return;
		this.move.value.now = { item, from: { ...placeOf(item) }, plane, start };
		window.addEventListener('mousemove', this.moving);
		window.addEventListener('mouseup', this.endMove);
	}

	moving(event: MouseEvent) {
		const { item, from, plane, start } = this.move.value.now!;
		const at = this.rayAt(event).ray.intersectPlane(plane, new THREE.Vector3());
		if (!at) return;
		const cm = (value: number) => Math.round(value * 1000) / 10;
		const side = cm(from.side / 100 + at.x - start.x);
		setPlace(item, {
			forward: cm(from.forward / 100 - at.z + start.z),
			up: cm(from.up / 100 + at.y - start.y),
			side: Math.abs(side) < 0.3 ? 0 : side
		});
	}

	endMove() {
		window.removeEventListener('mousemove', this.moving);
		window.removeEventListener('mouseup', this.endMove);
	}

	startOrbit() {
		window.addEventListener('mousemove', this.orbit);
		window.addEventListener('mouseup', this.endOrbit);
	}

	orbit(event: MouseEvent) {
		this.yaw -= event.movementX * 0.01;
		this.pitch = Math.max(-1.2, Math.min(1.4, this.pitch + event.movementY * 0.01));
		this.draw();
	}

	endOrbit() {
		window.removeEventListener('mousemove', this.orbit);
		window.removeEventListener('mouseup', this.endOrbit);
	}

	zoom(event: WheelEvent) {
		this.distance = Math.max(0.4, Math.min(3, this.distance * (event.deltaY > 0 ? 1.1 : 0.9)));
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
.centre {
	position: absolute;
	top: 50%;
	left: 50%;
	width: 20px;
	height: 20px;
	margin: -11px 0 0 -11px;
	border: 1px solid #f2b354;
	border-radius: 11px;
	pointer-events: none;
}
canvas {
	position: absolute;
	top: 0;
	left: 0;
	width: 100%;
	height: 100%;
}
</style>
