import { changeFor, fieldKey, resetChange } from '@/script/modules/Gameplay';
import type { FieldTarget, GameplayChange, GameplayRow } from '@/script/modules/Gameplay';
import { changesIn, guidOf, targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { explosionLabel, roundLabel, roundOf } from '@/script/modules/Ammunition';
import { formatSetting } from '@/script/modules/Settings';
import { restoreVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState, VehiclePageId } from '@/script/modules/VehicleDocumentState';
import { isChanged, keysOfSetting, restoreSetting } from '@/script/modules/VehicleFields';
import { placedSettings } from '@/script/modules/VehicleSettings';
import type { VehicleSetting } from '@/script/modules/VehicleFields';
import { gunRecords } from '@/script/modules/VehicleGuns';
import { handlingOf, handlingSetting, handlingText, setHandling } from '@/script/modules/VehicleHandling';
import { pageOf } from '@/script/modules/VehicleModel';
import { gameTextOf, setGameText } from '@/script/modules/VehiclePlaces';
import { recordGroups } from '@/script/modules/VehicleRecordFields';
import { asList } from '@/script/modules/VEXT';
import { visibleFireFields } from './VehicleDamage';
import { removeModel } from './VehicleModels';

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

// The names of the fields that the Damage page changes together.
const damageNames: [RegExp, string][] = [
	[/HealthZone\.MaxHealth$/i, 'Health'],
	[/^(DisabledDamageThreshold|EmergencyRepairHealth)$/i, 'Burns below'],
	[/^FrontHealthZone\.DamageAngleMultiplier$/i, 'Hits in front'],
	[/^(Left|Right)HealthZone\.DamageAngleMultiplier$/i, 'Hits from the side'],
	[/^RearHealthZone\.DamageAngleMultiplier$/i, 'Hits from behind'],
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
	return (handlingOf(row)?.settings || []).flatMap((item) => {
		const setting = handlingSetting(item);
		if (!setting || item.value === item.stock) return [];
		(item.targets || []).forEach((target) => covered.add(fieldKey(target)));
		return {
			id: item.id,
			page: 'handling' as VehiclePageId,
			seat: -1,
			label: setting.label,
			value: handlingText(item, item.value),
			was: handlingText(item, item.stock),
			focus: item.id,
			targets: item.targets || [],
			restore: () => setHandling(row, { [item.id]: false }, setting.label)
		};
	});
}

// What the model from Blender writes is one change.
function modelChanges(row: GameplayRow, covered: Set<string>): VehicleChange[] {
	const note = changeFor({ partition: row.partition, instance: row.instance, field: '@model' })?.value as
		| { name: string; fields: FieldTarget[] }
		| undefined;
	if (!note) return [];
	asList<FieldTarget>(note.fields).forEach((target) => covered.add(fieldKey(target)));
	return [
		{
			id: '@model',
			page: 'model',
			seat: -1,
			label: 'Object from Blender',
			value: note.name,
			was: 'the original',
			focus: '',
			targets: asList<FieldTarget>(note.fields),
			restore: () => removeModel(row)
		}
	];
}

// Another round of a gun is two fields. Another explosion has a name.
function roundChanges(document: VehicleDocumentState, covered: Set<string>): VehicleChange[] {
	const model = document.model!;
	return model.seats.flatMap((seat) =>
		seat.guns.flatMap(({ owner }, gun) => {
			const { primary, projectile } = gunRecords(model, owner);
			const changeOf = (label: string, value: string, record: Owner | null, field: RegExp) => {
				const changed = (record ? changesIn(record) : []).filter(
					(change) => field.test(change.field) && !covered.has(fieldKey(change))
				);
				if (!changed.length) return [];
				changed.forEach((change) => covered.add(fieldKey(change)));
				return [
					{
						id: changed.map(fieldKey).join(),
						page: 'seats' as VehiclePageId,
						seat: seat.index,
						gun,
						label,
						value,
						was: 'the original',
						focus: '',
						targets: changed,
						restore: () => restoreVehicle(document, changed, label)
					}
				];
			};
			const round = projectile && roundOf(projectile);
			return [
				...changeOf('Fires', round ? roundLabel(round) : '...', primary, /^Shot\.Projectile(Data)?$/i),
				...changeOf('Explosion', projectile ? explosionLabel(projectile) : '...', projectile, /^Explosion$/i)
			];
		})
	);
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
		...modelChanges(row, covered),
		...handlingChanges(document, covered),
		...gameTextChanges(row),
		...roundChanges(document, covered)
	];

	for (const { page, seat = -1, gun, setting } of placedSettings(model, row)) {
		const keys = keysOfSetting(setting);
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

	const changes = changesIn(...model.records.map(({ owner }) => owner));
	const visibleFire = visibleFireFields(model).map(({ owner, field }) => fieldKey(targetOf(owner, field)));
	const groups: Record<string, GameplayChange[]> = {};
	for (const change of changes) {
		if (change.scope === 'note' || covered.has(fieldKey(change))) continue;
		const isOfVehicle = change.instance.toLowerCase() === guidOf(model.data);
		const name = visibleFire.includes(fieldKey(change))
			? 'Burns below'
			: isOfVehicle && damageNames.find(([pattern]) => pattern.test(change.field))?.[1];
		const id = name || change.id;
		(groups[id] = groups[id] || []).push(change);
	}
	for (const [id, changed] of Object.entries(groups)) {
		const [change] = changed;
		const record = model.records.find(({ owner }) => guidOf(owner) === change.instance.toLowerCase())!;
		const group = recordGroups(model).find((item) => item.record === record);
		const field = group?.fields.find(({ key }) => key === fieldKey(change));
		const label = id !== change.id ? id : field ? `${group!.title}, ${field.label}` : change.field;
		list.push({
			id,
			page: pageOf(record) || 'vehicle',
			seat: record.seat,
			label,
			value: format(change.value),
			was: format(change.stock),
			focus: fieldKey(change),
			targets: changed,
			restore: () => (changed.length > 1 ? restoreVehicle(document, changed, label) : resetChange(change, label))
		});
	}
	return list;
}
