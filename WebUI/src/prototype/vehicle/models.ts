import * as THREE from 'three';
import type { Figure, GunShape, Place, Shape } from './data';

// Stand-in shapes in the game's own space: metres, up is Y, forward is Z and the left side is X.

const material = (color: number, roughness = 0.75) => new THREE.MeshStandardMaterial({ color, roughness });

const sand = material(0x9a8a68);
const sandDark = material(0x7d7056);
const green = material(0x5d6547);
const grey = material(0x6d757e, 0.5);
const dark = material(0x33373c, 0.9);
const rubber = material(0x24262a, 0.95);
const orange = material(0xb0612f);
const red = material(0x8c2f3c);
const gold = material(0xc99b3d);
const wood = material(0x7d5836);
const skin = material(0x4f5b46);
const picked = material(0x65b5ed);
const glass = new THREE.MeshStandardMaterial({ color: 0x9fc8dc, transparent: true, opacity: 0.35 });

type Size = [number, number, number];

function box(paint: THREE.Material, [w, h, d]: Size, [x, y, z]: Size, tilt = 0) {
	const mesh = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), paint);
	mesh.position.set(x, y, z);
	mesh.rotation.x = tilt;
	return mesh;
}

function tube(paint: THREE.Material, radius: number, length: number, [x, y, z]: Size, end = radius) {
	const mesh = new THREE.Mesh(new THREE.CylinderGeometry(end, radius, length, 18), paint);
	mesh.rotation.x = Math.PI / 2;
	mesh.position.set(x, y, z);
	return mesh;
}

function wheel(radius: number, width: number) {
	const mesh = new THREE.Group();
	const tire = new THREE.Mesh(new THREE.CylinderGeometry(radius, radius, width, 22), rubber);
	const rim = new THREE.Mesh(new THREE.CylinderGeometry(radius * 0.55, radius * 0.55, width + 0.02, 10), grey);
	mesh.add(tire, rim);
	mesh.rotation.z = Math.PI / 2;
	return mesh;
}

export const wheelRadius: Partial<Record<Shape, number>> = { wheel: 0.4, bigWheel: 0.52 };

export function buildWheel(shape: Shape) {
	return wheel(wheelRadius[shape] || 0.4, shape === 'bigWheel' ? 0.36 : 0.26);
}

function jeep() {
	return [
		box(sand, [1.36, 0.28, 3.3], [0, 0.72, 0]),
		box(sand, [1.3, 0.3, 0.95], [0, 0.98, 1.35], 0.08),
		box(sandDark, [1.36, 0.42, 0.08], [0, 1.05, -1.6]),
		box(sandDark, [0.08, 0.34, 1.5], [0.66, 0.98, -0.8]),
		box(sandDark, [0.08, 0.34, 1.5], [-0.66, 0.98, -0.8]),
		box(dark, [0.06, 1.0, 0.06], [0.62, 1.4, -0.72]),
		box(dark, [0.06, 1.0, 0.06], [-0.62, 1.4, -0.72]),
		box(dark, [1.3, 0.06, 0.06], [0, 1.88, -0.72]),
		box(dark, [1.3, 0.05, 0.05], [0, 1.55, 0.82]),
		tube(dark, 0.17, 0.03, [0.45, 1.3, 0.62]),
		box(glass, [1.24, 0.44, 0.03], [0, 1.32, 0.85], -0.25)
	];
}

function truck() {
	return [
		box(orange, [2.1, 0.3, 6.4], [0, 1, 0]),
		box(orange, [2.1, 0.75, 1.9], [0, 1.45, 2.2]),
		box(glass, [1.9, 0.55, 1.5], [0, 2.05, 2.1]),
		box(orange, [2.1, 0.08, 1.7], [0, 2.36, 2.05]),
		box(sandDark, [0.08, 0.7, 4.3], [1.02, 1.45, -1]),
		box(sandDark, [0.08, 0.7, 4.3], [-1.02, 1.45, -1])
	];
}

function carpet() {
	return [
		box(red, [1.9, 0.06, 3], [0, 1, 0]),
		box(gold, [1.6, 0.065, 2.7], [0, 1, 0]),
		box(red, [1.45, 0.07, 2.55], [0, 1, 0]),
		box(gold, [0.5, 0.075, 0.9], [0, 1, 0]),
		box(gold, [1.9, 0.02, 0.18], [0, 0.98, 1.58]),
		box(gold, [1.9, 0.02, 0.18], [0, 0.98, -1.58])
	];
}

