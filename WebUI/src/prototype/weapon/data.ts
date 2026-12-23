// Sample data of the weapon editor prototype. The stock values are the installed game's, read from WebX.

export type Mode = 'single' | 'pump' | 'auto' | 'burst' | 'hold';
export type ReloadKind = 'rounds' | 'magazine';
export type ModelKind =
	| 'shotgun'
	| 'rifle'
	| 'grenade'
	| 'launcher'
	| 'carbine'
	| 'burger'
	| 'patty'
	| 'reflex'
	| 'scope'
	| 'suppressor'
	| 'grip';
export type ModelUse = 'held' | 'aiming' | 'others' | 'projectile';
export type AmmoKind = 'bullet' | 'grenade' | 'missile';
export type Part =
	| 'weapon'
	| 'model'
	| 'firing'
	| 'ammo'
	| 'reload'
	| 'aiming'
	| 'handling'
	| 'attachments'
	| 'motions'
	| 'sounds';
export type Value = number | string | boolean;
export type Values = Record<string, Value>;

export interface Ammo {
	id: string;
	name: string;
	kind: AmmoKind;
	usedBy: string[];
	values: Values;
}

export interface Motion {
	action: string;
	clip: string;
	seconds: number;
}

export interface ModelAsset {
	id: string;
	name: string;
	kind: ModelKind;
	// The model has a part for each loaded round.
	showsRounds?: boolean;
	// The Blender file it came from.
	file?: string;
}

// First and third person use different skeletons, so a clip fits only one of them.
export type Perspective = 'first' | 'third';

export interface Clip {
	id: string;
	name: string;
	perspective: Perspective;
	seconds: number;
	// The contact marker of the Blender Action, in seconds.
	contact?: number;
	// The game action the artist picked for it in Blender.
	purpose?: string;
	file?: string;
}

export interface BlenderFile {
	name: string;
	models: ModelAsset[];
	clips: Clip[];
}

export type Slot = 'Sight' | 'Barrel' | 'Grip' | 'Magazine' | 'Ammunition';

// From the weapon's origin, in centimetres. Turn is in degrees around the barrel.
export interface Place {
	forward: number;
	up: number;
	side: number;
	turn: number;
}

export interface Attachment {
	id: string;
	name: string;
	slot: Slot;
	model?: string;
	// By held model id, because a position only suits the model it was made for.
	places: Record<string, Place>;
	ammo?: string;
	values?: Values;
}

export interface Source {
	id: string;
	name: string;
	template: string;
	summary: string;
	model: ModelKind;
	ammo: string;
	values: Values;
	attachments: Attachment[];
	motions: Motion[];
	sounds: string[];
}

export const modes: { value: Mode; label: string }[] = [
	{ value: 'single', label: 'Single' },
	{ value: 'pump', label: 'Pump action' },
	{ value: 'auto', label: 'Automatic' },
	{ value: 'burst', label: 'Burst' },
	{ value: 'hold', label: 'Hold and release' }
];

export const reloadKinds: { value: ReloadKind; label: string }[] = [
	{ value: 'rounds', label: 'One round at a time' },
	{ value: 'magazine', label: 'Whole magazine' }
];

export const ammoKinds: { value: AmmoKind; label: string; summary: string }[] = [
	{ value: 'bullet', label: 'Bullet', summary: 'Fast and light. Damage drops with distance.' },
	{ value: 'grenade', label: 'Grenade', summary: 'Bounces, then explodes when its fuse ends.' },
	{
		value: 'missile',
		label: 'Thrown or rocket',
		summary: 'A visible object that flies and hits once. No engine or guidance to start.'
	}
];

function bullet(
	speed: number,
	pellets: number,
	near: number,
	far: number,
	from: number,
	to: number,
	gravity: number,
	life: number
): Values {
	return { speed, up: 0, pellets, damage: near, damageFar: far, falloffStart: from, falloffEnd: to, gravity, life };
}

