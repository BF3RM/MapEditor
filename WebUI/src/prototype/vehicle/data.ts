// Sample data of the vehicle editor prototype. Soldiers sit below their view, because the game's poses move them away
// from the place of their seat. Views, guns, turret limits, weights, health, the damage of a hit, the turning
// circle of the jeep and the weapon values are the installed game's. Speeds, times and other distances are samples: the
// editor will get them from test drives.

export type Value = number | string | boolean;
export type Values = Record<string, Value>;

export type Part = 'vehicle' | 'model' | 'handling' | 'seats' | 'damage' | 'upgrades' | 'sounds' | 'spawning';
export type Move = 'wheels' | 'tracks' | 'helicopter' | 'jet' | 'boat' | 'fixed';
export type Shape =
	| 'jeep'
	| 'buggy'
	| 'tank'
	| 'helicopter'
	| 'jet'
	| 'boat'
	| 'truck'
	| 'carpet'
	| 'hull'
	| 'wheel'
	| 'bigWheel'
	| 'track'
	| 'turret'
	| 'launcher'
	| 'tankTurret'
	| 'rotor'
	| 'tailRotor'
	| 'ramp';
export type Job =
	| 'body'
	| 'wheels'
	| 'tracks'
	| 'turret'
	| 'barrel'
	| 'rotor'
	| 'tailRotor'
	| 'moving'
	| 'inside'
	| 'wreck'
	| 'collision';
// How the soldier is drawn: hands on a wheel, sitting, standing at a gun, riding or not at all.
export type Figure = 'drives' | 'sits' | 'stands' | 'rides' | 'hidden';
export type GunShape = 'machineGun' | 'minigun' | 'launcher' | 'cannon' | 'pods' | 'small';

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
	// Listed on the page of the vehicle.
	tune?: boolean;
	advanced?: boolean;
	native: string;
	hint?: string;
	shown?: (get: (key: string) => Value) => boolean;
	// Shown as a slider over the number.
	slider?: boolean;
	moves?: Move[];
	// Read when the vehicle spawns, so Play needs a fresh one.
	spawn?: boolean;
	// The key of the test drive result that belongs to this wish.
	measured?: keyof Measured;
}

// Metres from the middle of the vehicle on the ground.
export interface Place {
	forward: number;
	up: number;
	side: number;
}

export interface Measured {
	topSpeed: number;
	toFifty: number;
	braking: number;
	turning: number;
}

export interface Gun {
	id: string;
	name: string;
	from: string;
	shape: GunShape;
	summary: string;
	values: Values;
}

export interface MountedGun {
	id: string;
	gun: string;
	place: Place;
	// The upgrade that brings the gun.
	needs?: string;
	// This vehicle's own changes to the gun.
	values: Values;
}

export interface Seat {
	id: string;
	name: string;
	pose: string;
	place: Place;
	eye: Place;
	base: Values;
	values: Values;
	guns: MountedGun[];
	// The upgrade that brings the seat.
	needs?: string;
	// Hidden in the stock vehicle, so adding it uses no more parts.
	prepared?: boolean;
	// The body changed after the seat was placed.
	unchecked?: boolean;
}

export interface Axle {
	id: string;
	name: string;
	forward: number;
	width: number;
	steers: boolean;
	drives: boolean;
}

export interface Upgrade {
	id: string;
	name: string;
	slot: string;
	summary: string;
	allowed: boolean;
}

export type SoundUse = 'engine' | 'horn' | 'exhaust' | 'explosion';

export interface Source {
	id: string;
	name: string;
	template: string;
	summary: string;
	// How many of the 255 parts of a vehicle it uses.
	parts: number;
	move: Move;
	shape: Shape;
	values: Values;
	measured: Measured;
	seats: Seat[];
	preparedSeats?: Seat[];
	axles: Axle[];
	jobs: Job[];
	details: string[];
	upgrades: Upgrade[];
	sounds: Partial<Record<SoundUse, string>>;
}

export interface BlenderModel {
	id: string;
	name: string;
	shape: Shape;
	// What the artist picked for it in Blender.
	job?: Job;
	file?: string;
}

export interface BlenderFile {
	name: string;
	models: BlenderModel[];
	axles?: Axle[];
	seats?: Record<string, Place>;
}

export interface SpawnPlace {
	id: string;
	name: string;
	team: string;
	vehicle: string;
	stock: string;
	// Another map that uses the same place.
	shared?: string;
	onlyHere?: boolean;
}

export const partNames: Record<Part, string> = {
	vehicle: 'Vehicle',
	model: 'Model',
	handling: 'Handling',
	seats: 'Seats',
	damage: 'Damage',
	upgrades: 'Upgrades',
	sounds: 'Sounds and effects',
	spawning: 'Spawning'
};

export const moveNames: Record<Move, string> = {
	wheels: 'Drives on wheels',
	tracks: 'Drives on tracks',
	helicopter: 'Flies with a rotor',
	jet: 'Flies with wings',
	boat: 'Goes on water',
	fixed: 'Stands still'
};

export const jobNames: Record<Job, string> = {
	body: 'Body',
	wheels: 'Wheels',
	tracks: 'Tracks',
	turret: 'Turret',
	barrel: 'Barrel',
	rotor: 'Rotor',
	tailRotor: 'Tail rotor',
	moving: 'Moving part',
	inside: 'Inside view',
	wreck: 'Wreck',
	collision: 'Collision'
};

export const poses: { value: string; label: string; figure: Figure }[] = [
	{ value: 'growlerDriver', label: 'Growler driver', figure: 'drives' },
	{ value: 'rhibDriver', label: 'RHIB driver', figure: 'drives' },
	{ value: 'viperPilot', label: 'Viper pilot', figure: 'drives' },
	{ value: 'hornetPilot', label: 'Hornet pilot', figure: 'drives' },
	{ value: 'humveePassenger', label: 'HMMWV passenger', figure: 'sits' },
	{ value: 'venomLeft', label: 'Venom door seat', figure: 'sits' },
	{ value: 'viperGunner', label: 'Viper gunner', figure: 'sits' },
	{ value: 'growlerGunner', label: 'Growler gunner', figure: 'stands' },
	{ value: 'rhibGunner', label: 'RHIB gunner', figure: 'stands' },
	{ value: 'quadDriver', label: 'Quad bike driver', figure: 'rides' },
	{ value: 'hidden', label: 'Hidden inside', figure: 'hidden' }
];

