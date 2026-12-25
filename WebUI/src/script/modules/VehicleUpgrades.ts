import Vue from 'vue';
import { gameplay, recordKey, request, runOp, vehicleArgs } from './Gameplay';
import type { GameplayRow, OpReply, RecordRef } from './Gameplay';
import { currentValue, guidOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import type { Setting } from './Settings';
import { errorText } from './Utils';
import { asList } from './VEXT';
import type { VehicleDocumentState } from './VehicleDocumentState';
import { fieldSetting } from './VehicleFields';
import type { VehicleSetting } from './VehicleFields';
import { gunName, gunRecords, gunSetting } from './VehicleGuns';
import type { VehicleModel, VehicleRecord } from './VehicleModel';
import { isDriving, sendVehiclePlay } from './VehiclePlay';
import type { AttachmentMenu } from './WeaponData';

// The upgrades of a vehicle and what each of them does (ext/Server/VehicleUpgrades.lua).

export type UpgradeChoice = 'on' | 'off' | 'always';

export type UpgradeMenu = AttachmentMenu & { name?: string };

export interface UpgradeEffect {
	kind: 'value' | 'turnsOn' | 'gun' | 'jammer' | 'scan' | 'view' | 'seat';
	target: RecordRef;
	field?: string;
	// The factor of a value, and where the unlock has it.
	value?: number;
	index?: number;
	// Missing for a number that the author added.
	stock?: number;
	unlock?: RecordRef;
	// The upgrade takes the target away.
	isReplaced?: boolean;
}

export interface Upgrade {
	unlock: RecordRef;
	// Stays the same when the vehicle gets its own copy of the unlock.
	identifier: number;
	name: string;
	// The name in the game's files, when the menu has another one.
	assetName?: string;
	// From 1.
	group: number;
	choice: UpgradeChoice;
	// The entry of the menu for no upgrade.
	isNothing: boolean;
	isNew: boolean;
	menu: UpgradeMenu;
	effects: UpgradeEffect[];
}

export interface UpgradeGroup {
	// From 1.
	index: number;
	// The name in the game's files, which both groups of a helicopter have.
	id: string;
	name: string;
	upgrades: Upgrade[];
}

export interface VehicleUpgrades {
	groups: UpgradeGroup[];
	// The choices that a player has in this level, and how many the game allows.
	choices: number;
	limit: number;
}

// An upgrade of another vehicle of the level.
export interface OtherUpgrade {
	unlock: RecordRef;
	name: string;
	assetName?: string;
	group: string;
	vehicle: RecordRef & { name: string };
	// Why this vehicle cannot have it.
	why?: string;
}

const kinds: Record<string, string> = { STANCE: 'Weapon', ACTIVE: 'Gadget', PASSIVE: 'Upgrade' };
const seatNames: Record<string, string> = { PILOT: 'Pilot, ', GUNNER: 'Gunner, ' };

// The game calls a group ID_VEHICLE_STANCE, or ID_VEHICLE_PILOT_STANCE in a helicopter with a gunner.
export function groupKind(id: string) {
	return kinds[id.split('_').pop()!] || id;
}

export function groupName(id: string) {
	const seat = seatNames[id.split('_')[2]];
	return seat ? seat + groupKind(id).toLowerCase() : groupKind(id);
}

// The groups that a vehicle without upgrades gets with its first one.
export const newGroups = ['ID_VEHICLE_PASSIVE', 'ID_VEHICLE_ACTIVE', 'ID_VEHICLE_STANCE'];

export const vehicleUpgrades = Vue.observable({
	// By the key of the vehicle. Frozen, so Vue does not observe them.
	of: {} as Record<string, VehicleUpgrades>,
	errors: {} as Record<string, string>
});

export function upgradesOf(row: GameplayRow): VehicleUpgrades | undefined {
	return vehicleUpgrades.of[recordKey(row)];
}

// The upgrades that players can choose or have.
export function allowedUpgrades(row: GameplayRow) {
	const upgrades = upgradesOf(row)?.groups.flatMap((group) => group.upgrades) || [];
	return upgrades.filter(({ choice, isNothing }) => choice !== 'off' && !isNothing);
}

export interface NeedOption {
	value: string;
	label: string;
	// Missing for everybody.
	unlock?: RecordRef;
	isInverted: boolean;
	isUsed: boolean;
}

// Who can have a seat or a gun: everybody, or the players with or without one of the upgrades.
export function needOptions(row: GameplayRow, { owner }: VehicleRecord): NeedOption[] {
	const id = guidOf(owner);
	const upgrades = upgradesOf(row)?.groups.flatMap((group) => group.upgrades) || [];
	const isHeld = (effects: UpgradeEffect[], isInverted: boolean) =>
		effects.some(
			({ kind, target, isReplaced }) =>
				(kind === 'gun' || kind === 'seat') && target.instance === id && !!isReplaced === isInverted
		);
	const options = [false, true].flatMap((isInverted) =>
		upgrades
			.map(({ unlock, name, isNothing, choice, effects }) => ({
				value: (isInverted ? 'without ' : 'with ') + unlock.instance,
				label: (isInverted ? 'Players without ' : 'Players with ') + name,
				unlock,
				isInverted,
				isUsed: isHeld(effects, isInverted),
				isOffered: choice !== 'off' && !isNothing
			}))
			.filter(({ isUsed, isOffered }) => isUsed || isOffered)
	);
	const everybody = {
		value: '',
		label: 'Everybody',
		isInverted: false,
		isUsed: !options.some(({ isUsed }) => isUsed)
	};
	return [everybody, ...options];
}

// The changes that the upgrades of each vehicle were read with.
const readWith: Record<string, typeof gameplay.changes> = {};

// Reads the upgrades again after an edit. Every view of a vehicle asks for it.
export async function refreshUpgrades(row: GameplayRow) {
	const key = recordKey(row);
	const { changes } = gameplay;
	if (readWith[key] === changes) return;
	readWith[key] = changes;
	try {
		const reply = await request('upgrades', vehicleArgs(row));
		if (readWith[key] !== changes) return;
		const upgrades = asList<Upgrade>(reply.upgrades).map((upgrade) => ({
			...upgrade,
			effects: asList<UpgradeEffect>(upgrade.effects)
		}));
		const groups = asList<{ name: string }>(reply.groups).map(({ name }, i) => ({
			index: i + 1,
			id: name,
			name: groupName(name),
			upgrades: upgrades.filter((upgrade) => upgrade.group === i + 1)
		}));
		Vue.set(
			vehicleUpgrades.of,
			key,
			Object.freeze({ groups, choices: reply.choices, limit: reply.limit } as VehicleUpgrades)
		);
		Vue.delete(vehicleUpgrades.errors, key);
	} catch (error) {
		if (readWith[key] !== changes) return;
		Vue.set(vehicleUpgrades.errors, key, errorText(error));
		// The next refresh tries again.
		delete readWith[key];
	}
}

// Runs an op as one History entry. The document shows a refusal, and the result is null then.
export async function runUpgradeOp(
	document: VehicleDocumentState,
	name: string,
	op: string,
	args: Record<string, unknown> = {}
) {
	try {
		return await runOp<OpReply & { identifier?: number }>(name, op, {
			...vehicleArgs(document.asset.row),
			...args
		});
	} catch {
		return null;
	}
}

// ---------------------------------------------------------------------------------------------
// The upgrades that Play gives the author

// Without a choice the author has the first one of a group, as players do.
export function isInPlay(document: VehicleDocumentState, { group, identifier }: Upgrade) {
	const { upgrades } = upgradesOf(document.asset.row)!.groups[group - 1];
	const chosen = upgrades.find((upgrade) => document.upgrades.includes(upgrade.identifier));
	return identifier === (chosen || upgrades.find(({ choice }) => choice === 'on'))?.identifier;
}

export function useInPlay(document: VehicleDocumentState, { group, identifier }: Upgrade) {
	const same = upgradesOf(document.asset.row)!.groups[group - 1].upgrades.map((upgrade) => upgrade.identifier);
	document.upgrades = document.upgrades.filter((id) => !same.includes(id)).concat(identifier);
	if (isDriving(document)) sendVehiclePlay('upgrades', { upgrades: document.upgrades });
}

// ---------------------------------------------------------------------------------------------
// What an upgrade changes

interface Change {
	type: string;
	field: string;
	label: string;
	hint?: string;
	// The game divides by this one.
	isDivisor?: boolean;
}

// The numbers that an upgrade can multiply, as VehicleUpgrades.lua has them.
const changes: Change[] = [
	{ type: 'VehicleEntityData', field: 'ArmorMultiplier', label: 'Damage it takes', isDivisor: true },
	{ type: 'VehicleEntityData', field: 'RegenerationDelayMultiplier', label: 'Wait before it repairs itself' },
	{ type: 'VehicleEntityData', field: 'RegenerationRateMultiplier', label: 'Speed of its own repair' },
	{ type: 'VehicleEntityData', field: 'LockingTimeMultiplier', label: 'Time that enemies need to lock on' },
	{
		type: 'SpottingTargetComponentData',
		field: 'ActiveSpottedTimeMultiplier',
		label: 'Stays marked',
		hint: 'After an enemy marked it.'
	},
	{
		type: 'SpottingTargetComponentData',
		field: 'PassiveSpottedTimeMultiplier',
		label: 'Stays on the map of enemies',
		hint: 'After it was seen or fired.'
	},
	{ type: 'WeaponComponentData', field: 'ReloadTimeMultiplier', label: 'Reload time' },
	{ type: 'WeaponComponentData', field: 'DamageMultiplier', label: 'Damage of a hit' },
	{ type: 'WeaponComponentData', field: 'ExplosionDamageMultiplier', label: 'Damage of an explosion' },
	{ type: 'WeaponComponentData', field: 'OverheatDropPerSecondMultiplier', label: 'Cools' },
	{ type: 'WeaponComponentData', field: 'LockTimeMultiplier', label: 'Time to lock on' },
	{ type: 'WeaponComponentData', field: 'LockingAcceptanceAngleMultiplier', label: 'Angle to lock on' }
];

export interface ChangeOption {
	value: string;
	label: string;
	target: RecordRef;
	field: string;
}

function recordOfModel(model: VehicleModel, { instance }: RecordRef) {
	return model.records.find((record) => guidOf(record.owner) === instance);
}

function labelOf(model: VehicleModel, target: RecordRef, { type, label }: Change) {
	const gun = type === 'WeaponComponentData' && recordOfModel(model, target);
	return gun ? `${gunName(model, gun.owner)}, ${label.toLowerCase()}` : label;
}

// Every number that can still be added to an upgrade.
export function addableChanges(model: VehicleModel, all: Upgrade[], upgrade: Upgrade): ChangeOption[] {
	const giverOf = (record: VehicleRecord) => all.find((other) => partsOf(model, other, 'gun').includes(record));
	return changes.flatMap((change) =>
		model.records
			.filter(({ type }) => type === change.type)
			.flatMap((record) => {
				const { owner } = record;
				const target = { partition: owner.partition, instance: guidOf(owner) };
				const giver = giverOf(record);
				const isOther = giver && giver.identifier !== upgrade.identifier;
				const isThere = upgrade.effects.some(
					(effect) => effect.target.instance === target.instance && effect.field === change.field
				);
				const isUseless =
					change.type === 'WeaponComponentData' && isDevice(model, owner) && !/Reload/.test(change.field);
				// A player has only one upgrade of a group.
				if (isThere || isUseless || (isOther && giver!.group === upgrade.group)) return [];
				const label = labelOf(model, target, change) + (isOther ? ` (${giver!.name})` : '');
				return [{ value: target.instance + change.field, label, target, field: change.field }];
			})
	);
}

export interface UpgradeValue {
	key: string;
	index: number;
	unlock: RecordRef;
	setting: Setting;
	// In percent of the vehicle without the upgrade.
	shown: number;
	stock?: number;
	stored: (shown: number) => number;
}

// One row for each number of the unlock. A number can be for several guns.
export function valuesOf(model: VehicleModel, { effects }: Upgrade): UpgradeValue[] {
	const rows = new Map<string, UpgradeValue>();
	for (const { kind, target, field, value, index, unlock, stock } of effects) {
		const change = kind === 'value' && changes.find((item) => item.field === field);
		if (!change) continue;
		const key = unlock!.instance + index;
		const label = labelOf(model, target, change);
		const row = rows.get(key);
		if (row) {
			if (!row.setting.label.includes(label)) row.setting.label = change.label;
			continue;
		}
		const convert = (factor: number) => (change.isDivisor ? 1 / factor : factor);
		const percent = (factor: number) => Math.round(convert(factor) * 10000) / 100;
		rows.set(key, {
			key,
			index: index!,
			unlock: unlock!,
			setting: { label, hint: change.hint, unit: '%', step: 5, min: change.isDivisor ? 1 : 0, max: 1000 },
			shown: percent(value!),
			stock: stock === undefined ? undefined : percent(stock),
			stored: (shown) => convert(shown / 100)
		});
	}
	return [...rows.values()];
}

// The guns, seats and jammers that only the upgrade turns on.
export function partsOf(model: VehicleModel, { effects }: Upgrade, kind: UpgradeEffect['kind']) {
	return effects
		.filter((effect) => effect.kind === kind && !effect.isReplaced)
		.map(({ target }) => recordOfModel(model, target)!)
		.filter(Boolean);
}

// Something that a key uses and that does not shoot.
export function isDevice(model: VehicleModel, gun: Owner) {
	return ['Fire extinguisher', 'Jammer', 'Flares', 'Smoke'].includes(gunName(model, gun));
}

// The magazine of a device is what can be used before it needs its time.
export function deviceSettings(model: VehicleModel, gun: Owner): VehicleSetting[] {
	const records = gunRecords(model, gun);
	return [
		{ ...gunSetting(records, 'capacity'), label: 'Uses in a row' },
		{ ...gunSetting(records, 'reloadTime'), label: 'Ready again after' },
		{ ...gunSetting(records, 'magazines'), label: 'Times it gets ready', hint: 'With the first one.' }
	];
}

// How long a jammer works and how far it reaches.
export function jammerSettings(model: VehicleModel, upgrade: Upgrade): VehicleSetting[] {
	return partsOf(model, upgrade, 'jammer').flatMap(({ owner }) => {
		const isSmoke = currentValue(owner, 'SmokeJamming.EnableSmokeJamming');
		const part = isSmoke ? 'SmokeJamming.' : 'AirMissileJamming.';
		return [
			fieldSetting({
				owner,
				field: part + 'JammingTime',
				label: 'Stops missiles for',
				unit: 's',
				step: 0.5,
				min: 0,
				max: 600
			}),
			fieldSetting({ owner, field: part + 'MaxRadius', label: 'Reaches', unit: 'm', step: 1, min: 0, max: 500 })
		];
	});
}

const flagTexts: Record<string, string> = {
	AlternateViewEnabled: 'Zoom',
	UseLowAltitudeHeatSignature: 'Hard to lock on to near the ground'
};

// Such as "Coaxial machine gun" or "Reload time 85%".
export function describeUpgrade(model: VehicleModel, upgrade: Upgrade) {
	const { effects } = upgrade;
	const has = (kind: UpgradeEffect['kind']) => effects.some((effect) => effect.kind === kind && !effect.isReplaced);
	const texts = [
		...partsOf(model, upgrade, 'seat').map(
			(seat) => 'Seat F' + (model.seats.findIndex((item) => item.record === seat) + 1)
		),
		...partsOf(model, upgrade, 'gun').map(({ owner }) => gunName(model, owner)),
		...valuesOf(model, upgrade).map(({ setting, shown }) => `${setting.label} ${Math.round(shown)}%`),
		...effects.filter(({ kind }) => kind === 'turnsOn').map(({ field }) => flagTexts[field!])
	];
	if (has('scan')) texts.push('Shows enemies near it');
	if (has('view')) texts.push('Its own view');
	return texts.filter((text, i) => texts.indexOf(text) === i).join(', ');
}
