import { searchCatalog } from './AssetCatalog';
import { createVehicle, createWeapon } from './Gameplay';
import type { GameplayRow, GameplayTarget } from './Gameplay';
import { className, isDriven } from './VehicleModel';
import { enumLabel } from './WeaponData';

// What the window that makes a new item offers for a kind.
export interface Creation {
	// In plain words, such as weapon.
	noun: string;
	// The end of the path finds each one. It is missing when the level does not have it.
	templates: { label: string; name: string; path: string }[];
	canStartFrom: (row: GameplayRow) => boolean;
	note: (row: GameplayRow) => string;
	create: (source: GameplayRow, name: string) => Promise<GameplayTarget>;
	// Finds the ones of the whole game, also when the level does not have them.
	search?: (text: string) => Promise<GameplayRow[]>;
}

const searchLimit = 40;
// What a soldier throws or builds, and the targets of single player.
const undrivenPath = /^weapons\/|dummy/i;

async function searchVehicles(search: string): Promise<GameplayRow[]> {
	const query = { search, offset: 0, limit: searchLimit, category: '', type: 'VehicleBlueprint' };
	const { items } = await searchCatalog(query);
	return items
		.filter((item) => !undrivenPath.test(item.name))
		.map((item) => ({
			kind: 'vehicle',
			name: item.name.split('/').pop()!.replace(/_/g, ' ').toUpperCase(),
			path: item.name,
			partition: item.id,
			instance: '',
			type: item.type,
			installed: item
		}));
}

export type CreatedKind = 'weapon' | 'vehicle';

export const creations: Record<CreatedKind, Creation> = {
	weapon: {
		noun: 'weapon',
		templates: [
			{ label: 'Assault rifle', name: 'AK-74M', path: 'ak74m/ak74' },
			{ label: 'Shotgun', name: '870', path: 'remington870/remington870mcs' },
			{ label: 'Launcher', name: 'RPG-7', path: 'rpg7/rpg7' },
			{ label: 'Grenade', name: 'M67', path: 'm67/m67' }
		],
		// Only the weapons a soldier can hold.
		canStartFrom: (row) => !!row.unlock,
		note: (row) => [row.category, row.fireMode && enumLabel(row.fireMode)].filter(Boolean).join(', '),
		create: createWeapon
	},
	vehicle: {
		noun: 'vehicle',
		templates: [
			{ label: 'Jeep', name: 'Growler ITV', path: 'growleritv/growleritv' },
			{ label: 'Tank', name: 'M1 Abrams', path: 'm1a2/m1abrams' },
			{ label: 'Helicopter', name: 'AH-1Z Viper', path: 'ah1z/ah1z' },
			{ label: 'Jet', name: 'F/A-18E Super Hornet', path: 'f18-f/f18' },
			{ label: 'Boat', name: 'RHIB', path: 'rhib/rhib' }
		],
		canStartFrom: isDriven,
		note: (row) => (row.installed ? 'From another map' : className(row)),
		create: createVehicle,
		search: searchVehicles
	}
};