function boat(paint: THREE.Material, deck: THREE.Material) {
	const bow = new THREE.Mesh(new THREE.CylinderGeometry(0.5, 1.32, 1.2, 4, 1), paint);
	bow.rotation.set(Math.PI / 2, Math.PI / 4, 0);
	bow.scale.set(1, 1, 0.42);
	bow.position.set(0, 0.72, 3.6);
	return [
		box(paint, [1.86, 0.78, 6], [0, 0.72, 0]),
		tube(dark, 0.26, 5.8, [1.02, 1.08, 0]),
		tube(dark, 0.26, 5.8, [-1.02, 1.08, 0]),
		box(deck, [1.6, 0.06, 5.4], [0, 1.12, 0]),
		box(grey, [0.8, 0.75, 0.4], [0, 1.45, -1.45]),
		box(dark, [0.7, 0.8, 0.5], [0, 1.1, -3.1]),
		bow
	];
}

function tank() {
	const tracks = [1.43, -1.43].flatMap((x) => [
		box(dark, [0.6, 0.62, 6.6], [x, 0.5, -0.2]),
		...[2.94, 2.08, 1.31, 0.53, -0.25, -1.03, -1.79, -2.57, -3.44].map((z) => {
			const item = wheel(0.33, 0.62);
			item.position.set(x, z > 2.5 || z < -3 ? 0.6 : 0.36, z);
			return item;
		})
	]);
	return [
		box(sand, [2.3, 0.75, 7.2], [0, 1, -0.2]),
		box(sandDark, [3.4, 0.28, 6.7], [0, 1.28, -0.3]),
		box(sand, [2.6, 0.1, 1.6], [0, 1.28, 2.9], 0.22),
		...tracks
	];
}

function tankTurret() {
	return [
		box(sand, [2.5, 0.66, 3.1], [0, 1.95, 0]),
		box(sandDark, [1.7, 0.56, 0.9], [0, 1.93, 1.9]),
		box(sandDark, [2.3, 0.5, 0.9], [0, 1.9, -1.9]),
		box(sandDark, [0.6, 0.2, 0.6], [0.68, 2.36, 0.4]),
		box(sandDark, [0.6, 0.2, 0.6], [-0.4, 2.36, 0.5])
	];
}

function helicopter() {
	return [
		box(green, [0.95, 1.15, 4.6], [0, 1.15, 1.2]),
		tube(green, 0.48, 1.2, [0, 1.0, 4], 0.16),
		box(glass, [0.72, 0.62, 2.7], [0, 1.95, 2.4]),
		box(green, [1.05, 0.8, 2.6], [0, 1.95, -0.2]),
		tube(green, 0.17, 6, [0, 1.55, -5], 0.36),
		box(green, [0.08, 1.7, 0.8], [0, 2.3, -8.1], -0.35),
		box(green, [2, 0.06, 0.6], [0, 1.5, -6.8]),
		box(green, [3.4, 0.1, 0.9], [0, 0.95, 0.6]),
		box(dark, [0.07, 0.07, 3.4], [0.95, 0.06, 0.7]),
		box(dark, [0.07, 0.07, 3.4], [-0.95, 0.06, 0.7]),
		box(dark, [1.9, 0.07, 0.07], [0, 0.35, 1.7]),
		box(dark, [1.9, 0.07, 0.07], [0, 0.35, -0.4])
	];
}

function jet() {
	const fin = (x: number) => {
		const mesh = box(grey, [0.08, 2, 1.7], [x, 3.1, -5.2], -0.4);
		mesh.rotation.z = x > 0 ? -0.35 : 0.35;
		return mesh;
	};
	return [
		tube(grey, 0.75, 9, [0, 2, 0.5], 0.6),
		tube(grey, 0.6, 3.6, [0, 2, 6.8], 0.06),
		box(grey, [2.6, 0.7, 7], [0, 1.85, -2]),
		box(grey, [11, 0.12, 3], [0, 2, -1]),
		box(grey, [6, 0.1, 1.5], [0, 2, -6]),
		box(glass, [0.7, 0.6, 2.2], [0, 2.75, 5.6]),
		fin(1.3),
		fin(-1.3),
		tube(dark, 0.45, 0.8, [0.6, 1.9, -6]),
		tube(dark, 0.45, 0.8, [-0.6, 1.9, -6]),
		box(dark, [0.12, 1.2, 0.12], [0, 0.6, 5]),
		box(dark, [0.12, 1.2, 0.12], [1.4, 0.6, -1]),
		box(dark, [0.12, 1.2, 0.12], [-1.4, 0.6, -1])
	];
}

