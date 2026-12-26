import { Vector3 } from 'three';
import { changeFor, fieldKey, resetChange } from '@/script/modules/Gameplay';
import type { FieldTarget, GameplayChange, GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import { changesIn, guidOf, targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { explosionLabel, roundLabel, roundOf } from '@/script/modules/Ammunition';
import { removeSeatPose, seatPoseOf } from '@/script/modules/SeatPoses';
import { formatSetting } from '@/script/modules/Settings';
import { restoreVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState, VehiclePageId } from '@/script/modules/VehicleDocumentState';
import { isChanged, keysOfSetting, restoreSetting } from '@/script/modules/VehicleFields';
import { placedSettings } from '@/script/modules/VehicleSettings';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import { gunRecords } from '@/script/modules/VehicleGuns';
import type { GunRecords } from '@/script/modules/VehicleGuns';
import {
	handlingOf,
	handlingSetting,
	handlingText,
	isHandlingChanged,
	setHandling,
	setHovering,
	setSwimming
} from '@/script/modules/VehicleHandling';
import type { HandlingSwitch } from '@/script/modules/VehicleHandling';
import { isAdded, pageOf } from '@/script/modules/VehicleModel';
import type { VehicleSeat } from '@/script/modules/VehicleModel';
import { fixPart, openingsOf } from '@/script/modules/VehicleOpenings';
import { exitsOf } from '@/script/modules/VehicleMoves';
import { restoreSeat } from '@/script/modules/VehicleSeatEdits';
import { gameTextOf, setGameText } from '@/script/modules/VehiclePlaces';
import { recordGroups } from '@/script/modules/VehicleRecordFields';
import { upgradesOf, valuesOf as upgradeValues } from '@/script/modules/VehicleUpgrades';
import { asList } from '@/script/modules/VEXT';
import { effectName, loadedEffects, nameOf } from '../Gameplay/Effects';
import { attackerNames, chosenGroup, hits, sideFactor, valuesOf, visibleFireFields } from './VehicleDamage';
import { engineEffects, explosionEffect, lightsOf } from './VehicleEffects';
import { ownModel, removeModel } from './VehicleModels';
import type { ModelItem } from './VehicleModels';
import { soundPlaces } from './VehicleSounds';

// One line in the list of what the author changed.
export interface VehicleChange {
	id: string;
	page: VehiclePageId;
	seat: number;
	gun?: number;
	label: string;
	value: string;
	was: string;
	// What Details marks: the label of a setting, or the key of a field.
	focus: string;
	targets: FieldTarget[];
	restore: () => void;
}

const sideNames = { front: 'Hits from the front', side: 'Hits from the side', back: 'Hits from behind' };

// The hits of the weapon that the Damage page shows. When they do not tell the change, how much more a hit does.
function hitTexts(vehicle: Owner, side: keyof typeof sideNames) {
	const [attacker] = chosenGroup(vehicle);
	const states = [valuesOf(vehicle, 'value'), valuesOf(vehicle, 'stock')];
	const [now, before] = states.map((values) => (attacker ? hits(attacker, vehicle, side, 'wreck', values) : 0));
	const [value, was] =
		now !== before && isFinite(now) && isFinite(before)
			? [now, before].map((count) => `a wreck after ${count} (${attackerNames([attacker])[0]})`)
			: states.map((values) => `damage x ${sideFactor(values, side)}`);
	return { value, was };
}

// The names of the fields that the Damage page changes together.
const damageNames: [RegExp, string][] = [
	[/HealthZone\.MaxHealth$/i, 'Health'],
	[/^(DisabledDamageThreshold|EmergencyRepairHealth)$/i, 'Burns below'],
	[/^FrontHealthZone\.DamageAngleMultiplier$/i, sideNames.front],
	[/^(Left|Right)HealthZone\.DamageAngleMultiplier$/i, sideNames.side],
	[/^RearHealthZone\.DamageAngleMultiplier$/i, sideNames.back],
	[/HealthZone\.UseDamageAngleCalculation$/i, 'Sides count'],
	[/^MaterialPair/i, 'Armor']
];

function format(value: unknown) {
	if (value === null || value === undefined) return 'None';
	return typeof value === 'object' ? 'Another one' : formatSetting({}, value);
}

function shown(setting: VehicleSetting, value: unknown) {
	return formatSetting(setting, value) + (setting.unit === '°' ? '°' : setting.unit ? ' ' + setting.unit : '');
}

function handlingChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const { row } = document.asset;
	const wishes = { partition: row.partition, instance: row.instance, field: '@wishes' };
	const { hovers, swims, settings = [] } = handlingOf(row) || {};
	const switched = (label: string, state: HandlingSwitch | undefined, set: typeof setHovering) => {
		if (!state || state.value === state.stock) return [];
		const targets = asList<FieldTarget>(state.targets);
		targets.forEach((target) => covered.add(fieldKey(target)));
		return [
			{
				id: '@' + label,
				page: 'handling' as VehiclePageId,
				seat: -1,
				label,
				value: state.value ? 'Yes' : 'No',
				was: state.stock ? 'Yes' : 'No',
				focus: label,
				targets,
				restore: () => set(row, state.stock)
			}
		];
	};
	const numbers = settings.flatMap((item) => {
		const setting = handlingSetting(item);
		(item.targets || []).forEach((target) => covered.add(fieldKey(target)));
		if (!setting || !isHandlingChanged(item)) return [];
		return {
			id: item.id,
			page: 'handling' as VehiclePageId,
			seat: -1,
			label: setting.label,
			value: handlingText(item, item.value),
			was: handlingText(item, item.stock),
			focus: item.id,
			targets: [wishes, ...(item.targets || [])],
			restore: () => setHandling(row, { [item.id]: false }, setting.label)
		};
	});
	return [...switched('Hovers', hovers, setHovering), ...switched('Swims', swims, setSwimming), ...numbers];
}

// What the model from Blender writes is one change.
function modelChanges({ asset: { row }, model }: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const note = changeFor({ partition: row.partition, instance: row.instance, field: '@model' })?.value as
		| { name: string; fields: FieldTarget[] }
		| undefined;
	if (!note) return [];
	const targets = asList<FieldTarget>(note.fields);
	targets.forEach((target) => covered.add(fieldKey(target)));
	// A place for a seat moves the soldier. When the author moved the seat too, all of it is a change of the seat.
	const places = asList<ModelItem>(ownModel(row)?.model?.items);
	model!.seats.forEach(({ record: { owner } }) => {
		const place = places.find(
			({ sit, parts }) => sit && parts.some((part) => part.toLowerCase() === guidOf(owner))
		);
		const seat = place && seatPoseOf(targetOf(owner, '@seatPose'));
		if (seat && new Vector3().copy(place!.sit!).distanceTo(seat.sit) < 0.001)
			covered.add(fieldKey(targetOf(owner, 'SoldierOffset')));
	});
	return [
		{
			id: '@model',
			page: 'model',
			seat: -1,
			label: 'Object from Blender',
			value: note.name,
			was: 'the original',
			focus: '',
			targets,
			restore: () => removeModel(row)
		}
	];
}

// A pose writes what others see of the soldier, with the place.
const poseFields = ['SoldierOffset', 'ShowSoldierInEntry', 'Show1pSoldierInEntry'];

function poseChanges({ asset: { row }, model }: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const { blueprint, records, seats } = model!;
	return seats.flatMap(({ index, record: { owner } }) => {
		const target = targetOf(owner, '@seatPose');
		const third = seatPoseOf(target)?.pose?.third;
		if (!third) return [];
		const targets: FieldTarget[] = poseFields.map((field) => targetOf(owner, field));
		// The steering wheel does not follow another pose of the driver.
		const parts = changesIn(blueprint, ...records.map((record) => record.owner)).filter(({ field }) =>
			partFields.test(field)
		);
		if (!index && parts.length === 1 && parts[0].field === 'PropertyConnections') targets.push(parts[0]);
		targets.forEach((field) => covered.add(fieldKey(field)));
		return {
			id: fieldKey(target),
			page: 'seats',
			seat: index,
			label: 'How the soldier sits',
			value: third.isGame ? 'as in another seat' : third.name,
			was: 'the original',
			focus: '',
			targets: [target, ...targets],
			restore: () => removeSeatPose(row, target)
		};
	});
}

// The changed fields of these records that match, as one change.
function oneChange(
	document: VehicleDocumentState,
	covered: Set<string>,
	change: Pick<VehicleChange, 'page' | 'seat' | 'gun' | 'label' | 'value'>,
	records: Owner[],
	fields: RegExp
): VehicleChange[] {
	const targets = changesIn(...records).filter(
		(target) => fields.test(target.field) && !covered.has(fieldKey(target))
	);
	if (!targets.length) return [];
	targets.forEach((target) => covered.add(fieldKey(target)));
	return [
		{
			...change,
			id: targets.map(fieldKey).join(),
			was: 'the original',
			focus: '',
			targets,
			restore: () => restoreVehicle(document, targets, change.label)
		}
	];
}

// Another round of a gun is two fields. Another explosion has a name.
function roundChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const model = document.model!;
	return model.seats.flatMap((seat) =>
		seat.guns.flatMap(({ owner }, gun) => {
			const { primary, projectile } = gunRecords(model, owner);
			const place = { page: 'seats' as VehiclePageId, seat: seat.index, gun };
			const changeOf = (label: string, value: string, record: Owner | null, field: RegExp) =>
				oneChange(document, covered, { ...place, label, value }, record ? [record] : [], field);
			const round = projectile && roundOf(projectile);
			return [
				...changeOf('Fires', round ? roundLabel(round) : '...', primary, /^Shot\.Projectile(Data)?$/i),
				...changeOf('Explosion', projectile ? explosionLabel(projectile) : '...', projectile, /^Explosion$/i)
			];
		})
	);
}