// How much each kind of vehicle takes.
export const armors = [
	{ id: 'jeep', name: 'Like a jeep' },
	{ id: 'boat', name: 'Like an armored jeep or a boat' },
	{ id: 'carrier', name: 'Like an armored car' },
	{ id: 'tank', name: 'Like a tank' },
	{ id: 'helicopter', name: 'Like a helicopter' },
	{ id: 'jet', name: 'Like a jet' },
	{ id: 'fixed', name: 'Like a fixed gun' }
];

export type Armor = 'jeep' | 'boat' | 'carrier' | 'tank' | 'helicopter' | 'jet' | 'fixed';

const ground: Move[] = ['wheels', 'tracks'];
const surface: Move[] = ['wheels', 'tracks', 'boat'];
const air: Move[] = ['helicopter', 'jet'];

const slider = { slider: true, part: 'handling' as Part };
const handling = { part: 'handling' as Part, advanced: true };

export const fields: Field[] = [
	{
		...slider,
		key: 'topSpeed',
		label: 'Top speed',
		unit: 'km/h',
		min: 10,
		max: 200,
		step: 1,
		moves: surface,
		tune: true,
		measured: 'topSpeed',
		native: 'WheelConfigData.TransmissionLoss, GearboxConfigData'
	},
	{
		...slider,
		key: 'topSpeed',
		label: 'Top speed',
		unit: 'km/h',
		min: 20,
		max: 1000,
		step: 5,
		moves: air,
		tune: true,
		measured: 'topSpeed',
		native: 'RotorParameters.HorizontalForceModifier, JetEngineConfigData.ForceMagnitudeMultiplier'
	},
	{
		...slider,
		key: 'toFifty',
		label: 'Time to 50 km/h',
		unit: 's',
		min: 0.5,
		max: 20,
		step: 0.1,
		moves: surface,
		tune: true,
		measured: 'toFifty',
		native: 'CombustionEngineConfigData.TorqueCurvePoints',
		hint: 'Sets how strong the engine is.'
	},
	{
		...slider,
		key: 'brakes',
		label: 'Brakes',
		unit: '%',
		min: 10,
		max: 300,
		step: 5,
		moves: ground,
		measured: 'braking',
		native: 'WheelConfigData.BrakeFactor'
	},
	{
		...slider,
		key: 'turning',
		label: 'Turning circle',
		unit: 'm',
		min: 4,
		max: 80,
		step: 0.5,
		moves: ['wheels', 'boat'],
		tune: true,
		measured: 'turning',
		native: 'WheelConfigData.SteeringSensitivity',
		hint: 'How wide the circle is at 30 km/h with the wheel turned all the way.'
	},
	{
		...slider,
		key: 'spin',
		label: 'Turns on the spot',
		unit: '°/s',
		min: 5,
		max: 120,
		step: 1,
		moves: ['tracks'],
		tune: true,
		native: 'WheelConfigData.TrackedTurnSpeedLimit'
	},
	{
		...slider,
		key: 'grip',
		label: 'Grip',
		unit: '%',
		min: 10,
		max: 300,
		step: 5,
		moves: ground,
		native: 'WheelConfigData.LongitudinalFrictionForceMaxFactor, LateralFrictionForceMaxFactor, FrictionScale',
		hint: 'Below 50 % it slides like on ice.'
	},
	{
		...slider,
		key: 'climb',
		label: 'Climbs',
		unit: 'm/s',
		min: 1,
		max: 60,
		step: 1,
		moves: air,
		tune: true,
		native: 'PropellerEngineConfigData.RotorConfig, WingPhysicsData'
	},
	{
		...slider,
		key: 'yawRate',
		label: 'Turns',
		unit: '°/s',
		min: 5,
		max: 240,
		step: 1,
		moves: air,
		tune: true,
		native: 'PropellerEngineConfigData.RotorConfig, WingPhysicsData'
	},
	{
		...slider,
		key: 'answer',
		label: 'Reacts within',
		unit: 's',
		min: 0.1,
		max: 4,
		step: 0.1,
		moves: ['helicopter', 'jet'],
		native: 'CombustionEngineConfigData.InternalAccelerationFactor',
		hint: 'How long it takes until it follows the controls.'
	},
	{
		...slider,
		key: 'floats',
		label: 'Sits in the water',
		unit: 'cm',
		min: 5,
		max: 150,
		step: 5,
		moves: ['boat'],
		native: 'BoatFloatPhysicsData.Density',
		hint: 'How deep the body is in the water when it stands still.'
	},
	{
		...slider,
		key: 'springs',
		label: 'Springs',
		unit: 'cm',
		min: 5,
		max: 100,
		step: 1,
		moves: ground,
		native: 'WheelConfigData.Spring.Length',
		hint: 'How far a wheel can move up and down. More makes jumps softer.'
	},
	{
		...handling,
		key: 'weight',
		label: 'Weight',
		unit: 'kg',
		min: 50,
		max: 60000,
		step: 50,
		spawn: true,
		native: 'VehicleConfigData.BodyMass',
		hint: 'The weight that the game uses. It is lower than that of the real vehicle.'
	},
	{
		...handling,
		key: 'gravity',
		label: 'Falls',
		unit: '× normal',
		min: 0,
		max: 5,
		step: 0.05,
		native: 'VehicleConfigData.GravityModifier'
	},
	{
		...handling,
		key: 'centre',
		label: 'Centre of weight',
		unit: 'm up',
		min: -3,
		max: 3,
		step: 0.05,
		native: 'VehicleConfigData.CenterOfMass',
		hint: 'Lower rolls over less.'
	},
	{
		...handling,
		key: 'stiffness',
		label: 'Stiff springs',
		min: 0.05,
		max: 3,
		step: 0.05,
		moves: ground,
		native: 'WheelConfigData.Spring.Stiffness'
	},
	{
		...handling,
		key: 'reverse',
		label: 'Top speed backwards',
		unit: 'km/h',
		min: 5,
		max: 200,
		step: 5,
		moves: surface,
		native: 'GearboxConfigData.ReverseGearSpeeds'
	},
	{
		part: 'damage',
		key: 'health',
		label: 'Health',
		min: 10,
		max: 10000,
		step: 10,
		tune: true,
		spawn: true,
		native: 'VehicleEntityData.FrontHealthZone.MaxHealth'
	},
	{
		part: 'damage',
		key: 'burnsAt',
		label: 'Burns below',
		unit: 'health',
		min: 0,
		max: 10000,
		step: 10,
		spawn: true,
		native: 'VehicleEntityData.DisabledDamageThreshold',
		hint: 'From here it loses health by itself until somebody repairs it.'
	},
	{
		part: 'damage',
		key: 'burnRate',
		label: 'Fire costs',
		unit: 'health/s',
		min: 0,
		max: 500,
		step: 0.5,
		native: 'VehicleEntityData.DecayRate'
	},
	{
		part: 'damage',
		key: 'armor',
		label: 'Armor',
		options: armors.map((item) => ({ value: item.id, label: item.name })),
		spawn: true,
		native: 'VehicleEntityData.MaterialPair',
		hint: 'How much damage each weapon does to it.'
	},
	{
		part: 'damage',
		key: 'side',
		label: 'From the side',
		unit: '×',
		min: 0.1,
		max: 10,
		step: 0.05,
		native: 'VehicleEntityData.LeftHealthZone.DamageAngleMultiplier'
	},
	{
		part: 'damage',
		key: 'back',
		label: 'From the back',
		unit: '×',
		min: 0.1,
		max: 10,
		step: 0.05,
		native: 'VehicleEntityData.RearHealthZone.DamageAngleMultiplier'
	},
	{
		part: 'damage',
		key: 'repairAfter',
		label: 'Repairs itself after',
		unit: 's',
		min: 0,
		max: 120,
		step: 1,
		native: 'VehicleEntityData.RegenerationDelay',
		hint: 'Seconds without a hit.'
	},
	{
		part: 'damage',
		key: 'repairRate',
		label: 'Repairs itself by',
		unit: 'health/s',
		min: 0,
		max: 500,
		step: 1,
		native: 'VehicleEntityData.RegenerationRate'
	},
	{
		part: 'damage',
		key: 'whenBurning',
		label: 'While it burns',
		options: [
			{ value: 'jeep', label: 'It stops, like a jeep' },
			{ value: 'tank', label: 'It is slow, like a tank' },
			{ value: 'helicopter', label: 'It falls, like a helicopter' },
			{ value: 'jet', label: 'It is hard to hold, like a jet' },
			{ value: 'boat', label: 'It is slow, like a boat' },
			{ value: 'nothing', label: 'Nothing changes' }
		],
		advanced: true,
		spawn: true,
		native: 'Connections of the vehicle blueprint'
	},
	{
		part: 'damage',
		key: 'upsideDown',
		label: 'Upside down costs',
		unit: 'health/s',
		min: 0,
		max: 500,
		step: 5,
		advanced: true,
		native: 'VehicleEntityData.UpsideDownDamage'
	},
	{
		part: 'damage',
		key: 'water',
		label: 'Under water costs',
		unit: 'health/s',
		min: 0,
		max: 500,
		step: 5,
		advanced: true,
		native: 'VehicleEntityData.WaterDamage'
	},
	{
		part: 'spawning',
		key: 'comesBack',
		label: 'Comes back after',
		unit: 's',
		min: 0,
		max: 600,
		step: 5,
		native: 'VehicleSpawnReferenceObjectData.SpawnDelay',
		hint: 'After it was destroyed.'
	},
	{
		part: 'spawning',
		key: 'abandoned',
		label: 'Disappears after',
		unit: 's empty',
		min: 0,
		max: 600,
		step: 5,
		native: 'VehicleSpawnReferenceObjectData.TimeUntilAbandoned',
		hint: 'When nobody sits in it away from its place.'
	}
];

