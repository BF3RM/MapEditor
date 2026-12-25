import { Matrix4, Vector3 } from 'three';
import type {
	PreviewGuide,
	PreviewLook,
	PreviewMarker,
	PreviewMesh
} from '@/script/components/EditorComponents/EnginePreview';
import { LinearTransform } from '@/script/types/primitives/LinearTransform';
import type { Vec3 } from '@/script/types/primitives/Vec3';
import { currentValue, referenceAt } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { chaseOf, childOf, eyeOf, lookLimits, transformOf } from './VehicleFields';
import { hasUpgrade } from './VehicleModel';
import type { VehicleModel, VehicleRecord, VehicleSeat } from './VehicleModel';

// Where the parts of a vehicle are, in the space of its body: metres, with the nose along z.

function placeOf(record: VehicleRecord): Matrix4 {
	const transform = transformOf(record.owner);
	const matrix = transform ? LinearTransform.setFromTable(transform).toMatrix() : new Matrix4();
	return record.parent ? placeOf(record.parent).multiply(matrix) : matrix;
}

function plain(matrix: Matrix4) {
	return new LinearTransform().setFromMatrix(matrix).toTable();
}

// The guns, tracks and rotors that are not part of the body.
export function meshesOf(model: VehicleModel): PreviewMesh[] {
	return model.records.flatMap((record) => {
		if (!/^(Mesh|Track)ComponentData$/.test(record.type) || hasUpgrade(record)) return [];
		const mesh = referenceAt(record.owner, 'Mesh');
		return mesh ? [{ ...mesh, transform: plain(placeOf(record)) }] : [];
	});
}

// A camera looks along its own backward axis.
const turnedRound = new Matrix4().makeRotationY(Math.PI);
const toRadians = Math.PI / 180;

function widthOf(view: VehicleRecord) {
	return Number(currentValue(view.owner, 'RegularView.FieldOfView')) * toRadians;
}

function vectorAt(owner: Owner, field: string) {
	const { x, y, z } = currentValue(owner, field) as Vec3;
	return new Vector3(x, y, z);
}

const farAway = 1000;

// The horizon and how far the player can look, from a view that looks straight ahead.
function guidesOf(model: VehicleModel, seat: VehicleSeat, eye: Matrix4): PreviewGuide[] {
	const { left, right, up, down } = lookLimits(model, seat);
	const towards = (yaw: number, pitch: number) =>
		new Vector3(Math.sin(yaw) * Math.cos(pitch), Math.sin(pitch), Math.cos(yaw) * Math.cos(pitch))
			.multiplyScalar(farAway)
			.applyMatrix4(eye);
	const limits: PreviewGuide[] = [];
	if (left) limits.push({ label: left.label, axis: 'down', at: towards(left.angle, 0) });
	if (right) limits.push({ label: right.label, axis: 'down', at: towards(-right.angle, 0) });
	if (up) limits.push({ label: up.label, axis: 'across', at: towards(0, up.angle) });
	if (down) limits.push({ label: down.label, axis: 'across', at: towards(0, -down.angle) });
	const horizon = new Vector3(0, 0, 1).transformDirection(eye).setY(0).setLength(farAway);
	horizon.add(new Vector3().setFromMatrixPosition(eye));
	return [{ label: 'Horizon', axis: 'across', at: horizon }, ...limits];
}

// What the player of a seat sees at the start, and from the camera behind the vehicle.
export function looksOf(model: VehicleModel, seat: VehicleSeat): PreviewLook[] {
	const looks: PreviewLook[] = [];
	const eye = eyeOf(model, seat);
	if (eye) {
		const place = placeOf(eye.record);
		looks.push({
			id: 'seat',
			label: 'Seat',
			transform: plain(place.clone().multiply(turnedRound)),
			fov: widthOf(eye.record),
			guides: guidesOf(model, seat, place)
		});
	}
	const chase = chaseOf(model, seat);
	if (chase) {
		const { owner } = chase.camera!;
		const target = vectorAt(owner, 'TargetOffset').applyMatrix4(placeOf(chase.record));
		const angle = Number(currentValue(owner, 'WantedAngleDeg')) * toRadians;
		const distance = Number(currentValue(owner, 'WantedDistance'));
		const back = new Vector3(0, Math.sin(angle), -Math.cos(angle)).multiplyScalar(distance);
		const from = target.clone().add(back);
		const matrix = new Matrix4().lookAt(from, target, new Vector3(0, 1, 0)).setPosition(from);
		looks.push({ id: 'behind', label: 'Behind', transform: plain(matrix), fov: widthOf(chase.record) });
	}
	return looks;
}

// Where the hips of a soldier with an own weapon are, by the number of the pose. The game has no pose for number 10.
// From the vehicle or the turret that carries the seat, to the left, up and ahead.
const openSeatHips = [
	[-0.4, 0.98, 0.48],
	[-0.46, 0.66, 0.0],
	[0.73, -1.39, 1.34],
	[-0.72, -1.39, 1.42],
	[0.6, -1.66, 0.41],
	[-0.54, -1.66, 0.54],
	[0.07, 1.63, -0.58],
	[-0.03, 1.63, -2.95],
	[-0.03, 0.76, 1.43],
	[0.07, 1.42, -1.21],
	null,
	[0.91, -1.17, -0.57],
	[-0.91, -1.18, -0.49],
	[0.92, -0.91, 1.24],
	[-0.91, -0.92, 1.19],
	[-0.22, 0.7, -0.02],
	[0.02, 1.07, -0.9],
	[-0.54, -1.66, 0.54],
	[0.6, -1.66, 0.41],
	[-0.03, 1.63, -2.95],
	[0.11, 0.35, 0.04]
];
const chestHeight = 0.4;

function chestOf(model: VehicleModel, { record }: VehicleSeat) {
	const pose = childOf(model, record, 'AntEntryEnumeration');
	const hips = openSeatHips[pose ? Number(currentValue(pose.owner, 'Value')) : 0] || [0, 0, 0];
	const at = new Vector3(...(hips as [number, number, number])).add(vectorAt(record.owner, 'SoldierOffset'));
	at.y += chestHeight;
	let turret = record.parent;
	while (turret && turret.type !== 'ChildComponentData') turret = turret.parent;
	return turret ? at.applyMatrix4(placeOf(turret)) : at;
}

// Where the player of a seat looks from.
export function placeOfSeat(model: VehicleModel, seat: VehicleSeat) {
	return seat.isOpen ? chestOf(model, seat) : placeOfPart(eyeOf(model, seat)?.record || seat.record);
}

export function placeOfPart(record: VehicleRecord) {
	return new Vector3().setFromMatrixPosition(placeOf(record));
}

// The value of Transform for a part that goes to a place of the vehicle.
export function movedTransform(record: VehicleRecord, to: Vector3) {
	const own = LinearTransform.setFromTable(transformOf(record.owner)!).toMatrix();
	const above = record.parent ? placeOf(record.parent) : new Matrix4();
	return plain(own.setPosition(to.clone().applyMatrix4(above.invert())));
}

// One marker for each seat.
export function markersOf(model: VehicleModel, open: number): PreviewMarker[] {
	return model.seats.map((seat) => {
		const { index, name } = seat;
		const at = placeOfSeat(model, seat);
		return { id: 'seat ' + index, label: name, text: String(index + 1), at, isOpen: index === open };
	});
}