// What the lists of the effects of a gun hold together.
const effectNames: [keyof GunRecords, RegExp, string][] = [
	['primary', /^FireEffects1p/i, 'Effects seen from inside'],
	['primary', /^FireEffects3p/i, 'Effects seen from outside'],
	['primary', /^OverHeat\.OverHeatEffect/i, 'Effect when it overheats'],
	['projectile', /^TrailEffect$/i, 'Trail'],
	['projectile', /^EngineEffect$/i, 'Effect of the engine'],
	['projectile', /^FlyBySound$/i, 'Passing by'],
	['projectile', /^@impacts$/i, 'Where it hits'],
	['explosion', /^DetonationEffect$/i, 'Effect of the explosion']
];

function effectChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const model = document.model!;
	const nameOfEffect = (value: unknown) => {
		const name = value ? nameOf(loadedEffects(), value as RecordRef) : '';
		return name ? effectName(name) : 'None';
	};
	return soundPlaces(model).flatMap(({ gun, label: place }) => {
		if (!gun) return [];
		const records = gunRecords(model, gun);
		return effectNames.flatMap(([part, field, label]) => {
			const record = records[part];
			const changed = (record ? changesIn(record) : []).filter(
				(change) => field.test(change.field) && !covered.has(fieldKey(change))
			);
			if (!changed.length) return [];
			changed.forEach((change) => covered.add(fieldKey(change)));
			const isOne = changed.length === 1 && /Effect$/i.test(changed[0].field);
			return {
				id: changed.map(fieldKey).join(),
				page: 'sounds' as VehiclePageId,
				seat: -1,
				label: `${label}, ${place.toLowerCase()}`,
				value: isOne ? nameOfEffect(changed[0].value) : 'changed',
				was: isOne ? nameOfEffect(changed[0].stock) : 'the original',
				focus: '',
				targets: changed,
				restore: () => restoreVehicle(document, changed, label)
			};
		});
	});
}

