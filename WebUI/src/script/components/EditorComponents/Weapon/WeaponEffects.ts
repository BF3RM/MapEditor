import Vue from 'vue';
import type { Owner } from '@/script/modules/GameplayRecords';
import { attachmentId } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { modifierOf } from './AttachmentChanges';

// Which records of a weapon and its attachments say what a shot sounds and looks like.

// The page of Sounds and effects that Details shows.
export const soundsAndEffects = Vue.observable({
	page: 'sounds' as 'sounds' | 'effects',
	// The attachment whose sounds and effects are shown, '' for those of the weapon. null shows what the previewed
	// attachments use.
	attachment: null as string | null
});

interface FireSource {
	label: string;
	// The attachment, '' for the weapon.
	value: string;
	owner: Owner;
}

// The records that say what a shot sounds or looks like: the weapon's own, and the modifiers of its attachments.
export function fireSources(document: WeaponDocumentState, type: string, own: Owner | null): FireSource[] {
	const replacing = document.model!.attachments.flatMap((attachment) => {
		const owner = modifierOf(attachment, type);
		return owner ? [{ label: 'With ' + attachment.label, value: attachmentId(attachment), owner }] : [];
	});
	return own ? [{ label: 'Without attachments', value: '', owner: own }, ...replacing] : replacing;
}

export function shownSource(document: WeaponDocumentState, type: string, sources: FireSource[]) {
	const used = document.effective?.modifiers[type]?.owner;
	return (
		sources.find(({ value }) => value === soundsAndEffects.attachment) ||
		sources.find(({ owner }) => owner === used) ||
		sources[0]
	);
}