export const stockAmmo: Ammo[] = [
	{
		id: 'buckshot',
		name: '12G Buckshot',
		kind: 'bullet',
		usedBy: ['Remington 870', 'M26 MASS'],
		values: bullet(300, 12, 18, 6, 8, 25, -9.81, 1)
	},
	{
		id: 'flechette',
		name: '12G Flechette',
		kind: 'bullet',
		usedBy: ['Remington 870', 'M26 MASS'],
		values: bullet(450, 12, 12.5, 8.4, 14, 30, -9.81, 1)
	},
	{
		id: 'frag',
		name: '12G Frag',
		kind: 'bullet',
		usedBy: ['Remington 870', 'M26 MASS'],
		values: bullet(150, 1, 37.5, 10, 8, 40, -15, 3)
	},
	{
		id: 'slug',
		name: '12G Slug',
		kind: 'bullet',
		usedBy: ['Remington 870', 'M26 MASS'],
		values: bullet(300, 1, 100, 40, 15, 50, -12, 5)
	},
	{
		id: '545',
		name: '5.45x39 mm',
		kind: 'bullet',
		usedBy: ['AK-74M'],
		values: bullet(600, 1, 25, 18.4, 8, 50, -15, 1.5)
	},
	{
		id: 'm67',
		name: 'M67 grenade',
		kind: 'grenade',
		usedBy: ['M67'],
		values: { speed: 18, up: 3, pellets: 1, gravity: -9.8, life: 3.6 }
	},
	{
		id: 'rpg7',
		name: 'RPG-7 rocket',
		kind: 'missile',
		usedBy: ['RPG-7V2'],
		values: { speed: 40, up: 0, pellets: 1, damage: 225, gravity: -1.5, life: 10 }
	}
];

export const newAmmo: Record<AmmoKind, Values> = {
	bullet: bullet(300, 1, 30, 15, 10, 50, -9.81, 2),
	grenade: { speed: 18, up: 3, pellets: 1, gravity: -9.8, life: 3.6 },
	missile: { speed: 22, up: 2, pellets: 1, damage: 50, gravity: -9.81, life: 5 }
};

// Where the stock weapons mount each kind of attachment, on the stand-in models.
export function mount(slot: Slot, kind: ModelKind): Place {
	const rail = kind === 'rifle' || kind === 'shotgun';
	const muzzle = { rifle: 61, shotgun: 74, launcher: 82 }[kind as string] || 10;
	const places: Partial<Record<Slot, Place>> = {
		Sight: { forward: 8, up: rail ? 8.5 : 10, side: 0, turn: 0 },
		Barrel: { forward: muzzle, up: 6.8, side: 0, turn: 0 },
		Grip: { forward: 32, up: kind === 'rifle' ? 3 : 1.7, side: 0, turn: 0 }
	};
	return places[slot] || { forward: 0, up: 0, side: 0, turn: 0 };
}

const optic = (id: string, name: string, fov: number): Attachment => ({
	id,
	name,
	slot: 'Sight',
	model: 'part/' + id,
	places: { '': mount('Sight', 'rifle') },
	values: { zoomFov: fov }
});

