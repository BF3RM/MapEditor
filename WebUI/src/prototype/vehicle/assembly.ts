import * as THREE from 'three';
import { poses, sources } from './data';
import type { BlenderModel, Seat } from './data';
import {
	addLights,
	buildBody,
	buildDetail,
	buildFigure,
	buildGun,
	buildRamp,
	buildRotor,
	buildWheel,
	setPlace,
	wheelRadius
} from './models';
import { gunOf, modelOf } from './state';
import type { Vehicle } from './state';

// Puts the whole vehicle together from its parts. Guns are named 'gun:SEAT/GUN' and turn around their own origin,
// wheels are named 'wheel' with their axle in userData.

export interface Parts {
	root: THREE.Group;
	guns: { seat: string; object: THREE.Object3D }[];
	wheels: { object: THREE.Object3D; steers: boolean }[];
	rotors: THREE.Object3D[];
}

function shapeOf(own: Vehicle, job: 'body' | 'wheels'): BlenderModel['shape'] {
	const model = modelOf(job, own);
	if (model) return model.shape;
	return job === 'wheels' ? 'wheel' : sources.find((item) => item.id === own.source)!.shape;
}

function addSeat(parts: Parts, seat: Seat, body: string, selected: string, showFigures: boolean) {
	const { figure } = poses.find((item) => item.value === seat.pose)!;
	if (figure !== 'hidden' && showFigures) {
		const soldier = setPlace(buildFigure(figure, seat.id === selected), seat.place);
		soldier.name = 'seat:' + seat.id;
		parts.root.add(soldier);
	}
	for (const mounted of seat.guns) {
		if (mounted.gun === 'horn') continue;
		const { shape } = gunOf(mounted);
		const object = setPlace(buildGun(shape), mounted.place);
		object.name = 'gun:' + seat.id + '/' + mounted.id;
		parts.guns.push({ seat: seat.id, object });
		parts.root.add(object);
		if (shape === 'cannon' || shape === 'small' || shape === 'pods' || body === 'launcher') continue;
		const postLength = body === 'tank' ? 1 : 0.45;
		const post = new THREE.Mesh(
			new THREE.CylinderGeometry(0.05, 0.08, postLength, 10),
			new THREE.MeshStandardMaterial({ color: 0x33373c })
		);
		// The gun under the nose of a helicopter hangs, all others stand.
		const direction = mounted.gun === 'chinGun' ? 1 : -1;
		setPlace(post, { ...mounted.place, up: mounted.place.up + direction * (0.07 + postLength / 2) });
		parts.root.add(post);
	}
}

export function assemble(own: Vehicle, selected = '', showFigures = true): Parts {
	const source = sources.find((item) => item.id === own.source)!;
	const parts: Parts = { root: new THREE.Group(), guns: [], wheels: [], rotors: [] };
	const body = shapeOf(own, 'body');
	parts.root.add(buildBody(body));

	if (!own.models.body) {
		for (const name of source.details) if (!own.hidden.includes(name)) parts.root.add(buildDetail(name));
	}
	if (Object.values(own.models).includes('truck/ramp')) parts.root.add(buildRamp());

	if (source.shape === 'tank') {
		const turret = buildBody('tankTurret');
		parts.guns.push({ seat: own.seats[0]?.id || '', object: turret });
		parts.root.add(turret);
	}
	if (source.move === 'helicopter') {
		for (const job of ['rotor', 'tailRotor'] as const) {
			if (own.models[job] === 'none') continue;
			const rotor = buildRotor(job === 'tailRotor');
			parts.rotors.push(rotor);
			parts.root.add(rotor);
		}
	}

	const wheels = shapeOf(own, 'wheels');
	for (const axle of own.axles) {
		for (const side of [axle.width / 2, -axle.width / 2]) {
			const object = new THREE.Group();
			object.add(buildWheel(wheels));
			setPlace(object, { side, up: wheelRadius[wheels]!, forward: axle.forward });
			parts.wheels.push({ object, steers: axle.steers });
			parts.root.add(object);
		}
	}
	for (const seat of own.seats) addSeat(parts, seat, body, selected, showFigures);
	return parts;
}

const pictures = new Map<string, string>();
let pictureRenderer: THREE.WebGLRenderer | null = null;

// A small picture of the vehicle for the lists. It is drawn once for each state.
export function vehiclePicture(own: Vehicle) {
	const key = JSON.stringify(own);
	const known = pictures.get(key);
	if (known) return known;

	pictureRenderer ||= new THREE.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
	pictureRenderer.setSize(144, 96, false);
	const { root } = assemble(own);
	const scene = new THREE.Scene();
	addLights(scene);
	scene.add(root);

	const sphere = new THREE.Box3().setFromObject(root).getBoundingSphere(new THREE.Sphere());
	const camera = new THREE.PerspectiveCamera(30, 1.5, 0.1, 200);
	const direction = new THREE.Vector3(0.75, 0.4, 0.75).normalize();
	camera.position.copy(sphere.center).addScaledVector(direction, sphere.radius * 2.5);
	camera.lookAt(sphere.center);
	pictureRenderer.render(scene, camera);

	const picture = pictureRenderer.domElement.toDataURL();
	pictures.set(key, picture);
	return picture;
}
