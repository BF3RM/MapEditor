import Vue from 'vue';
import { editField, gameplay, resetField, rowKey, withSources } from './Gameplay';
import type { GameplayAsset, GameplayChange } from './Gameplay';
import { errorText } from './Utils';
import { guidOf, referenceTo, resolveWeapon, targetOf } from './WeaponData';
import type { Attachment, Owner, WeaponModel } from './WeaponData';
import { resolveEffective } from '@/script/components/EditorComponents/Weapon/WeaponAttachments';
import type { EffectiveWeapon } from '@/script/components/EditorComponents/Weapon/WeaponAttachments';

// The state a weapon document shares with its Details window: the resolved records, the selected part and the
// previewed attachments.

export type WeaponPartId =
	| 'weapon'
	| 'model'
	| 'firing'
	| 'ammunition'
	| 'reload'
	| 'aiming'
	| 'handling'
	| 'attachments'
	| 'motions'
	| 'sounds';

export interface WeaponDocumentState {
	asset: GameplayAsset;
	// null while the records are read, and when they cannot be.
	model: WeaponModel | null;
	error: string;
	part: WeaponPartId;
	// Counts the clicks on a part, each of which shows the part from its start.
	visits: number;
	// The text typed in the search of Details.
	search: string;
	// Unlock guids of the attachments that are previewed. They change nothing in the project.
	previewed: string[];
	// The records in use with the previewed attachments.
	effective: EffectiveWeapon | null;
	// The records in use with only the attachment that the weapon always has.
	own: EffectiveWeapon | null;
	// The records that the other variants of the weapon use.
	others: readonly { name: string; effective: EffectiveWeapon }[];
	// The names of the other variants that get an edit of the open part.
	alsoChanged: string[];
	// The guid of the attachment that is open in Details, or ''.
	openAttachment: string;
	// The field key Details scrolls to and marks.
	focus: string;
	// Shows every record, reference and change instead of the parts.
	records: boolean;
}

const states: Record<string, WeaponDocumentState> = Vue.observable({});
// The reference edits each document's records were read with.
const readWith = new Map<WeaponDocumentState, string>();
const reads = new Map<WeaponDocumentState, Promise<void>>();

// Every view of a weapon shares one state.
export function weaponDocument(asset: GameplayAsset): WeaponDocumentState {
	const key = rowKey(asset.row);
	if (!states[key]) {
		Vue.set(states, key, {
			asset,
			model: null,
			error: '',
			part: 'weapon',
			visits: 0,
			search: '',
			previewed: [],
			effective: null,
			own: null,
			others: [],
			alsoChanged: [],
			openAttachment: '',
			focus: '',
			records: false
		});
	}
	states[key].asset = asset;
	return states[key];
}

let editedChanges: typeof gameplay.changes | null = null;
let editsText = '';

// Changes when an edit points a reference at another record or changes a list.
export function referenceEdits() {
	const { changes } = gameplay;
	if (changes !== editedChanges) {
		editedChanges = changes;
		editsText = changes
			.filter((change) => change.value && typeof change.value === 'object')
			.map((change) => change.id + '=' + JSON.stringify(change.value))
			.join();
	}
	return editsText;
}

async function reloadWeapon(document: WeaponDocumentState) {
	const edits = referenceEdits();
	readWith.set(document, edits);
	try {
		const model = await resolveWeapon(document.asset);
		const alwaysOn = model.attachments.filter((item) => item.isAlwaysOn);
		const own = await resolveEffective(model, alwaysOn);
		const base = { ...model, ...model.base };
		const others = await Promise.all(
			model.otherVariants.map(async ({ name, attachment }) => ({
				name,
				effective: await resolveEffective(base, attachment ? [attachment] : [])
			}))
		);
		if (readWith.get(document) !== edits) return;
		document.model = Object.freeze(model);
		document.own = Object.freeze(own);
		document.others = Object.freeze(others);
		document.error = '';
		await resolvePreviewed(document);
	} catch (error) {
		if (readWith.get(document) !== edits) return;
		document.error = errorText(error);
		// The next refresh tries again.
		readWith.delete(document);
	}
}

// Reads the records again when a reference edit changed which ones the weapon uses. Resolves when they are read.
export async function refreshWeapon(document: WeaponDocumentState) {
	if (readWith.get(document) !== referenceEdits()) reads.set(document, reloadWeapon(document));
	const read = reads.get(document);
	await read;
	// A newer edit started another read.
	if (reads.get(document) !== read) await refreshWeapon(document);
}

// Finds the records in use again when the previewed attachments changed.
export async function resolvePreviewed(document: WeaponDocumentState) {
	const { model, previewed } = document;
	if (!model) return;
	const effective = await resolveEffective(model, previewedAttachments(document));
	if (document.model === model && document.previewed === previewed) document.effective = Object.freeze(effective);
}

// Changes a value for this weapon only. The History shows name. The document shows a refusal. Resolves to false when
// nothing was changed.
export async function editWeapon(
	document: WeaponDocumentState,
	owner: Owner,
	field: string,
	value: unknown,
	name = field
) {
	try {
		const reread = () => refreshWeapon(document);
		return !!(await editField(document.asset, targetOf(owner, field), value, 'weapon', name, reread));
	} catch {
		return false;
	}
}

// Goes back to the inherited value.
export function restoreField(owner: Owner, field: string, name = field) {
	return resetField(targetOf(owner, field), name);
}

// The project's changes to these records.
export function changesIn(...owners: (Owner | null)[]): GameplayChange[] {
	const guids = owners.filter(Boolean).map((owner) => guidOf(owner!));
	return gameplay.changes.filter((change) => !change.redirect && guids.includes(change.instance.toLowerCase()));
}

// Whether the author changed a record, or one that it is a copy of.
export function isAuthored(owner: Owner) {
	const guids = withSources(referenceTo(owner)).map(({ instance }) => instance.toLowerCase());
	return gameplay.changes.some(({ instance }) => guids.includes(instance.toLowerCase()));
}

export function attachmentId(attachment: Attachment) {
	return guidOf(attachment.unlock);
}

// The attachments of the preview, with the one that the weapon always has.
export function previewedAttachments(document: WeaponDocumentState): Attachment[] {
	if (!document.model) return [];
	return document.model.attachments.filter(
		(item) => item.isAlwaysOn || document.previewed.includes(attachmentId(item))
	);
}

// Previews an attachment in place of the previewed one in its slot, or stops previewing it.
export function togglePreview(document: WeaponDocumentState, attachment: Attachment) {
	const id = attachmentId(attachment);
	if (document.previewed.includes(id)) {
		document.previewed = document.previewed.filter((other) => other !== id);
		return;
	}
	const sameSlot = document.model!.attachments.filter((item) => item.part === attachment.part).map(attachmentId);
	document.previewed = document.previewed.filter((other) => !sameSlot.includes(other)).concat(id);
}
