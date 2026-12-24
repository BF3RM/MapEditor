import Field, { normalizeFieldName } from '@/script/types/ebx/Field';
import type Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { Guid } from '@/script/types/Guid';
import { fieldState, readInstance, storedState } from './Gameplay';
import type { FieldTarget, GameplayAsset, GameplayLink } from './Gameplay';
import { nameList } from './Utils';
import { asList } from './VEXT';

// An instance with the guid of the partition that owns it, which every edit target needs.
export interface Owner {
	partition: string;
	instance: Instance;
}

export interface RefValue {
	partition: string;
	instance: string;
}

export type ValueKind = 'float' | 'int' | 'bool' | 'enum' | 'ref' | 'string';

// One labelled value. field is the EBX path from its owner as the partition JSON names it.
export interface FieldSpec {
	label: string;
	field: string;
	kind?: ValueKind;
	// The enum type of an enum value.
	enumType?: string;
	unit?: string;
	// -1 is stored for an unlimited amount.
	unlimited?: boolean;
	hint?: string;
	// Shown, but not edited: engine bookkeeping or values that only make sense together with others.
	readOnly?: boolean;
}

export interface WeaponValue {
	field: string;
	label: string;
	unit: string;
	target: FieldTarget;
	value: unknown;
}

// One group of unlocks of which a player picks one.
export interface AttachmentSlot {
	// Sight, Accessory, Barrel, Ammunition or Camouflage.
	label: string;
	// The unlocks a player can pick, in the game's order. The one for no attachment is among them.
	choices: AttachmentChoice[];
}

export interface AttachmentChoice extends RefValue {
	label: string;
}

// The texts and pictures of an own attachment in the game's menu.
export interface AttachmentMenu {
	description?: string;
	// The unlock of the attachment whose pictures it shows.
	picture?: RefValue;
	// The author's file, or its name to take it in.
	image?: { name: string; handle: string } | string;
}

export interface Attachment {
	// '' for one that is in no list.
	slot: string;
	// The list of the weapon that has it, or null.
	part: Owner | null;
	unlock: Owner;
	// The unlock's asset name, or its guid when it has none.
	name: string;
	// The name to show.
	label: string;
	// Players can pick it, or always have it.
	allowed: boolean;
	// Every player has it with this weapon.
	isAlwaysOn: boolean;
	// Made in this project for this weapon.
	custom: boolean;
	// It does not come from an attachment of the game.
	isBlank: boolean;
	menu: AttachmentMenu;
	// It is switched off because it was placed for another model.
	otherModel: boolean;
	// The socket objects it shows on the weapon.
	objects: Owner[];
	// WeaponModifierData entries for this unlock, in authored order, with their index in the array.
	modifiers: { index: number; owners: Owner[] }[];
	sway: Owner[];
	// The strongest zoom level it gives the weapon, or null when it leaves the weapon's zoom alone.
	zoomLevel: Owner | null;
	// What the weapon fires with it, or null when that is the weapon's own round.
	projectile: Owner | null;
}

// What ext/Server/WeaponAttachments.lua saves with a weapon about each attachment it made, switched off or placed.
interface AttachmentNote {
	unlock: RefValue;
	part?: RefValue;
	name?: string;
	allowed: boolean;
	custom?: boolean;
	isBlank?: boolean;
	otherModel?: boolean;
	menu?: AttachmentMenu;
	// Its place in the slot's list with the switched off attachments in it.
	index: number;
}

// A part of the game's model that is a record of its own, such as a rail.
export interface WeaponPart {
	object: Owner;
	label: string;
	shown: boolean;
}

interface FiringRecords {
	firing: Owner | null;
	primary: Owner | null;
	projectile: Owner | null;
	explosion: Owner | null;
	sway: Owner | null;
}

// Another weapon that the deployment screen shows for the same blueprint, with the attachment that it always has.
export interface OtherVariant {
	name: string;
	attachment: Attachment | null;
}

interface AimingRecords {
	aiming: Owner | null;
	zoomLevels: Owner[];
}

// The records are those of the attachment that the weapon always has when it brings its own, such as the ammunition of the
// M9 SUPP. and the firing settings of the G17C.
export interface WeaponModel extends FiringRecords, AimingRecords {
	data: Owner;
	// The records of the weapon without an attachment.
	base: FiringRecords & AimingRecords;
	slots: AttachmentSlot[];
	attachments: Attachment[];
	otherVariants: OtherVariant[];
	// Socket objects the weapon always shows, such as its rail.
	objects: Owner[];
	// These objects and the ones the author hid.
	parts: WeaponPart[];
}

export interface AmmoModel {
	data: Owner;
	explosion: Owner | null;
	dud: Owner | null;
}

// Readable names of enum members. The values come from the game (GameEnums.ts). A member without a label here shows
// its own name without the wc/wabs prefix of WeaponClassEnum and WeaponAnimBaseSetEnum.
const ENUM_LABELS: Record<string, string> = {
	fltSingleFire: 'Single',
	fltSingleFireWithBoltAction: 'Pump or bolt action',
	fltAutomaticFire: 'Automatic',
	fltBurstFire: 'Burst',
	fltHoldAndRelease: 'Hold and release',
	fltDetonatedFiring: 'Placed and detonated',
	rtSingleBullet: 'One round at a time',
	rtMagazine: 'Whole magazine',
	rtMagazineWithPossibleShorterReload: 'Faster if not empty',
	WeaponAnimType_NoAddon: 'No addon',
	WeaponAnimType_Bipod: 'Bipod',
	WeaponAnimType_Foregrip: 'Foregrip',
	WeaponAnimType_40mm_GL: '40mm grenade launcher',
	WeaponAnimType_40mm_GL_Fire: '40mm grenade launcher, firing',
	WeaponAnimType_Underslung_Shotgun: 'Underslung shotgun',
	WeaponAnimType_Underslung_Shotgun_Fire: 'Underslung shotgun, firing',
	WeaponAnimType_Straight_Pull_Bolt: 'Straight pull bolt',
	WeaponAnimType_Extended_Mag: 'Extended magazine',
	rlWeaponSwitchCancelsUnfinishedReload: 'Weapon switch cancels it',
	rlReloadUnaffectedByWeaponSwitch: 'Continues after weapon switch',
	QttHand: 'Hand',
	QttBag: 'Bag',
	AntHitReactionWeaponType_Pistol: 'Pistol',
	AntHitReactionWeaponType_SMG: 'SMG',
	AntHitReactionWeaponType_AssaultRifle: 'Assault rifle',
	AntHitReactionWeaponType_LMG: 'LMG',
	AntHitReactionWeaponType_Shotgun: 'Shotgun',
	AntHitReactionWeaponType_SniperRifle: 'Sniper rifle',
	AntHitReactionWeaponType_Explosion: 'Explosion',
	AntHitReactionWeaponType_Flashbang: 'Flashbang',
	AntHitReactionWeaponType_Melee: 'Melee'
};

export function enumLabel(member: string) {
	return ENUM_LABELS[member] || member.replace(/^(wc|wabs)/, '');
}

