// Read a vehicle definition from loaded EBX: VehicleBlueprint -> VehicleEntityData -> component tree. Every value keeps
// the instance that owns it, so an edit targets the actual record and not a copy.
import Field, { normalizeFieldName } from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import Instance from '@/script/types/ebx/Instance';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { Vec3 } from '@/script/types/primitives/Vec3';
import { partitionName, resolve } from '@/script/modules/MeshMaterials';
import type { Target } from '@/script/modules/MeshMaterials';
import { propertyHelp } from '@/script/modules/PropertyHelp';

// One stored value and the record that owns it. `path` is the engine field path below the owner, for example
// ['FrontHealthZone', 'MaxHealth'].
export interface VehicleValue {
	label: string;
	owner: Target;
	path: string[];
	type: string;
	value: any;
	enumValue?: string;
	help: string;
}

export interface VehicleUnlock {
	component: Target;
	asset: string;
	inverted: boolean;
}

export interface VehicleWeapon {
	component: Target;
	name: string;
	// The unlock components above the weapon, outermost first. Empty when the weapon is always present.
	unlocks: VehicleUnlock[];
	firing: Target | null;
	firingName: string;
	primaryFire: Target | null;
	values: VehicleValue[];
	projectile: Reference | null;
	projectileName: string;
}

export interface VehicleSeat {
	entry: Target;
	order: number;
	antEntry: string;
	unlocks: VehicleUnlock[];
	weapons: VehicleWeapon[];
	turret: VehicleValue[];
}

export interface VehicleDefinition {
	blueprint: Target;
	entity: Target;
	name: string;
	general: VehicleValue[];
	health: VehicleValue[];
	chassis: VehicleValue[];
	gearbox: VehicleValue[];
	seats: VehicleSeat[];
	// Entries that are not player seats, such as SoldierEntryComponentData.
	otherEntries: { entry: Target; order: number }[];
	// Weapons that no entry controls.
	weapons: VehicleWeapon[];
	unlockCount: number;
}

const ENTRY_TYPES = ['PlayerEntryComponentData', 'SoldierEntryComponentData', 'RemoteEntryComponentData'];

export function fieldOf(instance: Instance, path: string[]): Field<any> | undefined {
	let field: Field<any> | undefined = instance.fields[normalizeFieldName(path[0])];
	for (const name of path.slice(1)) {
		field = field?.value?.[normalizeFieldName(name)];
	}
	return field;
}

// A vector becomes one value per axis, because edits address a single axis ('CenterOfMass.y').
function valuesOf(owner: Target, rows: [string, string[]][]): VehicleValue[] {
	const values: VehicleValue[] = [];
	for (const [label, path] of rows) {
		const field = fieldOf(owner.instance, path);
		if (!field || field.isArray() || field.isReference() || field.value === null) continue;
		const help = propertyHelp(field.name, field.declaringType);
		if (field.value instanceof Vec3) {
			for (const axis of ['x', 'y', 'z'] as const) {
				values.push({
					label: label + ' ' + axis.toUpperCase(),
					owner,
					path: [...path, axis],
					type: 'Float32',
					value: field.value[axis],
					help
				});
			}
			continue;
		}
		if (typeof field.value === 'object') continue;
		values.push({ label, owner, path, type: field.type, value: field.value, enumValue: field.enumValue, help });
	}
	return values;
}

// The shape Gameplay.ts editField and fieldState take.
export function fieldTarget(value: VehicleValue) {
	return {
		partition: value.owner.partition.guid.toString().toLowerCase(),
		instance: value.owner.instance.guid.toString().toLowerCase(),
		field: value.path.join('.')
	};
}

function referenceName(ref: Reference | null | undefined): string {
	if (!(ref instanceof Reference)) return '';
	return ref.name || partitionName(ref.partitionGuid) || ref.instanceGuid.toString();
}

async function child(owner: Target, path: string[]): Promise<Target | undefined> {
	return resolve(owner.partition, fieldOf(owner.instance, path)?.value);
}

function healthRows(): [string, string[]][] {
	const rows: [string, string[]][] = [];
	for (const zone of ['Front', 'Rear', 'Left', 'Right']) {
		rows.push([zone + ' zone max health', [zone + 'HealthZone', 'MaxHealth']]);
		rows.push([zone + ' zone shield health', [zone + 'HealthZone', 'MaxShieldHealth']]);
	}
	return rows;
}

