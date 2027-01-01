import type { ReadyObject } from './ReadyObjects';

type Values = ReadyObject['v'];

export interface Setting {
	kind: 'num' | 'pick' | 'check' | 'color' | 'owner' | 'height' | 'text';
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
	/** Those of a map made with New Map, when they differ. */
	newMap?: { modes: RegExp; modesText: string };
	rows: Setting[];
	more: Setting[];
	/** What can start a connection. */
	outputs?: Record<string, string>;
	/** What a connection can make it do. */
	actions?: Record<string, string>;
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
const CTF = /^CaptureTheFlag/;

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

/** From and to of each fog, in meters. */
export const fogDistances: Record<string, { from: number; to: number }> = {
	mist: { from: 20, to: 250 },
	dust: { from: 5, to: 120 },
	smoke: { from: 0, to: 35 },
	dark: { from: 0, to: 25 }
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

const PROTECTION = [
	check('protect', 'Spawn protection', 'A flag or base with its own settings overrides the game mode.'),
	num('enemy', 'No enemy within', 'm', 'Start value: Rush.', { max: 100, when: (v) => v.protect }),
	num('deaths', 'Deaths of teammates', '', 'Avoid a spawn after this many deaths. 0 turns this off.', {
		max: 20,
		when: (v) => v.protect
	}),
	num('deathTime', 'In the last', 's', 'How long each death counts.', { when: (v) => v.protect && v.deaths }),
	check('allTeams', 'Count deaths of both teams', '', { when: (v) => v.protect && v.deaths })
];

// A sound zone and a fog zone are always boxes.
const BOX_SIZE: Extra = { min: 0.5, step: 0.5, when: (v) => v.shape === 'box' || v.room || v.look };
const BOX_HEIGHT: Extra = { ...BOX_SIZE, when: (v) => v.shape !== 'circle' };
const BOX = [
	num('w', 'Width', 'm', 'Drag the sides in the view.', BOX_SIZE),
	num('d', 'Depth', 'm', 'Drag the sides in the view.', BOX_SIZE),
	num('h', 'Height', 'm', 'Drag the top in the view.', BOX_HEIGHT)
];

const AREA = [
	pick(
		'shape',
		'Area',
		{ box: 'Box', circle: 'Circle', corners: 'Corners' },
		'Drag the sides or corners in the view.'
	),
	num('radius', 'Radius', 'm', 'Drag a point on the circle in the view.', {
		min: 1,
		max: 150,
		step: 0.5,
		when: (v) => v.shape === 'circle'
	}),
	...BOX
];

const SIDE = pick('team', 'Which side', SIDES);
const OFTEN = pick('often', 'How often', { always: 'Every time', once: 'Once in a round' });
const ENABLED = check('enabled', 'Works at the start', 'A connection can turn it on later.');
const ENTERED = { entered: 'When somebody gets in' };
const POWER = { on: 'Turn on', off: 'Turn off' };
const SPAWN = { spawn: 'Spawn', ...POWER };
const PLAY = { start: 'Start', stop: 'Stop' };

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
	protection: {
		name: 'Spawn protection',
		group: 'players',
		icon: 'Area',
		find: 'safe enemy near spawn kill',
		text: 'Keeps players from spawning near an enemy. Choose a flag, base or score rule.',
		...ALL_MODES,
		rows: PROTECTION,
		more: []
	},
	pickup: {
		name: 'Ammo and weapon pickup',
		group: 'players',
		icon: 'Pickup',
		find: 'ammo crate weapon scavenger supply refill',
		text: 'A crate that refills ammunition, or a weapon to take.',
		...ALL_MODES,
		rows: [
			pick(
				'kind',
				'Gives',
				{
					ammo: 'Ammunition',
					t1: 'Pistol or shotgun',
					t2: 'Carbine or submachine gun',
					t3: 'Rifle or machine gun'
				},
				'One weapon from the chosen list in Scavenger appears each time.'
			),
			num('refill', 'Next refill after', 's', 'Start value: Scavenger on Epicenter.', {
				when: (v) => v.kind === 'ammo'
			}),
			num('radius', 'Reach', 'm', 'Start value: Scavenger on Epicenter.', {
				max: 10,
				step: 0.1,
				when: (v) => v.kind === 'ammo'
			}),
			num('again', 'Comes back after', 's', 'Start value: Scavenger on Epicenter.', {
				when: (v) => v.kind !== 'ammo'
			}),
			num('reach', 'Reach', 'm', 'Start value: Scavenger on Epicenter.', {
				max: 10,
				step: 0.1,
				when: (v) => v.kind !== 'ammo'
			}),
			check('marker', 'Show on the map')
		],
		more: []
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
		],
		outputs: ENTERED,
		actions: SPAWN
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
		more: [num('first', 'The first one after', 's', 'After the start of the round.', { max: 600 })],
		outputs: ENTERED,
		actions: SPAWN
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
			num('icon', 'Hide the icon within', 'm', ''),
			...PROTECTION
		],
		outputs: { taken: 'When taken', lost: 'When lost' },
		actions: { on: 'Allow capture', off: 'Prevent capture' }
	},
	base: {
		name: 'Team base',
		group: 'modes',
		icon: 'Base',
		find: 'hq headquarters main spawn home',
		text: 'Where a team starts. Nobody can take it. It comes with eight spawns.',
		modes: /^(Conquest|Rush|SquadRush)/,
		modesText: 'Conquest or Rush',
		newMap: {
			modes: /^(Conquest|Rush|SquadRush|CaptureTheFlag)/,
			modesText: 'Conquest, Rush or Capture the Flag'
		},
		rows: [
			pick('team', 'Team', TEAMS),
			pick('stage', 'Stage', STAGES, 'Rush: each stage has its own bases.', { modes: RUSH }),
			check('enemies', 'Enemies stay out', 'Adds a border around the base for the other team.'),
			num('time', 'Time to return', 's', 'For an enemy inside the base. Start value: most maps of the game.', {
				when: (v) => v.enemies
			})
		],
		more: [num('radius', 'Border at', 'm', '', { when: (v) => v.enemies }), ...PROTECTION]
	},
	station: {
		name: 'Rush station',
		group: 'modes',
		icon: 'Station',
		find: 'mcom m-com bomb arm defuse objective',
		text: 'A station that the attackers arm and the defenders defuse.',
		modes: RUSH,
		modesText: 'Rush',
		rows: [
			pick('stage', 'Stage', STAGES, 'Destroy all stations in a stage to open the next one.'),
			pick('letter', 'Station', { A: 'A', B: 'B' }),
			num('arm', 'Time to arm', 's', '', { min: 0.1, max: 60, step: 0.5 }),
			num('defuse', 'Time to defuse', 's', '', { min: 0.1, max: 60, step: 0.5 })
		],
		more: [],
		outputs: { armed: 'When armed', defused: 'When defused', destroyed: 'When destroyed' }
	},
	ctf: {
		name: 'Capture the Flag base',
		group: 'modes',
		icon: 'Flag',
		find: 'ctf flag carry bring home objective',
		text: 'The flag of a team, and the place to bring the other flag to.',
		modes: /^$/,
		modesText: 'new maps',
		newMap: { modes: CTF, modesText: 'Capture the Flag' },
		rows: [pick('team', 'Team', TEAMS)],
		more: []
	},
	score: {
		name: 'Score rule',
		group: 'modes',
		icon: 'Score',
		find: 'tickets kills win limit time round',
		text: 'Tickets or kills to win. One for each game mode.',
		modes: /^(Conquest|Rush|SquadRush|TeamDeathMatch|SquadDeathMatch)/,
		modesText: 'Conquest, Rush or Deathmatch',
		newMap: {
			modes: /^(Conquest|Rush|SquadRush|TeamDeathMatch|SquadDeathMatch|CaptureTheFlag)/,
			modesText: 'Conquest, Rush, Deathmatch or Capture the Flag'
		},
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
			num('kills2', 'Kills to win', '', 'Start value: all Squad Deathmatch maps.', { modes: /^SquadDeathMatch/ }),
			num('captures', 'Captures to win', '', 'Start value: all Capture the Flag maps.', { min: 1, modes: CTF }),
			num('minutes', 'Time of the round', 'min', 'The team with more captures wins at the end.', {
				min: 1,
				modes: CTF
			})
		],
		more: PROTECTION
	},
	trigger: {
		name: 'Area trigger',
		group: 'areas',
		icon: 'Area',
		find: 'zone enter leave start event box',
		text: 'Starts something when a player enters or leaves an area.',
		...ALL_MODES,
		rows: [
			...AREA,
			pick('who', 'Who counts', {
				players: 'Players',
				foot: 'Players on foot',
				all: 'Players and bots',
				bots: 'Bots'
			}),
			SIDE,
			OFTEN
		],
		more: [ENABLED],
		outputs: { enter: 'On enter', leave: 'On leave' },
		actions: POWER
	},
	damage: {
		name: 'Damage zone',
		group: 'areas',
		icon: 'Danger',
		find: 'hurt kill death fire radiation',
		text: 'Hurts everybody inside.',
		...ALL_MODES,
		rows: [
			...AREA,
			check('kill', 'Kills at once'),
			num('dps', 'Damage', 'per second', 'A soldier has 100. Start value: the fires of the game.', {
				max: 1000,
				when: (v) => !v.kill
			}),
			check('vehicles', 'Vehicles too')
		],
		more: [num('after', 'Starts after', 's', 'Seconds inside before the first damage.'), ENABLED],
		actions: POWER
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
		more: [],
		actions: PLAY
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
		more: [],
		actions: PLAY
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
		],
		actions: POWER
	},
	zone: {
		name: 'Sound zone',
		group: 'sound',
		icon: 'Reverb',
		find: 'reverb echo room indoor interior acoustics',
		text: 'Makes sounds inside it echo as in a room.',
		...ALL_MODES,
		rows: [
			pick('room', 'Sounds like', {
				store: 'Store room',
				house: 'House',
				office: 'Office building',
				warehouse: 'Warehouse',
				container: 'Container'
			}),
			...BOX,
			num('fade', 'Fades over', 'm', 'At the edge. Start value: most rooms of the game.', { step: 0.5 })
		],
		more: [
			num('gain', 'Echo', 'dB', 'Lower is quieter. Start value: most rooms of the game.', { min: -60, max: 0 })
		]
	},
	fog: {
		name: 'Fog zone',
		group: 'sound',
		icon: 'Fog',
		find: 'smoke mist dust dark haze weather visual environment',
		text: 'Fog that a player sees while inside.',
		...ALL_MODES,
		rows: [
			pick(
				'look',
				'Look',
				{ mist: 'Mist', dust: 'Dust', smoke: 'Smoke', dark: 'Dark' },
				'Also sets the distances of the fog.'
			),
			num('from', 'Fog from', 'm', 'Distance from the player.'),
			num('to', 'Fog to', 'm', 'The fog is full behind this distance.', { min: 1 }),
			...BOX,
			num('fade', 'Fades over', 'm', 'Outside the edge.', { min: 0.5, step: 0.5 })
		],
		more: [
			num('haze', 'Haze on the ground', '', 'Thins out with height. 0 is off, 1 is full.', { max: 1, step: 0.1 }),
			num('view', 'Sight in the haze', 'm', '', { min: 1, when: (v) => v.haze }),
			num('glow', 'Glow around the sun', '', '0 is off.', { step: 0.5 }),
			{ kind: 'color', key: 'glowColor', label: 'Glow color', when: (v) => v.glow },
			check('particles', 'Fog on smoke and dust')
		]
	},
	camera: {
		name: 'Camera',
		group: 'sound',
		icon: 'Camera',
		find: 'view overview spawn screen cinematic',
		text: 'A view for the spawn screen or a view that a connection shows.',
		...ALL_MODES,
		rows: [
			pick('use', 'Shows', {
				link: 'Through a connection',
				us: 'On the US spawn screen',
				ru: 'On the RU spawn screen'
			}),
			num('fov', 'Angle', '°', '', { min: 5, max: 120 }),
			num('time', 'Goes back after', 's', '', { when: (v) => v.use === 'link' })
		],
		more: [],
		actions: { show: 'Show', back: 'Go back' }
	},
	target: {
		name: 'Target',
		group: 'use',
		icon: 'Target',
		find: 'shooting range popper practice',
		text: 'Falls when hit and stands up again.',
		...ALL_MODES,
		rows: [
			check('again', 'Stands up again'),
			num('delay', 'Stands up after', 's', '', { step: 0.5, when: (v) => v.again })
		],
		more: [],
		outputs: { fall: 'When it falls' },
		actions: { stand: 'Stand up' }
	},
	explosive: {
		name: 'Explosive prop',
		group: 'use',
		icon: 'Danger',
		find: 'barrel breakable destroy gas tank explode',
		text: 'Breaks or explodes when shot.',
		...ALL_MODES,
		rows: [
			pick('prop', 'Prop', {
				barrel: 'Fuel barrel',
				gas: 'Gas bottle',
				tank: 'Fuel tank',
				crate: 'Wooden crate'
			}),
			num('health', 'Health', '', 'Start value: most breakable props of the game.', { min: 1, max: 5000 }),
			check('explodes', 'Explodes', 'Off: it only breaks.'),
			num('blast', 'Damage', '', 'At the center. A soldier has 100.', { max: 1000, when: (v) => v.explodes }),
			num('radius', 'Blast reach', 'm', '', { max: 60, step: 0.5, when: (v) => v.explodes })
		],
		more: [num('inner', 'Full damage within', 'm', '', { when: (v) => v.explodes })],
		outputs: { break: 'When it breaks' },
		actions: { explode: 'Explode' }
	},
	switch: {
		name: 'Use switch',
		group: 'use',
		icon: 'Switch',
		find: 'button lever interact press key e',
		text: 'Players press the use key here to start something.',
		...ALL_MODES,
		rows: [
			{ kind: 'text', key: 'label', label: 'Text', hint: 'What the player reads beside the key.' },
			num('hold', 'Hold the key for', 's', '0 is one press. Rush stations have 2.5 and 5.', {
				step: 0.5,
				max: 60
			}),
			num('radius', 'Reach', 'm', 'Start value: Rush stations.', { max: 10, step: 0.1 }),
			SIDE,
			OFTEN
		],
		more: [ENABLED],
		outputs: { use: 'On use' },
		actions: POWER
	},
	door: {
		name: 'Door',
		group: 'use',
		icon: 'Door',
		find: 'gate open close lift elevator',
		text: 'A door that opens near a player or through a connection.',
		...ALL_MODES,
		rows: [
			pick(
				'door',
				'Door',
				{ wire: 'Wire door', gate: 'Metro gate', narrow: 'Narrow metro gate' },
				'From Operation Firestorm and Operation Metro.'
			),
			pick('opens', 'Opens', { near: 'When a player is near', link: 'Through a connection' }),
			num('radius', 'Near is', 'm', '', { max: 20, step: 0.5, when: (v) => v.opens === 'near' }),
			num('close', 'Closes after', 's', '0 stays open.')
		],
		more: [],
		outputs: { open: 'When it opens' },
		actions: { open: 'Open', close: 'Close' }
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

/** Whether objects can belong to one of this type. */
export function hasSet(type: string) {
	return type === 'flag' || type === 'base';
}

/** Whether one of this type can belong to a flag or base. */
export function canJoin(type: string) {
	return type === 'spawn' || type === 'vehicle' || type === 'gun';
}
