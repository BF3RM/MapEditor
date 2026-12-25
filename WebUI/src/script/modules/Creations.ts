import { searchCatalog } from './AssetCatalog';
import type { CatalogItem } from './AssetCatalog';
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
	// All of the installed game, also those that the level does not have.
	readInstalled?: () => Promise<GameplayRow[]>;
}

const mostVehicles = 500;
const indexWait = 2000;
// What enemies shoot at in single player.
const targetPath = /dummy/i;

async function installedVehicles(): Promise<CatalogItem[]> {
	const query = { search: '', offset: 0, limit: mostVehicles, category: '', type: 'VehicleBlueprint' };
	const { items, indexing } = await searchCatalog(query);
	if (items.length || !indexing) return items;
	await new Promise((resolve) => window.setTimeout(resolve, indexWait));
	return installedVehicles();
}

// The level that the game loads it from.
function levelOf({ source }: CatalogItem) {
	return source.split('/').pop()!.toUpperCase();
}

function placeOf(level: string, maps: Record<string, string>) {
	if (maps[level]) return maps[level];
	return level.startsWith('COOP_') ? 'co-op' : level.startsWith('SP_') ? 'single player' : level;
}

async function readVehicles(): Promise<GameplayRow[]> {
	const items = (await installedVehicles()).filter(({ vehicle }) => vehicle);
	const { names, maps } = await window.vext.request<{ names: string[]; maps: Record<string, string> }>('GameNames', {
		identifiers: items.map(({ vehicle }) => vehicle!.identifier)
	});
	return items.flatMap((item, i) => {
		const { icon } = item.vehicle!;
		if (!isDriven({ category: icon }) || targetPath.test(item.name)) return [];
		return {
			kind: 'vehicle' as const,
			name: names[i] || item.name.split('/').pop()!.replace(/_/g, ' ').toUpperCase(),
			path: item.name,
			partition: item.id,
			instance: '',
			type: item.type,
			// A vehicle of single player without a kind has the icon of a tank, also a car.
			category: icon === 'Tank' && !names[i] ? '' : icon,
			from: placeOf(levelOf(item), maps),
			installed: item
		};
	});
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
		note: (row) => [className(row), row.from && 'from ' + row.from].filter(Boolean).join(', '),
		create: createVehicle,
		readInstalled: readVehicles
	}
};