// Another sound or effect, and what the author changed of a light.
function soundChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const model = document.model!;
	const explosion = explosionEffect(model);
	const parts = engineEffects(model);
	const effects = [...parts, ...(explosion ? [explosion] : [])];
	const sounds = soundPlaces(model).map((place) => ({ ...place, label: place.label + ', sound' }));
	const place = { page: 'sounds' as VehiclePageId, seat: -1, value: 'changed' };
	return [
		...[...sounds, ...effects].flatMap(({ label, owner, field }) => {
			const change = { ...place, label, value: 'Another one' };
			return oneChange(document, covered, change, [owner], new RegExp(`^${field}$`, 'i'));
		}),
		...parts.flatMap(({ label, owner }) =>
			oneChange(document, covered, { ...place, label: label + ', position' }, [owner], /^Transform/i)
		),
		...lightsOf(model).flatMap(({ label, part, light }) =>
			oneChange(document, covered, { ...place, label }, [part, light], /^(?!@)/)
		)
	];
}

// What adding, copying, exchanging and removing parts writes. One without the others makes no working vehicle.
const partFields = new RegExp(
	'^(Components|RuntimeComponentCount|(Property|Link|Event)Connections|EntryOrderNumber|StancesEnabled|' +
		'NumberOfStances|ValidStances|StanceData|PartIndex|HealthStates|MovingBody|Camera|AlternateView|PrimaryFire|' +
		'WeaponFiring|WeaponItemHash|DamageGiverName|Classification|AIData|SequenceLength|Times|Values|@sight)\\b',
	'i'
);

