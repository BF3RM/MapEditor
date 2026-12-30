import type { ReadyObject } from './ReadyObjects';

type Values = ReadyObject['v'];

export interface Setting {
	kind: 'num' | 'pick' | 'check' | 'color' | 'owner' | 'height';
	key: string;
	label: string;
	hint?: string;
	unit?: string;
	min?: number;
	max?: number;
	step?: number;
	/** The label of each value of a pick. */
	options?: Record<string, string>;
	/** The game modes that have it. */
	modes?: RegExp;
	when?: (values: Values) => unknown;
}

/** What the page knows about a type of ready-made object. ReadyObjects.lua has the values that a new one starts with. */
export interface Definition {
	name: string;
	group: string;
	icon: string;
	/** More words that the search finds it by. */
	find: string;
	text: string;
	/** The game modes that can have it. */
	modes: RegExp;
	modesText: string;
	rows: Setting[];
	more: Setting[];
}

type Extra = Partial<Setting>;

function num(key: string, label: string, unit: string, hint: string, extra: Extra = {}): Setting {
	return { kind: 'num', key, label, unit, hint, min: 0, max: 9999, step: 1, ...extra };
}

function pick(key: string, label: string, options: Record<string, string>, hint = '', extra: Extra = {}): Setting {
	return { kind: 'pick', key, label, options, hint, ...extra };
}

function check(key: string, label: string, hint = '', extra: Extra = {}): Setting {
	return { kind: 'check', key, label, hint, ...extra };
}

const OWNER: Setting = { kind: 'owner', key: 'parent', label: 'Belongs to' };

const ALL_MODES = { modes: /^/, modesText: 'All' };
const CONQUEST = /^Conquest/;
const RUSH = /^(Rush|SquadRush)/;

const TEAMS = { us: 'US', ru: 'RU' };
const SIDES = { any: 'Both sides', ...TEAMS };
const OWNERS = { any: 'Nobody', ...TEAMS };

const LETTERS = { A: 'A', B: 'B', C: 'C', D: 'D', E: 'E', F: 'F', G: 'G' };
const STAGES = { 1: '1', 2: '2', 3: '3', 4: '4', 5: '5' };

const VEHICLES = {
	t90: 'T-90',
	m1: 'M1 Abrams',
	bmp: 'BMP-2',
	lav: 'LAV-25',
	quad: 'Quad bike',
	vdv: 'VDV Buggy',
	growler: 'Growler ITV',
	ah1z: 'AH-1Z',
	mi28: 'Mi-28'
};

const GUNS = {
	kornet: 'Kornet',
	tow: 'TOW',
	cram: 'Centurion C-RAM',
	pantsir: 'Pantsir-S1'
};

const SOUNDS = {
	alarm: 'Alarm of Rush',
	hum: 'Machine hum',
	lighthum: 'Light hum',
	aircon: 'Air conditioner',
	drip: 'Water drip',
	fire: 'Large fire',
	wreck: 'Burning wreck',
	radar: 'Radar dish'
};

const EFFECTS = {
	smoke: 'Battle smoke',
	fire: 'Fire',
	area: 'Fire on the ground',
	dust: 'Sand in the wind'
};

const LADDERS = {
	l2: 'Steel with cage',
	l3: 'Rusty',
	l4: 'Wall ladder',
	l4xp: 'Expansion ladder'
};

/** The game has the ladders in these heights, in meters. */
export const ladderHeights: Record<string, number[]> = {
	l2: [5, 10, 20],
	l3: [5, 20],
	l4: [5, 10, 30],
	l4xp: [4, 5, 10, 20, 40]
};

export const groups = [
	{ id: 'players', name: 'Players' },
	{ id: 'vehicles', name: 'Vehicles' },
	{ id: 'modes', name: 'Game modes' },
	{ id: 'areas', name: 'Areas' },
	{ id: 'sound', name: 'Sound and light' },
	{ id: 'use', name: 'Things to use' }
];