// Splits 'Shot.InitialSpeed.z' or 'FireLogic.FireLogicTypeArray[1]' into names and zero-based indices.
function segments(path: string): (string | number)[] {
	const out: (string | number)[] = [];
	for (const part of path.split('.')) {
		const match = /^([^[]+)((?:\[\d+\])*)$/.exec(part);
		if (!match) return [];
		out.push(match[1]);
		for (const index of match[2].match(/\d+/g) || []) out.push(Number(index));
	}
	return out;
}

// The Field at a path, or undefined. A vector axis is not a Field, see valueAt.
export function fieldAt(instance: Instance, path: string): Field<any> | undefined {
	let fields: Record<string, Field<any>> | undefined = instance.fields;
	let field: Field<any> | undefined;

	for (const segment of segments(path)) {
		if (typeof segment === 'number') {
			const items = field && Array.isArray(field.value) ? field.value : null;
			field = items ? items[segment] : undefined;
		} else {
			field = fields ? fields[normalizeFieldName(segment)] : undefined;
		}

		if (!field) return undefined;
		fields =
			field.value && typeof field.value === 'object' && !Array.isArray(field.value) ? field.value : undefined;
	}

	return field;
}

function refValue(reference: Reference): RefValue {
	return {
		partition: reference.partitionGuid.toString().toLowerCase(),
		instance: reference.instanceGuid.toString().toLowerCase()
	};
}

// The plain value at a path: a number, boolean, string, enum number, RefValue or a list of these. undefined when the path
// is absent.
export function valueAt(instance: Instance, path: string): unknown {
	const axis = /^(.*)\.([xyzw])$/.exec(path);
	if (axis) {
		const vector = fieldAt(instance, axis[1]);
		if (vector && vector.value && typeof vector.value[axis[2]] === 'number') return vector.value[axis[2]];
	}

	const field = fieldAt(instance, path);
	return field && plainValue(field.value);
}

function plainValue(value: unknown): unknown {
	if (value instanceof Reference) return refValue(value);
	return Array.isArray(value) ? value.map((item: Field<any>) => plainValue(item.value)) : value;
}

export function guidOf(owner: Owner) {
	return owner.instance.guid.toString().toLowerCase();
}

export function referenceTo(owner: Owner): RefValue {
	return { partition: owner.partition, instance: guidOf(owner) };
}

export function sameInstance(ref: unknown, owner: Owner) {
	return !!ref && (ref as RefValue).instance === guidOf(owner);
}

export function targetOf(owner: Owner, field: string): FieldTarget {
	return { partition: owner.partition, instance: guidOf(owner), field };
}

// The current value: the project's change when there is one, else the value the partition was read with.
export function currentValue(owner: Owner, field: string) {
	return fieldState(targetOf(owner, field), valueAt(owner.instance, field)).value;
}

export function isEmptyReference(value: RefValue | null | undefined): value is null | undefined {
	return !value || !value.instance || value.instance === Guid.EMPTY;
}

// The reference that a field has, or null when it has none.
export function referenceAt(owner: Owner, field: string): RefValue | null {
	const value = currentValue(owner, field) as RefValue | null | undefined;
	return isEmptyReference(value) ? null : value;
}

// The records are read with the values that the server has. Restore can give a list the weapon's own copies, which its
// stock value does not name.
function storedValue(owner: Owner, field: string) {
	return storedState(targetOf(owner, field), valueAt(owner.instance, field)).value;
}

// An internal reference has a zero partition guid and lives in the partition of the instance that holds it.
export function partitionOf(ref: RefValue, from: Owner | null) {
	return !ref.partition || ref.partition === Guid.EMPTY ? from?.partition || '' : ref.partition;
}

async function read(ref: RefValue | null | undefined, from: Owner | null, name = ''): Promise<Owner | null> {
	if (isEmptyReference(ref)) return null;
	const partition = partitionOf(ref, from);
	if (!partition) return null;
	const instance = await readInstance(partition, ref.instance, name);
	return instance ? { partition, instance } : null;
}

// Follows the reference at a path, using the project's change to it when there is one.
export function follow(owner: Owner, field: string) {
	return read(storedValue(owner, field) as RefValue | null, owner);
}

// The same for an owner that is still being read.
async function followFrom(owner: Promise<Owner | null>, field: string) {
	const from = await owner;
	return from && follow(from, field);
}

async function followAll(owner: Owner, field: string) {
	const entries = Array.from({ length: listLength(owner, field) }, (_, i) => follow(owner, `${field}[${i}]`));
	return (await Promise.all(entries)).filter(Boolean) as Owner[];
}

async function followAllFrom(owner: Promise<Owner | null>, field: string) {
	const from = await owner;
	return from ? followAll(from, field) : [];
}

export function readLink(link: GameplayLink) {
	return read({ partition: link.partition.toLowerCase(), instance: link.instance.toLowerCase() }, null, link.path);
}

async function linked(asset: GameplayAsset, role: string): Promise<Owner | null> {
	const link = asset.links.find((l) => l.role === role);
	return link ? readLink(link) : null;
}

// The asset name an Asset instance carries, such as weapons/ak74m/u_ak74m.
export function assetName(owner: Owner) {
	const name = valueAt(owner.instance, 'Name');
	return typeof name === 'string' && name ? name : '';
}

function listLength(owner: Owner, field: string) {
	const items = storedValue(owner, field);
	return Array.isArray(items) ? items.length : 0;
}

// By the end of the unlock's name, without punctuation. Unlock data has no readable name.
const ATTACHMENT_LABELS: Record<string, string> = {
	rx01: 'Reflex',
	eotech: 'Holographic',
	acog: 'ACOG (4x)',
	irnv: 'IRNV',
	riflescope: 'Rifle scope (8x)',
	rifle6xscope: 'Rifle scope (6x)',
	ballisticscope: 'Ballistic scope (12x)',
	ballistic20xscope: 'Ballistic scope (20x)',
	m145: 'M145 (3.4x)',
	kobra: 'Kobra',
	pkas: 'PKA-S',
	pka: 'PK-A (3.4x)',
	pso1: 'PSO-1 (4x)',
	pso01: 'PSO-1 (4x)',
	pks07: 'PKS-07 (7x)',
	extendedmag: 'Extended magazine',
	flashlight: 'Tactical light',
	light: 'Tactical light',
	targetpointer: 'Laser sight',
	laser: 'Laser sight',
	flashsuppressor: 'Flash suppressor',
	silencer: 'Suppressor',
	soundsuppressor: 'Suppressor',
	suppressor: 'Suppressor',
	heavybarrel: 'Heavy barrel',
	foregrip: 'Foregrip',
	bipod: 'Bipod',
	straightpull: 'Straight pull bolt',
	flechette: 'Flechette',
	frag: 'Frag',
	slug: 'Slug',
	buckshot: 'Buckshot',
	buck: 'Buckshot'
};

function knownLabel(name: string): string | undefined {
	const plain = name.toLowerCase().replace(/[^a-z0-9]/g, '');
	const key = Object.keys(ATTACHMENT_LABELS)
		.filter((end) => plain.endsWith(end))
		.sort((a, b) => b.length - a.length)[0];
	return ATTACHMENT_LABELS[key];
}

export function attachmentLabel(name: string) {
	return knownLabel(name) || name.split('/').pop()!.replace(/^U_/i, '').replace(/_/g, ' ');
}

// What an attachment shows, such as "Tactical light and suppressor" for U_M1911_Tactical_Unlock.
async function shownLabel(objects: Owner[]) {
	const meshes = await Promise.all(objects.map((object) => follow(object, 'Asset1p')));
	const names = meshes.map((mesh) => mesh && knownLabel(assetName(mesh).replace(/_1p(_mesh)?$/i, '')));
	const labels = [...new Set(names.filter(Boolean) as string[])];
	return nameList(labels.map((label, index) => (index ? label.toLowerCase() : label)));
}

// The game's menu knows a list of attachments by its place.
const SLOT_LABELS = ['Sight', 'Accessory', 'Barrel', 'Camouflage'];

// The unlocks that stand for no attachment, by the end of their name.
const EMPTY_UNLOCKS = [
	'nooptics',
	'noprimaryaccessory',
	'nosecondaryrail',
	'nosecondaryaccessory',
	'nocamo',
	'defaultcamo'
];

function unlockName(unlock: Owner) {
	return assetName(unlock).split('/').pop()!.toLowerCase();
}

function isEmptyUnlock(unlock: Owner) {
	return EMPTY_UNLOCKS.includes(unlockName(unlock));
}

export function readNotes<T>(asset: GameplayAsset, field: string): T[] {
	const unlock = asset.row.sharedUnlock;
	return asList<T>(unlock && fieldState({ ...unlock, field }, null).value);
}

async function readParts(asset: GameplayAsset, data: Owner, shown: Owner[]): Promise<WeaponPart[]> {
	const notes = readNotes<{ object: RefValue }>(asset, '@parts').filter(
		({ object }) => !shown.some((owner) => sameInstance(object, owner))
	);
	const hidden = (await Promise.all(notes.map(({ object }) => read(object, data)))).filter(Boolean) as Owner[];
	const parts = await Promise.all(
		shown.concat(hidden).map(async (object) => {
			const mesh =
				(await follow(object, 'Asset1p')) ||
				(await follow(object, 'Asset1pzoom')) ||
				(await follow(object, 'Asset3p'));
			const name = mesh ? assetName(mesh).split('/').pop()! : '';
			const label = name.replace(/_?mesh$/i, '').replace(/_/g, ' ') || 'Part';
			return { object, label, shown: shown.includes(object) };
		})
	);
	const guid = ({ object }: WeaponPart) => object.instance.guid.toString();
	parts.sort((a, b) => a.label.localeCompare(b.label) || guid(a).localeCompare(guid(b)));
	return parts.map((part) => {
		const same = parts.filter(({ label }) => label === part.label);
		return same.length > 1 ? { ...part, label: `${part.label} ${same.indexOf(part) + 1}` } : part;
	});
}

async function readSocketObjects(data: Owner) {
	const sockets = await followAll(data, 'Sockets');
	return Promise.all(
		sockets.map(async (socket) => ({
			unlock: currentValue(socket, 'UnlockAsset') as RefValue | null,
			objects: await followAll(socket, 'AvailableObjects')
		}))
	);
}

async function readZoomLevel(modifiers: Owner[]) {
	const modifier = modifiers.filter((owner) => owner.instance.typeName === 'WeaponAimingSimulationModifier').pop();
	const aiming = modifier && (await follow(modifier, 'AimingController'));
	return (aiming && (await followAll(aiming, 'ZoomLevels')).pop()) || null;
}

// The game creates the blueprint a shot names. A WeaponProjectileModifier then changes nothing.
export function firesBlueprint(primary: Owner) {
	return !!referenceAt(primary, 'Shot.Projectile');
}

async function readReplacedProjectile(modifiers: Owner[], weaponPrimary: Promise<Owner | null>) {
	const last = (type: string) => modifiers.filter((owner) => owner.instance.typeName === type).pop();
	const firingModifier = last('WeaponFiringDataModifier');
	const firing = firingModifier && (await follow(firingModifier, 'WeaponFiring'));
	const ownPrimary = firing ? await follow(firing, 'PrimaryFire') : null;
	const primary = ownPrimary || (await weaponPrimary);
	const modifier = last('WeaponProjectileModifier');
	if (modifier && !(primary && firesBlueprint(primary))) return follow(modifier, 'ProjectileData');
	return ownPrimary && follow(ownPrimary, 'Shot.ProjectileData');
}

function readModifiers(data: Owner, primary: Promise<Owner | null>) {
	return Promise.all(
		Array.from({ length: listLength(data, 'WeaponModifierData') }, async (_, index) => {
			const owners = await followAll(data, `WeaponModifierData[${index}].Modifiers`);
			const [zoomLevel, projectile] = await Promise.all([
				readZoomLevel(owners),
				readReplacedProjectile(owners, primary)
			]);
			const unlock = currentValue(data, `WeaponModifierData[${index}].UnlockAsset`);
			return { index, unlock, owners, zoomLevel, projectile };
		})
	);
}

// The unlocks of a slot in their order, with those that are switched off.
async function readUnlocks(part: Owner, notes: AttachmentNote[]) {
	const off = notes
		.filter((note) => !note.allowed && note.part && sameInstance(note.part, part))
		.sort((a, b) => a.index - b.index);
	const [on, offUnlocks] = await Promise.all([
		followAll(part, 'SelectableUnlocks'),
		Promise.all(off.map((note) => read(note.unlock, part)))
	]);
	const unlocks = on.map((unlock) => ({ unlock, allowed: true }));
	offUnlocks.forEach((unlock, i) => {
		if (unlock) unlocks.splice(off[i].index, 0, { unlock, allowed: false });
	});
	return unlocks;
}

async function readSlots(data: Owner, notes: AttachmentNote[]) {
	const table = followFrom(follow(data, 'Customization'), 'Customization');
	const parts = await followAllFrom(table, 'UnlockParts');
	return Promise.all(parts.map(async (part) => ({ part, unlocks: await readUnlocks(part, notes) })));
}

async function readAttachments(
	asset: GameplayAsset,
	data: Owner,
	primary: Promise<Owner | null>,
	sway: Promise<Owner | null>,
	extra: Owner | null
) {
	const notes = readNotes<AttachmentNote>(asset, '@attachments');
	const readObjects = async () => {
		const sockets = await readSocketObjects(data);
		const objects = sockets.filter((s) => isEmptyReference(s.unlock)).flatMap((s) => s.objects);
		return { sockets, objects, parts: await readParts(asset, data, objects) };
	};
	const [{ sockets, objects, parts }, modifiers, swayModifiers, unlockParts] = await Promise.all([
		readObjects(),
		readModifiers(data, primary),
		followAllFrom(sway, 'Modifiers'),
		readSlots(data, notes)
	]);
	const slots: AttachmentSlot[] = [];
	const attachments: Attachment[] = [];

	const describe = (unlock: Owner, part: Owner | null, allowed: boolean): Attachment => {
		const note = notes.find((item) => sameInstance(item.unlock, unlock));
		const name = assetName(unlock) || unlock.instance.guid.toString();
		const own = modifiers.filter((entry) => sameInstance(entry.unlock, unlock));
		return {
			slot: '',
			part,
			unlock,
			name,
			label: note?.name || attachmentLabel(name),
			allowed,
			isAlwaysOn: !!extra && guidOf(extra) === guidOf(unlock),
			custom: !!note?.custom,
			isBlank: !!note?.isBlank,
			menu: note?.menu || {},
			otherModel: !allowed && !!note?.otherModel,
			objects: sockets.filter((socket) => sameInstance(socket.unlock, unlock)).flatMap((s) => s.objects),
			modifiers: own.map(({ index, owners }) => ({ index, owners })),
			sway: swayModifiers.filter((s) => sameInstance(currentValue(s, 'UnlockAsset'), unlock)),
			zoomLevel:
				own
					.map((entry) => entry.zoomLevel)
					.filter(Boolean)
					.pop() || null,
			projectile:
				own
					.map((entry) => entry.projectile)
					.filter(Boolean)
					.pop() || null
		};
	};

	unlockParts.forEach(({ part, unlocks }, index) => {
		// The game puts ammunition in the place of the barrels, such as for shotguns.
		const hasBarrels =
			!unlocks.length || unlocks.some(({ unlock }) => unlockName(unlock) === 'nosecondaryaccessory');
		const slot = index === 2 && !hasBarrels ? 'Ammunition' : SLOT_LABELS[index];
		const items = unlocks.map(({ unlock, allowed }) => ({ ...describe(unlock, part, allowed), slot }));
		slots.push({
			label: slot,
			choices: items
				.filter((item) => item.allowed)
				.map(({ unlock, label }) => ({ ...referenceTo(unlock), label: isEmptyUnlock(unlock) ? 'None' : label }))
		});
		attachments.push(...items.filter((item) => !isEmptyUnlock(item.unlock)));
	});

	// A sight that comes with the weapon has the settings of one.
	const describeExtra = async (unlock: Owner) => {
		const attachment = describe(unlock, null, true);
		if (!attachment.custom && !knownLabel(attachment.name))
			attachment.label = (await shownLabel(attachment.objects)) || attachment.label;
		const aims = attachment.modifiers.some(({ owners }) =>
			owners.some((owner) => owner.instance.typeName === 'WeaponAnimationConfigurationModifier')
		);
		return { ...attachment, slot: aims && attachment.objects.length ? 'Sight' : '' };
	};
	if (extra && !attachments.some((item) => item.isAlwaysOn)) attachments.unshift(await describeExtra(extra));

	const { variants = [], unlock } = asset.row;
	const otherVariants = await Promise.all(
		variants
			.filter((variant) => variant.unlock.instance !== unlock!.instance)
			.map(async (variant) => {
				const attachment = await followFrom(read(variant.unlock, null), 'Extra');
				return { name: variant.name, attachment: attachment ? await describeExtra(attachment) : null };
			})
	);
	return { slots, attachments, objects, parts, otherVariants };
}

// The firing settings that an attachment brings, such as those of the laser of the G17C.
async function readFiringOf(attachment: Owner, data: Owner) {
	const entries = Array.from(
		{ length: listLength(data, 'WeaponModifierData') },
		(_, i) => `WeaponModifierData[${i}]`
	);
	const own = entries.filter((entry) => sameInstance(currentValue(data, entry + '.UnlockAsset'), attachment));
	const modifiers = (await Promise.all(own.map((entry) => followAll(data, entry + '.Modifiers')))).flat();
	const modifier = modifiers.filter((owner) => owner.instance.typeName === 'WeaponFiringDataModifier').pop();
	return modifier ? follow(modifier, 'WeaponFiring') : null;
}

async function readAimingRecords(readAiming: Promise<Owner | null>): Promise<AimingRecords> {
	const [aiming, zoomLevels] = await Promise.all([readAiming, followAllFrom(readAiming, 'ZoomLevels')]);
	return { aiming, zoomLevels };
}

// The ammunition and the aim that an attachment brings.
async function readOwnRecords({ projectile, modifiers }: Attachment) {
	const aims = modifiers
		.flatMap(({ owners }) => owners)
		.filter((owner) => owner.instance.typeName === 'WeaponAimingSimulationModifier')
		.pop();
	return {
		...(projectile && { projectile, explosion: await follow(projectile, 'Explosion') }),
		...(aims && (await readAimingRecords(follow(aims, 'AimingController'))))
	};
}

async function readFiringRecords(firing: Owner | null): Promise<FiringRecords> {
	const readPrimary = followFrom(Promise.resolve(firing), 'PrimaryFire');
	const readProjectile = followFrom(readPrimary, 'Shot.ProjectileData');
	const [primary, projectile, explosion, sway] = await Promise.all([
		readPrimary,
		readProjectile,
		followFrom(readProjectile, 'Explosion'),
		followFrom(Promise.resolve(firing), 'WeaponSway')
	]);
	return { firing, primary, projectile, explosion, sway };
}

// Resolves the records a weapon document shows, each by reference from the blueprint's Object.
export async function resolveWeapon(asset: GameplayAsset): Promise<WeaponModel> {
	const data = await linked(asset, 'Data');
	if (!data) throw new Error('The weapon data of this blueprint is not loaded.');

	const { unlock } = asset.row;
	const extra = unlock ? await followFrom(read(unlock, null), 'Extra') : null;
	const readBase = follow(data, 'WeaponFiring').then(readFiringRecords);
	const ownFiring = extra && (await readFiringOf(extra, data));
	const readUsed = ownFiring ? readFiringRecords(ownFiring) : readBase;
	const [base, used, aiming, attachments] = await Promise.all([
		readBase,
		readUsed,
		readAimingRecords(follow(data, 'AimingController')),
		readAttachments(
			asset,
			data,
			readUsed.then(({ primary }) => primary),
			readUsed.then(({ sway }) => sway),
			extra
		)
	]);

	const alwaysOn = attachments.attachments.find((item) => item.isAlwaysOn);
	const own = alwaysOn && (await readOwnRecords(alwaysOn));
	return { data, ...used, ...aiming, ...own, base: { ...base, ...aiming }, ...attachments };
}

export async function resolveAmmo(asset: GameplayAsset): Promise<AmmoModel> {
	// Projectile data opened without a blueprint is its own root.
	const row = asset.row;
	const data = /Blueprint$/.test(row.type)
		? await linked(asset, 'Data')
		: await read({ partition: row.partition.toLowerCase(), instance: row.instance.toLowerCase() }, null, row.path);
	if (!data) throw new Error('The projectile data of this asset is not loaded.');

	const explosion = await follow(data, 'Explosion');
	const dud = fieldAt(data.instance, 'DudExplosion') ? await follow(data, 'DudExplosion') : null;
	return { data, explosion, dud };
}

// Expands 'FireEffects1p[].Effect' to one spec per array element, numbering the labels.
export function expandSpecs(owner: Owner, specs: FieldSpec[]): FieldSpec[] {
	const out: FieldSpec[] = [];
	for (const spec of specs) {
		const split = spec.field.indexOf('[]');
		if (split === -1) {
			out.push(spec);
			continue;
		}

		const count = listLength(owner, spec.field.slice(0, split));
		for (let i = 0; i < count; i++) {
			const field = spec.field.slice(0, split) + `[${i}]` + spec.field.slice(split + 2);
			out.push({ ...spec, field, label: count > 1 ? `${spec.label} ${i + 1}` : spec.label });
		}
	}
	return out.filter((spec) => currentValue(owner, spec.field) !== undefined);
}

export function readValues(owner: Owner, specs: FieldSpec[]): WeaponValue[] {
	return expandSpecs(owner, specs).map((spec) => ({
		field: spec.field,
		label: spec.label,
		unit: spec.unit || '',
		target: targetOf(owner, spec.field),
		value: currentValue(owner, spec.field)
	}));
}

const RELOAD: FieldSpec[] = [
	{ label: 'Reload time', field: 'FireLogic.ReloadTime', unit: 's' },
	{ label: 'Time with rounds left', field: 'FireLogic.ReloadTimeBulletsLeft', unit: 's' },
	{ label: 'Rounds count at', field: 'FireLogic.ReloadThreshold' },
	{ label: 'Delay when empty', field: 'FireLogic.ReloadDelay', unit: 's' },
	{ label: 'Reload', field: 'FireLogic.ReloadType', kind: 'enum', enumType: 'ReloadType' }
];

export type WeaponOwner = 'data' | 'firing' | 'primary' | 'projectile' | 'sway' | 'aiming';

// A table of values under one owner. A cell's field is the row path, a dot and the column field.
export interface Grid {
	title: string;
	rows: { label: string; path: string }[];
	columns: { label: string; field: string; unit?: string; hint?: string }[];
}

export interface Section {
	title: string;
	owner: WeaponOwner;
	specs: FieldSpec[];
	grids?: Grid[];
	// Starts closed, so opening a weapon does not lay out every row.
	collapsed?: boolean;
}

// One spec per grid cell, labelled as the grid view labels it.
export function gridSpecs(grid: Grid): FieldSpec[] {
	return grid.rows.flatMap((row) =>
		grid.columns.map((column) => ({
			label: row.label + ', ' + column.label,
			field: row.path + '.' + column.field,
			unit: column.unit,
			hint: column.hint
		}))
	);
}

const STANCES = [
	{ label: 'Stand, hip', path: 'Stand.NoZoom' },
	{ label: 'Stand, aimed', path: 'Stand.Zoom' },
	{ label: 'Crouch, hip', path: 'Crouch.NoZoom' },
	{ label: 'Crouch, aimed', path: 'Crouch.Zoom' },
	{ label: 'Prone, hip', path: 'Prone.NoZoom' },
	{ label: 'Prone, aimed', path: 'Prone.Zoom' }
];

const SPREAD_COLUMNS = [
	{
		label: 'Min',
		field: 'MinAngle',
		unit: 'deg',
		hint: 'Spread recovers down to this angle while not firing.'
	},
	{
		label: 'Max',
		field: 'MaxAngle',
		unit: 'deg',
		hint: 'A shot adds spread only while spread is below this angle.'
	},
	{ label: 'Per shot', field: 'IncreasePerShot', unit: 'deg' },
	{ label: 'Recovery', field: 'DecreasePerSecond', unit: 'deg/s' }
];

export const SWAY_GRIDS: Grid[] = [
	{
		title: 'Spread',
		rows: STANCES,
		columns: [
			{ label: 'Min, still', field: 'BaseValue.MinAngle', unit: 'deg', hint: SPREAD_COLUMNS[0].hint },
			{ label: 'Max, still', field: 'BaseValue.MaxAngle', unit: 'deg', hint: SPREAD_COLUMNS[1].hint },
			{
				label: 'Min, moving',
				field: 'Moving.MinAngle',
				unit: 'deg',
				hint: 'Used above 0.5 m/s, blended in by speed.'
			},
			{ label: 'Max, moving', field: 'Moving.MaxAngle', unit: 'deg', hint: 'Used above 0.5 m/s.' },
			{ label: 'Per shot', field: 'BaseValue.IncreasePerShot', unit: 'deg' },
			{ label: 'Recovery', field: 'BaseValue.DecreasePerSecond', unit: 'deg/s' }
		]
	},
	{
		title: 'Recoil',
		rows: STANCES,
		columns: [
			{
				label: 'Up per shot',
				field: 'Recoil.RecoilAmplitudeIncPerShot',
				unit: 'deg',
				hint: 'The first shot multiplier scales this.'
			},
			{ label: 'Up max', field: 'Recoil.RecoilAmplitudeMax', unit: 'deg' },
			{
				label: 'Side per shot, min',
				field: 'Recoil.HorizontalRecoilAmplitudeIncPerShotMin',
				unit: 'deg',
				hint: 'Each shot picks a random side kick between min and max.'
			},
			{ label: 'Side per shot, max', field: 'Recoil.HorizontalRecoilAmplitudeIncPerShotMax', unit: 'deg' },
			{ label: 'Side max', field: 'Recoil.HorizontalRecoilAmplitudeMax', unit: 'deg' },
			{
				label: 'Recovery',
				field: 'Recoil.RecoilAmplitudeDecreaseFactor',
				hint: 'Recovery speed. It grows with the square of the time since the last shot.'
			}
		]
	}
];

const SPREAD_DETAIL_GRIDS: Grid[] = [
	{
		title: 'Moving',
		rows: STANCES,
		columns: [
			{ label: 'Per shot', field: 'Moving.IncreasePerShot', unit: 'deg' },
			{ label: 'Recovery', field: 'Moving.DecreasePerSecond', unit: 'deg/s' }
		]
	},
	{
		title: 'Jump, sprint',
		rows: [
			{ label: 'Jump, hip', path: 'Stand.NoZoom.Jumping' },
			{ label: 'Jump, aimed', path: 'Stand.Zoom.Jumping' },
			{ label: 'Sprint', path: 'Stand.NoZoom.Sprinting' }
		],
		columns: SPREAD_COLUMNS.map((column) => ({
			...column,
			hint: 'Jump spread lasts 0.5 s after a jump. Sprint spread wins over jump spread.'
		}))
	},
	{
		title: 'Stance change',
		rows: [
			{ label: 'Stand to crouch', path: 'StandToCrouch' },
			{ label: 'Stand to prone', path: 'StandToProne' },
			{ label: 'Crouch to stand', path: 'CrouchToStand' },
			{ label: 'Crouch to prone', path: 'CrouchToProne' },
			{ label: 'Prone to stand', path: 'ProneToStand' },
			{ label: 'Prone to crouch', path: 'ProneToCrouch' }
		],
		columns: [
			...SPREAD_COLUMNS.map((column) => ({
				...column,
				field: 'MaxPenaltyValue.' + column.field,
				hint: 'Spread right after the change. It blends to the new stance over the cooldown.'
			})),
			{ label: 'Cooldown', field: 'CoolDown', unit: 's' }
		]
	},
	{
		title: 'Weapon lag',
		rows: STANCES,
		columns: [
			{
				label: 'Yaw',
				field: 'GunSwayLag.RotateYawModifier',
				hint: 'How far the weapon lags behind turning left and right. Also drives roll.'
			},
			{
				label: 'Pitch',
				field: 'GunSwayLag.RotatePitchModifier',
				hint: 'How far the weapon lags behind looking up and down.'
			}
		]
	},
	{
		title: 'Suppressed',
		rows: [
			{ label: 'Hip', path: 'SuppressionModifierUnzoomed' },
			{ label: 'Aimed', path: 'SuppressionModifierZoomed' }
		],
		columns: [
			{ label: 'Min spread', field: 'DispersionMod.MinAngleModifier' },
			{ label: 'Max spread', field: 'DispersionMod.MaxAngleModifier' },
			{ label: 'Per shot', field: 'DispersionMod.IncreasePerShotModifier' },
			{ label: 'Recovery', field: 'DispersionMod.DecreasePerSecondModifier' },
			{ label: 'Recoil up', field: 'RecoilMagnitudeMod' },
			{ label: 'Recoil side', field: 'RecoilAngleMod' },
			{ label: 'Lag yaw', field: 'LagYawMod' },
			{ label: 'Lag pitch', field: 'LagPitchMod' }
		].map((column) => ({
			...column,
			hint: 'Added to the value while suppressed, scaled by log10(1 + 9 * suppression).'
		}))
	}
];

const AIM_POSE_GRID: Grid = {
	title: 'Aiming by stance',
	rows: [
		{ label: 'Stand', path: 'StandPose' },
		{ label: 'Crouch', path: 'CrouchPose' },
		{ label: 'Prone', path: 'PronePose' }
	],
	columns: [
		{
			label: 'Pitch min',
			field: 'MinimumPitch',
			unit: 'deg',
			hint: 'Lowest aim angle. Special aim constraints can override it.'
		},
		{
			label: 'Pitch max',
			field: 'MaximumPitch',
			unit: 'deg',
			hint: 'Highest aim angle. Special aim constraints can override it.'
		},
		{
			label: 'Assist angle',
			field: 'TargetingFov',
			unit: 'rad',
			hint: 'Aim assist cone. A negative value uses the current spread.'
		},
		{
			label: 'Steadiness',
			field: 'AimSteadiness',
			hint: 'Scales the speed and size of sway while aimed.'
		},
		{ label: 'Look speed', field: 'SpeedMultiplier', unit: 'x', hint: 'Look speed without supported shooting.' },
		{ label: 'Recoil', field: 'RecoilMultiplier', unit: 'x', hint: 'Scales camera recoil while aimed.' }
	]
};

const WEAPON_DISPERSION_GRID: Grid = {
	title: 'By stance',
	rows: [
		{ label: 'Stand', path: 'WeaponDispersion.StandDispersion' },
		{ label: 'Crouch', path: 'WeaponDispersion.CrouchDispersion' },
		{ label: 'Prone', path: 'WeaponDispersion.ProneDispersion' }
	],
	columns: SPREAD_COLUMNS.map((column) => ({
		...column,
		hint: 'Used when the firing function has no Dispersion list. Separate from the sway spread.'
	}))
};

const OVERHEAT_EFFECT = 'Placement of the overheat effect, when the weapon has one.';

const AXES = [
	{ axis: 'x', name: 'sideways' },
	{ axis: 'y', name: 'up' },
	{ axis: 'z', name: 'forward' }
];

// One spec per axis of a Vec3 offset in metres.
function offsetSpecs(label: string, field: string, hint: string): FieldSpec[] {
	return AXES.map(({ axis, name }) => ({ label: `${label}, ${name}`, field: `${field}.${axis}`, unit: 'm', hint }));
}

// One spec per axis of a Vec3 rotation in degrees.
function rotationSpecs(label: string, field: string, hint: string): FieldSpec[] {
	return ['x', 'y', 'z'].map((axis) => ({ label: `${label} ${axis}`, field: `${field}.${axis}`, unit: 'deg', hint }));
}

// Entity bookkeeping every entity record carries. Not weapon tuning.
const ENTITY: FieldSpec[] = [
	{ label: 'Enabled at spawn', field: 'Enabled', kind: 'bool', readOnly: true },
	{ label: 'Index in blueprint', field: 'IndexInBlueprint', kind: 'int', readOnly: true, hint: '65535 is unknown.' },
	{
		label: 'Event connection sides',
		field: 'IsEventConnectionTarget',
		kind: 'int',
		readOnly: true,
		hint: 'Which of client and server receive event connections. 2 is both, 3 is neither.'
	},
	{
		label: 'Property connection sides',
		field: 'IsPropertyConnectionTarget',
		kind: 'int',
		readOnly: true,
		hint: 'Which of client and server receive property connections. 2 is both, 3 is neither.'
	},
	{ label: 'Runtime component count', field: 'RuntimeComponentCount', kind: 'int', readOnly: true }
];

export const WEAPON_SECTIONS: Section[] = [
	{
		title: 'Identity',
		owner: 'data',
		specs: [
			{ label: 'Weapon class', field: 'WeaponClass', kind: 'enum', enumType: 'WeaponClassEnum' },
			{ label: 'Animation base set', field: 'AnimBaseSet', kind: 'enum', enumType: 'WeaponAnimBaseSetEnum' }
		]
	},
	{
		title: 'Firing',
		owner: 'primary',
		specs: [
			{ label: 'Fire mode', field: 'FireLogic.FireLogicType', kind: 'enum', enumType: 'FireLogicType' },
			{
				label: 'Selectable mode',
				field: 'FireLogic.FireLogicTypeArray[]',
				kind: 'enum',
				enumType: 'FireLogicType'
			},
			{ label: 'Rate of fire', field: 'FireLogic.RateOfFire', unit: 'rounds/min' },
			{ label: 'Rate in a burst', field: 'FireLogic.RateOfFireForBurst', unit: 'rounds/min' },
			{
				label: 'Rounds per burst',
				field: 'Shot.NumberOfBulletsPerBurst',
				kind: 'int',
				hint: 'Used only when Burst is a selectable mode.'
			},
			{ label: 'Rounds loaded', field: 'Ammo.MagazineCapacity', kind: 'int', unlimited: true },
			{
				label: 'Magazines',
				field: 'Ammo.NumberOfMagazines',
				kind: 'int',
				unlimited: true
			},
			...RELOAD,
			{ label: 'Pump or bolt time', field: 'FireLogic.BoltAction.BoltActionTime', unit: 's' },
			{ label: 'Wait before the pump', field: 'FireLogic.BoltAction.BoltActionDelay', unit: 's' },
			{ label: 'Heat per shot', field: 'OverHeat.HeatPerBullet' },
			{ label: 'Heat drop per second', field: 'OverHeat.HeatDropPerSecond' },
			{ label: 'Overheat threshold', field: 'OverHeat.OverHeatThreshold' },
			{ label: 'Overheat penalty', field: 'OverHeat.OverHeatPenaltyTime', unit: 's' }
		]
	},
	{
		title: 'Firing details',
		owner: 'primary',
		collapsed: true,
		specs: [
			{
				label: 'Delay before firing',
				field: 'FireLogic.PreFireDelay',
				unit: 's',
				hint: 'Releasing the trigger during this delay can cancel the shot.'
			},
			{ label: 'Release delay', field: 'Shot.SpawnDelay', unit: 's' },
			{
				label: 'Trigger pull needed',
				field: 'FireLogic.TriggerPullWeight',
				hint: 'Minimum fire input level that fires.'
			},
			{
				label: 'Client fire rate step',
				field: 'FireLogic.ClientFireRateMultiplier',
				readOnly: true,
				hint: 'How far the client shot counter advances per update. The client fires near 1, then subtracts 1.'
			},
			{ label: 'Fire input', field: 'FireLogic.FireInputAction', kind: 'enum', enumType: 'EntryInputActionEnum' },
			{
				label: 'Reload input',
				field: 'FireLogic.ReloadInputAction',
				kind: 'enum',
				enumType: 'EntryInputActionEnum'
			},
			{
				label: 'Fire mode input',
				field: 'FireLogic.CycleFireModeInputAction',
				kind: 'enum',
				enumType: 'EntryInputActionEnum'
			},
			{
				label: 'Tracer every',
				field: 'Ammo.TraceFrequency',
				kind: 'int',
				unit: 'rounds',
				hint: '0 turns tracers off.'
			},
			...offsetSpecs('Overheat effect offset', 'OverHeat.OverHeatEffect.Offset', OVERHEAT_EFFECT),
			...rotationSpecs('Overheat effect rotation', 'OverHeat.OverHeatEffect.Rotation', OVERHEAT_EFFECT)
		]
	},
	{
		title: 'Reload and resupply',
		owner: 'primary',
		collapsed: true,
		specs: [
			{
				label: 'Switching weapons',
				field: 'FireLogic.ReloadLogic',
				kind: 'enum',
				enumType: 'ReloadLogic'
			},
			{
				label: 'Reload when empty',
				field: 'FireLogic.AlwaysAutoReload',
				kind: 'bool',
				hint: 'Human players only.'
			},
			{
				label: 'Wait for fire release to reload',
				field: 'FireLogic.HoldOffReloadUntilFireRelease',
				kind: 'bool'
			},
			{
				label: 'Wait for zoom release to reload',
				field: 'FireLogic.HoldOffReloadUntilZoomRelease',
				kind: 'bool'
			},
			{
				label: 'Fire press forces reload',
				field: 'FireLogic.ForceReloadActionOnFireTrigger',
				kind: 'bool',
				hint: 'Skips the waits above while aimed and firing.'
			},
			{ label: 'Refill reserve automatically', field: 'Ammo.AutoReplenishMagazine', kind: 'bool' },
			{
				label: 'Automatic refill time per magazine',
				field: 'Ammo.AutoReplenishDelay',
				unit: 's',
				hint: 'Used below full reserve with finite ammunition.'
			},
			{
				label: 'Rounds per ammo bag resupply',
				field: 'Ammo.AmmoBagPickupAmount',
				kind: 'int',
				hint: '-1 gives one magazine.'
			},
			{
				label: 'Ammo bag resupply threshold',
				field: 'Ammo.AmmoBagPickupDelayMultiplier',
				unit: 'x',
				hint: 'How much supply must build up before a refill.'
			},
			{ label: 'Ammo crate time per magazine', field: 'AmmoCrateReloadDelay', unit: 's' },
			{
				label: 'Self heal while deployed',
				field: 'SelfHealTimeWhenDeployed',
				unit: 's per health point',
				hint: '0 turns it off.'
			}
		]
	},
	{
		title: 'Bolt action and charging',
		owner: 'primary',
		collapsed: true,
		specs: [
			{
				label: 'Wait for fire release to cycle bolt',
				field: 'FireLogic.BoltAction.HoldBoltActionUntilFireRelease',
				kind: 'bool'
			},
			{
				label: 'Wait for zoom release to cycle bolt',
				field: 'FireLogic.BoltAction.HoldBoltActionUntilZoomRelease',
				kind: 'bool'
			},
			{
				label: 'Fire press cycles bolt',
				field: 'FireLogic.BoltAction.ForceBoltActionOnFireTrigger',
				kind: 'bool',
				hint: 'A new fire press skips the zoom wait.'
			},
			{
				label: 'Leave zoom while cycling bolt',
				field: 'FireLogic.BoltAction.UnZoomOnBoltAction',
				kind: 'bool'
			},
			{
				label: 'Return to zoom after bolt',
				field: 'FireLogic.BoltAction.ReturnToZoomAfterBoltAction',
				kind: 'bool'
			},
			{
				label: 'Fires by itself after',
				field: 'FireLogic.HoldAndRelease.MaxHoldTime',
				unit: 's',
				hint: 'Hold and release fire mode.'
			},
			{
				label: 'Shortest hold',
				field: 'FireLogic.HoldAndRelease.Delay',
				unit: 's',
				hint: 'Power builds up only after this delay.'
			},
			{
				label: 'Power at first',
				field: 'FireLogic.HoldAndRelease.MinPowerModifier',
				unit: 'x',
				hint: 'Power scales the launch velocity.'
			},
			{ label: 'Most power', field: 'FireLogic.HoldAndRelease.MaxPowerModifier', unit: 'x' },
			{ label: 'Power gain', field: 'FireLogic.HoldAndRelease.PowerIncreasePerSecond' },
			{
				label: 'Fire when killed while holding',
				field: 'FireLogic.HoldAndRelease.ForceFireWhenKilledHolding',
				kind: 'bool'
			},
			{ label: 'Power when killed', field: 'FireLogic.HoldAndRelease.KilledHoldingPowerModifier', unit: 'x' }
		]
	},
	{
		title: 'Firing spread',
		owner: 'primary',
		collapsed: true,
		grids: [WEAPON_DISPERSION_GRID],
		specs: [
			{
				label: 'Extra while jumping',
				field: 'WeaponDispersion.JumpDispersionAngle',
				unit: 'deg',
				hint: 'Also in the air and while parachuting.'
			},
			{
				label: 'Extra while changing to or from prone',
				field: 'WeaponDispersion.ProneTransitionDispersionAngle',
				unit: 'deg'
			},
			{
				label: 'Extra while moving, hip',
				field: 'WeaponDispersion.MoveDispersionAngle',
				unit: 'deg',
				hint: 'Above 0.1 m/s.'
			},
			{
				label: 'Extra while moving, aimed',
				field: 'WeaponDispersion.MoveZoomedDispersionAngle',
				unit: 'deg',
				hint: 'Above 0.1 m/s.'
			},
			{ label: 'Extra spread recovery', field: 'WeaponDispersion.DecreasePerSecond', unit: 'deg/s' }
		]
	},
	{
		title: 'Camera recoil',
		owner: 'primary',
		collapsed: true,
		specs: [
			...['X', 'Y', 'Z'].flatMap((axis) => [
				{
					label: `Angle ${axis}, min`,
					field: `FireLogic.Recoil.MinRecoilAngle${axis}`,
					unit: 'deg',
					hint:
						'Each shot rotates the camera by a random angle between min and max.' +
						(axis === 'X' ? '' : ' The side is also random.')
				},
				{ label: `Angle ${axis}, max`, field: `FireLogic.Recoil.MaxRecoilAngle${axis}`, unit: 'deg' }
			]),
			{ label: 'Field of view kick, min', field: 'FireLogic.Recoil.MinRecoilFov', unit: 'deg' },
			{ label: 'Field of view kick, max', field: 'FireLogic.Recoil.MaxRecoilFov', unit: 'deg' },
			{
				label: 'Follows spread',
				field: 'FireLogic.Recoil.RecoilFollowsDispersion',
				kind: 'bool',
				hint: 'Scales the vehicle camera kick by spread.'
			}
		]
	},
	{
		title: 'Deploy',
		owner: 'firing',
		specs: [{ label: 'Equip time', field: 'DeployTime', unit: 's' }]
	},
	{
		title: 'Handling',
		owner: 'firing',
		collapsed: true,
		specs: [
			{
				label: 'Cooldown after switching away',
				field: 'ReactivateCooldownTime',
				unit: 's',
				hint: 'The weapon cannot come back until this runs out.'
			},
			{
				label: 'Alternate deploy group',
				field: 'AltDeployId',
				kind: 'int',
				hint: 'Switching from a weapon with the same group uses the alternate deploy time. -1 is none.'
			},
			{ label: 'Alternate deploy time', field: 'AltDeployTime', unit: 's' },
			{ label: 'No zoom after deploy for', field: 'DisableZoomOnDeployTime', unit: 's' },
			{
				label: 'Supported shooting delay, prone',
				field: 'SupportDelayProne',
				unit: 's',
				hint: 'Time to enter or leave supported shooting.'
			},
			{
				label: 'Supported shooting delay, other',
				field: 'SupportDelayStand',
				unit: 's',
				hint: 'Time to enter or leave supported shooting when not prone.'
			},
			{
				label: 'Costs whole magazine',
				field: 'ReloadWholeMags',
				kind: 'bool',
				hint: 'A partial reload still uses a full magazine from the reserve.'
			},
			{ label: 'No reload while sprinting', field: 'DisableReloadWhileSprinting', kind: 'bool' },
			{
				label: 'Sprint cancels reload',
				field: 'AbortReloadOnSprint',
				kind: 'bool',
				hint: 'Also pauses bolt cycling until the sprint ends.'
			},
			{
				label: 'Auto-aim shots',
				field: 'UseAutoAiming',
				kind: 'bool',
				hint: 'Only when auto-aim is on in the game settings.'
			},
			{ label: 'Show enemy name on aim', field: 'ShowEnemyNametagOnAim', kind: 'bool' },
			{
				label: 'Use on self',
				field: 'InflictSelfDamage',
				kind: 'bool',
				hint: 'Medkits only: targets the user instead of another soldier.'
			},
			{ label: 'Rumble, low motor', field: 'Rumble.LowRumble' },
			{ label: 'Rumble, high motor', field: 'Rumble.HighRumble' },
			{ label: 'Rumble duration', field: 'Rumble.RumbleDuration', unit: 's' }
		]
	},
	{
		title: 'Projectile',
		owner: 'primary',
		specs: [
			{ label: 'Ammunition', field: 'Shot.ProjectileData', kind: 'ref' },
			{ label: 'Launch velocity, forward', field: 'Shot.InitialSpeed.z', unit: 'm/s' },
			{ label: 'Launch velocity, up', field: 'Shot.InitialSpeed.y', unit: 'm/s' },
			{ label: 'Launch velocity, sideways', field: 'Shot.InitialSpeed.x', unit: 'm/s' },
			{ label: 'Projectiles per shot', field: 'Shot.NumberOfBulletsPerShell', kind: 'int' },
			{ label: 'Shots per press', field: 'Shot.NumberOfBulletsPerShot', kind: 'int' }
		]
	},
	{
		title: 'Launch details',
		owner: 'primary',
		collapsed: true,
		specs: [
			...offsetSpecs('Launch offset', 'Shot.InitialPosition', 'Where the projectile starts, in weapon space.'),
			...AXES.map(({ axis, name }) => ({
				label: `Launch direction, ${name}`,
				field: `Shot.InitialDirection.${axis}`,
				hint: 'Direction vector in weapon space.'
			})),
			{
				label: 'Inherit shooter velocity',
				field: 'Shot.InheritWeaponSpeedAmount',
				unit: 'x',
				hint: "Adds the shooter's movement velocity times this to the projectile."
			},
			{
				label: 'Aim from target',
				field: 'Shot.RelativeTargetAiming',
				kind: 'bool',
				hint: 'With a valid target, the offset is relative to the target and the shot aims back at it.'
			},
			{
				label: 'Spawn at camera',
				field: 'Shot.ForceSpawnToCamera',
				kind: 'bool',
				hint: 'Starts the projectile at the shooting camera instead of the weapon.'
			},
			{
				label: 'Spawn at active camera only',
				field: 'Shot.ActiveForceSpawnToCamera',
				kind: 'bool',
				hint: 'Human players only.'
			},
			{
				label: 'Visual starts at weapon bone',
				field: 'Shot.SpawnVisualAtWeaponBone',
				kind: 'bool',
				hint: 'With camera spawning: the visible projectile starts at the magazine or weapon bone.'
			}
		]
	},
	{
		title: 'Recoil and spread',
		owner: 'sway',
		grids: SWAY_GRIDS,
		specs: [
			{
				label: 'First shot recoil multiplier',
				field: 'FirstShotRecoilMultiplier',
				hint: 'Scales only the upward kick of the first shot.'
			},
			{
				label: 'Recoil recovery while firing',
				field: 'ShootingRecoilDecreaseScale',
				unit: 'x',
				hint: 'Multiplies recoil recovery while the trigger is held.'
			},
			{ label: 'Visual deviation, hip', field: 'DeviationScaleFactorNoZoom', unit: 'x' },
			{ label: 'Visual deviation, aimed', field: 'DeviationScaleFactorZoom', unit: 'x' },
			{
				label: 'Shot deviation, hip',
				field: 'GameplayDeviationScaleFactorNoZoom',
				unit: 'x',
				hint: 'Also moves the shot direction.'
			},
			{
				label: 'Shot deviation, aimed',
				field: 'GameplayDeviationScaleFactorZoom',
				unit: 'x',
				hint: 'Also moves the shot direction.'
			}
		]
	},
	{
		title: 'Spread details',
		owner: 'sway',
		collapsed: true,
		grids: SPREAD_DETAIL_GRIDS,
		specs: []
	},
	{
		title: 'Effects',
		owner: 'primary',
		specs: [
			{ label: 'Firing sound', field: 'Sound', kind: 'ref' },
			{ label: 'Muzzle effect, first person', field: 'FireEffects1p[].Effect', kind: 'ref' },
			{ label: 'Muzzle effect, third person', field: 'FireEffects3p[].Effect', kind: 'ref' }
		]
	},
	{
		title: 'Projectile effects',
		owner: 'projectile',
		specs: [
			{ label: 'Trail effect', field: 'TrailEffect', kind: 'ref' },
			{ label: 'Impact explosion', field: 'Explosion', kind: 'ref' }
		]
	},
	{
		title: 'Zoom',
		owner: 'aiming',
		specs: [
			{ label: 'Zoom time', field: 'ZoomTransitionTime', unit: 's' },
			{ label: 'Field of view transition time', field: 'FovTransitionTime', unit: 's' }
		]
	},
	{
		title: 'Aiming',
		owner: 'aiming',
		collapsed: true,
		grids: [AIM_POSE_GRID],
		specs: [
			{ label: 'Field of view transition delay', field: 'FovDelayTime', unit: 's' },
			{ label: 'Aim assist range', field: 'AimingRange', unit: 'm' },
			{
				label: 'Target lock turn rate',
				field: 'LockAimToTargetSpeed',
				unit: 'deg/s',
				hint: 'Base rate. The side turn rate also depends on how well the aim lines up.'
			},
			{ label: 'Aim after a reload', field: 'ReturnToZoomAfterReload', kind: 'bool' }
		]
	},
	{
		title: 'Weapon behavior',
		owner: 'data',
		collapsed: true,
		specs: [
			{
				label: 'Hip view, weapon',
				field: 'RenderFov',
				unit: 'deg',
				hint: 'Field of view the first person weapon renders with.'
			},
			{
				label: 'Aimed view, weapon',
				field: 'ZoomRenderFov',
				unit: 'deg',
				hint: 'Blended in with zoom. A zoom attachment can replace it.'
			},
			{
				label: 'Silenced',
				field: 'IsSilenced',
				kind: 'bool',
				hint: 'Shots do not spot the shooter. An attachment can override it.'
			},
			{
				label: 'Breath control',
				field: 'EnableBreathControl',
				kind: 'bool',
				hint: 'An attachment can override it.'
			},
			{
				label: 'Supported shooting',
				field: 'CanBeInSupportedShooting',
				kind: 'bool',
				hint: 'An attachment can override it.'
			},
			{ label: 'Select when out of ammo', field: 'AllowSwitchingToWeaponOutOfAmmo', kind: 'bool' },
			{ label: 'Select while reloading', field: 'AllowSwitchingToWeaponReloading', kind: 'bool' },
			{ label: 'Select in vehicles', field: 'AllowSwitchingToWeaponInVehicles', kind: 'bool' },
			{ label: 'Switch to primary when out of ammo', field: 'SwitchToPrimaryWhenOutOfAmmo', kind: 'bool' },
			{ label: 'Hide when out of ammo', field: 'HideWhenOutOfAmmo', kind: 'bool', hint: 'First person only.' },
			{
				label: 'Lower when aiming at teammates',
				field: 'LowerOnOwnTeam',
				kind: 'bool',
				hint: 'The soldier must allow it too.'
			},
			{
				label: 'Redeploy on state switch',
				field: 'RedeployWhenSwitchingWeaponStates',
				kind: 'bool',
				hint: 'Plays the deploy again when this weapon changes state.'
			},
			{
				label: 'State switch input',
				field: 'SwitchWeaponStateInputAction',
				kind: 'enum',
				enumType: 'EntryInputActionEnum',
				hint: 'The input that toggles detonator state.'
			},
			{
				label: 'Quick throw on switch back',
				field: 'UseQuickThrowOnAutomaticSwitchback',
				kind: 'bool',
				hint: 'Third person animation.'
			},
			{
				label: 'Quick throw style',
				field: 'QuickThrowType',
				kind: 'enum',
				enumType: 'QuickThrowTypeEnum',
				hint: 'Third person animation.'
			},
			{
				label: 'Damage source name',
				field: 'DamageGiverName',
				kind: 'string',
				hint: 'Names the weapon in damage records.'
			},
			...offsetSpecs(
				'Pickup mesh offset',
				'PickupSettings.MeshRenderOffset',
				'Used when the pickup shows the weapon mesh without blending.'
			),
			...rotationSpecs(
				'Pickup mesh rotation',
				'PickupSettings.MeshRenderRotation',
				'Used when the pickup shows the weapon mesh without blending.'
			)
		]
	},
	{
		title: 'HUD',
		owner: 'data',
		collapsed: true,
		specs: [
			{
				label: 'Crosshair spread scale, min',
				field: 'Hud.CrosshairScaleMin',
				hint: 'Sizes the crosshair from spread.'
			},
			{
				label: 'Crosshair spread scale, max',
				field: 'Hud.CrosshairScaleMax',
				hint: 'Sizes the crosshair from spread. Spread is divided by this.'
			},
			{ label: 'Hide ammo counter', field: 'Hud.HideAmmo', kind: 'bool' },
			{
				label: 'Reload prompt below',
				field: 'Hud.ReloadPrompt',
				unit: 'fraction',
				hint: 'Shows the reload prompt when the loaded fraction is below this and reserve is left.'
			},
			{
				label: 'Low ammo warning at',
				field: 'Hud.LowAmmoWarning',
				unit: 'fraction',
				hint: 'The HUD computes this but does not use the result.'
			},
			{ label: 'HUD shake from spread', field: 'Hud.CameraShakeModifier', unit: 'x' }
		]
	},
	{
		title: 'Vehicle HUD',
		owner: 'data',
		collapsed: true,
		specs: [
			{
				label: 'Altitude update rate',
				field: 'Hud.SeaLevelAltFreq',
				unit: 'Hz',
				hint: 'Vehicle HUD. 0 or less turns it off.'
			},
			{
				label: 'Heading from camera',
				field: 'Hud.UseRenderTarget',
				kind: 'bool',
				hint: 'Vehicle HUD. Uses the camera yaw instead of the world yaw.'
			},
			...[
				{ label: 'Velocity marker', field: 'Hud.UseVelocityVectorMarker' },
				{ label: 'Weapon orientation', field: 'Hud.UseWeaponOrientations' },
				{ label: 'Aim warning', field: 'Hud.UseAimWarning' },
				{ label: 'Thrust', field: 'Hud.UseThrust' },
				{ label: 'Skid and slip', field: 'Hud.UseSkidSlip' },
				{ label: 'Climb rate', field: 'Hud.UseClimbRate' },
				{ label: 'G-force', field: 'Hud.UseGForce' }
			].map((spec) => ({ ...spec, kind: 'bool' as ValueKind, hint: 'Vehicle HUD indicator.' }))
		]
	},
	{
		title: 'Entity',
		owner: 'data',
		collapsed: true,
		specs: ENTITY
	}
];

export const ZOOM_LEVEL: FieldSpec[] = [
	{ label: 'Field of view', field: 'FieldOfView', unit: 'deg' },
	{ label: 'Look speed multiplier', field: 'LookSpeedMultiplier' },
	{ label: 'Move speed multiplier', field: 'MoveSpeedMultiplier' },
	{ label: 'Sway pitch multiplier', field: 'SwayPitchMultiplier' },
	{ label: 'Sway yaw multiplier', field: 'SwayYawMultiplier' },
	{ label: 'Spread multiplier', field: 'DispersionMultiplier' },
	{ label: 'Recoil multiplier', field: 'RecoilMultiplier' }
];

export const SWAY_MODIFIER_GRID: Grid = {
	title: 'Spread and recoil multipliers',
	rows: [
		{ label: 'Stand, hip', path: 'StandNoZoomModifier' },
		{ label: 'Stand, aimed', path: 'StandZoomModifier' },
		{ label: 'Crouch, hip', path: 'CrouchNoZoomModifier' },
		{ label: 'Crouch, aimed', path: 'CrouchZoomModifier' },
		{ label: 'Prone, hip', path: 'ProneNoZoomModifier' },
		{ label: 'Prone, aimed', path: 'ProneZoomModifier' }
	],
	columns: [
		{ label: 'Min spread', field: 'DispersionMod.MinAngleModifier', unit: 'x' },
		{ label: 'Max spread', field: 'DispersionMod.MaxAngleModifier', unit: 'x' },
		{ label: 'Per shot', field: 'DispersionMod.IncreasePerShotModifier', unit: 'x' },
		{ label: 'Recovery', field: 'DispersionMod.DecreasePerSecondModifier', unit: 'x' },
		{ label: 'Recoil size', field: 'RecoilMagnitudeMod', unit: 'x' },
		{ label: 'Recoil angle', field: 'RecoilAngleMod', unit: 'x' }
	]
};

// Labelled fields of the weapon modifier types the engine applies. Unlabelled fields are listed as Meaning unknown.
export const MODIFIER_SPECS: Record<string, FieldSpec[]> = {
	WeaponShotModifier: [
		{ label: 'Launch velocity, forward', field: 'InitialSpeed.z', unit: 'm/s' },
		{ label: 'Launch velocity, up', field: 'InitialSpeed.y', unit: 'm/s' },
		{ label: 'Launch velocity, sideways', field: 'InitialSpeed.x', unit: 'm/s' },
		{
			label: 'Projectiles per shot',
			field: 'NumberOfBulletsPerShell',
			kind: 'int',
			hint: '-1 keeps the count of the shot.'
		}
	],
	WeaponMagazineModifier: [
		{ label: 'Rounds loaded', field: 'MagazineCapacity', kind: 'int', unlimited: true },
		{ label: 'Magazines', field: 'NumberOfMagazines', kind: 'int', unlimited: true }
	],
	WeaponProjectileModifier: [{ label: 'Replacement ammunition', field: 'ProjectileData', kind: 'ref' }],
	WeaponFiringDataModifier: [{ label: 'Replacement firing', field: 'WeaponFiring', kind: 'ref' }],
	WeaponSoundModifier: [{ label: 'Replacement sound', field: 'Sound', kind: 'ref' }],
	WeaponAimingSimulationModifier: [{ label: 'Replacement aiming', field: 'AimingController', kind: 'ref' }],
	WeaponAnimTypeModifier: [
		{ label: 'Animation addon', field: 'WeaponAnimType', kind: 'enum', enumType: 'WeaponAnimType' }
	],
	WeaponMiscModifier: [
		{ label: 'Silenced', field: 'IsSilenced', kind: 'bool' },
		{ label: 'Breath control', field: 'EnableBreathControl', kind: 'bool' },
		{ label: 'Supported shooting', field: 'CanBeInSupportedShooting', kind: 'bool' },
		{ label: 'Leave zoom while cycling bolt', field: 'UnZoomOnBoltAction', kind: 'bool' },
		{ label: 'Wait for zoom release to cycle bolt', field: 'HoldBoltActionUntilZoomRelease', kind: 'bool' }
	],
	WeaponZoomModifier: [
		{
			label: 'Aimed view, weapon',
			field: 'ZoomRenderFov',
			unit: 'deg',
			hint: 'Replaces the aimed field of view the first person weapon renders with.'
		}
	],
	WeaponAnimationConfigurationModifier: [
		{
			label: 'Aimed kickback',
			field: 'AnimationConfiguration.ShootModuleData.ZoomedKickbackFactor',
			unit: 'x',
			hint: 'Scales the firing animation kickback while aimed.'
		},
		{
			label: 'Firing animation',
			field: 'AnimatedFireType',
			kind: 'enum',
			enumType: 'AnimatedFireEnum',
			hint: 'Automatic keeps the weapon animation. A fire type modifier takes precedence.'
		}
	]
};

export const AMMO_SECTIONS: {
	title: string;
	owner: 'data' | 'explosion' | 'dud';
	specs: FieldSpec[];
	collapsed?: boolean;
}[] = [
	{
		title: 'Damage',
		owner: 'data',
		specs: [
			{
				label: 'Start damage',
				field: 'StartDamage',
				hint: 'Damage up to the falloff start distance from spawn.'
			},
			{ label: 'End damage', field: 'EndDamage', hint: 'Damage from the falloff end distance on.' },
			{ label: 'Falloff start', field: 'DamageFalloffStartDistance', unit: 'm' },
			{ label: 'Falloff end', field: 'DamageFalloffEndDistance', unit: 'm' },
			{ label: 'Impact damage', field: 'Damage' },
			{
				label: 'Hit impulse',
				field: 'ImpactImpulse',
				hint: 'Push along the flight direction on hit. The unit is not confirmed.'
			},
			{
				label: 'Hit reaction',
				field: 'HitReactionWeaponType',
				kind: 'enum',
				enumType: 'AntHitReactionWeaponType',
				hint: 'Weapon type the hit animation reacts to.'
			},
			{
				label: 'Damage timer',
				field: 'DistributeDamageOverTime',
				unit: 's',
				hint: 'Above 0, the health module starts a timer with damage divided by this. Repeated damage is not confirmed.'
			}
		]
	},
	{
		title: 'Flight',
		owner: 'data',
		specs: [
			{
				label: 'Projectile speed',
				field: 'InitialSpeed',
				unit: 'm/s',
				hint: "The projectile's own speed. The weapon's firing function sets the launch velocity."
			},
			{ label: 'Maximum speed', field: 'MaxSpeed', unit: 'm/s' },
			{ label: 'Engine ignition time', field: 'EngineTimeToIgnition', unit: 's' },
			{ label: 'Engine burn time', field: 'EngineTimeToLive', unit: 's' },
			{ label: 'Arming time', field: 'TimeToArm', unit: 's' },
			{ label: 'Gravity', field: 'Gravity', unit: 'm/s per s' },
			{ label: 'Lifetime', field: 'TimeToLive', unit: 's', hint: '0 or less uses 1024 s.' },
			{
				label: 'Instant hit',
				field: 'InstantHit',
				kind: 'bool',
				hint: 'One ray cast over speed times lifetime instead of flight.'
			},
			{ label: 'Extra travel on first frame', field: 'FirstFrameTravelDistance', unit: 'm' },
			{
				label: 'Active projectiles per player',
				field: 'MaxCount',
				kind: 'int',
				hint: 'The oldest is removed at the limit. 0 is no limit.'
			}
		]
	},
	{
		title: 'Fuse',
		owner: 'data',
		collapsed: true,
		specs: [
			{ label: 'Explode on expiry', field: 'DetonateOnTimeout', kind: 'bool' },
			{
				label: 'Random extra fuse time, up to',
				field: 'DetonationTimeVariation',
				unit: 's',
				hint: 'Added to the lifetime for expiry explosions.'
			},
			{
				label: 'Explosion arming time',
				field: 'TimeToArmExplosion',
				unit: 's',
				hint: 'Before this age, impact and expiry use the dud explosion.'
			},
			{
				label: 'Fuse near vehicles',
				field: 'HasVehicleDetonation',
				kind: 'bool',
				hint: "Expires the projectile below a nearby vehicle's center. Needs Explode on expiry to explode."
			},
			{ label: 'Vehicle search radius', field: 'VehicleDetonationRadius', unit: 'm' },
			{ label: 'Vehicle search starts after', field: 'VehicleDetonationActivationDelay', unit: 's' },
			{
				label: 'Ignore firing vehicle',
				field: 'SuppressOwnerVehicleDamage',
				kind: 'bool',
				hint: "Hit checks skip the shooter's vehicle."
			}
		]
	},
	{
		title: 'Visuals and sound',
		owner: 'data',
		collapsed: true,
		specs: [
			{
				label: 'Visual convergence distance',
				field: 'VisualConvergeDistance',
				unit: 'm',
				hint: 'The visible projectile blends from its visual start to its real path over this distance.'
			},
			{
				label: 'Mesh hidden for',
				field: 'InitMeshHideTime',
				unit: 's',
				hint: 'With any value above 0, the shooter does not see his own bullet at all.'
			},
			{ label: 'Stop trail on removal', field: 'StopTrailEffectOnUnspawn', kind: 'bool' },
			{ label: 'Flyby sound radius', field: 'FlyBySoundRadius', unit: 'm', hint: '0 turns it off.' },
			{ label: 'Flyby sound minimum speed', field: 'FlyBySoundSpeed', unit: 'm/s' },
			{
				label: 'Ammunition name',
				field: 'AmmunitionType',
				kind: 'string',
				hint: 'No gameplay reader found.'
			}
		]
	},
	{
		title: 'Physics projectiles',
		owner: 'data',
		collapsed: true,
		specs: [
			...['x', 'y', 'z'].map((axis) => ({
				label: `Spin ${axis}`,
				field: `InitialAngularVelocity.${axis}`,
				hint: 'Starting angular velocity of physics projectiles. Bullets do not use it.'
			})),
			{ label: 'Extra damping', field: 'ExtraDamping', kind: 'bool', hint: 'Physics projectiles only.' },
			{
				label: 'Sticks to surfaces',
				field: 'IsAttachable',
				kind: 'bool',
				hint: 'Physics projectiles attach on hits other than water.'
			},
			{
				label: 'Steepest surface to stick to',
				field: 'MaxAttachableInclination',
				unit: 'deg',
				hint: 'Explosive packs only.'
			},
			{
				label: 'Server projectile disabled',
				field: 'ServerProjectileDisabled',
				kind: 'bool',
				readOnly: true,
				hint: 'Read by physics projectile registration. No bullet spawn switch found.'
			}
		]
	},
	{
		title: 'Links',
		owner: 'data',
		specs: [
			{ label: 'Explosion', field: 'Explosion', kind: 'ref' },
			{ label: 'Dud explosion', field: 'DudExplosion', kind: 'ref' },
			{ label: 'Trail effect', field: 'TrailEffect', kind: 'ref' },
			{ label: 'Mesh', field: 'Mesh', kind: 'ref' }
		]
	},
	{
		title: 'Entity',
		owner: 'data',
		collapsed: true,
		specs: ENTITY
	}
];

export const EXPLOSION: FieldSpec[] = [
	{ label: 'Blast damage', field: 'BlastDamage' },
	{ label: 'Blast radius', field: 'BlastRadius', unit: 'm' },
	{ label: 'Inner blast radius', field: 'InnerBlastRadius', unit: 'm' },
	{ label: 'Blast impulse', field: 'BlastImpulse' },
	{ label: 'Shockwave damage', field: 'ShockwaveDamage' },
	{ label: 'Shockwave radius', field: 'ShockwaveRadius', unit: 'm' },
	{ label: 'Shockwave impulse', field: 'ShockwaveImpulse' },
	{ label: 'Shockwave time', field: 'ShockwaveTime', unit: 's' }
];

// The reload and deploy timing of a weapon, for the Animation editor's gameplay markers.
export async function reloadFields(asset: GameplayAsset): Promise<WeaponValue[]> {
	const { firing, primary } = await resolveWeapon(asset);
	if (!firing || !primary) throw new Error('The firing function of this weapon is not loaded.');
	return [
		...readValues(primary, RELOAD),
		...readValues(firing, [{ label: 'Equip time', field: 'DeployTime', unit: 's' }])
	];
}

// The scalar fields of an owner, through inline structs, that no spec labels. Their meaning is not confirmed, so the
// editor lists them read-only. label is the field path as the partition reader names it.
export function unknownLeaves(owner: Owner, specs: FieldSpec[]) {
	const known = new Set(
		expandSpecs(owner, specs).map((spec) => spec.field.split('.').map(normalizeFieldName).join('.'))
	);
	const leaves: { label: string; value: unknown }[] = [];

	const walk = (fields: Record<string, Field<any>>, prefix: string, depth: number) => {
		for (const field of Object.values(fields)) {
			// A LinearTransform holds vectors, not fields.
			if (!(field instanceof Field)) continue;
			const path = prefix + field.name;
			const value = field.value;
			if (value === null || value instanceof Reference || Array.isArray(value)) continue;
			if (typeof value === 'object' && typeof value.x === 'number') {
				const axes = ['x', 'y', 'z', 'w'].filter((axis) => typeof value[axis] === 'number');
				if (!axes.some((axis) => known.has(path + '.' + axis)))
					leaves.push({ label: path, value: axes.map((a) => value[a]) });
			} else if (typeof value === 'object') {
				if (depth < 3) walk(value, path + '.', depth + 1);
			} else if (!known.has(path)) {
				leaves.push({ label: path, value: field.enumValue || value });
			}
		}
	};

	walk(owner.instance.fields, '', 0);
	return leaves;
}

// Base damage per projectile at a distance, as the engine's BulletEntity computes it: held before the falloff start,
// linear inside the interval, held after the end. A span below 1e-6 jumps to the end damage at the start.
export function damageAt(distance: number, start: number, end: number, from: number, to: number) {
	if (distance < from) return start;
	if (to - from < 1e-6 || distance >= to) return end;
	return start + ((end - start) * (distance - from)) / (to - from);
}