export const seatFields: Field[] = [
	{
		part: 'seats',
		key: 'left',
		label: 'Looks left',
		unit: '°',
		min: 0,
		max: 180,
		step: 5,
		native: 'StaticCameraData.LeftYawAngle, ChildRotationBodyData.AngularConstraintMin',
		hint: '180 turns all the way round. A gun follows the view.'
	},
	{
		part: 'seats',
		key: 'right',
		label: 'Looks right',
		unit: '°',
		min: 0,
		max: 180,
		step: 5,
		native: 'StaticCameraData.RightYawAngle, ChildRotationBodyData.AngularConstraintMax'
	},
	{
		part: 'seats',
		key: 'up',
		label: 'Looks up',
		unit: '°',
		min: 0,
		max: 90,
		step: 5,
		native: 'StaticCameraData.UpPitchAngle'
	},
	{
		part: 'seats',
		key: 'down',
		label: 'Looks down',
		unit: '°',
		min: 0,
		max: 90,
		step: 5,
		native: 'StaticCameraData.DownPitchAngle'
	},
	{
		part: 'seats',
		key: 'view',
		label: 'Width of the view',
		unit: '°',
		min: 20,
		max: 110,
		step: 1,
		native: 'RegularView.FieldOfView'
	},
	{
		part: 'seats',
		key: 'behind',
		label: 'Can look from behind',
		toggle: true,
		native: 'ChaseCameraData'
	},
	{
		part: 'seats',
		key: 'distance',
		label: 'Camera behind by',
		unit: 'm',
		min: 1,
		max: 40,
		step: 0.5,
		native: 'ChaseCameraData.WantedDistance',
		shown: (get) => !!get('behind')
	},
	{
		part: 'seats',
		key: 'sight',
		label: 'Sight',
		options: [
			{ value: 'simple', label: 'Simple crosshair' },
			{ value: 'tank', label: 'Tank' },
			{ value: 'remote', label: 'Remote gun' },
			{ value: 'helicopter', label: 'Helicopter' },
			{ value: 'jet', label: 'Jet' },
			{ value: 'missile', label: 'Missile' }
		],
		spawn: true,
		native: 'vehicles/common/Default*HUD',
		hint: 'What this seat shows on the screen.'
	},
	{
		part: 'seats',
		key: 'protected',
		label: 'Safe from bullets',
		toggle: true,
		native: 'PlayerEntryComponentData.IsShielded'
	},
	{
		part: 'seats',
		key: 'ownWeapon',
		label: 'Uses own weapon',
		toggle: true,
		native: 'PlayerEntryComponentData.ShowSoldierWeaponInEntry',
		hint: 'The soldier can shoot the carried weapons from this seat.'
	},
	{
		part: 'seats',
		key: 'reach',
		label: 'Gets in from',
		unit: 'm away',
		min: 0.5,
		max: 15,
		step: 0.5,
		advanced: true,
		native: 'PlayerEntryComponentData.EntryRadius'
	}
];

