import { createWeapon } from './Gameplay';
import type { GameplayRow, GameplayTarget } from './Gameplay';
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
}

export type CreatedKind = 'weapon';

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
	}
};