export const sources: Source[] = [
	{
		id: 'ak74m',
		name: 'AK-74M',
		template: 'Assault Rifle',
		summary: 'Fires while held. Swaps a whole magazine.',
		model: 'rifle',
		ammo: '545',
		values: {
			mode: 'auto',
			rate: 650,
			preDelay: 0,
			release: 0,
			pump: 1,
			burst: 3,
			minHold: 0,
			capacity: 31,
			magazines: 5,
			reloadKind: 'magazine',
			reloadTime: 3.1,
			reloadPartial: 2.1,
			transfer: 0.8,
			emptyDelay: 0,
			autoReload: true,
			aim: true,
			fov: 55,
			worldZoom: 40,
			zoomFov: 20,
			deploy: 0.67,
			recoilUp: 0.28,
			spread: 2.5
		},
		attachments: [optic('kobra', 'Kobra', 18), optic('rifle_scope', 'Rifle scope', 15)],
		motions: [
			{ action: 'Idle', clip: 'AK74M ready', seconds: 2 },
			{ action: 'Fire', clip: 'AK74M fire', seconds: 0.4 },
			{ action: 'Reload', clip: 'AK74M reload', seconds: 3.1 },
			{ action: 'Equip', clip: 'AK74M deploy', seconds: 0.67 },
			{ action: 'Sprint', clip: 'Rifle sprint', seconds: 0.7 }
		],
		sounds: ['Fire', 'Reload', 'Equip']
	},
	{
		id: '870',
		name: 'Remington 870',
		template: 'Shotgun',
		summary: 'One press fires 12 pellets, then pumps. Loads one shell at a time and can be interrupted.',
		model: 'shotgun',
		ammo: 'buckshot',
		values: {
			mode: 'pump',
			rate: 600,
			preDelay: 0,
			release: 0,
			pump: 0.48,
			burst: 3,
			minHold: 0,
			capacity: 5,
			magazines: 7,
			reloadKind: 'rounds',
			reloadTime: 0.67,
			reloadPartial: 0.67,
			transfer: 1,
			emptyDelay: 1.15,
			autoReload: true,
			aim: true,
			fov: 55,
			worldZoom: 40,
			zoomFov: 25,
			deploy: 0.72,
			recoilUp: 1,
			spread: 1.5
		},
		attachments: [
			{
				id: 'slug',
				name: 'Slugs',
				slot: 'Ammunition',
				places: {},
				ammo: 'slug'
			},
			{
				id: 'flechette',
				name: 'Flechettes',
				slot: 'Ammunition',
				places: {},
				ammo: 'flechette'
			},
			{
				id: 'frag',
				name: 'Frag rounds',
				slot: 'Ammunition',
				places: {},
				ammo: 'frag'
			},
			{
				id: 'extendedmag',
				name: 'Extended magazine',
				slot: 'Magazine',
				places: {},
				values: { capacity: 7, magazines: 5 }
			},
			optic('kobra', 'Kobra', 18),
			optic('rifle_scope', 'Rifle scope', 15)
		],
		motions: [
			{ action: 'Idle', clip: 'Shotgun ready', seconds: 2 },
			{ action: 'Fire', clip: 'Shotgun fire and pump', seconds: 0.6 },
			{ action: 'Reload', clip: 'Remington870 reload', seconds: 4.633 },
			{ action: 'Equip', clip: 'Shotgun deploy', seconds: 0.72 },
			{ action: 'Sprint', clip: 'Shotgun sprint', seconds: 0.7 }
		],
		sounds: ['Fire', 'Pump', 'Reload', 'Equip']
	},
	{
		id: 'rpg7',
		name: 'RPG-7V2',
		template: 'Launcher',
		summary: 'Fires one unguided rocket, then reloads.',
		model: 'launcher',
		ammo: 'rpg7',
		values: {
			mode: 'single',
			rate: 100,
			preDelay: 0,
			release: 0,
			pump: 1,
			burst: 3,
			minHold: 0,
			capacity: 1,
			magazines: 4,
			reloadKind: 'magazine',
			reloadTime: 4.8,
			reloadPartial: 4.8,
			transfer: 0.6,
			emptyDelay: 0,
			autoReload: true,
			aim: true,
			fov: 55,
			worldZoom: 40,
			zoomFov: 15,
			deploy: 1,
			recoilUp: 2.5,
			spread: 2
		},
		attachments: [],
		motions: [
			{ action: 'Idle', clip: 'RPG7 ready', seconds: 2 },
			{ action: 'Fire', clip: 'RPG7 fire', seconds: 0.6 },
			{ action: 'Reload', clip: 'RPG7 reload', seconds: 4.8 },
			{ action: 'Equip', clip: 'RPG7 deploy', seconds: 1 }
		],
		sounds: ['Fire', 'Reload', 'Equip']
	},
	{
		id: 'm67',
		name: 'M67',
		template: 'Grenade',
		summary: 'Hold to ready, release to throw.',
		model: 'grenade',
		ammo: 'm67',
		values: {
			mode: 'hold',
			rate: 300,
			preDelay: 0,
			release: 0.17,
			pump: 1,
			burst: 3,
			minHold: 0.5,
			capacity: 1,
			magazines: 1,
			reloadKind: 'magazine',
			reloadTime: 1,
			reloadPartial: 1,
			transfer: 0.75,
			emptyDelay: 0,
			autoReload: true,
			aim: false,
			fov: 55,
			worldZoom: 55,
			zoomFov: 10,
			deploy: 0.2,
			recoilUp: 0,
			spread: 0
		},
		attachments: [],
		motions: [
			{ action: 'Idle', clip: 'Grenade ready', seconds: 2 },
			{ action: 'Fire', clip: 'Grenade throw', seconds: 0.8 },
			{ action: 'Equip', clip: 'Grenade deploy', seconds: 0.2 }
		],
		sounds: ['Throw', 'Equip']
	}
];

