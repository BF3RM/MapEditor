import type { VueConstructor } from 'vue';
import { getFilename } from '@/script/modules/Utils';
import type { WeaponDocumentState, WeaponPartId } from '@/script/modules/WeaponDocumentState';
import { modeOptions, shortNumber } from '@/script/modules/GunFields';
import { fieldNumber, partChanged, zoomLevelCount } from '@/script/modules/WeaponFields';
import { fireModes } from '@/script/modules/WeaponTiming';
import { roundOf } from '@/script/modules/Ammunition';
import WeaponAmmunition from './WeaponAmmunition.vue';
import WeaponAmmunitionChart from './WeaponAmmunitionChart.vue';
import WeaponAttachments from './WeaponAttachments.vue';
import WeaponLoadout from './WeaponLoadout.vue';
import WeaponModelPart from './WeaponModelPart.vue';
import { isModelChanged, modelName, modelState } from './WeaponModels';
import type { ModelUse } from './WeaponModels';
import { unplayedMotions, usedMotions } from './WeaponMotions';
import WeaponMotions from './WeaponMotions.vue';
import WeaponMotionTimeline from './WeaponMotionTimeline.vue';
import WeaponSettings from './WeaponSettings.vue';
import WeaponSoundsAndEffects from './WeaponSoundsAndEffects.vue';
import WeaponTimeline from './WeaponTimeline.vue';
import { changesIn } from '@/script/modules/GameplayRecords';

// One entry of the parts list. Every component gets the props document (WeaponDocumentState) and visible. The
// functions run only when the document's model is read.
export interface WeaponPart {
	id: WeaponPartId;
	label: string;
	// Shown beside the label.
	summary: (document: WeaponDocumentState) => string;
	// The part differs from the weapon it was made from, or from the stock weapon.
	changed: (document: WeaponDocumentState) => boolean;
	// Something in the part needs the author.
	attention?: (document: WeaponDocumentState) => boolean;
	// Shown in Details, one below the other.
	details: VueConstructor[];
	// Shown below the viewport.
	lower?: VueConstructor;
}

function linkName(document: WeaponDocumentState, role: string) {
	const link = document.asset.links.find((item) => item.role === role);
	return link ? getFilename(link.name || link.path) : '';
}

function firingSummary(document: WeaponDocumentState) {
	const mode = fieldNumber(document, 'mode');
	const option = modeOptions.find((item) => item.value === mode);
	if (!option) return '';
	if (mode !== fireModes.automatic && mode !== fireModes.burst) return option.label;
	const rate = fieldNumber(document, mode === fireModes.burst ? 'burstRate' : 'rate');
	return option.label + ', ' + shortNumber(rate) + '/min';
}

function reloadSummary(document: WeaponDocumentState) {
	const capacity = fieldNumber(document, 'capacity');
	if (isNaN(capacity)) return '';
	if (capacity < 0) return 'Never reloads';
	return capacity + ' loaded, ' + shortNumber(fieldNumber(document, 'reloadTime')) + ' s';
}

function aimingSummary(document: WeaponDocumentState) {
	return zoomLevelCount(document) > 1 ? shortNumber(fieldNumber(document, 'aimedView')) + ' deg' : 'Cannot aim';
}

function handlingSummary(document: WeaponDocumentState) {
	const recoil = fieldNumber(document, 'recoil');
	return isNaN(recoil) ? '' : shortNumber(recoil) + ' deg recoil';
}

// Fields of the projectile that belong to Sounds and effects.
const soundOrEffect = /^(TrailEffect|EngineEffect|DetonationEffect|FlyBySound|@impacts)/;

export const weaponParts: WeaponPart[] = [
	{
		id: 'weapon',
		label: 'Weapon',
		summary: () => '',
		changed: (document) => partChanged(document, 'weapon'),
		details: [WeaponSettings, WeaponLoadout],
		lower: WeaponTimeline
	},
	{
		id: 'model',
		label: 'Model',
		summary: (document) => modelName(modelState(document, 'held')!.value),
		changed: (document) =>
			(['held', 'aiming', 'otherPlayers'] as ModelUse[]).some((use) => isModelChanged(document, use)) ||
			document.model!.parts.some((part) => !part.shown),
		details: [WeaponModelPart]
	},
	{
		id: 'firing',
		label: 'Firing',
		summary: firingSummary,
		changed: (document) => partChanged(document, 'firing'),
		details: [WeaponSettings],
		lower: WeaponTimeline
	},
	{
		id: 'ammunition',
		label: 'Ammunition',
		summary: (document) => {
			const { projectile } = document.model!;
			return (projectile && roundOf(projectile)?.name) || linkName(document, 'Ammunition');
		},
		changed: ({ model }) =>
			changesIn(model!.projectile, model!.explosion).some(({ field }) => !soundOrEffect.test(field)) ||
			changesIn(model!.primary).some(({ field }) =>
				/^Shot\.(Projectile|Initial|NumberOfBulletsPerShell)/.test(field)
			),
		details: [WeaponAmmunition],
		lower: WeaponAmmunitionChart
	},
	{
		id: 'reload',
		label: 'Reload',
		summary: reloadSummary,
		changed: (document) => partChanged(document, 'reload'),
		details: [WeaponSettings],
		lower: WeaponTimeline
	},
	{
		id: 'aiming',
		label: 'Aiming',
		summary: aimingSummary,
		changed: (document) => partChanged(document, 'aiming'),
		details: [WeaponSettings]
	},
	{
		id: 'handling',
		label: 'Handling',
		summary: handlingSummary,
		changed: (document) => partChanged(document, 'handling'),
		details: [WeaponSettings]
	},
	{
		id: 'attachments',
		label: 'Attachments',
		summary: ({ model }) => {
			const { attachments } = model!;
			const on = attachments.filter((item) => item.allowed);
			if (on.length === 1) return on[0].label;
			return attachments.length ? on.length + ' on' : 'None';
		},
		changed: ({ model }) =>
			changesIn(model!.data).some(({ field }) => field.startsWith('WeaponModifierData')) ||
			model!.attachments.some(
				(item) =>
					item.custom ||
					!item.allowed ||
					changesIn(...item.objects, ...item.modifiers.flatMap(({ owners }) => owners)).length > 0
			),
		attention: ({ model }) => model!.attachments.some((item) => item.otherModel),
		details: [WeaponAttachments]
	},
	{
		id: 'motions',
		label: 'Motions',
		summary: (document) => {
			const { length } = usedMotions(document);
			return length ? length + ' replaced' : '';
		},
		changed: (document) => usedMotions(document).length > 0,
		attention: (document) => unplayedMotions(document).length > 0,
		details: [WeaponMotions],
		lower: WeaponMotionTimeline
	},
	{
		id: 'sounds',
		label: 'Sounds and effects',
		summary: () => '',
		changed: ({ model }) =>
			changesIn(
				model!.primary,
				...model!.attachments.flatMap((item) => item.modifiers.flatMap(({ owners }) => owners))
			).some(({ field }) => /^(Sound$|FireEffects[13]p|OverHeat\.OverHeatEffect)/.test(field)) ||
			changesIn(model!.projectile, model!.explosion).some(({ field }) => soundOrEffect.test(field)),
		details: [WeaponSoundsAndEffects]
	}
];
