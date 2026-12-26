import Vue from 'vue';
import { loadCatalog, request, runOp, withSources } from './Gameplay';
import type { GameplayRow, RecordRef } from './Gameplay';
import { currentValue, referenceAt, referenceTo, targetOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import type { GunField } from './GunFields';
import { getFilename } from './Utils';
import { asList } from './VEXT';

interface NamedRecord extends RecordRef {
	name: string;
}

interface BodyHit {
	// Times the damage of the round. Up to the threshold a hit does nothing.
	factor: number;
	threshold: number;
}

// The loaded level's rounds and what a round can show and set off. Every document shares it.
export const ammunition = Vue.observable({
	// null while they are read. Frozen, so Vue does not observe the rows.
	rounds: null as readonly GameplayRow[] | null,
	models: null as readonly NamedRecord[] | null,
	explosions: null as readonly NamedRecord[] | null,
	// What a hit on the body of a soldier does, by the projectile data of the rounds.
	bodyHits: {} as Readonly<Record<string, BodyHit>>,
	// The length of a server tick. 0 until it is known.
	tick: 0
});

let reading: Promise<void> | null = null;

async function readRounds() {
	const { rows } = await loadCatalog('ammo');
	ammunition.rounds = Object.freeze(rows.filter((row) => rowType(row) !== 'other'));
}

async function readChoices() {
	const reply = await request('ammunitionChoices');
	ammunition.models = Object.freeze(asList<NamedRecord>(reply.models));
	ammunition.explosions = Object.freeze(asList<NamedRecord>(reply.explosions));
	ammunition.bodyHits = Object.freeze(reply.bodyHits);
	ammunition.tick = 1 / reply.tickRate;
}

export function readAmmunition() {
	if (!reading) reading = Promise.all([readRounds(), readChoices()]).then(() => undefined);
	return reading.finally(() => (reading = null));
}

// Lets a firing function fire a round. item is the kind, the path and the record of the weapon or vehicle.
export function assignRound(item: { path: string; [key: string]: unknown }, primary: Owner, round: GameplayRow) {
	runOp('Fire ' + round.name, 'assignAmmunition', {
		...item,
		shot: targetOf(primary, ''),
		round: { partition: round.partition, instance: round.instance }
	}).catch(() => undefined);
}

// The catalog row of a round, found by its projectile data. The changed copy that a weapon has of a round has no row, so
// it gives that of the round it was made from.
export function roundOf(projectile: Owner) {
	for (const { instance } of withSources(referenceTo(projectile))) {
		const guid = instance.toLowerCase();
		const row = ammunition.rounds?.find((item) => (item.data || item.instance).toLowerCase() === guid);
		if (row) return row;
	}
	return undefined;
}

const roundWords: Record<string, string> = {
	apfsds: 'armour piercing shell',
	atgm: 'anti-tank missile',
	coax: 'coaxial',
	coaxmg: 'coaxial machine gun',
	coop: 'co-op',
	ecm: 'jammer',
	gmg: 'grenade launcher',
	gunnercannon: 'gunner cannon',
	heli: 'helicopter',
	heatseeker: 'heat seeking missile',
	heatseeking: 'heat seeking',
	hmg: 'heavy machine gun',
	ifv: 'IFV',
	guidedmissile: 'guided missile',
	laserdesignator: 'laser designator',
	laserguidedmissile: 'laser guided missile',
	lbt: 'light tank',
	lmg: 'light machine gun',
	mbt: 'tank',
	rocketpods: 'rockets',
	sp: 'campaign',
	sp007: 'campaign',
	technicaltruck: 'technical'
};

// The game has only file names for its rounds and explosions. mbt_cannon_firing is "Tank cannon".
export function fileLabel(path: string) {
	const text = getFilename(path)
		.split('_')
		.filter((word) => !/^(firing|projectile)$/i.test(word))
		.map((word) => roundWords[word.toLowerCase()] || (/^[a-z]+\d/i.test(word) ? word.toUpperCase() : word))
		.join(' ');
	return text.charAt(0).toUpperCase() + text.slice(1);
}

export function roundLabel({ name, origin }: GameplayRow) {
	return origin === 'project' ? name : fileLabel(name);
}

// The name of what a round sets off. A changed copy has that of the explosion it was made from.
export function explosionLabel(projectile: Owner) {
	const reference = referenceAt(projectile, 'Explosion');
	if (!reference) return 'None';
	const guids = withSources(reference).map(({ instance }) => instance.toLowerCase());
	const found = ammunition.explosions?.find(({ instance }) => guids.includes(instance.toLowerCase()));
	return found ? fileLabel(found.name) : '...';
}

// What a round does after it leaves the weapon, calculated as the game does it.

export type RoundType = 'bullet' | 'grenade' | 'missile' | 'other';

export interface Velocity {
	// Along the aim, up, and to the left, in m/s.
	forward: number;
	up: number;
	side: number;
}

export interface FlightPoint {
	time: number;
	distance: number;
	// From the launch point.
	height: number;
}

export interface Flight {
	points: FlightPoint[];
	// Where it is at the end of points.
	end: 'lifetime' | 'ground' | 'rest';
}

const ROUND_TYPES: Record<string, RoundType> = {
	BulletEntityData: 'bullet',
	GrenadeEntityData: 'grenade',
	MissileEntityData: 'missile'
};

export function roundType(projectile: Owner): RoundType {
	return ROUND_TYPES[projectile.instance.typeName] || 'other';
}

export function rowType(row: GameplayRow): RoundType {
	return ROUND_TYPES[row.dataType || row.type] || 'other';
}

function length(vector: number[]) {
	return Math.sqrt(vector.reduce((sum, value) => sum + value * value, 0));
}

// Shot.InitialSpeed is relative to Shot.InitialDirection. value reads a field of the firing function.
export function launchVelocity(value: (field: string) => unknown): Velocity {
	const vector = (field: string) => ['x', 'y', 'z'].map((axis) => Number(value(field + '.' + axis)));
	const [x, y, z] = vector('Shot.InitialSpeed');
	let f = vector('Shot.InitialDirection');
	f = length(f) >= 0.001 ? f.map((item) => item / length(f)) : [0, 0, 1];

	let left = Math.abs(f[1]) > 0.9999 ? [0, -f[2], f[1]] : [f[2], 0, -f[0]];
	left = left.map((item) => item / length(left));
	const up = [f[1] * left[2] - f[2] * left[1], f[2] * left[0] - f[0] * left[2], f[0] * left[1] - f[1] * left[0]];

	const world = [0, 1, 2].map((i) => x * left[i] + y * up[i] + z * f[i]);
	return { side: world[0], up: world[1], forward: world[2] };
}

// Why the path of a round cannot be calculated, or ''.
export function unpredictable(projectile: Owner) {
	const type = roundType(projectile);
	if (type === 'other') return 'This projectile moves with the physics engine.';
	if (type === 'grenade' && currentValue(projectile, 'IsAttachable')) return 'It sticks to what it hits.';
	if (type !== 'missile') return '';
	if (referenceAt(projectile, 'LockingController')) return 'It looks for a target in flight.';
	return '';
}

// Why players can find that a round does not work.
export function launchWarnings(projectile: Owner, velocity: Velocity) {
	if (roundType(projectile) !== 'missile') return [];
	const warnings: string[] = [];
	const speed = length([velocity.forward, velocity.up, velocity.side]);
	const maxSpeed = Number(currentValue(projectile, 'MaxSpeed'));
	if (speed > maxSpeed)
		warnings.push(`The weapon launches it at ${Math.round(speed)} m/s, but its highest speed is ${maxSpeed} m/s.`);
	if (!currentValue(projectile, 'ApplyGravityWhenGuided'))
		warnings.push('It does not fall until its engine stops. Change that under More settings.');
	if (!referenceAt(projectile, 'Mesh')) warnings.push('It has no model, so players cannot see it.');
	return warnings;
}

const bulletSteps = 200;
// How many seconds of its flight a bullet without a lifetime shows.
const endlessBullet = 10;
// The game slows faster missiles and grenades down to this, in m/s.
const fastest = 2048;

// The first step also covers FirstFrameTravelDistance.
function bulletFlight(value: (field: string) => number, velocity: Velocity): Flight {
	const speed = length([velocity.forward, velocity.up, velocity.side]);
	const instant = !!value('InstantHit');
	const lifetime = value('TimeToLive') > 0.000001 ? value('TimeToLive') : endlessBullet;
	const first = !instant && speed > 0 ? (value('FirstFrameTravelDistance') || 0) / speed : 0;
	const gravity = instant ? 0 : value('Gravity');

	const points: FlightPoint[] = [{ time: 0, distance: 0, height: 0 }];
	for (let i = 0; i <= bulletSteps; i++) {
		const time = (lifetime * i) / bulletSteps;
		points.push({
			time: instant ? 0 : time,
			distance: velocity.forward * (time + first),
			height: velocity.up * (time + first) + 0.5 * gravity * time * time
		});
	}
	return { points, end: 'lifetime' };
}

// How many seconds of a flight are calculated.
const longestFlight = 60;

// The server moves grenades and missiles once per tick, and gravity acts before the move. A sum over ticks therefore
// falls a little faster than a parabola.
function steppedFlight(
	value: (field: string) => number,
	velocity: Velocity,
	tick: number,
	isMissile: boolean,
	launchHeight: number
): Flight {
	const gravity = value('Gravity') * tick;
	const maxSpeed = isMissile ? Math.min(value('MaxSpeed'), fastest) : fastest;
	const cap = (v: number[]) => (length(v) > maxSpeed ? v.map((item) => (item * maxSpeed) / length(v)) : v);
	const setLength = (v: number[], speed: number) =>
		length(v) > 0.000001 ? v.map((c) => (c * speed) / length(v)) : v;
	const ignition = value('EngineTimeToIgnition');
	const burnout = ignition + value('EngineTimeToLive');
	const lifetime = value('TimeToLive') > 0 ? Math.min(value('TimeToLive'), longestFlight) : longestFlight;

	// Up, forward, side.
	let speed = cap([velocity.up, velocity.forward, velocity.side]);
	let height = 0;
	let distance = 0;
	const points: FlightPoint[] = [{ time: 0, distance, height }];

	for (let time = tick; time <= lifetime + 0.00001; time += tick) {
		if (isMissile && time > burnout) {
			speed = setLength(speed, Math.max(0, length(speed) - value('Drag')));
			speed = cap([speed[0] + gravity, speed[1], speed[2]]);
		} else {
			if (!isMissile || value('ApplyGravityWhenGuided')) speed = cap([speed[0] + gravity, speed[1], speed[2]]);
			if (isMissile && time >= ignition)
				speed = setLength(speed, Math.min(length(speed) + value('EngineStrength') * tick, maxSpeed));
		}

		const nextHeight = height + speed[0] * tick;
		if (nextHeight > -launchHeight) {
			height = nextHeight;
			distance += speed[1] * tick;
			points.push({ time, distance, height });
			continue;
		}

		// The rest of the tick is lost at a hit.
		const share = (height + launchHeight) / (height - nextHeight);
		height = -launchHeight;
		distance += speed[1] * tick * share;
		points.push({ time, distance, height });
		if (isMissile) return { points, end: 'ground' };
		if (length(speed) <= value('MinBounceSpeed') || share === 0) return { points, end: 'rest' };
		const kept = value('CollisionSpeedMultiplier');
		speed = [-speed[0] * kept, speed[1] * kept, speed[2] * kept];
	}
	return { points, end: 'lifetime' };
}

// The path of a round fired level at a height by a shooter who does not move. A grenade and a missile fly over flat
// ground. tick is the length of a server tick.
export function flightOf(projectile: Owner, velocity: Velocity, tick: number, height: number): Flight {
	const value = (field: string) => Number(currentValue(projectile, field));
	const type = roundType(projectile);
	if (type === 'bullet') return bulletFlight(value, velocity);
	return steppedFlight(value, velocity, tick, type === 'missile', height);
}

// The point of a flight at a time.
export function pointAt(flight: Flight, time: number): FlightPoint {
	const { points } = flight;
	const next = points.findIndex((point) => point.time >= time);
	if (next === -1) return points[points.length - 1];
	if (next === 0) return points[0];
	const from = points[next - 1];
	const to = points[next];
	const share = to.time > from.time ? (time - from.time) / (to.time - from.time) : 1;
	return {
		time,
		distance: from.distance + (to.distance - from.distance) * share,
		height: from.height + (to.height - from.height) * share
	};
}

// The damage of a bullet at a distance: the same before the falloff, in a straight line inside it, and the same after it.
// A falloff without a length jumps to the end damage.
function damageAt(distance: number, start: number, end: number, from: number, to: number) {
	if (distance < from) return start;
	if (to - from < 1e-6 || distance >= to) return end;
	return start + ((end - start) * (distance - from)) / (to - from);
}

function hitValue(projectile: Owner, distance: number) {
	const value = (field: string) => Number(currentValue(projectile, field));
	if (roundType(projectile) !== 'bullet') return value('Damage');
	return damageAt(
		distance,
		value('StartDamage'),
		value('EndDamage'),
		value('DamageFalloffStartDistance'),
		value('DamageFalloffEndDistance')
	);
}

// The damage of one hit on the body of a soldier at a distance. Only bullets lose damage, and a grenade only bounces.
export function hitDamage(projectile: Owner, distance: number) {
	if (roundType(projectile) === 'grenade') return 0;
	const damage = hitValue(projectile, distance);
	const row = roundOf(projectile);
	const hit = row && ammunition.bodyHits[(row.data || row.instance).toLowerCase()];
	if (!hit) return damage;
	return damage * hit.factor > hit.threshold ? damage * hit.factor : 0;
}

// Beside the damage of a round, when a hit on a soldier does something else.
function hitNote(projectile: Owner) {
	const hit = hitDamage(projectile, 0);
	if (Math.abs(hit - hitValue(projectile, 0)) < 0.01) return '';
	return hit ? `A hit on the body does ${Math.round(hit * 100) / 100}.` : 'A hit does no damage to a soldier.';
}

export interface FieldGroup {
	title: string;
	fields: GunField[];
}

type FieldRest = Partial<GunField>;

function field(id: string, label: string, owner: GunField['owner'], path: string, rest: FieldRest): GunField {
	return { id, part: 'ammunition', label, owner, field: path, ...rest };
}

const seconds: FieldRest = { unit: 's', step: 0.1, min: 0, max: 600 };
const speed: FieldRest = { unit: 'm/s', step: 1, min: 0, max: 2000 };
const metres: FieldRest = { unit: 'm', step: 0.5, min: 0, max: 2000 };
const amount: FieldRest = { step: 1, min: 0, max: 10000 };

// A field shows only when the type of the round has it.
export const ammunitionGroups: FieldGroup[] = [
	{
		title: 'Launch',
		fields: [
			field('speed', 'Launch speed', 'primary', 'Shot.InitialSpeed.z', { ...speed, max: 3000, common: true }),
			field('speedUp', 'Upward speed', 'primary', 'Shot.InitialSpeed.y', {
				...speed,
				step: 0.5,
				min: -100,
				max: 500,
				hint: 'Speed upward that is added to the launch speed, so that a slow round starts in an arc.'
			}),
			field('pellets', 'Projectiles per shot', 'primary', 'Shot.NumberOfBulletsPerShell', {
				kind: 'int',
				step: 1,
				min: 1,
				max: 50,
				common: true,
				hint: 'Projectiles that leave together with one shot. They spend one round.'
			})
		]
	},
	{
		title: 'Flight',
		fields: [
			field('gravity', 'Gravity', 'projectile', 'Gravity', {
				unit: 'm/s per s',
				step: 0.1,
				min: -200,
				max: 200,
				hint: 'How fast the round falls. About -9.8 is a natural fall, with 0 it flies straight.'
			}),
			field('lifetime', 'Lifetime', 'projectile', 'TimeToLive', {
				...seconds,
				hint: 'The round disappears after this time, or explodes when that is on.'
			}),
			field('maxSpeed', 'Highest speed', 'projectile', 'MaxSpeed', {
				...speed,
				hint: 'The round never flies faster than this. A faster launch is slowed to it.'
			}),
			field('thrust', 'Engine thrust', 'projectile', 'EngineStrength', {
				unit: 'm/s per s',
				step: 1,
				min: 0,
				max: 5000,
				hint: 'How hard the engine of the round pushes it. 0 is a thrown object without an engine.'
			}),
			field('ignition', 'Engine starts after', 'projectile', 'EngineTimeToIgnition', seconds),
			field('burnTime', 'Engine runs for', 'projectile', 'EngineTimeToLive', seconds)
		]
	},
	{
		title: 'Bounce',
		fields: [
			field('bounce', 'Speed kept after a bounce', 'projectile', 'CollisionSpeedMultiplier', {
				step: 0.05,
				min: 0,
				max: 1,
				hint: 'The part of its speed that the round keeps when it bounces. 0 stops at the first hit, 1 loses nothing.'
			}),
			field('bounceStop', 'Stops below', 'projectile', 'MinBounceSpeed', { ...speed, step: 0.1 })
		]
	},
	{
		title: 'Damage',
		fields: [
			field('damage', 'Damage', 'projectile', 'StartDamage', {
				...amount,
				common: true,
				hint: 'Damage of each projectile up close, before armour and hit location.',
				note: hitNote
			}),
			field('farDamage', 'Damage far away', 'projectile', 'EndDamage', amount),
			field('falloffStart', 'Damage drops from', 'projectile', 'DamageFalloffStartDistance', metres),
			field('falloffEnd', 'Lowest damage from', 'projectile', 'DamageFalloffEndDistance', metres),
			field('impactDamage', 'Damage', 'projectile', 'Damage', {
				...amount,
				common: true,
				hint: 'Damage of a direct hit, before armour and hit location.',
				note: hitNote
			}),
			field('push', 'Push on hit', 'projectile', 'ImpactImpulse', amount)
		]
	}
];

// Shown with the choice of an explosion.
export const explosionFields: GunField[] = [
	field('blastDamage', 'Explosion damage', 'explosion', 'BlastDamage', amount),
	field('blastInner', 'Full damage within', 'explosion', 'InnerBlastRadius', metres),
	field('blastRadius', 'No damage beyond', 'explosion', 'BlastRadius', metres),
	field('blastPush', 'Explosion push', 'explosion', 'BlastImpulse', { ...amount, max: 100000 }),
	field('explodesAtEnd', 'Explodes at the end', 'projectile', 'DetonateOnTimeout', {
		kind: 'bool',
		hint: 'The round explodes when its lifetime ends without a hit.'
	}),
	field('fuseVariation', 'Random extra time, up to', 'projectile', 'DetonationTimeVariation', seconds),
	field('armTime', 'Arms after', 'projectile', 'TimeToArm', {
		...seconds,
		hint: 'A hit before this time does not use this explosion.'
	})
];

export const startsInViewField = field(
	'startsInView',
	'Starts in the middle of the view',
	'primary',
	'Shot.ForceSpawnToCamera',
	{ kind: 'bool', hint: 'From there it flies where the player looks.' }
);

// The game reads these only for a round that starts in the view.
const modelStart: FieldRest = {
	used: (values) => !!values('startsInView'),
	unused: 'Used when the round starts in the middle of the view.'
};

const modelFields: GunField[] = [
	field('startsAtMagazine', 'Model starts at the magazine', 'primary', 'Shot.SpawnVisualAtWeaponBone', {
		...modelStart,
		kind: 'bool',
		hint: 'At the joint Wep_Mag of the weapon.'
	}),
	field('converge', 'Model joins the shot after', 'projectile', 'VisualConvergeDistance', {
		...modelStart,
		...metres,
		hint: 'At this distance from the player the model is on the path of the shot.'
	})
];

const offset: FieldRest = {
	unit: 'm',
	step: 0.01,
	min: -10,
	max: 10,
	used: (values) => !values('startsInView') || !values('startsAtMagazine'),
	unused: 'Not used while the model starts at the magazine.'
};

export const startFields: GunField[] = [
	field('startSide', 'Starts, to the left', 'primary', 'Shot.InitialPosition.x', offset),
	field('startUp', 'Starts, up', 'primary', 'Shot.InitialPosition.y', offset),
	field('startForward', 'Starts, forward', 'primary', 'Shot.InitialPosition.z', offset)
];

export const missileFields: GunField[] = [
	field('missileFalls', 'Falls before and while the engine runs', 'projectile', 'ApplyGravityWhenGuided', {
		kind: 'bool',
		hint: 'The game names it ApplyGravityWhenGuided but reads it in unguided flight.'
	}),
	field('missileDrag', 'Speed lost per tick after the engine stops', 'projectile', 'Drag', {
		unit: 'm/s',
		step: 0.1,
		min: 0,
		max: 100
	})
];

// Under More settings.
export const launchDetailFields = [startsInViewField, ...modelFields, ...startFields, ...missileFields];

export const ammunitionFields: GunField[] = ammunitionGroups
	.flatMap((group) => group.fields)
	.concat(explosionFields, launchDetailFields);