export const slots: { value: Slot; label: string; summary: string }[] = [
	{ value: 'Sight', label: 'Sight', summary: 'Sits on top and changes the zoom.' },
	{ value: 'Barrel', label: 'Barrel', summary: 'Fits on the muzzle, such as a suppressor.' },
	{ value: 'Grip', label: 'Grip', summary: 'Fits under the barrel, such as a foregrip or bipod.' },
	{ value: 'Magazine', label: 'Magazine', summary: 'Changes how many rounds are loaded or carried.' },
	{ value: 'Ammunition', label: 'Ammunition', summary: 'Makes the weapon fire something else.' }
];

export const attachmentModels: ModelAsset[] = [
	{ id: 'part/kobra', name: 'Kobra', kind: 'reflex' },
	{ id: 'part/rifle_scope', name: 'Rifle scope', kind: 'scope' },
	{ id: 'part/suppressor', name: 'Suppressor', kind: 'suppressor' },
	{ id: 'part/foregrip', name: 'Foregrip', kind: 'grip' }
];

export interface Field {
	key: string;
	part: Part;
	label: string;
	unit?: string;
	step?: number;
	min?: number;
	max?: number;
	options?: { value: string; label: string }[];
	toggle?: boolean;
	// The value lives on the ammunition instead of the weapon.
	ammo?: boolean;
	// Listed on the weapon's own page.
	tune?: boolean;
	// Read when the weapon is equipped, so Play equips it again.
	equip?: boolean;
	advanced?: boolean;
	// The game lets an attachment change it.
	attachment?: boolean;
	native: string;
	hint?: string;
	shown?: (get: (key: string) => Value) => boolean;
}

const has = (key: string) => (get: (key: string) => Value) => get(key) !== undefined;