const placeField = /^(Transform|SoldierOffset)$/;

// The lists of upgrades, the upgrades and their numbers.
const upgradeTypes = /Customization(Asset|Table|UnlockParts)$|Unlock(Asset|ValuePair|ComponentData)$/;

const upgradeFields = /^(HudData\.Customization|@upgrades)$/i;

// What players can choose. The rest of an upgrade can hold parts of the vehicle.
const choiceFields = /^(SelectableUnlocks|AutoAvailable|@upgrades|@menu)$/i;

// What only tells the vehicle's own upgrades from those of the game.
const copyFields = /^(Name|DebugUnlockId|Identifier)$/i;

// The numbers of the upgrades.
function upgradeChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const model = document.model!;
	const upgrades = upgradesOf(document.asset.row)?.groups.flatMap((group) => group.upgrades) || [];
	return upgrades.flatMap((upgrade) => {
		const values = upgradeValues(model, upgrade);
		const isOne = values.length === 1;
		return values.flatMap(({ index, unlock, setting, shown: percent, stock }) => {
			const pair = model.records.find(
				({ parent, field }) =>
					parent && guidOf(parent.owner) === unlock.instance && field === `UnlockValues[${index}]`
			);
			const change = {
				page: 'upgrades' as VehiclePageId,
				seat: -1,
				label: isOne ? upgrade.name : `${upgrade.name}, ${setting.label.toLowerCase()}`,
				value: percent + '%'
			};
			const lines = oneChange(document, covered, change, pair ? [pair.owner] : [], /^UnlockedValue$/i);
			return lines.map((line) => ({ ...line, was: stock === undefined ? line.was : stock + '%' }));
		});
	});
}

function partChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const { blueprint, records } = document.model!;
	const owners = [blueprint, ...records.map(({ owner }) => owner)];
	const upgradeOwners = records.filter(({ type }) => upgradeTypes.test(type)).map(({ owner }) => guidOf(owner));
	const opened = openingsOf(document.asset.row, document.model!).map(({ record }) => record.owner);
	const added = records.filter(isAdded).map(({ owner }) => guidOf(owner));
	// A new part gets its place when it is added.
	const isPart = ({ field, instance }: GameplayChange) =>
		partFields.test(field) || (placeField.test(field) && added.includes(instance.toLowerCase()));
	const isUpgrade = ({ field, instance }: GameplayChange) =>
		upgradeFields.test(field) || upgradeOwners.includes(instance.toLowerCase());
	const changes = changesIn(...owners).filter((change) => !covered.has(fieldKey(change)));
	const parts = changes.filter((change) => isPart(change) && !isUpgrade(change));
	const all = changes.filter(isUpgrade);
	[...parts, ...all].forEach((change) => covered.add(fieldKey(change)));
	const real = all.filter(({ field }) => !copyFields.test(field));
	const fields = real.map(({ field }) => field);
	// A changed number needs the names.
	const upgrades = changesIn(...owners).some(({ field }) => /^UnlockedValue$/i.test(field)) ? real : all;
	// A part of an upgrade does not work without the upgrade, so both are one change.
	const isTied = parts.length > 0 && fields.some((field) => !choiceFields.test(field));
	const lines: VehicleChange[] = [];
	if (parts.length) {
		const label = isTied ? 'guns, parts and upgrades' : 'guns and parts';
		const targets = isTied ? [...parts, ...upgrades] : parts;
		lines.push({
			id: '@parts',
			// The list puts "Seats" before the label.
			page: 'seats',
			seat: -1,
			label,
			value: 'added, removed or exchanged',
			was: 'the original',
			focus: '',
			targets,
			// A part that opens has another place below its hinge.
			restore: () => restoreVehicle(document, [...targets, ...changesIn(...opened)], label)
		});
	}
	if (fields.length && !isTied) {
		lines.push({
			id: '@upgrades',
			page: 'upgrades',
			seat: -1,
			label: 'what players can have',
			value: 'changed',
			was: 'the original',
			focus: '',
			targets: upgrades,
			restore: () => restoreVehicle(document, upgrades, 'the choice of upgrades')
		});
	}
	return lines;
}

