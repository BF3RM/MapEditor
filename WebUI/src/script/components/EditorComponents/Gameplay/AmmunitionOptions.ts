import { ammunition, rowType } from '@/script/modules/Ammunition';
import { noRecord, recordKey } from '@/script/modules/Gameplay';
import type { GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { shortName } from '../Weapon/WeaponModels';

// The lists of ammunition, models and explosions to pick from. null while they are read.

const typeNames = { bullet: 'Bullet', grenade: 'Grenade', missile: 'Thrown or rocket', other: 'Other' };

export function roundOptions(nameOf = (row: GameplayRow) => row.name): PickerOption[] | null {
	return (
		ammunition.rounds &&
		ammunition.rounds.map((row) => ({
			key: recordKey(row),
			label: nameOf(row),
			detail: typeNames[rowType(row)],
			title: row.path
		}))
	);
}

export function recordOptions(
	records: readonly ({ name: string } & RecordRef)[] | null,
	nameOf = shortName
): PickerOption[] | null {
	return (
		records &&
		[{ key: recordKey(noRecord), label: 'None' }].concat(
			records.map((record) => ({ key: recordKey(record), label: nameOf(record.name), title: record.name }))
		)
	);
}
