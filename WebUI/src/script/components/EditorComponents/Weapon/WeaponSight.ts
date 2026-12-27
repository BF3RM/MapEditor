import Vue from 'vue';
import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import type { EditMerge } from '@/script/commands/ServerEditCommand';
import { onGameplayPush, requestBuild, rowKey, settle, weaponArgs } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import {
	assetName,
	currentValue,
	follow,
	referenceAt,
	referenceTo,
	sameInstance
} from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { readNotes } from '@/script/modules/WeaponData';
import type { Attachment } from '@/script/modules/WeaponData';
import { refreshWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { errorText } from '@/script/modules/Utils';
import { modifierOf } from './AttachmentChanges';
import { movableObjects, placementOf, runAttachmentOp } from './WeaponAttachments';

// How the player looks through a sight. The sight stays on its rail and the game moves the held weapon by the attachment's
// WeaponOffsetData, so that the sight is in the middle of the view, where the shots go.

export interface Point {
	x: number;
	y: number;
	z: number;
}

// The eye of the aiming soldier in the space of the weapon, in metres. x points left.
export interface Eye {
	position: Point;
	direction: Point;
	// This vu.exe can draw the lens of a real scope.
	canDrawLens: boolean;
}

// Centimetres from where the sight sits. eye is how far the eye is behind it.
export interface Look {
	up: number;
	right: number;
	eye: number;
}

type Axis = keyof Point;

// The game's reticles are this far in front of the sight, in metres.
export const RETICLE_DISTANCE = 0.33;

// The view that the names of most of the game's sights compare with, in degrees: 17.2 is 4x and 20 is 3.4x. Those named
// 8x and 12x magnify less.
const UNAIMED_VIEW = 62.5;

const axes: Axis[] = ['x', 'y', 'z'];

// How far the eye moves over the weapon for each unit of WeaponZoomedOffsetX, Y and Z below and above zero, in metres.
// The animation takes -1 to 1. Measured in the game on the AK-74M and the Remington 870, checked on the M1911 and the P90.
const travel: Record<Axis, [number, number]> = {
	x: [0.0066, 0.007],
	y: [-0.0897, -0.042],
	z: [-0.0763, -0.062]
};

// How high the player looks over the sights of the game, in centimetres, by the folder of the model. Measured on the
// AK-74M, and within 0.1 cm the same on the Remington 870.
const sightHeights: Record<string, number> = {
	acog: 3.2,
	ballistic_scope: 3.5,
	eotech: 3.4,
	irnv: 3.9,
	kobra: 4,
	m145: 3.7,
	pka: 2.9,
	'pka-s': 4.4,
	'pks-07': 3.5,
	'pso-1': 3.3,
	rifle_scope: 3.7,
	rx01: 3.4
};

// The preview measures the eye of the soldier again after each Play, and never twice exactly the same. In metres.
const MEASURE_ERROR = 0.001;

const OFFSETS = 'AnimationConfiguration.WeaponOffsetModuleData';

const state = Vue.observable({
	eyes: {} as Record<string, Eye | null>,
	// The weapon with a sight open in Details.
	open: null as WeaponDocumentState | null
});

// How much larger the world is with this view while aiming, in degrees.
export function magnificationOf(view: number) {
	const halfTangent = (degrees: number) => Math.tan((degrees * Math.PI) / 360);
	return halfTangent(UNAIMED_VIEW) / halfTangent(view);
}

export function eyeOf(document: WeaponDocumentState): Eye | null {
	return state.eyes[rowKey(document.asset.row)] || null;
}

function setEye(document: WeaponDocumentState, eye: Eye | null) {
	Vue.set(state.eyes, rowKey(document.asset.row), eye);
}

// Takes the eye that the preview measured, or null before it measures another hold. One that the author already has stays,
// so that his numbers do not move.
export function takeMeasuredEye(document: WeaponDocumentState, eye: Eye | null) {
	const known = eyeOf(document)?.position;
	if (known && eye) {
		const { x, y, z } = eye.position;
		if (Math.hypot(x - known.x, y - known.y, z - known.z) < MEASURE_ERROR) return;
	}

	setEye(document, eye);
}

// The eye line that the preview draws.
export function shownEye(document: WeaponDocumentState) {
	return state.open === document ? eyeOf(document) : null;
}

export function openSight(document: WeaponDocumentState | null) {
	state.open = document;
}

export function pointAt({ position, direction }: Eye, z: number): Point {
	const along = (z - position.z) / direction.z;
	return { x: position.x + direction.x * along, y: position.y + direction.y * along, z };
}

// The WeaponOffsetData that the weapon has with the attachment.
function followOffsets(document: WeaponDocumentState, attachment: Attachment) {
	const modifier = modifierOf(attachment, 'WeaponAnimationConfigurationModifier');
	return modifier ? follow(modifier, OFFSETS) : follow(document.model!.data, 'WeaponStates[0].' + OFFSETS);
}

function offsetOf(offsets: Owner): Point {
	const value = (axis: string) => currentValue(offsets, 'WeaponZoomedOffset' + axis) as number;
	return { x: value('X'), y: value('Y'), z: value('Z') };
}

const moved = (axis: Axis, offset: number) => offset * travel[axis][offset < 0 ? 0 : 1];

// The offset that moves the eye from where it is with the present one, and the axis that cannot go so far.
function offsetFor(present: Point, from: Point, to: Point) {
	const offset = { ...present };
	let tooFar: Axis | null = null;
	for (const axis of axes) {
		const change = to[axis] - from[axis];
		if (Math.abs(change) < 0.0001) continue;
		const distance = moved(axis, present[axis]) + change;
		const side = distance * travel[axis][0] > 0 ? 1 : 0;
		offset[axis] = distance / travel[axis][side];
		if (Math.abs(offset[axis]) > 1) tooFar = axis;
	}
	return { offset, tooFar };
}

export interface Reticle {
	file: { name: string; handle: string };
	color: number[];
}

// The lens of a real scope, see ext/Server/ScopeLens.lua. In metres in the space of the sight's model. The server finds
// what the author did not set.
export interface Lens {
	eye: Point;
	center?: Point;
	radius?: number;
	exitPupil?: number;
}

function sightNote(document: WeaponDocumentState, attachment: Attachment) {
	const notes = readNotes<{ unlock: RecordRef; reticle?: Reticle; lens?: Lens }>(document.asset, '@attachments');
	return notes.find(({ unlock }) => sameInstance(unlock, attachment.unlock));
}

// The own picture that a sight has.
export function reticleOf(document: WeaponDocumentState, attachment: Attachment): Reticle | null {
	return sightNote(document, attachment)?.reticle || null;
}

export function lensOf(document: WeaponDocumentState, attachment: Attachment): Lens | null {
	return sightNote(document, attachment)?.lens || null;
}

// The socket object that has a model for aiming only.
export function reticleObject(attachment: Attachment) {
	const isReticle = (object: Owner) => !referenceAt(object, 'Asset1p') && !!referenceAt(object, 'Asset1pzoom');
	return attachment.objects.find(isReticle) || null;
}

// The scopes of the game have their reticle in the model for aiming.
export function hasScopeModel(attachment: Attachment) {
	return attachment.objects.some((object) => {
		const hip = referenceAt(object, 'Asset1p');
		const aiming = referenceAt(object, 'Asset1pzoom');
		return !!hip && !!aiming && hip.instance !== aiming.instance;
	});
}

// Null when the attachment has no sight of the game.
export async function sightHeight(attachment: Attachment) {
	for (const object of attachment.objects) {
		const mesh = await follow(object, 'Asset1p');
		const folder = mesh && assetName(mesh).toLowerCase().split('/').slice(-2)[0];
		if (folder && sightHeights[folder]) return sightHeights[folder];
	}
	return null;
}

// Where the sight sits in the weapon's space, in metres.
export function sightPosition(attachment: Attachment): Point {
	const reticle = reticleObject(attachment);
	const objects = movableObjects(attachment).filter((object) => object !== reticle);
	const { forward, up, right } = objects.length ? placementOf(objects) : { forward: 0, up: 0, right: 0 };
	return { x: -right / 100, y: up / 100, z: forward / 100 };
}

export function lookOf(eye: Eye, sight: Point): Look {
	const { x, y, z } = pointAt(eye, sight.z);
	return { up: (y - sight.y) * 100, right: (sight.x - x) * 100, eye: (z - eye.position.z) * 100 };
}

// An own reticle sits on the eye line. The picture of a game's reticle has the height of its sight in the model.
function reticleOn(document: WeaponDocumentState, attachment: Attachment, from: Eye, to: Eye, height: number | null) {
	const object = reticleObject(attachment);
	if (!object) return undefined;
	const transform = currentValue(object, 'Transform') as PreviewTransform;
	const { trans, up } = transform;
	const line = pointAt(to, trans.z);
	if (reticleOf(document, attachment)) return flatTransform(line, Math.hypot(up.x, up.y, up.z));
	if (height !== null) return { ...transform, trans: { ...line, y: line.y - height / 100 } };
	const present = pointAt(from, trans.z);
	return { ...transform, trans: { x: trans.x + line.x - present.x, y: trans.y + line.y - present.y, z: trans.z } };
}

const refusals: Record<Axis, string> = {
	x: "The soldier can't hold the weapon more than 0.7 cm sideways. Move the sight instead.",
	y: "The soldier can't hold the weapon that low or high. Move the sight instead.",
	z: "The soldier can't hold the weapon that near or far."
};

// Makes the soldier look through the sight there. Needs the eye, which the preview sends in its view Through the sight.
// Returns why it is not possible, or ''.
export async function aimAt(
	document: WeaponDocumentState,
	attachment: Attachment,
	change: Partial<Look>,
	merge?: EditMerge
) {
	const from = eyeOf(document)!;
	const sight = sightPosition(attachment);
	const { up, right, eye } = { ...lookOf(from, sight), ...change };
	const line: Eye = { ...from, position: { x: sight.x - right / 100, y: sight.y + up / 100, z: sight.z } };
	const to: Eye = { ...from, position: pointAt(line, sight.z - eye / 100) };

	const offsets = (await followOffsets(document, attachment))!;
	const { offset, tooFar } = offsetFor(offsetOf(offsets), from.position, to.position);
	if (tooFar) return refusals[tooFar];

	try {
		const args = {
			offset,
			eye: to.position,
			reticle: reticleOn(document, attachment, from, to, await sightHeight(attachment))
		};
		const reply = await runAttachmentOp(document, attachment, 'Eye line', 'aimAttachment', args, merge);
		// The preview reports the exact eye once the soldier holds the weapon there.
		setEye(document, to);
		if (reply?.copied) await refreshWeapon(document);
		return '';
	} catch (error) {
		return errorText(error);
	}
}

export function flatTransform(position: Point, size: number): PreviewTransform {
	return {
		left: { x: size, y: 0, z: 0 },
		up: { x: 0, y: size, z: 0 },
		forward: { x: 0, y: 0, z: size },
		trans: position
	};
}

onGameplayPush('reticleBuilt', (result) => settle(result.id, result));

export function importReticle(
	document: WeaponDocumentState,
	attachment: Attachment,
	file: string | Reticle['file'],
	color: number[]
) {
	const args = { ...weaponArgs(document.asset.row), unlock: referenceTo(attachment.unlock), file, color };
	return requestBuild('importReticle', args) as Promise<{ file: Reticle['file']; model: string }>;
}
