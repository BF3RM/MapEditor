import * as THREE from 'three';
import type { ModelKind, Place } from './data';

// Stand-in models. The barrel points to -Z and the grip sits at the origin.

const metal = new THREE.MeshStandardMaterial({ color: 0x6d757e, roughness: 0.5, metalness: 0.3 });
const polymer = new THREE.MeshStandardMaterial({ color: 0x3d4248, roughness: 0.8 });
const wood = new THREE.MeshStandardMaterial({ color: 0x7a4a28, roughness: 0.7 });
const olive = new THREE.MeshStandardMaterial({ color: 0x59613a, roughness: 0.7 });
const bun = new THREE.MeshStandardMaterial({ color: 0xc98a3f, roughness: 0.7 });
const meat = new THREE.MeshStandardMaterial({ color: 0x5a2f1c, roughness: 0.9 });
const cheese = new THREE.MeshStandardMaterial({ color: 0xf2b233, roughness: 0.6 });
const lettuce = new THREE.MeshStandardMaterial({ color: 0x6ea33c, roughness: 0.8 });

const glass = new THREE.MeshStandardMaterial({ color: 0x7fc4e8, transparent: true, opacity: 0.35 });
const dot = new THREE.MeshBasicMaterial({ color: 0xff3b30 });

const pattyHeight = 0.018;

function box(material: THREE.Material, w: number, h: number, d: number, x: number, y: number, z: number, tilt = 0) {
	const mesh = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), material);
	mesh.position.set(x, y, z);
	mesh.rotation.x = tilt;
	return mesh;
}

function tube(material: THREE.Material, radius: number, length: number, y: number, z: number, end = radius) {
	const mesh = new THREE.Mesh(new THREE.CylinderGeometry(radius, end, length, 20), material);
	mesh.rotation.x = Math.PI / 2;
	mesh.position.set(0, y, z);
	return mesh;
}

function disc(material: THREE.Material, radius: number, height: number, y: number) {
	const mesh = new THREE.Mesh(new THREE.CylinderGeometry(radius, radius, height, 28), material);
	mesh.position.y = y;
	return mesh;
}

function patty() {
	const group = new THREE.Group();
	group.add(disc(meat, 0.056, 0.012, 0));
	const slice = box(cheese, 0.082, 0.003, 0.082, 0, 0.0075, 0);
	slice.rotation.y = 0.4;
	group.add(slice);
	return group;
}

// The top of the stack for a loaded count, in the burger's own space.
export function stackTop(count: number) {
	return 0.022 + count * pattyHeight;
}

function burger(count: number) {
	const group = new THREE.Group();
	group.add(disc(bun, 0.057, 0.02, 0));
	group.add(disc(lettuce, 0.061, 0.004, 0.012));
	for (let i = 0; i < count; i++) {
		const item = patty();
		item.position.y = stackTop(i);
		group.add(item);
	}
	const top = new THREE.Mesh(new THREE.SphereGeometry(0.057, 28, 14, 0, Math.PI * 2, 0, Math.PI / 2), bun);
	top.scale.y = 0.62;
	top.position.y = stackTop(count) - 0.008;
	group.add(top);
	return group;
}

// Sights are looked through 2.4 cm above their base.
function sight(kind: 'reflex' | 'scope') {
	const group = new THREE.Group();
	if (kind === 'reflex') {
		const frame = new THREE.Mesh(new THREE.TorusGeometry(0.016, 0.0025, 8, 28), polymer);
		const lens = new THREE.Mesh(new THREE.CircleGeometry(0.016, 28), glass);
		const mark = new THREE.Mesh(new THREE.CircleGeometry(0.0012, 12), dot);
		frame.position.y = lens.position.y = mark.position.y = 0.024;
		mark.position.z = 0.001;
		group.add(box(polymer, 0.03, 0.009, 0.06, 0, 0.004, 0.02), frame, lens, mark);
		return group;
	}
	const tubeShell = new THREE.Mesh(new THREE.CylinderGeometry(0.016, 0.016, 0.14, 24, 1, true), polymer.clone());
	(tubeShell.material as THREE.Material).side = THREE.DoubleSide;
	tubeShell.rotation.x = Math.PI / 2;
	tubeShell.position.y = 0.024;
	const cross = [box(dot, 0.03, 0.0006, 0.0006, 0, 0.024, 0), box(dot, 0.0006, 0.03, 0.0006, 0, 0.024, 0)];
	group.add(box(metal, 0.02, 0.01, 0.05, 0, 0.004, 0), tubeShell, ...cross);
	return group;
}

export function buildAttachments(items: { id: string; kind: ModelKind; place: Place }[]) {
	const group = new THREE.Group();
	for (const { id, kind, place } of items) {
		const model = buildModel(kind, 0);
		model.name = id;
		model.position.set(place.side / 100, place.up / 100, -place.forward / 100);
		model.rotation.z = (-place.turn * Math.PI) / 180;
		group.add(model);
	}
	return group;
}