export const gunFields: Field[] = [
	{
		part: 'seats',
		key: 'damage',
		label: 'Damage',
		min: 0,
		max: 2000,
		step: 1,
		native: 'BulletEntityData.StartDamage, MissileEntityData.Damage'
	},
	{
		part: 'seats',
		key: 'blast',
		label: 'Blast damage',
		min: 0,
		max: 2000,
		step: 1,
		native: 'VeniceExplosionEntityData.BlastDamage',
		shown: (get) => get('blast') !== undefined
	},
	{
		part: 'seats',
		key: 'rate',
		label: 'Rate of fire',
		unit: '/min',
		min: 5,
		max: 4000,
		step: 10,
		native: 'FiringFunctionData.FireLogic.RateOfFire'
	},
	{
		part: 'seats',
		key: 'shots',
		label: 'Shots until too hot',
		min: 1,
		max: 500,
		step: 1,
		native: 'FiringFunctionData.OverHeat.HeatPerBullet',
		shown: (get) => get('shots') !== undefined
	},
	{
		part: 'seats',
		key: 'loaded',
		label: 'Rounds loaded',
		min: 1,
		max: 500,
		step: 1,
		spawn: true,
		native: 'FiringFunctionData.Ammo.MagazineCapacity',
		shown: (get) => get('loaded') !== undefined
	},
	{
		part: 'seats',
		key: 'reload',
		label: 'Reload time',
		unit: 's',
		min: 0,
		max: 60,
		step: 0.1,
		native: 'FiringFunctionData.FireLogic.ReloadTime',
		shown: (get) => get('loaded') !== undefined
	},
	{
		part: 'seats',
		key: 'speed',
		label: 'Shot speed',
		unit: 'm/s',
		min: 5,
		max: 2000,
		step: 5,
		advanced: true,
		native: 'FiringFunctionData.Shot.InitialSpeed'
	},
	{
		part: 'seats',
		key: 'turn',
		label: 'Turn speed',
		unit: '%',
		min: 10,
		max: 500,
		step: 5,
		native: 'ChildRotationBodyData.ForceModifier, AngularMomentumMultiplier',
		hint: 'How fast the gun follows the view. 100 % is as in the game.'
	}
];

const at = (side: number, up: number, forward: number): Place => ({ side, up, forward });

const machineGun = { shape: 'machineGun' as GunShape, summary: 'Fires while held until it is too hot.' };

export const guns: Gun[] = [
	{
		...machineGun,
		id: 'm2',
		name: 'M2 Browning',
		from: 'Growler ITV',
		values: { damage: 25, rate: 550, shots: 14, speed: 600, turn: 100 }
	},
	{
		...machineGun,
		id: 'kord',
		name: 'Kord',
		from: 'VDV Buggy',
		values: { damage: 25, rate: 550, shots: 14, speed: 600, turn: 100 }
	},
	{
		id: 'minigun',
		name: 'M134 Minigun',
		from: 'UH-1Y Venom',
		shape: 'minigun',
		summary: 'Fires very fast with little damage.',
		values: { damage: 10, rate: 2000, shots: 77, speed: 900, turn: 100 }
	},
	{
		id: 'mk19',
		name: 'MK19 grenade launcher',
		from: 'Fixed gun',
		shape: 'launcher',
		summary: 'Fires nine grenades in an arc.',
		values: { damage: 30, blast: 34, rate: 200, loaded: 9, reload: 3, speed: 80, turn: 100 }
	},
	{
		id: 'tow',
		name: 'TOW missile',
		from: 'Fixed gun',
		shape: 'launcher',
		summary: 'Flies where the gunner looks.',
		values: { damage: 500, blast: 100, rate: 150, loaded: 1, reload: 7.5, speed: 20, turn: 100 }
	},
	{
		id: 'kornet',
		name: 'Kornet missile',
		from: '9M133 Kornet launcher',
		shape: 'launcher',
		summary: 'Flies where the gunner looks.',
		values: { damage: 500, blast: 100, rate: 150, loaded: 1, reload: 7.5, speed: 20, turn: 100 }
	},
	{
		id: 'autocannon',
		name: '25 mm cannon',
		from: 'LAV-25',
		shape: 'cannon',
		summary: 'Six shots that explode.',
		values: { damage: 30, blast: 34, rate: 200, loaded: 6, reload: 3.6, speed: 200, turn: 100 }
	},
	{
		id: 'cannon',
		name: '120 mm cannon',
		from: 'M1 Abrams',
		shape: 'cannon',
		summary: 'One shell, then it reloads.',
		values: { damage: 300, blast: 100, rate: 120, loaded: 1, reload: 3, speed: 200, turn: 100 }
	},
	{
		...machineGun,
		id: 'coax',
		name: 'Coaxial machine gun',
		from: 'M1 Abrams',
		shape: 'small',
		values: { damage: 20, rate: 750, shots: 17, speed: 610 }
	},
	{
		id: 'rockets',
		name: 'Rocket pods',
		from: 'AH-1Z Viper',
		shape: 'pods',
		summary: '14 unguided rockets.',
		values: { damage: 30, blast: 20, rate: 300, loaded: 14, reload: 4, speed: 300 }
	},
	{
		id: 'chinGun',
		name: '20 mm turret cannon',
		from: 'AH-1Z Viper',
		shape: 'minigun',
		summary: '30 shots that explode.',
		values: { damage: 10, blast: 25, rate: 650, loaded: 30, reload: 2, speed: 600, turn: 100 }
	},
	{
		id: 'jetCannon',
		name: 'Jet cannon',
		from: 'F/A-18E Super Hornet',
		shape: 'small',
		summary: 'Fires straight ahead.',
		values: { damage: 15, rate: 2000, shots: 56, speed: 900 }
	},
	{
		id: 'horn',
		name: 'Horn',
		from: 'Growler ITV',
		shape: 'small',
		summary: 'Only makes a sound.',
		values: { damage: 0, rate: 550 }
	}
];