// A part that opens with a key. Without its hinge it is fixed at its old place.
function openingChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const { asset, model } = document;
	const openings = openingsOf(asset.row, model!);
	if (!openings.length) return [];
	const moved = openings.flatMap(({ hinge, record }) => [guidOf(hinge.owner), guidOf(record.owner)]);
	const othersIn = (list: unknown) =>
		asList<RecordRef>(list)
			.map(({ instance }) => instance.toLowerCase())
			.filter((id) => !moved.includes(id))
			.join();
	const owners = model!.records.map(({ owner }) => owner);
	const lists = changesIn(...owners).filter(({ field }) => /^(Components|RuntimeComponentCount)$/.test(field));
	const isOnlyHinges = lists.every(
		({ field, value, stock }) => field !== 'Components' || othersIn(value) === othersIn(stock)
	);
	if (isOnlyHinges) lists.forEach((change) => covered.add(fieldKey(change)));
	return openings.flatMap((opening) => {
		const change = {
			page: 'model' as VehiclePageId,
			seat: -1,
			label: opening.name,
			value: 'opens with a key'
		};
		const records = [opening.record.owner, opening.hinge.owner, opening.body];
		const [line] = oneChange(document, covered, change, records, /./);
		return line ? [{ ...line, restore: () => fixPart(asset.row, opening) }] : [];
	});
}

// The name and the picture in the game.
function gameTextChanges(row: GameplayRow): VehicleChange[] {
	const { name, picture, image } = gameTextOf(row);
	const change = (label: string, value: string, was: string, restore: () => void) => ({
		id: '@menu ' + label,
		page: 'spawning' as VehiclePageId,
		seat: -1,
		label,
		value,
		was,
		focus: '',
		targets: [{ partition: row.partition, instance: row.instance, field: '@menu' }],
		restore
	});
	const list: VehicleChange[] = [];
	if (name) list.push(change('Name', name, row.name, () => setGameText(row, { name: '' }, 'Name')));
	if (picture || image) {
		const value = !image ? 'of another vehicle' : typeof image === 'string' ? image : image.name;
		const restore = () => setGameText(row, { picture: undefined, image: undefined }, 'Picture');
		list.push(change('Picture', value, 'the original', restore));
	}
	return list;
}