export const definitions: Record<string, Definition> = {
	spawn: {
		name: 'Soldier spawn',
		group: 'players',
		icon: 'Start',
		find: 'start point respawn player position',
		text: 'A place where players appear. The arrow shows where they look.',
		...ALL_MODES,
		rows: [OWNER, pick('team', 'Who spawns here', SIDES, 'Both sides: the team that owns the flag.')],
		more: [check('enabled', 'Enabled')]
	},
	vehicle: {
		name: 'Vehicle spawner',
		group: 'vehicles',
		icon: 'Vehicle',
		find: 'tank jeep helicopter jet boat car spawn',
		text: 'A vehicle that comes back after it is destroyed.',
		...ALL_MODES,
		rows: [
			pick('vehicle', 'Vehicle', VEHICLES),
			OWNER,
			pick('team', 'Who can take it', SIDES),
			num(
				'delay',
				'Comes back after',
				's',
				'After the wreck of the last one is gone. Start value: Caspian Border.',
				{ max: 600 }
			),
			num('first', 'The first one after', 's', 'After the start of the round.', { max: 600 })
		],
		more: [
			num('same', 'At the same time', '', ''),
			num('round', 'In one round', '', '0 is no limit.'),
			num('empty', 'Empty it breaks after', 's', 'Seconds without anybody inside or near it.'),
			num(
				'near',
				'Somebody near within',
				'm',
				'A soldier within this many meters keeps the vehicle from breaking.'
			),
			num('enemy', 'No enemy within', 'm', 'The vehicle waits while an enemy is this near.')
		]
	},
	gun: {
		name: 'Fixed gun',
		group: 'vehicles',
		icon: 'Vehicle',
		find: 'stationary launcher kornet tow anti air aa mounted',
		text: 'A launcher or anti-air gun that stays in its place.',
		...ALL_MODES,
		rows: [
			pick('gun', 'Gun', GUNS),
			OWNER,
			pick('team', 'Who can take it', SIDES),
			num('delay', 'Comes back after', 's', 'After it was destroyed. Start value: Grand Bazaar.', { max: 600 })
		],
		more: [num('first', 'The first one after', 's', 'After the start of the round.', { max: 600 })]
	},
	flag: {
		name: 'Capture flag',
		group: 'modes',
		icon: 'Flag',
		find: 'capture point conquest control objective',
		text: 'A flag that both teams can take. It comes with eight spawns.',
		modes: CONQUEST,
		modesText: 'Conquest',
		rows: [
			pick('letter', 'Letter', LETTERS, 'The next free letter. A map has seven flags at most.'),
			pick('team', 'Owner at the start', OWNERS),
			pick('shape', 'Area', { circle: 'Circle', corners: 'Corners' }, 'Drag the corners in the view.'),
			num('radius', 'Radius', 'm', 'Grand Bazaar uses 15 m. Caspian Border uses 30 to 48 m.', {
				min: 1,
				max: 150,
				step: 0.5,
				when: (v) => v.shape === 'circle'
			}),
			num(
				'take',
				'Time to take',
				's',
				'Seconds that one player needs to raise the flag. All maps of the game have 20.',
				{ min: 1 }
			)
		],
		more: [
			num('lose', 'Time to lower', 's', 'Seconds that one player needs to lower the flag of the enemy.', {
				min: 1
			}),
			num('need', 'Players needed', '', 'How many players of a team must be in the area.', { min: 1, max: 16 }),
			num('extra', 'Each further player', '% faster', '', { max: 100 }),
			num('count', 'At most count', 'players', '', { min: 1, max: 32 }),
			check('empty', 'Players spawn with an enemy in the area'),
			num(
				'value',
				'Counts for the tickets',
				'',
				'How much the flag counts. The more the flags of the other team count, the faster a team loses tickets.',
				{ step: 0.5 }
			),
			num('icon', 'Hide the icon within', 'm', '')
		]
	},
	base: {
		name: 'Team base',
		group: 'modes',
		icon: 'Base',
		find: 'hq headquarters main spawn home',
		text: 'Where a team starts. Nobody can take it. It comes with eight spawns.',
		modes: /^(Conquest|Rush|SquadRush)/,
		modesText: 'Conquest or Rush',
		rows: [
			pick('team', 'Team', TEAMS),
			pick('stage', 'Stage', STAGES, 'Rush: each stage has its own bases.', { modes: RUSH }),
			check('enemies', 'Enemies stay out', 'Adds a border around the base for the other team.'),
			num('time', 'Time to return', 's', 'For an enemy inside the base. Start value: most maps of the game.', {
				when: (v) => v.enemies
			})
		],
		more: [num('radius', 'Border at', 'm', '', { when: (v) => v.enemies })]
	},
	score: {
		name: 'Score rule',
		group: 'modes',
		icon: 'Score',
		find: 'tickets kills win limit time round',
		text: 'Tickets or kills to win. One for each game mode.',
		modes: /^(Conquest|Rush|SquadRush|TeamDeathMatch|SquadDeathMatch)/,
		modesText: 'Conquest, Rush or Deathmatch',
		rows: [
			num('us', 'Tickets of US', '', 'Start value: a new map.', { modes: CONQUEST }),
			num('ru', 'Tickets of RU', '', 'Start value: a new map.', { modes: CONQUEST }),
			num('lives', 'Tickets of the attackers', '', 'For each stage. Start value: all Rush maps.', {
				modes: /^Rush/
			}),
			num('lives2', 'Tickets of the attackers', '', 'For each stage. Start value: all Squad Rush maps.', {
				modes: /^SquadRush/
			}),
			num('kills', 'Kills to win', '', 'Start value: all Team Deathmatch maps.', { modes: /^TeamDeathMatch/ }),
			num('kills2', 'Kills to win', '', 'Start value: all Squad Deathmatch maps.', { modes: /^SquadDeathMatch/ })
		],
		more: []
	},
	border: {
		name: 'Border',
		group: 'areas',
		icon: 'Area',
		find: 'out of combat area edge return',
		text: 'The edge of the map for a team or for a stage.',
		...ALL_MODES,
		rows: [
			pick('team', 'Border of', SIDES),
			pick('stage', 'Stage', STAGES, '', { modes: RUSH }),
			num(
				'time',
				'Time to return',
				's',
				'Start value: most maps of the game. Rush maps have 3, and all stages of a team share it.',
				{ max: 60 }
			),
			num('height', 'Flight height', 'm', '0 keeps the limit of the map.')
		],
		more: []
	},
	water: {
		name: 'Water',
		group: 'areas',
		icon: 'Water',
		find: 'sea river lake ocean swim boat',
		text: 'The water of the map. A map has one height for it.',
		...ALL_MODES,
		rows: [
			num('height', 'Height', 'm', 'Meters above or below 0. Drag the handle in the view.', {
				min: -200,
				step: 0.5
			})
		],
		more: []
	},
	sound: {
		name: 'Sound',
		group: 'sound',
		icon: 'Sound',
		find: 'emitter noise ambient music audio',
		text: 'A sound at a place in the map.',
		...ALL_MODES,
		rows: [pick('sound', 'Sound', SOUNDS), check('auto', 'Starts by itself')],
		more: []
	},
	fire: {
		name: 'Smoke or fire',
		group: 'sound',
		icon: 'Effect',
		find: 'effect flames burning dust particles',
		text: 'Smoke, fire or dust that goes on.',
		...ALL_MODES,
		rows: [
			pick('effect', 'Effect', EFFECTS),
			pick(
				'size',
				'Size',
				{ s: 'Small', m: 'Medium', l: 'Large' },
				'The game has a finished effect for each size.',
				{ when: (v) => v.effect === 'smoke' || v.effect === 'fire' }
			),
			check('hurts', 'Burns players', '20 damage per second after 2 seconds, as in the game.', {
				when: (v) => v.effect === 'fire' || v.effect === 'area'
			}),
			check('auto', 'Starts by itself')
		],
		more: []
	},
	lamp: {
		name: 'Lamp',
		group: 'sound',
		icon: 'Light',
		find: 'light spot point bulb bright',
		text: 'A light without a lamp model. Put it into any lamp of the game.',
		...ALL_MODES,
		rows: [
			pick('kind', 'Kind', { point: 'All around', spot: 'Spotlight' }),
			{ kind: 'color', key: 'color', label: 'Color' },
			num('bright', 'Brightness', '', 'Start value: usual on the maps of the game.', { max: 100, step: 0.5 }),
			num('radius', 'Reach', 'm', 'Start value: usual on the maps of the game.', { max: 100, step: 0.5 }),
			num('angle', 'Angle', '°', 'Start value: usual on the maps of the game.', {
				min: 5,
				max: 170,
				when: (v) => v.kind === 'spot'
			})
		],
		more: [
			check('shadow', 'Casts shadows', 'Costs frames for each player.', { when: (v) => v.kind === 'spot' }),
			check('enabled', 'On at the start')
		]
	},
	ladder: {
		name: 'Ladder',
		group: 'use',
		icon: 'Ladder',
		find: 'climb up roof',
		text: 'A ladder that players can climb.',
		...ALL_MODES,
		rows: [
			pick('style', 'Look', LADDERS),
			{
				kind: 'height',
				key: 'height',
				label: 'Height',
				hint: 'The game has ladders in these heights. Drag the handle at the top.'
			}
		],
		more: []
	}
};

export function readyIcon(type: string): string {
	// eslint-disable-next-line @typescript-eslint/no-var-requires
	return require('@/icons/ready/' + definitions[type].icon + '.svg');
}

export function supports(type: string, mode: string) {
	return definitions[type].modes.test(mode);
}

/** Whether objects can belong to one of this type. */
export function hasSet(type: string) {
	return type === 'flag' || type === 'base';
}

/** Whether one of this type can belong to a flag or base. */
export function canJoin(type: string) {
	return type === 'spawn' || type === 'vehicle' || type === 'gun';
}