function launcher() {
	const leg = (angle: number) => {
		const mesh = box(dark, [0.06, 0.06, 0.9], [Math.sin(angle) * 0.36, 0.3, Math.cos(angle) * 0.36 + 0.1]);
		mesh.rotation.set(0.65, angle, 0, 'YXZ');
		return mesh;
	};
	return [leg(0), leg(2.2), leg(-2.2), box(dark, [0.12, 0.5, 0.12], [0, 0.78, 0.1])];
}

const bodies: Partial<Record<Shape, () => THREE.Object3D[]>> = {
	jeep,
	truck,
	carpet,
	tank,
	tankTurret,
	launcher,
	helicopter,
	jet,
	boat: () => boat(grey, dark),
	hull: () => boat(wood, sandDark)
};

export function buildBody(shape: Shape) {
	const group = new THREE.Group();
	group.add(...(bodies[shape] || jeep)());
	return group;
}

// The small parts of the stock bodies, by the names in the data.
export function buildDetail(name: string) {
	const group = new THREE.Group();
	const add = (...meshes: THREE.Object3D[]) => group.add(...meshes);
	switch (name) {
		case 'Spare wheel': {
			const spare = wheel(0.4, 0.24);
			spare.rotation.set(Math.PI / 2, 0, 0);
			spare.position.set(0.25, 1.15, -1.78);
			add(spare);
			break;
		}
		case 'Bags':
			add(box(green, [0.3, 0.26, 0.8], [0.86, 1.05, -0.9]), box(green, [0.3, 0.26, 0.7], [-0.86, 1.05, -0.9]));
			break;
		case 'Antenna':
			add(box(dark, [0.03, 1.8, 0.03], [-0.6, 2, -1.55]));
			break;
		case 'Antennas':
			add(box(dark, [0.04, 1.7, 0.04], [0.9, 3, -1.6]), box(dark, [0.04, 1.7, 0.04], [-0.9, 3, -1.6]));
			break;
		case 'Side skirts':
			add(box(sand, [0.08, 0.6, 5.6], [1.78, 0.98, 0]), box(sand, [0.08, 0.6, 5.6], [-1.78, 0.98, 0]));
			break;
		case 'Wing missiles':
			for (const x of [1.95, -1.95]) add(tube(dark, 0.1, 1.6, [x, 0.72, 0.7], 0.06));
			break;
		case 'Fuel tanks':
			for (const x of [2.8, -2.8]) add(tube(grey, 0.3, 4, [x, 1.4, -0.6], 0.1));
			break;
		case 'Radar mast':
			add(box(grey, [0.08, 1.4, 0.08], [0, 2.3, -2.95]), box(grey, [0.7, 0.12, 0.2], [0, 3, -2.95]));
			break;
		case 'Boxes':
			add(box(green, [0.5, 0.35, 0.7], [0.4, 1.32, 0.35]));
			break;
		case 'Flag':
			add(box(red, [0.02, 0.35, 0.6], [0, 2.75, -3.1]), box(dark, [0.03, 1.6, 0.03], [0, 2.15, -2.8]));
			break;
	}
	return group;
}

export function buildRotor(tail = false) {
	const group = new THREE.Group();
	const reach = tail ? 1.5 : 13;
	group.add(
		box(dark, [tail ? 0.12 : 0.34, 0.05, reach], [0, 0, 0]),
		box(dark, [reach, 0.05, tail ? 0.12 : 0.34], [0, 0, 0])
	);
	if (tail) {
		group.rotation.z = Math.PI / 2;
		group.position.set(0.25, 2.9, -8.4);
	} else {
		group.position.set(0, 2.62, 0);
	}
	return group;
}

export function buildRamp() {
	const group = new THREE.Group();
	group.add(box(sandDark, [1.9, 0.08, 1.6], [0, 0.72, -3.85], -0.62));
	return group;
}