async function readWeapon(component: Target, unlocks: VehicleUnlock[]): Promise<VehicleWeapon> {
	const firing = (await child(component, ['WeaponFiring'])) || null;
	const primaryFire = firing ? (await child(firing, ['PrimaryFire'])) || null : null;
	const values = valuesOf(component, [
		['Damage multiplier', ['DamageMultiplier']],
		['Explosion damage multiplier', ['ExplosionDamageMultiplier']],
		['Reload time multiplier', ['ReloadTimeMultiplier']],
		['Overheat drop multiplier', ['OverheatDropPerSecondMultiplier']]
	]);
	if (primaryFire) {
		values.push(
			...valuesOf(primaryFire, [
				['Rate of fire', ['FireLogic', 'RateOfFire']],
				['Magazine capacity', ['Ammo', 'MagazineCapacity']],
				['Magazines', ['Ammo', 'NumberOfMagazines']],
				['Reload time', ['FireLogic', 'ReloadTime']],
				['Heat per bullet', ['OverHeat', 'HeatPerBullet']],
				['Heat drop per second', ['OverHeat', 'HeatDropPerSecond']],
				['Overheat penalty time', ['OverHeat', 'OverHeatPenaltyTime']],
				['Bullets per shot', ['Shot', 'NumberOfBulletsPerShot']]
			])
		);
	}
	// The ProjectileBlueprint when there is one, as the Ammunition editor opens blueprints by path.
	const shot = primaryFire
		? [
				fieldOf(primaryFire.instance, ['Shot', 'Projectile']),
				fieldOf(primaryFire.instance, ['Shot', 'ProjectileData'])
		  ]
		: [];
	const projectile = shot.map((field) => field?.value).find((value) => value instanceof Reference) || null;
	return {
		component,
		name: component.instance.fields.damageGiverName?.value || '',
		unlocks,
		firing,
		firingName: referenceName(fieldOf(component.instance, ['WeaponFiring'])?.value),
		primaryFire,
		values,
		projectile,
		projectileName: referenceName(projectile)
	};
}

interface Walk {
	seats: VehicleSeat[];
	otherEntries: { entry: Target; order: number }[];
	weapons: VehicleWeapon[];
	unlockCount: number;
}

// Server entry components assign themselves to their parent component, and the parent passes the entry down to its
// children until a nested entry replaces it. So a seat owns its siblings' subtrees, not only its own children.
async function walk(
	children: Target[],
	seat: VehicleSeat | null,
	unlocks: VehicleUnlock[],
	result: Walk
): Promise<void> {
	let owner = seat;
	for (const component of children) {
		if (!ENTRY_TYPES.includes(component.instance.typeName)) continue;
		const order = component.instance.fields.entryOrderNumber?.value ?? 0;
		if (component.instance.typeName !== 'PlayerEntryComponentData') {
			result.otherEntries.push({ entry: component, order });
			continue;
		}
		const enumeration = component.instance.fields.antEntryEnumeration?.value;
		owner = {
			entry: component,
			order,
			antEntry: referenceName(enumeration) || component.instance.fields.antEntryId?.enumValue || '',
			unlocks,
			weapons: [],
			turret: []
		};
		result.seats.push(owner);
	}

	for (const component of children) {
		const typeName = component.instance.typeName;
		let below = unlocks;
		if (typeName === 'WeaponComponentData') {
			const weapon = await readWeapon(component, unlocks);
			(owner ? owner.weapons : result.weapons).push(weapon);
		} else if (typeName === 'AnimationTurretRotationComponentData' && owner) {
			owner.turret.push(...valuesOf(component, [['Soldier base index', ['SoldierBaseIndex']]]));
		} else if (typeName === 'UnlockComponentData') {
			result.unlockCount++;
			const asset = component.instance.fields.unlockAsset?.value;
			below = [
				...unlocks,
				{
					component,
					asset: referenceName(asset) || 'No unlock asset',
					inverted: !!component.instance.fields.invertUnlockTest?.value
				}
			];
		}
		await walk(await componentsOf(component), owner, below, result);
	}
}

async function componentsOf(owner: Target): Promise<Target[]> {
	const fields: Field<Reference>[] = owner.instance.fields.components?.value || [];
	const targets = await Promise.all(fields.map((field) => resolve(owner.partition, field.value)));
	// The engine does not create excluded components.
	return targets.filter((target) => target && !target.instance.fields.excluded?.value) as Target[];
}

