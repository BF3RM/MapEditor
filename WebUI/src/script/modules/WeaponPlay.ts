import Vue from 'vue';
import { gameplay } from './Gameplay';
import type { FieldTarget, GameplayChange } from './Gameplay';
import { guidOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { on } from './VEXT';
import type { WeaponModel, WeaponOwner } from './WeaponData';
import { previewedAttachments } from './WeaponDocumentState';
import type { WeaponDocumentState } from './WeaponDocumentState';

// Individual Play of the weapon editor (ext/Client/WeaponPlay.lua), and what the author has to do before an edit shows
// in the weapon the soldier holds.

// starting waits for the soldier. In game the game has the input, in editing the panels have it.
export type WeaponPlayState = 'off' | 'starting' | 'game' | 'editing';

export type AppliesAfter = 'fire' | 'aim' | 'reload' | 'equip';

export const appliesLabels: Record<AppliesAfter, string> = {
	fire: 'Fire again',
	aim: 'Aim again',
	reload: 'Reload again',
	equip: 'Re-equip'
};

type Changes = Record<string, GameplayChange>;

export const weaponPlay = Vue.observable({
	state: 'off' as WeaponPlayState,
	document: null as WeaponDocumentState | null,
	busy: false,
	error: '',
	// The document that the error is about.
	failed: null as WeaponDocumentState | null,
	// The project's changes when the weapon was equipped, and when the author last gave the input to the game.
	equipped: {} as Changes,
	resumed: {} as Changes,
	// The unlock guids of the equipped attachments.
	attachments: ''
});

on('WeaponPlayState', (state: WeaponPlayState) => {
	if (state === 'game') weaponPlay.resumed = currentChanges();
	weaponPlay.state = state;
});

// Read when the weapon object is made, or a reference that it keeps from then on.
const EQUIP_FIELDS =
	/^(Ammo\.(MagazineCapacity|NumberOfMagazines)|FireLogic\.FireLogicType(Array.*)?|Shot\.ProjectileData|Sound|FireEffects[13]p.*)$/;

// What makes the game read a changed value. role is the record's place in the resolved weapon.
export function appliesAfter(role: WeaponOwner | 'zoomLevel' | 'attachment', field: string): AppliesAfter {
	switch (role) {
		case 'primary':
			if (EQUIP_FIELDS.test(field)) return 'equip';
			return /^FireLogic\.(Reload|AlwaysAutoReload|HoldOffReload|ForceReload)/.test(field) ? 'reload' : 'fire';
		case 'sway':
			return field === 'Modifiers' ? 'equip' : 'fire';
		case 'projectile':
			return 'fire';
		case 'aiming':
			return field === 'ZoomLevels' ? 'equip' : 'aim';
		case 'zoomLevel':
			return 'aim';
		default:
			return 'equip';
	}
}

export function isPlaying(document: WeaponDocumentState) {
	return weaponPlay.state !== 'off' && weaponPlay.document === document;
}

function playedModel() {
	return weaponPlay.state !== 'off' && weaponPlay.document ? weaponPlay.document.model : null;
}

function currentChanges(): Changes {
	const changes: Changes = {};
	for (const change of gameplay.changes) changes[change.id] = change;
	return changes;
}

function roleOf(model: WeaponModel, instance: string) {
	const isIt = (owner: Owner | null) => !!owner && guidOf(owner) === instance.toLowerCase();
	const roles = ['data', 'firing', 'primary', 'projectile', 'sway', 'aiming'] as WeaponOwner[];
	const role = roles.find((name) => isIt(model[name]));
	if (role) return role;
	if (model.zoomLevels.some(isIt)) return 'zoomLevel';
	const inAttachment = model.attachments.some((item) =>
		[item.unlock, ...item.sway, ...item.modifiers.flatMap((modifier) => modifier.owners)].some(isIt)
	);
	return inAttachment ? 'attachment' : null;
}

function differs(before: Changes, change: GameplayChange) {
	const now = gameplay.changes.find((other) => other.id === change.id);
	const then = before[change.id];
	return JSON.stringify(now && now.value) !== JSON.stringify(then && then.value);
}

function pendingOf(change: GameplayChange): AppliesAfter | null {
	const role = roleOf(playedModel()!, change.instance);
	if (!role) return null;
	const action = appliesAfter(role, change.field);
	return differs(action === 'equip' ? weaponPlay.equipped : weaponPlay.resumed, change) ? action : null;
}

function covers(change: GameplayChange, target: FieldTarget) {
	return (
		change.instance.toLowerCase() === target.instance.toLowerCase() &&
		(target.field === change.field || /^[.[]/.test(target.field.slice(change.field.length))) &&
		target.field.startsWith(change.field)
	);
}

// A change that was reset is only in the earlier lists.
function knownChanges() {
	return Object.values({ ...weaponPlay.equipped, ...weaponPlay.resumed, ...currentChanges() });
}

// What the author has to do in the game before this field's edit shows, or null.
export function pendingAction(target: FieldTarget): AppliesAfter | null {
	if (!playedModel()) return null;
	const change = knownChanges().find((item) => covers(item, target));
	return change ? pendingOf(change) : null;
}

// The unlocks of the previewed attachments.
export function attachmentsOf(document: WeaponDocumentState) {
	return previewedAttachments(document).map((item) => ({
		partition: item.unlock.partition,
		instance: item.unlock.instance.guid.toString()
	}));
}

// Every action that the edits since the last equip still need. Re-equip covers the others.
export function pendingActions(): AppliesAfter[] {
	if (!playedModel()) return [];
	const actions = knownChanges()
		.map(pendingOf)
		.filter((action): action is AppliesAfter => !!action);
	if (actions.includes('equip') || JSON.stringify(attachmentsOf(weaponPlay.document!)) !== weaponPlay.attachments)
		return ['equip'];
	return [...new Set(actions)];
}

async function send(op: string, document?: WeaponDocumentState) {
	const attachments = document && attachmentsOf(document);
	const changes = currentChanges();
	weaponPlay.busy = true;
	weaponPlay.error = '';
	try {
		await window.vext.request('WeaponPlay', {
			op,
			weapon: document && { ...document.asset.row.unlock, attachments }
		});
		if (!document) return;
		weaponPlay.document = document;
		weaponPlay.equipped = changes;
		weaponPlay.resumed = changes;
		weaponPlay.attachments = JSON.stringify(attachments);
	} catch (error) {
		weaponPlay.error = (error as Error).message;
		weaponPlay.failed = document || weaponPlay.document;
	} finally {
		weaponPlay.busy = false;
	}
}

// Starts Play with this weapon, or returns to the game. A weapon other than the equipped one is equipped first.
export async function play(document: WeaponDocumentState) {
	if (weaponPlay.busy) return;
	if (weaponPlay.state === 'off') {
		weaponPlay.document = document;
		await send('start', document);
		return;
	}
	if (weaponPlay.document !== document) await send('equip', document);
	if (!weaponPlay.error) await send('resume');
}

// Gives the soldier a fresh copy of the weapon. It keeps its position and aim, and gets full ammunition.
export function reequip() {
	return send('equip', weaponPlay.document!);
}

export function stopPlay() {
	return send('stop');
}