export const fields: Field[] = [
	{
		key: 'mode',
		part: 'firing',
		label: 'Fire mode',
		options: modes,
		tune: true,
		equip: true,
		native: 'FireLogic.FireLogicType'
	},
	{
		key: 'rate',
		part: 'firing',
		label: 'Rate of fire',
		unit: 'rounds/min',
		step: 10,
		min: 1,
		max: 2000,
		tune: true,
		native: 'FireLogic.RateOfFire'
	},
	{
		key: 'pump',
		part: 'firing',
		label: 'Pump time',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 3,
		native: 'FireLogic.BoltAction.BoltActionTime',
		shown: (get) => get('mode') === 'pump'
	},
	{
		key: 'burst',
		part: 'firing',
		label: 'Rounds per burst',
		step: 1,
		min: 2,
		max: 10,
		native: 'Shot.NumberOfBulletsPerBurst',
		shown: (get) => get('mode') === 'burst'
	},
	{
		key: 'minHold',
		part: 'firing',
		label: 'Shortest hold',
		unit: 's',
		step: 0.05,
		min: 0,
		max: 3,
		native: 'FireLogic.HoldAndRelease.Delay',
		shown: (get) => get('mode') === 'hold'
	},
	{
		key: 'release',
		part: 'firing',
		label: 'Release delay',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 2,
		native: 'Shot.SpawnDelay',
		hint: 'From the press to the projectile leaving. Match it to the fire motion.'
	},
	{
		key: 'preDelay',
		part: 'firing',
		label: 'Delay before firing',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 2,
		advanced: true,
		native: 'FireLogic.PreFireDelay',
		hint: 'Letting go during this delay cancels a single shot.'
	},
	{
		key: 'damage',
		part: 'ammo',
		label: 'Damage',
		step: 1,
		min: 0,
		max: 500,
		ammo: true,
		tune: true,
		native: 'StartDamage / Damage',
		hint: 'Per projectile, before armour and hit location.',
		shown: has('damage')
	},
	{
		key: 'damageFar',
		part: 'ammo',
		label: 'Damage far away',
		step: 1,
		min: 0,
		max: 500,
		ammo: true,
		native: 'EndDamage',
		shown: has('damageFar')
	},
	{
		key: 'falloffStart',
		part: 'ammo',
		label: 'Falloff starts',
		unit: 'm',
		step: 1,
		min: 0,
		max: 500,
		ammo: true,
		native: 'DamageFalloffStartDistance',
		shown: has('falloffStart')
	},
	{
		key: 'falloffEnd',
		part: 'ammo',
		label: 'Falloff ends',
		unit: 'm',
		step: 1,
		min: 0,
		max: 500,
		ammo: true,
		native: 'DamageFalloffEndDistance',
		shown: has('falloffEnd')
	},
	{
		key: 'pellets',
		part: 'ammo',
		label: 'Projectiles per shot',
		step: 1,
		min: 1,
		max: 30,
		ammo: true,
		tune: true,
		native: 'Shot.NumberOfBulletsPerShell'
	},
	{
		key: 'speed',
		part: 'ammo',
		label: 'Launch speed',
		unit: 'm/s',
		step: 1,
		min: 1,
		max: 1500,
		ammo: true,
		tune: true,
		native: 'Shot.InitialSpeed.z'
	},
	{
		key: 'up',
		part: 'ammo',
		label: 'Upward speed',
		unit: 'm/s',
		step: 0.5,
		min: 0,
		max: 100,
		ammo: true,
		native: 'Shot.InitialSpeed.y'
	},
	{
		key: 'gravity',
		part: 'ammo',
		label: 'Gravity',
		unit: 'm/s²',
		step: 0.5,
		min: -50,
		max: 0,
		ammo: true,
		native: 'Gravity'
	},
	{
		key: 'life',
		part: 'ammo',
		label: 'Lifetime',
		unit: 's',
		step: 0.5,
		min: 0.1,
		max: 60,
		ammo: true,
		advanced: true,
		native: 'TimeToLive'
	},
	{
		key: 'capacity',
		attachment: true,
		part: 'reload',
		label: 'Rounds loaded',
		step: 1,
		min: 1,
		max: 200,
		tune: true,
		equip: true,
		native: 'Ammo.MagazineCapacity'
	},
	{
		key: 'magazines',
		attachment: true,
		part: 'reload',
		label: 'Magazines',
		step: 1,
		min: 1,
		max: 50,
		tune: true,
		equip: true,
		native: 'Ammo.NumberOfMagazines',
		hint: 'Includes the loaded one.'
	},
	{ key: 'reloadKind', part: 'reload', label: 'Reload', options: reloadKinds, native: 'FireLogic.ReloadType' },
	{
		key: 'reloadTime',
		part: 'reload',
		label: 'Reload time',
		unit: 's',
		step: 0.01,
		min: 0.1,
		max: 15,
		tune: true,
		native: 'FireLogic.ReloadTime'
	},
	{
		key: 'reloadPartial',
		part: 'reload',
		label: 'Reload with rounds left',
		unit: 's',
		step: 0.01,
		min: 0.1,
		max: 15,
		native: 'FireLogic.ReloadTimeBulletsLeft',
		shown: (get) => get('reloadKind') === 'magazine'
	},
	{
		key: 'transfer',
		part: 'reload',
		label: 'Round usable at',
		unit: 'of reload',
		step: 0.05,
		min: 0,
		max: 1,
		native: 'FireLogic.ReloadThreshold'
	},
	{
		key: 'emptyDelay',
		part: 'reload',
		label: 'Extra delay when empty',
		unit: 's',
		step: 0.05,
		min: 0,
		max: 5,
		native: 'FireLogic.ReloadDelay'
	},
	{
		key: 'autoReload',
		part: 'reload',
		label: 'Reload when empty',
		toggle: true,
		native: 'FireLogic.AlwaysAutoReload'
	},
	{
		key: 'aim',
		part: 'aiming',
		label: 'Can aim',
		toggle: true,
		tune: true,
		equip: true,
		native: 'AimingController.ZoomLevels'
	},
	{
		key: 'worldZoom',
		attachment: true,
		part: 'aiming',
		label: 'World view when aiming',
		unit: '°',
		step: 1,
		min: 5,
		max: 90,
		native: 'ZoomLevels[1].FieldOfView',
		shown: (get) => get('aim') === true
	},
	{
		key: 'zoomFov',
		attachment: true,
		part: 'aiming',
		label: 'Weapon view when aiming',
		unit: '°',
		step: 1,
		min: 5,
		max: 90,
		native: 'ZoomRenderFov',
		shown: (get) => get('aim') === true
	},
	{
		key: 'fov',
		part: 'aiming',
		label: 'Weapon view from the hip',
		unit: '°',
		step: 1,
		min: 20,
		max: 90,
		native: 'RenderFov'
	},
	{
		key: 'recoilUp',
		attachment: true,
		part: 'handling',
		label: 'Recoil',
		unit: '° per shot',
		step: 0.05,
		min: 0,
		max: 10,
		tune: true,
		native: 'Stand.NoZoom.Recoil.RecoilAmplitudeIncPerShot'
	},
	{
		key: 'spread',
		attachment: true,
		part: 'handling',
		label: 'Spread',
		unit: '°',
		step: 0.1,
		min: 0,
		max: 20,
		tune: true,
		native: 'Stand.NoZoom.BaseValue.MinAngle'
	},
	{
		key: 'deploy',
		attachment: true,
		part: 'handling',
		label: 'Equip time',
		unit: 's',
		step: 0.01,
		min: 0,
		max: 5,
		native: 'DeployTime'
	}
];