const mount = (gun: string, place: Place): MountedGun => ({ id: gun, gun, place, values: {} });

const looks = (left: number, right: number, up: number, down: number) => ({ left, right, up, down });

const seat = (
	id: string,
	name: string,
	pose: string,
	place: Place,
	eye: Place,
	base: Values,
	guns: MountedGun[] = []
) => ({
	id,
	name,
	pose,
	place,
	eye,
	guns,
	values: {},
	base: {
		view: 55,
		sight: 'simple',
		behind: false,
		distance: 9,
		protected: false,
		ownWeapon: false,
		reach: 3,
		...base
	}
});

const upgrade = (slot: string, name: string, summary: string): Upgrade => ({
	id: name,
	name,
	slot,
	summary,
	allowed: true
});

export const sources: Source[] = [
	{
		id: 'growler',
		name: 'Growler ITV',
		template: 'Jeep',
		summary: 'Fast and light, with a machine gun on top.',
		parts: 100,
		move: 'wheels',
		shape: 'jeep',
		values: {
			topSpeed: 90,
			toFifty: 2.3,
			brakes: 100,
			turning: 6.9,
			grip: 100,
			springs: 35,
			weight: 800,
			gravity: 1.65,
			centre: 0.3,
			stiffness: 0.62,
			reverse: 30,
			health: 500,
			burnsAt: 300,
			armor: 'jeep',
			burnRate: 15,
			repairAfter: 12,
			repairRate: 32,
			whenBurning: 'jeep',
			upsideDown: 50,
			water: 30,
			comesBack: 20,
			abandoned: 10
		},
		measured: { topSpeed: 90, toFifty: 2.3, braking: 7, turning: 6.9 },
		seats: [
			seat(
				'driver',
				'Driver',
				'growlerDriver',
				at(0.45, 0.87, 0.2),
				at(0.48, 1.61, 0.39),
				{ ...looks(140, 140, 25, 25), behind: true },
				[mount('horn', at(0.3, 1.04, 1.73))]
			),
			seat('gunner', 'Gunner', 'growlerGunner', at(0, 1.92, -0.98), at(0, 2.7, -0.94), looks(180, 180, 20, 20), [
				mount('m2', at(0, 2.49, 0.2))
			]),
			seat('passenger', 'Passenger', 'humveePassenger', at(-0.45, 0.87, 0.2), at(-0.48, 1.61, 0.3), {
				...looks(45, 135, 45, 30),
				ownWeapon: true,
				reach: 1
			})
		],
		preparedSeats: [
			{
				...seat(
					'rearLeft',
					'Left rear seat',
					'humveePassenger',
					at(0.45, 1, -0.7),
					at(0.45, 1.75, -0.6),
					looks(90, 90, 45, 30)
				),
				prepared: true
			},
			{
				...seat(
					'rearRight',
					'Right rear seat',
					'humveePassenger',
					at(-0.45, 1, -0.7),
					at(-0.45, 1.75, -0.6),
					looks(90, 90, 45, 30)
				),
				prepared: true
			}
		],
		axles: [
			{ id: 'front', name: 'Front', forward: 1.36, width: 1.5, steers: true, drives: true },
			{ id: 'rear', name: 'Rear', forward: -1.25, width: 1.38, steers: false, drives: true }
		],
		jobs: ['body', 'wheels', 'turret', 'barrel', 'wreck', 'collision'],
		details: ['Spare wheel', 'Bags', 'Antenna'],
		upgrades: [],
		sounds: { engine: 'Growler ITV', horn: 'Growler ITV', exhaust: 'Growler ITV', explosion: 'Growler ITV' }
	},
	{
		id: 'abrams',
		name: 'M1 Abrams',
		template: 'Tank',
		summary: 'Slow, heavy armor in front, a cannon and two machine guns.',
		parts: 153,
		move: 'tracks',
		shape: 'tank',
		values: {
			topSpeed: 60,
			toFifty: 6,
			brakes: 100,
			spin: 35,
			grip: 100,
			springs: 40,
			weight: 5000,
			gravity: 1.6,
			centre: 0.4,
			stiffness: 0.5,
			reverse: 30,
			health: 1000,
			burnsAt: 500,
			armor: 'tank',
			side: 1.8,
			back: 2.75,
			burnRate: 18,
			repairAfter: 12,
			repairRate: 30,
			whenBurning: 'tank',
			upsideDown: 50,
			water: 30,
			comesBack: 60,
			abandoned: 10
		},
		measured: { topSpeed: 60, toFifty: 6, braking: 18, turning: 8 },
		seats: [
			seat(
				'driver',
				'Driver and cannon',
				'hidden',
				at(0, 1, 0),
				at(0.8, 2.6, 0.6),
				{ ...looks(180, 180, 20, 10), sight: 'tank', behind: true, distance: 7, protected: true, reach: 5 },
				[
					mount('cannon', at(0, 1.95, 3)),
					{ ...mount('coax', at(-0.3, 2.02, 2.4)), id: 'coax', needs: 'Coaxial light machine gun' }
				]
			),
			seat(
				'gunner',
				'Machine gun',
				'hidden',
				at(-0.57, 2.3, 0.9),
				at(-0.1, 3.4, 1.3),
				{ ...looks(180, 180, 45, 15), sight: 'remote', protected: true, reach: 5 },
				[mount('m2', at(-0.3, 3.35, 1.4))]
			),
			{
				...seat('commander', 'Commander', 'hidden', at(0.68, 2.4, 0.4), at(0.7, 3.2, 0.5), {
					...looks(180, 180, 20, 20),
					protected: true,
					reach: 5
				}),
				needs: 'Commander seat'
			}
		],
		axles: [],
		jobs: ['body', 'tracks', 'turret', 'barrel', 'wreck', 'collision'],
		details: ['Antennas', 'Side skirts', 'Flag'],
		upgrades: [
			upgrade('Weapon', 'Guided shell', 'A shell that flies to a marked target'),
			upgrade('Weapon', 'Canister shell', 'Many small balls against soldiers'),
			upgrade('Weapon', 'Coaxial heavy machine gun', 'Damage 50, 250 shots a minute'),
			upgrade('Weapon', 'Coaxial light machine gun', 'Against soldiers'),
			upgrade('Gadget', 'IR smoke', 'Smoke against missiles'),
			upgrade('Gadget', 'Zoom optics', 'Zoom for the driver'),
			upgrade('Gadget', 'Thermal optics', 'Shows heat'),
			upgrade('Gadget', 'Commander seat', 'A third seat that marks targets'),
			upgrade('Passive', 'Reactive armor', 'Takes the first hits from the side and the back'),
			upgrade('Passive', 'Belt feeder', 'Reloads faster'),
			upgrade('Passive', 'Proximity scan', 'Shows enemies near the tank on the map'),
			upgrade('Passive', 'Maintenance', 'Repairs itself faster'),
			upgrade('Passive', 'Stealth coating', 'Harder to lock on to')
		],
		sounds: { engine: 'M1 Abrams', exhaust: 'M1 Abrams', explosion: 'M1 Abrams' }
	},
	{
		id: 'viper',
		name: 'AH-1Z Viper',
		template: 'Helicopter',
		summary: 'The pilot fires rockets, the gunner a cannon.',
		parts: 122,
		move: 'helicopter',
		shape: 'helicopter',
		values: {
			topSpeed: 230,
			climb: 12,
			yawRate: 70,
			answer: 1.2,
			weight: 5000,
			gravity: 1,
			centre: -2,
			health: 500,
			burnsAt: 170,
			armor: 'helicopter',
			burnRate: 8,
			repairAfter: 12,
			repairRate: 10,
			whenBurning: 'helicopter',
			upsideDown: 50,
			water: 30,
			comesBack: 60,
			abandoned: 10
		},
		measured: { topSpeed: 230, toFifty: 4, braking: 60, turning: 40 },
		seats: [
			seat(
				'pilot',
				'Pilot',
				'viperPilot',
				at(0, 1.3, 1.75),
				at(0, 2.06, 1.81),
				{ ...looks(120, 120, 85, 45), sight: 'helicopter', behind: true, distance: 12, reach: 5 },
				[mount('rockets', at(1.41, 0.61, 0.86))]
			),
			seat(
				'gunner',
				'Gunner',
				'viperGunner',
				at(0, 1.1, 2.97),
				at(0, 1.87, 3.03),
				{ ...looks(120, 120, 15, 60), sight: 'helicopter', reach: 5 },
				[mount('chinGun', at(0, 0.45, 4.4))]
			)
		],
		axles: [],
		jobs: ['body', 'rotor', 'tailRotor', 'inside', 'wreck', 'collision'],
		details: ['Wing missiles', 'Flag'],
		upgrades: [
			upgrade('Pilot, weapon', 'Heat seekers', 'Two missiles against aircraft'),
			upgrade('Pilot, gadget', 'IR flares', 'Turn missiles away'),
			upgrade('Pilot, gadget', 'ECM jammer', 'Stops missiles from locking on'),
			upgrade('Pilot, gadget', 'Extinguisher', 'Stops a fire'),
			upgrade('Pilot, passive', 'Stealth', 'Harder to lock on to'),
			upgrade('Pilot, passive', 'Autoloader', 'Reloads faster'),
			upgrade('Pilot, passive', 'Maintenance', 'Repairs itself faster'),
			upgrade('Pilot, passive', 'Air radar', 'Shows aircraft on the map'),
			upgrade('Pilot, passive', 'Guided rockets', 'Rockets fly to a marked target'),
			upgrade('Gunner, weapon', 'Guided missile', 'Needs a marked target'),
			upgrade('Gunner, weapon', 'TV missile', 'The gunner steers it'),
			upgrade('Gunner, gadget', 'Zoom optics', 'Zoom for the gunner'),
			upgrade('Gunner, gadget', 'Thermal optics', 'Shows heat')
		],
		sounds: { engine: 'AH-1Z Viper', explosion: 'AH-1Z Viper' }
	},
	{
		id: 'rhib',
		name: 'RHIB',
		template: 'Boat',
		summary: 'A fast boat with a machine gun and room for two more.',
		parts: 47,
		move: 'boat',
		shape: 'boat',
		values: {
			topSpeed: 70,
			toFifty: 4.5,
			turning: 24,
			floats: 35,
			weight: 1000,
			gravity: 1.25,
			centre: 0,
			reverse: 20,
			health: 350,
			burnsAt: 100,
			armor: 'boat',
			burnRate: 10,
			repairAfter: 7,
			repairRate: 20,
			whenBurning: 'boat',
			upsideDown: 50,
			water: 30,
			comesBack: 5,
			abandoned: 10
		},
		measured: { topSpeed: 70, toFifty: 4.5, braking: 40, turning: 24 },
		seats: [
			seat('driver', 'Driver', 'rhibDriver', at(0, 1.66, -2.2), at(0, 2.44, -2.11), {
				...looks(120, 120, 60, 30),
				behind: true,
				reach: 4
			}),
			seat(
				'gunner',
				'Gunner',
				'rhibGunner',
				at(0, 1.8, 1.45),
				at(0, 2.55, 1.6),
				{ ...looks(120, 120, 20, 20), reach: 4 },
				[mount('m2', at(0, 2.33, 2.9))]
			),
			seat('left', 'Left passenger', 'humveePassenger', at(0.75, 1.15, -0.6), at(0.75, 1.9, -0.6), {
				...looks(120, 120, 60, 30),
				ownWeapon: true,
				reach: 4
			}),
			seat('right', 'Right passenger', 'humveePassenger', at(-0.75, 1.15, -0.6), at(-0.75, 1.9, -0.6), {
				...looks(120, 120, 60, 30),
				ownWeapon: true,
				reach: 4
			})
		],
		axles: [],
		jobs: ['body', 'turret', 'wreck', 'collision'],
		details: ['Radar mast', 'Boxes'],
		upgrades: [],
		sounds: { engine: 'RHIB', explosion: 'RHIB' }
	},
	{
		id: 'hornet',
		name: 'F/A-18E Super Hornet',
		template: 'Jet',
		summary: 'One seat, a cannon and room for missiles.',
		parts: 146,
		move: 'jet',
		shape: 'jet',
		values: {
			topSpeed: 450,
			climb: 40,
			yawRate: 45,
			answer: 0.6,
			weight: 10000,
			gravity: 1,
			centre: 0,
			health: 500,
			burnsAt: 170,
			armor: 'jet',
			burnRate: 6.5,
			repairAfter: 10,
			repairRate: 18,
			whenBurning: 'jet',
			upsideDown: 0,
			water: 30,
			comesBack: 40,
			abandoned: 10
		},
		measured: { topSpeed: 450, toFifty: 3, braking: 300, turning: 320 },
		seats: [
			seat(
				'pilot',
				'Pilot',
				'hornetPilot',
				at(0, 2.2, 5.68),
				at(0, 2.9, 6.3),
				{ ...looks(120, 120, 85, 40), sight: 'jet', view: 60, behind: true, distance: 16, reach: 5 },
				[mount('jetCannon', at(0, 2.3, 8.5))]
			)
		],
		axles: [],
		jobs: ['body', 'inside', 'wreck', 'collision'],
		details: ['Fuel tanks', 'Wing missiles'],
		upgrades: [
			upgrade('Weapon', 'Heat seekers', 'Two missiles against aircraft'),
			upgrade('Weapon', 'Rocket pods', '14 unguided rockets'),
			upgrade('Weapon', 'Guided missile', 'Against ground vehicles'),
			upgrade('Gadget', 'IR flares', 'Turn missiles away'),
			upgrade('Gadget', 'ECM jammer', 'Stops missiles from locking on'),
			upgrade('Gadget', 'Extinguisher', 'Stops a fire'),
			upgrade('Passive', 'Stealth', 'Harder to lock on to'),
			upgrade('Passive', 'Beam scanning', 'Shows aircraft on the map')
		],
		sounds: { engine: 'F/A-18E Super Hornet', explosion: 'F/A-18E Super Hornet' }
	},
	{
		id: 'kornet',
		name: '9M133 Kornet launcher',
		template: 'Fixed gun',
		summary: 'Stands still and fires a missile that flies where the gunner looks.',
		parts: 15,
		move: 'fixed',
		shape: 'launcher',
		values: {
			health: 150,
			burnsAt: 0,
			armor: 'fixed',
			burnRate: 0,
			repairAfter: 5,
			repairRate: 0,
			whenBurning: 'nothing',
			upsideDown: 50,
			water: 30,
			comesBack: 30,
			abandoned: 10
		},
		measured: { topSpeed: 0, toFifty: 0, braking: 0, turning: 0 },
		seats: [
			seat(
				'gunner',
				'Gunner',
				'growlerGunner',
				at(0, 0.78, -0.75),
				at(-0.34, 1.45, -0.2),
				{ ...looks(180, 180, 20, 20), sight: 'missile', reach: 2 },
				[mount('kornet', at(0, 1.15, 0.2))]
			)
		],
		axles: [],
		jobs: ['body', 'barrel', 'collision'],
		details: [],
		upgrades: [],
		sounds: { explosion: '9M133 Kornet launcher' }
	}
];

