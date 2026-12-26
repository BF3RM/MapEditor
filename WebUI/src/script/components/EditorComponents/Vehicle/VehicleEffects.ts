import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import { nameHash } from '@/script/modules/BlueprintConnections';
import { changeFor } from '@/script/modules/Gameplay';
import { currentValue, guidOf, targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { childOf, fieldSetting } from '@/script/modules/VehicleFields';
import type { VehicleField, VehicleSetting } from '@/script/modules/VehicleFields';
import { recordsOf } from '@/script/modules/VehicleModel';
import type { VehicleModel } from '@/script/modules/VehicleModel';

// The effects of a running engine, the explosion and the lights of a vehicle (ext/Server/VehicleEffects.lua).

export interface VehicleEffect {
	label: string;
	owner: Owner;
	// The field that names the effect.
	field: string;
	// It has a place on the vehicle, which the author can change.
	isPart: boolean;
}

interface Wire {
	SourceEvent: { Id: number };
	Source: RefValue | null;
	Target: RefValue | null;
}

// The parts of a copied vehicle are other records than those of its source, so the changes of the source do not count.
function wiresOf(blueprint: Owner): Wire[] {
	const field = 'EventConnections';
	const change = changeFor(targetOf(blueprint, field));
	if (change) return change.value as Wire[];
	const { length } = valueAt(blueprint.instance, field) as unknown[];
	return Array.from({ length }, (_, i) => {
		const at = (path: string) => valueAt(blueprint.instance, `${field}[${i}].${path}`);
		return {
			SourceEvent: { Id: Number(at('SourceEvent.Id')) },
			Source: at('Source') as RefValue | null,
			Target: at('Target') as RefValue | null
		};
	});
}

// The parts that a wire of the engine starts. The afterburner of a jet and the boost of a car start others.
export function engineEffects({ blueprint, records }: VehicleModel): VehicleEffect[] {
	const engines = recordsOf(records, 'EngineComponentData').map(({ owner }) => guidOf(owner));
	const labels = new Map([
		[nameHash('OnStart'), 'Exhaust'],
		[nameHash('OnBoostStart'), 'Exhaust, boost']
	]);
	const started = new Map<string, string>();
	for (const { SourceEvent, Source, Target } of wiresOf(blueprint)) {
		const label = labels.get(SourceEvent.Id | 0);
		if (label && Target && engines.includes(Source?.instance || '')) started.set(Target.instance, label);
	}
	return recordsOf(records, 'EffectComponentData').flatMap(({ owner }) => {
		const label = started.get(guidOf(owner));
		return label ? [{ label, owner, field: 'Effect', isPart: true }] : [];
	});
}

export function explosionEffect(model: VehicleModel): VehicleEffect | null {
	const body = model.records.find(({ owner }) => owner === model.data)!;
	const explosion = childOf(model, body, 'Explosion');
	return explosion ? { label: 'Explosion', owner: explosion.owner, field: 'DetonationEffect', isPart: false } : null;
}

export interface VehicleLight {
	label: string;
	part: Owner;
	light: Owner;
	isAlwaysOn: boolean;
}

export function lightsOf(model: VehicleModel): VehicleLight[] {
	return recordsOf(model.records, 'LightComponentData').flatMap((part) => {
		const light = childOf(model, part, 'Light');
		if (!light) return [];
		return {
			label: light.type === 'SpotLightEntityData' ? 'Headlight' : 'Lamp',
			part: part.owner,
			light: light.owner,
			isAlwaysOn: !!currentValue(light.owner, 'Visible')
		};
	});
}

export function lightSettings({ light, label }: VehicleLight): VehicleSetting[] {
	const settings: VehicleField[] = [
		{ owner: light, field: 'Intensity', label: 'Brightness', step: 5, min: 0, max: 500, slider: true },
		{ owner: light, field: 'Radius', label: 'Reach', unit: 'm', step: 1, min: 0.1, max: 200, slider: true }
	];
	if (label === 'Headlight') {
		const width = { label: 'Width', unit: '°', step: 1, min: 1, max: 170, slider: true };
		settings.push({ owner: light, field: 'ConeOuterAngle', ...width });
	}
	return settings.map(fieldSetting);
}

export function placeOf(part: Owner) {
	return currentValue(part, 'Transform') as PreviewTransform;
}

// The same place, looking back. A light shines against its own direction.
export function turnedRound({ left, up, forward, trans }: PreviewTransform): PreviewTransform {
	const back = ({ x, y, z }: PreviewTransform['left']) => ({ x: -x, y: -y, z: -z });
	return { left: back(left), up, forward: back(forward), trans };
}