// The gun's pivot is its origin.
export function buildGun(shape: GunShape) {
	const group = new THREE.Group();
	switch (shape) {
		case 'machineGun':
			group.add(box(dark, [0.12, 0.16, 0.6], [0, 0, 0]), tube(dark, 0.028, 1, [0, 0.02, 0.75]));
			group.add(
				box(green, [0.2, 0.2, 0.26], [0.17, -0.02, 0.05]),
				box(sandDark, [0.7, 0.3, 0.03], [0, -0.05, 0.32])
			);
			break;
		case 'minigun':
			group.add(box(dark, [0.2, 0.2, 0.5], [0, 0, 0]), tube(dark, 0.075, 0.9, [0, 0, 0.65]));
			break;
		case 'launcher':
			group.add(box(green, [0.3, 0.3, 0.7], [0, 0, 0]), tube(green, 0.12, 0.9, [0, 0.04, 0.6]));
			break;
		case 'cannon':
			group.add(tube(dark, 0.1, 4.4, [0, 0, 1.4], 0.08), tube(dark, 0.15, 0.6, [0, 0, 1.2]));
			break;
		case 'pods':
			for (const x of [0, -2.82])
				group.add(tube(dark, 0.2, 1.3, [x, 0, 0]), box(dark, [0.08, 0.2, 0.4], [x, 0.24, 0]));
			break;
		case 'small':
			group.add(tube(dark, 0.03, 0.4, [0, 0, 0]));
			break;
	}
	return group;
}

// The origin is where the soldier sits. The feet of a standing soldier are lower.
export function buildFigure(figure: Figure, selected: boolean) {
	const paint = selected ? picked : skin;
	const group = new THREE.Group();
	const head = new THREE.Mesh(new THREE.SphereGeometry(0.13, 14, 12), paint);
	head.position.set(0, 0.76, 0.02);
	group.add(head, box(paint, [0.42, 0.56, 0.24], [0, 0.32, 0]));
	const legs = [0.11, -0.11];
	if (figure === 'stands') legs.forEach((x) => group.add(box(paint, [0.16, 0.85, 0.18], [x, -0.36, 0])));
	else {
		legs.forEach((x) => group.add(box(paint, [0.15, 0.15, 0.5], [x * (figure === 'rides' ? 2 : 1), 0.02, 0.26])));
		legs.forEach((x) => group.add(box(paint, [0.13, 0.42, 0.13], [x * (figure === 'rides' ? 2 : 1), -0.2, 0.48])));
	}
	if (figure !== 'sits') {
		for (const x of [0.24, -0.24]) group.add(box(paint, [0.1, 0.1, 0.55], [x, 0.42, 0.27]));
	}
	return group;
}

export function setPlace(object: THREE.Object3D, place: Place) {
	object.position.set(place.side, place.up, place.forward);
	return object;
}

let pictures: Partial<Record<Figure, string>> | null = null;

// Small pictures of the poses, drawn once.
export function posePictures() {
	if (pictures) return pictures;
	const drawn: Partial<Record<Figure, string>> = {};
	const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
	renderer.setSize(96, 96, false);
	const camera = new THREE.PerspectiveCamera(30, 1, 0.1, 20);
	camera.position.set(2.6, 0.9, 2.6);
	camera.lookAt(0, 0.15, 0.1);
	for (const figure of ['drives', 'sits', 'stands', 'rides'] as Figure[]) {
		const scene = new THREE.Scene();
		addLights(scene);
		scene.add(buildFigure(figure, false));
		if (figure === 'drives') scene.add(box(dark, [0.4, 0.4, 0.04], [0, 0.42, 0.6], -0.4));
		if (figure === 'stands') scene.add(setPlace(buildGun('machineGun'), { side: 0, up: 0.42, forward: 0.8 }));
		if (figure === 'rides') scene.add(box(sandDark, [0.3, 0.3, 1.5], [0, -0.2, 0.3]));
		renderer.render(scene, camera);
		drawn[figure] = renderer.domElement.toDataURL();
	}
	renderer.dispose();
	pictures = drawn;
	return drawn;
}

export function addLights(scene: THREE.Scene) {
	scene.add(new THREE.HemisphereLight(0xdfe9f5, 0x3b3a36, 0.9));
	const key = new THREE.DirectionalLight(0xffffff, 1.1);
	key.position.set(2, 4, 3);
	const rim = new THREE.DirectionalLight(0x9ec4ea, 0.5);
	rim.position.set(-3, 2, -3);
	scene.add(key, rim);
}
