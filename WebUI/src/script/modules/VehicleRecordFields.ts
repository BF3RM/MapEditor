import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import { fieldKey } from './Gameplay';
import { targetOf } from './GameplayRecords';
import type { Owner } from './GameplayRecords';
import { propertyHelp } from './PropertyHelp';
import { matcher } from './Utils';
import type { VehicleField } from './VehicleFields';
import type { VehiclePageId } from './VehicleDocumentState';
import { pageOf } from './VehicleModel';
import type { VehicleModel, VehicleRecord } from './VehicleModel';

// Every single value of a vehicle's records, for More settings and All records.

export interface RecordField extends VehicleField {
	key: string;
	// The enum that the value is a member of, and the name of that member.
	enumType?: string;
	enumValue?: string;
	// The game never reads it.
	isUnread: boolean;
}

export interface RecordGroup {
	record: VehicleRecord;
	// The seat that has it, the wreck or the vehicle.
	part: string;
	title: string;
	fields: RecordField[];
}

const enginesUnread =
	/^(RpmCut|PowerFadeOutRange|LiftForceSpringConstant|LiftForceDampingConstant|AttackAngleMod|StabilizerMod|SPAllowed)$/i;

// The fields that no part of the game reads, though stock vehicles have different values in them.
const unread: Record<string, RegExp> = {
	VehicleConfigData: /^(YawMin|YawMax|UseTurnAroundForce|UseMotorcycleControl|InvertPitchAllowed|Stabilizer\b)/i,
	WheelConfigData:
		/^((Low|Mid|High)Speed|SensitivityRangeScale|EngineBrake.*Factor$|BrakeForce$|HandBrakeForce$|FrictionMoment|Offset\b|PacejkaConfigIndex|RollingResistanceInternalBaseFactor)/i,
	CombustionEngineConfigData: enginesUnread,
	JetEngineConfigData: enginesUnread,
	PropellerEngineConfigData: enginesUnread,
	WingPhysicsData: /^LandingFlapLift/i,
	VehicleEntityData:
		/^(FLIRKeyColor|FLIRValue|ExitSpeedThreshold|ExitCameraSwitchDelay|ExitDirectionSpeedThreshold|EnableGroundmapLighting)/i,
	PlayerEntryComponentData: /^(EntrySpottingSettings|ShowSoldierGearInEntry)/i,
	SoldierEntryComponentData: /^(EntrySpottingSettings|ShowSoldierGearInEntry)/i,
	VehicleExitPointComponentData: /^InheritCameraDirection/i,
	CameraComponentData: /^FieldOfView/i,
	AlternateCameraViewData: /^FLIREnabled/i,
	ChildRotationBodyData: /^AngularMomentumDamping/i,
	MotorbikeData: /^WheelieVelocityForceScale/i,
	WeaponComponentData:
		/^(DamageMultiplier|ReloadTimeMultiplier|LockTimeMultiplier|LockingAcceptanceAngleMultiplier)/i,
	// These need a soldier who holds the weapon.
	WeaponFiringData:
		/^(SupportDelay|DisableZoomOnDeployTime|InflictSelfDamage|DisableReloadWhileSprinting|AbortReloadOnSprint)/i,
	FiringFunctionData:
		/^(WeaponDispersion\.(Crouch|Prone|Jump|Move)|Shot\.SpawnVisualAtWeaponBone|Ammo\.(AmmoPickup|AmmoBag|AutoReplenish)|SelfHealTimeWhenDeployed|UnlimitedAmmoForAI|UsePrimaryAmmo)/i
};

// AngularConstraintMin as Angular constraint min.
function words(name: string) {
	const text = name.replace(/([a-z\d])([A-Z])/g, '$1 $2').replace(/([A-Z])([A-Z][a-z])/g, '$1 $2');
	return text.charAt(0).toUpperCase() + text.slice(1).toLowerCase();
}

function labelOf(path: string) {
	return path
		.split('.')
		.map((part) => words(part.replace(/\[(\d+)\]/g, (_, index) => ' ' + (Number(index) + 1))))
		.join(', ');
}

function titleOf(type: string) {
	return words(type.replace(/(Component|Entity|Config)?Data$/, ''));
}