// Reads a vehicle definition from its VehicleBlueprint partition. Throws when the blueprint is not a vehicle.
export async function readVehicle(blueprint: FBPartition): Promise<VehicleDefinition> {
	await blueprint.data;
	const primary = blueprint.primaryInstance;
	if (!primary || primary.typeName !== 'VehicleBlueprint') {
		throw new Error(blueprint.name + ' is not a VehicleBlueprint');
	}
	const root: Target = { partition: blueprint, instance: primary };
	const entity = await child(root, ['Object']);
	if (!entity || entity.instance.typeName !== 'VehicleEntityData') {
		throw new Error(blueprint.name + ' has no VehicleEntityData');
	}

	const components = await componentsOf(entity);
	const result: Walk = { seats: [], otherEntries: [], weapons: [], unlockCount: 0 };
	await walk(components, null, [], result);

	const chassisComponent = components.find((c) => c.instance.typeName === 'ChassisComponentData');
	const config = chassisComponent && (await child(chassisComponent, ['VehicleConfig']));
	const gearbox = chassisComponent && (await child(chassisComponent, ['GearboxConfig']));

	return {
		blueprint: root,
		entity,
		name: blueprint.name,
		general: valuesOf(entity, [
			['Display name', ['NameSid']],
			['Default team', ['DefaultTeam']],
			['Max players', ['MaxPlayersInVehicle']],
			['Exit allowed', ['ExitAllowed']],
			['Use as team spawner', ['UseAsTeamSpawner']]
		]),
		health: valuesOf(entity, [
			['Disabled threshold', ['DisabledDamageThreshold']],
			['Pre destruction threshold', ['PreDestructionDamageThreshold']],
			['Low health threshold', ['LowHealthThreshold']],
			['Zones share damage', ['HealthZonesShareDamage']],
			...healthRows(),
			['Armor multiplier', ['ArmorMultiplier']],
			['Regeneration delay', ['RegenerationDelay']],
			['Regeneration rate', ['RegenerationRate']],
			['Critical damage time', ['CriticalDamageTime']],
			['Water damage', ['WaterDamage']],
			['Upside down damage', ['UpsideDownDamage']]
		]),
		chassis: config
			? valuesOf(config, [
					['Gravity modifier', ['GravityModifier']],
					['Body mass', ['BodyMass']],
					['Center of mass', ['CenterOfMass']],
					['Center of mass handling offset', ['CenterOfMassHandlingOffset']],
					['Air density', ['AirDensity']],
					['Air drag area', ['AirDragArea']],
					['Use gearbox', ['UseGearbox']]
			  ])
			: [],
		gearbox: gearbox
			? valuesOf(gearbox, [
					['Gear change time', ['GearChangeTime']],
					['Transmission efficiency', ['TransmissionEfficiency']],
					['Use neutral gear', ['UseNeutralGear']]
			  ])
			: [],
		seats: result.seats,
		otherEntries: result.otherEntries,
		weapons: result.weapons,
		unlockCount: result.unlockCount
	};
}

export interface VehicleSeatLabel {
	index: number;
	order: number;
	name: string;
	antEntryId: string;
	antEntryEnumeration: string;
}

// Player seats for labels. index is the position among player entries in authored order, before unlocks are
// evaluated, so it is not the runtime entry index.
export async function readVehicleSeats(path: string): Promise<VehicleSeatLabel[]> {
	const blueprint = window.editor.fbdMan.getPartitionByName(path);
	if (!blueprint) return [];
	const vehicle = await readVehicle(blueprint);
	return vehicle.seats.map((seat, index) => ({
		index,
		order: seat.order,
		name: 'Seat ' + (index + 1),
		antEntryId: seat.entry.instance.fields.antEntryId?.enumValue || '',
		antEntryEnumeration: referenceName(seat.entry.instance.fields.antEntryEnumeration?.value)
	}));
}

// The level record of a placed vehicle spawner, and the spawner values that belong to it, not to the definition.
export async function readSpawner(objectGuid: string): Promise<{ owner: Target; values: VehicleValue[] } | null> {
	const object = window.editor.getGameObjectByGuidStr(objectGuid);
	const ref = object?.originalRef;
	// Empty for a vehicle that the author placed.
	if (!ref || ref.instanceGuid.isEmpty()) return null;
	const partition =
		window.editor.fbdMan.getPartition(ref.partitionGuid) ||
		window.editor.fbdMan.registerPartition(
			ref.partitionGuid.toString(),
			ref.partitionGuid,
			ref.instanceGuid.toString()
		);
	await partition.data;
	const instance = partition.getInstance(ref.instanceGuid);
	if (!instance) return null;
	const owner = { partition, instance };
	return {
		owner,
		values: valuesOf(owner, [
			['Team', ['Team']],
			['Enabled', ['Enabled']],
			['Auto spawn', ['AutoSpawn']],
			['Initial auto spawn', ['InitialAutoSpawn']],
			['Initial spawn delay', ['InitialSpawnDelay']],
			['Spawn delay', ['SpawnDelay']],
			['Max count', ['MaxCount']],
			['Max simultaneous', ['MaxCountSimultaneously']],
			['Max simultaneous of type', ['TotalCountSimultaneouslyOfType']],
			['Locked team', ['LockedTeam']],
			['Time until abandoned', ['TimeUntilAbandoned']],
			['Wreck duration', ['WreckDuration']]
		])
	};
}