// Vehicles that the search finds, but that this prototype has no data for.
export const otherVehicles = [
	'VDV Buggy',
	'HMMWV M1114',
	'GAZ-3937 Vodnik',
	'LAV-25',
	'BMP-2M',
	'BTR-90',
	'T-90A',
	'AAV-7A1 AMTRAC',
	'9K22 Tunguska-M',
	'LAV-AD',
	'UH-1Y Venom',
	'KA-60 Kasatka',
	'AH-6J Little Bird',
	'Mi-28 Havoc',
	'Z-11W',
	'A-10 Thunderbolt',
	'SU-25TM Frogfoot',
	'SU-35BM Flanker-E',
	'F-35',
	'Quad bike',
	'Dirt bike',
	'Skid loader',
	'DPV'
];

export interface Round {
	id: string;
	name: string;
	// The damage of the hit itself, then that of the explosion. Only the hit depends on the side.
	damage: Record<Armor, [number, number]>;
}

export const rounds: Round[] = [
	{
		id: 'rpg',
		name: 'RPG-7V2, SMAW',
		damage: {
			jeep: [225, 112],
			boat: [225, 112],
			carrier: [260, 0],
			tank: [202, 0],
			helicopter: [506, 112],
			jet: [506, 112],
			fixed: [337.5, 0]
		}
	},
	{
		id: 'javelin',
		name: 'FGM-148 Javelin',
		damage: {
			jeep: [0, 700],
			boat: [0, 700],
			carrier: [0, 700],
			tank: [0, 700],
			helicopter: [0, 507],
			jet: [0, 700],
			fixed: [0, 350]
		}
	},
	{
		id: 'mine',
		name: 'Anti-tank mine, C4',
		damage: {
			jeep: [0, 500],
			boat: [0, 500],
			carrier: [0, 600],
			tank: [0, 600],
			helicopter: [0, 500],
			jet: [0, 500],
			fixed: [0, 500]
		}
	},
	{
		id: 'shell',
		name: 'Tank shell',
		damage: {
			jeep: [300, 100],
			boat: [300, 100],
			carrier: [330, 0],
			tank: [270, 0],
			helicopter: [600, 100],
			jet: [600, 100],
			fixed: [450, 0]
		}
	},
	{
		id: 'autocannon',
		name: '25 mm cannon',
		damage: {
			jeep: [30, 34],
			boat: [30, 34],
			carrier: [30, 0],
			tank: [30, 0],
			helicopter: [30, 59.5],
			jet: [37.5, 59.5],
			fixed: [45, 0]
		}
	},
	{
		id: 'fifty',
		name: 'M2 Browning',
		damage: {
			jeep: [15, 0],
			boat: [10, 0],
			carrier: [0, 0],
			tank: [0, 0],
			helicopter: [10, 0],
			jet: [15, 0],
			fixed: [0, 0]
		}
	}
];