export const unavailableSources = ['M16A4', 'M249', 'SPAS-12', 'XBOW', 'M320', 'M9', 'MP7', 'SV98'];

const carbine: BlenderFile = {
	name: 'carbine.blend',
	models: [{ id: 'carbine/Carbine', name: 'Carbine', kind: 'carbine' }],
	clips: [
		{ id: 'carbine/Idle', name: 'Idle', perspective: 'first', seconds: 2 },
		{ id: 'carbine/Fire', name: 'Fire', perspective: 'first', seconds: 0.35 },
		{ id: 'carbine/Reload', name: 'Reload', perspective: 'first', seconds: 2.8, contact: 1.7 }
	]
};

// What the prototype pretends Blender sends. Sending a file again sends its next version.
export const blenderSamples: { label: string; versions: BlenderFile[] }[] = [
	{
		label: 'Rifle',
		versions: [
			carbine,
			{
				name: carbine.name,
				models: carbine.models.concat({
					id: 'carbine/Carbine low detail',
					name: 'Carbine low detail',
					kind: 'carbine'
				}),
				clips: [
					carbine.clips[0],
					carbine.clips[1],
					{ id: 'carbine/Reload', name: 'Reload', perspective: 'first', seconds: 2.4, contact: 1.4 },
					{ id: 'carbine/Inspect', name: 'Inspect', perspective: 'first', seconds: 3.2 },
					{ id: 'carbine/Fire 3p', name: 'Fire 3p', perspective: 'third', seconds: 0.35 },
					{ id: 'carbine/Reload 3p', name: 'Reload 3p', perspective: 'third', seconds: 2.4, contact: 1.6 }
				]
			}
		]
	},
	{
		label: 'Sight',
		versions: [
			{
				name: 'sight.blend',
				models: [{ id: 'sight/Reflex sight', name: 'Reflex sight', kind: 'reflex' }],
				clips: []
			}
		]
	},
	{
		label: 'Burger',
		versions: [
			{
				name: 'burger.blend',
				models: [
					{ id: 'burger/Burger', name: 'Burger', kind: 'burger', showsRounds: true },
					{ id: 'burger/Patty', name: 'Patty', kind: 'patty' }
				],
				clips: [
					{ id: 'burger/Hold', name: 'Hold', perspective: 'first', seconds: 2 },
					{
						id: 'burger/Throw',
						name: 'Throw',
						perspective: 'first',
						seconds: 0.9,
						contact: 0.32,
						purpose: 'Fire'
					},
					{
						id: 'burger/Throw 3p',
						name: 'Throw 3p',
						perspective: 'third',
						seconds: 0.9,
						contact: 0.32,
						purpose: 'Fire'
					},
					{
						id: 'burger/Place Patty',
						name: 'Place Patty',
						perspective: 'first',
						seconds: 0.67,
						contact: 0.52,
						purpose: 'Reload'
					}
				]
			}
		]
	}
];