// Everything that differs from what the vehicle was made from, a setting that writes several fields once.
export function vehicleChanges(document: VehicleDocumentState): VehicleChange[] {
	const model = document.model!;
	const { row } = document.asset;
	const covered = new Set<string>();
	const list = [
		...modelChanges(document, covered),
		...poseChanges(document, covered),
		...handlingChanges(document, covered),
		...gameTextChanges(row),
		...roundChanges(document, covered),
		...effectChanges(document, covered),
		...soundChanges(document, covered),
		...openingChanges(document, covered),
		...upgradeChanges(document, covered),
		...partChanges(document, covered)
	];

	const changes = changesIn(...model.records.map(({ owner }) => owner));
	const isMoved = ({ record }: VehicleSeat) =>
		changes.some(
			(change) =>
				change.instance.toLowerCase() === guidOf(record.owner) &&
				placeField.test(change.field) &&
				!covered.has(fieldKey(change))
		);
	// The views of a moved seat go back with the soldier.
	const movedViews = model.seats
		.filter(isMoved)
		.flatMap(({ cameras }) => cameras.map(({ owner }) => fieldKey(targetOf(owner, 'Transform'))));

	for (const { page, seat = -1, gun, setting } of placedSettings(model, row)) {
		const keys = keysOfSetting(setting);
		if (keys.some((key) => movedViews.includes(key))) continue;
		keys.forEach((key) => covered.add(key));
		if (!isChanged(setting)) continue;
		list.push({
			id: keys.join(),
			page,
			seat,
			gun,
			label: setting.label,
			value: shown(setting, setting.value),
			was: shown(setting, setting.stock),
			focus: setting.label,
			targets: setting.targets,
			restore: () => restoreSetting(document, setting)
		});
	}

	const visibleFire = visibleFireFields(model).map(({ owner, field }) => fieldKey(targetOf(owner, field)));
	const exits = exitsOf(model);
	// A seat moves with its turret or its views.
	const placedBy = ({ instance, field }: GameplayChange) => {
		const record = model.records.find(({ owner }) => guidOf(owner) === instance.toLowerCase())!;
		const seat = model.seats.find(
			({ record: { parent }, cameras }) =>
				(parent === record && !/^(Chassis|Vehicle)Component/.test(parent.type)) || cameras.includes(record)
		);
		return field === 'Transform' && seat ? seat.record : record;
	};
	const groups: Record<string, GameplayChange[]> = {};
	for (const change of changes) {
		if (change.scope === 'note' || covered.has(fieldKey(change))) continue;
		const isOfVehicle = change.instance.toLowerCase() === guidOf(model.data);
		const name = visibleFire.includes(fieldKey(change))
			? 'Burns below'
			: isOfVehicle && damageNames.find(([pattern]) => pattern.test(change.field))?.[1];
		const id = name || (placeField.test(change.field) ? 'Place ' + guidOf(placedBy(change).owner) : change.id);
		(groups[id] = groups[id] || []).push(change);
	}
	for (const [id, changed] of Object.entries(groups)) {
		const [change] = changed;
		const record = placedBy(change);
		const group = recordGroups(model).find((item) => item.record === record);
		const field = group?.fields.find(({ key }) => key === fieldKey(change));
		const exit = exits.find((item) => item.record === record);
		const isPlace = placeField.test(change.field);
		const isSeat = model.seats[record.seat]?.record === record;
		const placeLabel = exit
			? 'Place to get out, ' + exit.name.toLowerCase()
			: isSeat
			? 'Place'
			: 'Place of ' + group!.title.toLowerCase();
		const label = isPlace
			? placeLabel
			: id !== change.id
			? id
			: field
			? `${group!.title}, ${field.label}`
			: change.field;
		const side = (Object.keys(sideNames) as (keyof typeof sideNames)[]).find((key) => sideNames[key] === id);
		const texts = isPlace
			? { value: 'moved', was: 'the original' }
			: side
			? hitTexts(model.data, side)
			: { value: format(change.value), was: format(change.stock) };
		// The place of the soldier is in the pose, so the server builds it again. A change of a view alone does not move him.
		const seat = model.seats[record.seat];
		const pose = isSeat && isPlace ? seatPoseOf(targetOf(record.owner, '@seatPose')) : undefined;
		const views = isSeat ? seat.cameras.map(({ owner }) => guidOf(owner)) : [];
		const isPosed =
			pose?.pose &&
			!pose.isOpen &&
			!pose.isCarried &&
			changed.some(({ instance }) => !views.includes(instance.toLowerCase()));
		list.push({
			id,
			page: exit ? 'seats' : pageOf(record) || 'vehicle',
			seat: record.seat,
			label,
			...texts,
			focus: fieldKey(change),
			targets: changed,
			restore: () =>
				isPosed
					? restoreSeat(
							row,
							seat,
							changed.map(({ instance, partition, field }) => ({ partition, instance, field }))
					  )
					: changed.length > 1
					? restoreVehicle(document, changed, label)
					: resetChange(change, label)
		});
	}
	return list;
}