const wheelRow = (id: string, name: string, forward: number, steers: boolean): Axle => ({
	id,
	name,
	forward,
	width: 2.2,
	steers,
	drives: true
});

// Vehicles that only lend their handling here.
export const otherHandling: Pick<Source, 'id' | 'name' | 'template' | 'move' | 'values'>[] = [
	{
		id: 'quad',
		name: 'Quad bike',
		template: 'Quad bike',
		move: 'wheels',
		values: { topSpeed: 80, toFifty: 2, turning: 4.5, weight: 800, gravity: 1.3 }
	},
	{
		id: 'humvee',
		name: 'M1114 HMMWV',
		template: 'Jeep',
		move: 'wheels',
		values: { topSpeed: 85, toFifty: 3.5, turning: 16.3, weight: 1500, gravity: 1.85 }
	},
	{
		id: 'lav',
		name: 'LAV-25',
		template: 'Armored car',
		move: 'wheels',
		values: { topSpeed: 65, toFifty: 5, turning: 25, weight: 5000, gravity: 1.6 }
	}
];

// Samples, except the number of wheels.
export const wheelSets = [
	{
		id: 'game/growler',
		name: 'Growler ITV wheel',
		shape: 'wheel' as Shape,
		from: 'Growler ITV',
		summary: 'All four drive, the front ones steer',
		axles: [wheelRow('front', 'Front', 1.36, true), wheelRow('rear', 'Rear', -1.25, false)]
	},
	{
		id: 'game/lav',
		name: 'LAV-25 wheel',
		shape: 'bigWheel' as Shape,
		from: 'LAV-25',
		summary: 'All eight drive, the front four steer',
		axles: [
			wheelRow('front', 'Front', 2.1, true),
			wheelRow('second', 'Second', 0.8, true),
			wheelRow('third', 'Third', -0.5, false),
			wheelRow('rear', 'Rear', -1.8, false)
		]
	}
];

