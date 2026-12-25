import Vue from 'vue';
import { fieldState, request } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { asList } from '@/script/modules/VEXT';
import { listLength, targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import type { VehicleEdit } from '@/script/modules/VehicleDocumentState';
import { recordsOf } from '@/script/modules/VehicleModel';
import type { VehicleModel } from '@/script/modules/VehicleModel';

// How many hits a vehicle takes, calculated from the values of the loaded level in the way in which the game does it.

export type Side = 'front' | 'side' | 'back' | 'top';
export type Until = 'burns' | 'wreck';

// What an armor makes of a damage. Below the threshold nothing is left.
interface Factor {
	factor: number;
	threshold: number;
}

export interface Attacker {
	id: string;
	projectile: RecordRef;
	names: { name: string; number?: number; vehicle?: { name: string } }[];
	// Projectiles with one shot.
	count: number;
	hit?: { damage: number; armors: Record<string, Factor> };
	explosion?: { damage: number; inner: number; radius: number; least: number; armors: Record<string, Factor> };
	explosionScale: number;
}

// The effects that start when the health is low.
export type FireStage = 'smoke' | 'fire' | 'heavyFire';

export interface ToughVehicle extends RecordRef {
	name: string;
	data: RecordRef;
	// target is the record that has the effect, and effect is the one that it has without the project.
	effects: Record<FireStage, { target: RecordRef; effect: RecordRef }[]>;
	armor: number;
	// By the field of VehicleEntityData.
	values: Record<string, unknown>;
	// What the game takes for the distance of an explosion on its surface. Not set when none stands in the level.
	surface?: number;
}

// The level's weapons and vehicles. Every vehicle document shares it.
export const damageSource = Vue.observable({
	// null while they are read. Frozen, so Vue does not observe them.
	attackers: null as readonly Attacker[] | null,
	vehicles: [] as readonly ToughVehicle[],
	// What a crash into the usual ground does to each armor, by the speed in metres per second.
	crash: {} as Record<string, Factor>
});

// What the table and the chart below the picture show.
export const shownHit = Vue.observable({ attacker: '', side: 'front' as Side, until: 'burns' as Until });

export async function readDamageSource() {
	const reply = await request<{ attackers: Attacker[]; vehicles: ToughVehicle[]; crash: Record<string, Factor> }>(
		'vehicleDamage'
	);
	damageSource.attackers = Object.freeze(asList<Attacker>(reply.attackers));
	damageSource.vehicles = Object.freeze(asList<ToughVehicle>(reply.vehicles));
	damageSource.crash = reply.crash;
}

const zones = {
	front: ['FrontHealthZone'],
	side: ['LeftHealthZone', 'RightHealthZone'],
	back: ['RearHealthZone']
};
const allZones = [...zones.front, ...zones.back, ...zones.side];

// Reads a field of VehicleEntityData, as it is now or as it was before the project.
type Values = (field: string) => unknown;

export function valuesOf(vehicle: Owner, side: 'value' | 'stock' = 'value'): Values {
	return (field) => fieldState(targetOf(vehicle, field), valueAt(vehicle.instance, field))[side];
}

export function healthOf(values: Values) {
	return Number(values('FrontHealthZone.MaxHealth'));
}

export function burnsAt(values: Values) {
	return Number(values('DisabledDamageThreshold'));
}

// Only heavy vehicles take more from the side and the back.
export function hasSides(values: Values) {
	return allZones.some((zone) => values(zone + '.UseDamageAngleCalculation'));
}

// A straight hit has the angle of 90 degrees, and a flatter one does less. A hit from straight above has no side.
export function sideFactor(values: Values, side: Side, angle = 90) {
	const zone = side !== 'top' && zones[side][0];
	if (!zone || !values(zone + '.UseDamageAngleCalculation')) return 1;
	const share = Math.max(angle, Number(values(zone + '.MinDamageAngle'))) / 90;
	return share * Number(values(zone + '.DamageAngleMultiplier'));
}

function afterArmor(damage: number, factor?: Factor) {
	if (!factor) return damage;
	return damage * factor.factor < factor.threshold ? 0 : damage * factor.factor;
}

const materialOf = (values: Values) => (values('MaterialPair') as RefValue | null)?.instance;

export function armorOf(values: Values) {
	const material = materialOf(values);
	return damageSource.vehicles.find((vehicle) => materialOf((field) => vehicle.values[field]) === material)?.armor;
}

function explosionAt(distance: number, { damage, inner, radius, least }: NonNullable<Attacker['explosion']>) {
	if (distance < inner) return Math.max(damage, least);
	return Math.max(distance > radius ? 0 : damage * (1 - (distance - inner) / (radius - inner)), least);
}

// The distance of an explosion on the surface of a vehicle. Before one stands in the level it is not known. That of a
// small vehicle is between 1 and 2 metres.
function surfaceOf(vehicle: Owner) {
	const { instance } = targetOf(vehicle, '');
	return damageSource.vehicles.find(({ data }) => data.instance === instance)?.surface ?? 1.5;
}

// The damage of one shot up close, without the factor of the side. An explosion does not know a side.
function damageOf(attacker: Attacker, vehicle: Owner, values: Values) {
	const armor = String(armorOf(values));
	const { hit, explosion, count, explosionScale } = attacker;
	const share = count / Number(values('ArmorMultiplier'));
	return {
		hit: hit ? afterArmor(hit.damage, hit.armors[armor]) * share : 0,
		explosion: explosion
			? afterArmor(explosionAt(surfaceOf(vehicle), explosion), explosion.armors[armor]) * explosionScale * share
			: 0
	};
}

export function shotDamage(attacker: Attacker, vehicle: Owner, side: Side, values: Values, angle?: number) {
	const { hit, explosion } = damageOf(attacker, vehicle, values);
	return hit * sideFactor(values, side, angle) + explosion;
}

// The attackers that hurt the vehicle, the strongest first. Those that do the same to it are together.
export function harmfulGroups(vehicle: Owner, values: Values): Attacker[][] {
	const groups = new Map<string, { damage: number; attackers: Attacker[] }>();
	for (const attacker of damageSource.attackers || []) {
		const { hit, explosion } = damageOf(attacker, vehicle, values);
		if (!(hit + explosion)) continue;
		const key = hit + ' ' + explosion;
		const group = groups.get(key);
		if (group) group.attackers.push(attacker);
		else groups.set(key, { damage: hit + explosion, attackers: [attacker] });
	}
	return Array.from(groups.values())
		.sort((a, b) => b.damage - a.damage)
		.map(({ attackers }) => attackers);
}

// The names without doubles. Weapons that a soldier carries come first.
export function attackerNames(attackers: Attacker[]) {
	const names = attackers
		.flatMap((attacker) => attacker.names)
		.map(({ name, number, vehicle }) => ({
			name: name || `Gun ${number ? number + ' ' : ''}of ${vehicle?.name}`,
			isMounted: !!vehicle
		}))
		.sort((a, b) => Number(a.isMounted) - Number(b.isMounted) || a.name.localeCompare(b.name));
	return Array.from(new Set(names.map(({ name }) => name)));
}

// The weapon of the chart, with those that do the same: the clicked one, or the first rocket or gun of the table that a
// soldier carries.
export function chosenGroup(vehicle: Owner): Attacker[] {
	const groups = harmfulGroups(vehicle, valuesOf(vehicle));
	const clicked = (damageSource.attackers || []).find(({ id }) => id === shownHit.attacker);
	if (clicked) return groups.find((group) => group.includes(clicked)) || [clicked];
	const isCarried = ({ hit, names }: Attacker) => !!hit && names.some((name) => !name.vehicle);
	return groups.find((group) => group.some(isCarried)) || groups[0] || [];
}

// The part of its health that it loses until then.
function lossUntil(values: Values, until: Until) {
	return until === 'wreck' ? 1 : 1 - Math.min(1, burnsAt(values) / healthOf(values));
}

export function hits(attacker: Attacker, vehicle: Owner, side: Side, until: Until, values: Values) {
	const damage = shotDamage(attacker, vehicle, side, values);
	const loss = healthOf(values) * lossUntil(values, until);
	return damage ? Math.max(1, Math.ceil(loss / damage - 0.0001)) : Infinity;
}

// The damage of a straight crash into something that does not move for each point that touches it, at a speed in km/h.
export function crashDamage(values: Values, speed: number) {
	const factor = damageSource.crash[String(armorOf(values))];
	const times = speed > Number(values('VelocityDamageThreshold')) ? Number(values('VelocityDamageMagnifier')) : 1;
	return factor ? afterArmor((speed / 3.6) * times, factor) / Number(values('ArmorMultiplier')) : 0;
}

export interface HitStep {
	left: number;
	state: 'fine' | 'burns' | 'wreck';
}

const longestChart = 60;

// The health after each hit, until the vehicle is a wreck.
export function hitSteps(attacker: Attacker, vehicle: Owner, side: Side, values: Values, angle?: number): HitStep[] {
	const damage = shotDamage(attacker, vehicle, side, values, angle);
	const health = healthOf(values);
	const steps: HitStep[] = [{ left: health, state: 'fine' }];
	for (let i = 1; damage && i < longestChart && steps[i - 1].left > 0; i++) {
		const left = Math.max(0, health - i * damage);
		steps.push({ left, state: left <= 0 ? 'wreck' : left <= burnsAt(values) ? 'burns' : 'fine' });
	}
	return steps;
}

// The least and the most seconds in which the fire takes this health, or nothing when it takes none. On level ground it
// costs its own number. On a slope the game multiplies it with the factor of the side that faces the middle of the map.
export function burnSeconds(health: number, values: Values) {
	const rate = Number(values('DecayRate'));
	if (!rate) return [];
	const sides = (Object.keys(zones) as (keyof typeof zones)[]).map((side) => sideFactor(values, side));
	const factors = [1, ...sides.filter(Boolean)];
	return [Math.max(...factors), Math.min(...factors)].map(
		(factor) => Number(values('DecayDelay')) + health / (rate * factor)
	);
}

// Changes. The values that depend on another one follow it.

function edit(owner: Owner, field: string, value: unknown): VehicleEdit {
	return { owner, field, value };
}

// The number that every vehicle has for the part of its health below which its fire is seen.
const visibleFire = 1977675559;

export function visibleFireFields({ records }: VehicleModel) {
	return recordsOf(records, 'InterfaceDescriptorData').flatMap(({ owner }) =>
		Array.from({ length: listLength(owner, 'Fields') }, (_, i) => `Fields[${i}]`)
			.filter((field) => valueAt(owner.instance, field + '.Id') === visibleFire)
			.map((field) => ({ owner, field: field + '.Value' }))
	);
}

function visibleFireEdits(vehicle: VehicleModel, burns: number, health: number): VehicleEdit[] {
	const value = 'Float32 ' + Number((burns / health).toFixed(4));
	return visibleFireFields(vehicle).map(({ owner, field }) => edit(owner, field, value));
}

// The game puts the fire out above the limit where it burns, so what the extinguisher gives stays above it.
export function burnsAtEdits(vehicle: VehicleModel, burns: number, health: number): VehicleEdit[] {
	const stock = valuesOf(vehicle.data, 'stock');
	const above = Math.max(1, Number(stock('EmergencyRepairHealth')) - burnsAt(stock));
	return [
		edit(vehicle.data, 'DisabledDamageThreshold', burns),
		edit(vehicle.data, 'EmergencyRepairHealth', burns && Math.min(health, burns + above)),
		...visibleFireEdits(vehicle, burns, health)
	];
}

// It burns below the same part of its health as before.
export function healthEdits(vehicle: VehicleModel, health: number): VehicleEdit[] {
	const values = valuesOf(vehicle.data);
	const burns = Math.round((health * burnsAt(values)) / healthOf(values));
	return [
		...allZones.map((zone) => edit(vehicle.data, zone + '.MaxHealth', health)),
		...burnsAtEdits(vehicle, burns, health)
	];
}

export function sideEdits(vehicle: Owner, side: 'front' | 'side' | 'back', factor: number): VehicleEdit[] {
	return zones[side].map((zone) => edit(vehicle, zone + '.DamageAngleMultiplier', factor));
}

// The factors of a tank of the game, for a vehicle that never had factors.
const tankSides = { front: [1, 81], side: [1.8, 45], back: [2.75, 36] };

export function sidesCountEdits(vehicle: Owner, count: boolean): VehicleEdit[] {
	const isNew = count && !hasSides(valuesOf(vehicle, 'stock'));
	return (['front', 'side', 'back'] as const).flatMap((side) =>
		zones[side].flatMap((zone) => [
			edit(vehicle, zone + '.UseDamageAngleCalculation', count),
			...(isNew
				? [
						edit(vehicle, zone + '.DamageAngleMultiplier', tankSides[side][0]),
						edit(vehicle, zone + '.MinDamageAngle', tankSides[side][1])
				  ]
				: [])
		])
	);
}

// The roundest number near a value that still does what is wanted.
function rounded(value: number, steps: number[], isRight: (value: number) => boolean) {
	const found = steps.map((step) => Math.round(value / step) / (1 / step)).find(isRight);
	return found === undefined ? value : found;
}

function withEdits(values: Values, edits: VehicleEdit[]): Values {
	return (field) => {
		const change = edits.find((item) => item.field === field);
		return change ? change.value : values(field);
	};
}

// What makes the vehicle take this many hits, or null when nothing does. From the side and the back only the factor of
// that side changes. In front, and for a weapon that only explodes, the health changes.
export function hitEdits(
	attacker: Attacker,
	model: VehicleModel,
	side: 'front' | 'side' | 'back',
	until: Until,
	wanted: number
): VehicleEdit[] | null {
	if (wanted < 1) return null;
	const vehicle = model.data;
	const values = valuesOf(vehicle);
	const takes = (edits: VehicleEdit[]) =>
		hits(attacker, vehicle, side, until, withEdits(values, edits)) === wanted ? edits : null;
	const { hit, explosion } = damageOf(attacker, vehicle, values);
	const loss = lossUntil(values, until);

	if (side === 'front' || !hasSides(values) || !hit) {
		const health = ((wanted - 0.5) * shotDamage(attacker, vehicle, side, values)) / loss;
		const change = (value: number) => takes(healthEdits(model, value));
		return change(rounded(health, [50, 10, 1], (value) => value > 0 && !!change(value)));
	}
	const factor = ((healthOf(values) * loss) / (wanted - 0.5) - explosion) / hit;
	const change = (value: number) => takes(sideEdits(vehicle, side, value));
	return factor > 0
		? change(rounded(factor, [0.1, 0.05, 0.01, 0.001], (value) => value > 0 && !!change(value)))
		: null;
}

// The kinds of armor in the game, by the number that every level has for them.
const armorKinds: Record<number, string> = {
	36: 'Jeep',
	37: 'Light car',
	39: 'Tank',
	40: 'Infantry fighting vehicle',
	41: 'Mobile anti-air',
	42: 'Transport helicopter',
	43: 'Attack helicopter',
	44: 'Scout helicopter',
	46: 'Attack jet',
	47: 'Jet',
	48: 'Missile launcher',
	49: 'Anti-air gun',
	134: 'Van',
	165: 'Gunship',
	168: 'Motorcycle'
};

// The kinds that weapons of this level hurt. The others would make a vehicle that nothing can destroy.
export function armors() {
	return Object.keys(armorKinds)
		.map(Number)
		.filter((armor) =>
			(damageSource.attackers || []).some(({ hit, explosion }) =>
				[hit, explosion].some((part) => !!part?.armors[armor]?.factor)
			)
		)
		.map((armor) => {
			const like = damageSource.vehicles.filter((vehicle) => vehicle.armor === armor);
			return {
				armor,
				label: armorKinds[armor],
				like: like.map(({ name }) => name),
				material: like[0].values.MaterialPair
			};
		});
}

export function toughnessEdits(vehicle: VehicleModel, { values }: ToughVehicle): VehicleEdit[] {
	const other: Values = (field) => values[field];
	return [
		...Object.entries(values).map(([field, value]) => edit(vehicle.data, field, value)),
		...visibleFireEdits(vehicle, burnsAt(other), healthOf(other))
	];
}