// A seat uses its AntEntryId only without an AntEntryEnumeration.
function isUnread({ instance }: Owner, type: string, path: string) {
	return !!unread[type]?.test(path) || (path === 'antEntryId' && !!instance.fields.antEntryEnumeration?.value);
}

const maxDepth = 4;

function readFields(owner: Owner, type: string): RecordField[] {
	const found: RecordField[] = [];

	function add(path: string, field: Field<any>, kind?: 'int' | 'bool') {
		const key = fieldKey(targetOf(owner, path));
		const hint = propertyHelp(field.name, field.declaringType);
		const { enumValue } = field;
		found.push({
			key,
			owner,
			field: path,
			label: labelOf(path),
			hint: hint || undefined,
			kind,
			enumType: enumValue === undefined ? undefined : field.type,
			enumValue,
			isUnread: isUnread(owner, type, path)
		});
	}

	function read(path: string, field: Field<any>, depth: number) {
		const { value } = field;
		if (value === null || value === undefined || value instanceof Reference || depth > maxDepth) return;
		if (Array.isArray(value)) value.forEach((item, i) => read(`${path}[${i}]`, item, depth + 1));
		else if (typeof value === 'boolean') add(path, field, 'bool');
		else if (typeof value === 'number') add(path, field, /int/i.test(field.type) ? 'int' : undefined);
		else if (typeof value !== 'object') return;
		else if (typeof value.x === 'number') {
			const axes = ['x', 'y', 'z', 'w'].filter((axis) => typeof value[axis] === 'number');
			axes.forEach((axis) => add(path + '.' + axis, field));
		} else {
			for (const below of Object.values(value)) {
				// A LinearTransform holds vectors, not fields.
				if (below instanceof Field) read(path + '.' + below.name, below, depth + 1);
			}
		}
	}

	for (const field of Object.values(owner.instance.fields)) read(field.name, field, 0);
	return found;
}

function isWreck(model: VehicleModel, record: VehicleRecord): boolean {
	const isBanger = ({ type }: VehicleRecord) => type === 'BangerEntityData';
	if (isBanger(record) || model.records.some((child) => child.parent === record && isBanger(child))) return true;
	return !!record.parent && isWreck(model, record.parent);
}

function partOf(model: VehicleModel, record: VehicleRecord) {
	if (record.seat >= 0) return model.seats[record.seat].name;
	return isWreck(model, record) ? 'Wreck' : 'Vehicle';
}

const groupsOf = new WeakMap<VehicleModel, RecordGroup[]>();

export function recordGroups(model: VehicleModel) {
	let groups = groupsOf.get(model);
	if (!groups) {
		const counts: Record<string, number> = {};
		groups = model.records.map((record) => {
			const title = titleOf(record.type);
			counts[title] = (counts[title] || 0) + 1;
			const isOnly = model.records.filter(({ type }) => type === record.type).length === 1;
			return {
				record,
				part: partOf(model, record),
				title: isOnly ? title : title + ' ' + counts[title],
				fields: readFields(record.owner, record.type)
			};
		});
		const parts = ['Vehicle', ...model.seats.map(({ name }) => name), 'Wreck'];
		groups = parts.flatMap((part) => groups!.filter((group) => group.part === part));
		groupsOf.set(model, groups);
	}
	return groups;
}

// The values of a page, or of a seat of it, that no named setting shows and that the game reads.
export function moreGroups(model: VehicleModel, page: VehiclePageId, seat: number, hidden: string[]) {
	const shown = new Set(hidden);
	return recordGroups(model)
		.filter(({ record }) => pageOf(record) === page && (seat < 0 || record.seat === seat))
		.map((group) => ({
			...group,
			fields: group.fields.filter((field) => !field.isUnread && !shown.has(field.key))
		}))
		.filter(({ fields }) => fields.length);
}

export function searchGroups(groups: RecordGroup[], text: string) {
	const matches = matcher(text);
	return groups
		.map((group) => ({
			...group,
			fields: group.fields.filter(({ label, field }) =>
				matches([group.title, group.record.type, label, field].join(' '))
			)
		}))
		.filter(({ fields }) => fields.length);
}