// What the buttons under Pretend to send from Blender deliver. The second version is what a resend brings.
export const blenderSamples: { label: string; versions: BlenderFile[] }[] = [
	{
		label: 'truck.blend',
		versions: [
			{
				name: 'truck.blend',
				models: [
					{ id: 'truck/body', name: 'Truck', shape: 'truck', job: 'body' },
					{ id: 'truck/wheel', name: 'Truck wheel', shape: 'bigWheel', job: 'wheels' },
					{ id: 'truck/ramp', name: 'Ramp', shape: 'ramp' }
				],
				axles: [
					wheelRow('front', 'Front', 2.3, true),
					wheelRow('middle', 'Middle', -1.1, false),
					wheelRow('rear', 'Rear', -2.4, false)
				],
				seats: { driver: at(0.55, 1.5, 2.1), gunner: at(0, 1.95, -0.6) }
			},
			{
				name: 'truck.blend',
				models: [
					{ id: 'truck/body', name: 'Truck', shape: 'truck', job: 'body' },
					{ id: 'truck/wheel', name: 'Truck wheel', shape: 'bigWheel', job: 'wheels' },
					{ id: 'truck/ramp', name: 'Ramp', shape: 'ramp' },
					{ id: 'truck/wreck', name: 'Burnt truck', shape: 'truck', job: 'wreck' }
				]
			}
		]
	},
	{
		label: 'carpet.blend',
		versions: [
			{
				name: 'carpet.blend',
				models: [{ id: 'carpet/body', name: 'Carpet', shape: 'carpet', job: 'body' }],
				seats: { pilot: at(0, 1.05, 0.7), gunner: at(0, 1.05, -0.7) }
			}
		]
	},
	{
		label: 'hull.blend',
		versions: [{ name: 'hull.blend', models: [{ id: 'hull/hull', name: 'Wooden hull', shape: 'hull' }] }]
	}
];

// The game's limit, and samples of what one more of each costs.
export const partLimit = 255;
export const partCosts = { seat: 5, gun: 12, wheels: 4 };

export const levelName = 'Kharg Island';

export const levelPlaces: SpawnPlace[] = [
	{ id: 'beach-north', name: 'Beach, north', team: 'US', vehicle: 'growler', stock: 'growler' },
	{
		id: 'beach-south',
		name: 'Beach, south',
		team: 'US',
		vehicle: 'growler',
		stock: 'growler',
		shared: 'Caspian Border'
	},
	{ id: 'beach-road', name: 'Beach, road', team: 'US', vehicle: 'abrams', stock: 'abrams' },
	{ id: 'ship-pad', name: 'Ship, landing pad', team: 'US', vehicle: 'viper', stock: 'viper' },
	{ id: 'ship-runway', name: 'Ship, runway', team: 'US', vehicle: 'hornet', stock: 'hornet' },
	{ id: 'ship-boats', name: 'Ship, boats', team: 'US', vehicle: 'rhib', stock: 'rhib' },
	{ id: 'airport-gun', name: 'Airport, roof', team: 'Any', vehicle: 'kornet', stock: 'kornet' }
];