export function buildModel(kind: ModelKind, count: number) {
	const group = new THREE.Group();
	if (kind === 'burger') return burger(count);
	if (kind === 'patty') return patty();
	if (kind === 'reflex' || kind === 'scope') return sight(kind);
	if (kind === 'suppressor') {
		group.add(tube(polymer, 0.019, 0.17, 0, -0.085));
		return group;
	}
	if (kind === 'grip') {
		group.add(box(polymer, 0.026, 0.09, 0.032, 0, -0.045, 0, 0.1));
		return group;
	}
	if (kind === 'grenade') {
		const body = new THREE.Mesh(new THREE.SphereGeometry(0.034, 24, 16), olive);
		group.add(body, tube(metal, 0.012, 0.02, 0.04, 0), box(metal, 0.01, 0.05, 0.012, 0.022, 0.025, 0));
		group.children[1].rotation.x = 0;
		return group;
	}
	if (kind === 'launcher') {
		group.add(tube(olive, 0.024, 0.95, 0.06, -0.05), tube(wood, 0.031, 0.28, 0.06, 0.02));
		group.add(tube(olive, 0.012, 0.2, 0.06, -0.72, 0.045), tube(metal, 0.045, 0.1, 0.06, 0.45, 0.024));
		group.add(box(wood, 0.03, 0.1, 0.04, 0, -0.02, 0, 0.2));
		return group;
	}
	const rifle = kind === 'rifle' || kind === 'carbine';
	const barrel = kind === 'carbine' ? 0.24 : rifle ? 0.42 : 0.55;
	const stock = kind === 'carbine' ? olive : polymer;
	group.add(box(metal, 0.045, 0.07, 0.24, 0, 0.05, -0.08));
	group.add(tube(metal, 0.011, barrel, 0.068, -0.19 - barrel / 2));
	group.add(box(polymer, 0.035, 0.1, 0.045, 0, -0.02, 0.03, 0.3));
	group.add(box(stock, 0.04, 0.085, 0.24, 0, 0.03, 0.17, -0.08));
	if (rifle) {
		group.add(box(stock, 0.045, 0.05, 0.2, 0, 0.055, -0.29));
		group.add(box(polymer, 0.028, 0.17, 0.06, 0, -0.06, -0.12, -0.25));
		group.add(box(metal, 0.006, 0.045, 0.01, 0, 0.1, -0.15 - barrel));
	} else {
		group.add(tube(metal, 0.013, 0.42, 0.04, -0.4));
		const pump = tube(polymer, 0.023, 0.16, 0.04, -0.34);
		pump.name = 'pump';
		group.add(pump);
		group.add(box(metal, 0.005, 0.012, 0.005, 0, 0.084, -0.72));
	}
	return group;
}

// Where the held model sits in front of the first-person camera.
export function handPosition(kind: ModelKind) {
	if (kind === 'burger' || kind === 'patty') return new THREE.Vector3(0.11, -0.17, -0.42);
	if (kind === 'grenade') return new THREE.Vector3(0.13, -0.13, -0.42);
	return new THREE.Vector3(0.13, -0.17, -0.38);
}

export function buildSoldier() {
	const group = new THREE.Group();
	const cloth = new THREE.MeshStandardMaterial({ color: 0x6b6a55, roughness: 0.9 });
	const skin = new THREE.MeshStandardMaterial({ color: 0xb98a68, roughness: 0.8 });
	const limb = (from: THREE.Vector3, to: THREE.Vector3, radius: number, material: THREE.Material) => {
		const mesh = new THREE.Mesh(new THREE.CapsuleGeometry(radius, from.distanceTo(to), 6, 12), material);
		mesh.position.copy(from).add(to).multiplyScalar(0.5);
		mesh.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), to.clone().sub(from).normalize());
		group.add(mesh);
	};
	const at = (x: number, y: number, z: number) => new THREE.Vector3(x, y, z);
	limb(at(0, 1.02, 0), at(0, 1.38, 0), 0.17, cloth);
	limb(at(-0.1, 0.12, 0), at(-0.09, 0.86, 0), 0.085, cloth);
	limb(at(0.12, 0.12, 0.08), at(0.09, 0.86, 0), 0.085, cloth);
	limb(at(0.21, 1.42, 0), at(0.25, 1.14, -0.08), 0.055, cloth);
	limb(at(0.25, 1.14, -0.08), at(0.1, 1.24, -0.34), 0.045, skin);
	limb(at(-0.21, 1.42, 0), at(-0.24, 1.15, -0.12), 0.055, cloth);
	limb(at(-0.24, 1.15, -0.12), at(-0.02, 1.2, -0.38), 0.045, skin);
	const head = new THREE.Mesh(new THREE.SphereGeometry(0.115, 24, 18), skin);
	head.position.set(0, 1.7, -0.02);
	const helmet = new THREE.Mesh(new THREE.SphereGeometry(0.135, 24, 12, 0, Math.PI * 2, 0, Math.PI / 2), olive);
	helmet.position.set(0, 1.72, -0.01);
	group.add(head, helmet);
	return group;
}

export function addLights(scene: THREE.Scene) {
	scene.add(new THREE.HemisphereLight(0xdfe9f5, 0x3b3a36, 0.9));
	const key = new THREE.DirectionalLight(0xffffff, 1.1);
	key.position.set(2, 4, 3);
	const rim = new THREE.DirectionalLight(0x9ec4ea, 0.5);
	rim.position.set(-3, 2, -3);
	scene.add(key, rim);
}
