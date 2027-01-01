import type { EffectEdit, EffectRecord, Emitter, Processor } from './EffectDocumentState';

// What Details shows of an emitter, and the maths of the values that change over time.

export interface EffectField {
	// The record type and the field.
	type: string;
	field: string;
	label: string;
	unit?: string;
	step?: number;
	min?: number;
	integer?: boolean;
}

export interface FieldGroup {
	label: string;
	fields: EffectField[];
}

// The value of a processor without a curve, range or shape and without a field of its own.
export const constant = 'DefaultValues';

// The game multiplies a processor's field by its curve, range or shape. A field '' has only that.
export const emitterGroups: FieldGroup[] = [
	{
		label: 'Particles',
		fields: [
			{ type: 'SpawnRateData', field: 'SpawnRate', label: 'New particles', unit: 'per s', step: 1, min: 0 },
			{ type: 'UpdateAgeData', field: 'Lifetime', label: 'Particle lifetime', unit: 's', step: 0.05, min: 0.01 },
			{ type: 'SpawnPositionData', field: '', label: 'Starts in' }
		]
	},
	{
		label: 'Motion',
		fields: [
			{ type: 'SpawnSpeedData', field: 'Speed', label: 'Start speed', unit: 'm/s', step: 0.1 },
			{ type: 'SpawnDirectionData', field: constant, label: 'Direction', step: 0.05 },
			{ type: 'GravityData', field: 'Gravity', label: 'Gravity', unit: 'm/s2', step: 0.1 },
			{ type: 'AirResistanceData', field: 'DragFactor', label: 'Air resistance', step: 0.1, min: 0 },
			{ type: 'LocalForceData', field: 'LocalForce', label: 'Push', unit: 'm/s2', step: 0.1 },
			{ type: 'TurbulanceData', field: 'Intensity', label: 'Turbulence', step: 0.05, min: 0 },
			{ type: 'SpawnRotationData', field: 'Rotation', label: 'Start rotation', step: 0.1 },
			{ type: 'SpawnRotationSpeedData', field: 'RotationSpeed', label: 'Rotation speed', step: 0.1 }
		]
	},
	{
		label: 'Appearance',
		fields: [
			{ type: 'SpawnSizeData', field: 'Size', label: 'Size', unit: 'm', step: 0.01, min: 0 },
			{ type: 'UpdateSizeData', field: '', label: 'Size later' },
			{ type: 'UpdateSizeXData', field: '', label: 'Width' },
			{ type: 'UpdateSizeYData', field: '', label: 'Height' },
			{ type: 'UpdateColorData', field: constant, label: 'Color' },
			{ type: 'UpdateTransparencyData', field: '', label: 'Opacity' },
			{ type: 'SpawnAnimationData', field: 'AnimationSpeed', label: 'Picture speed', step: 0.1, min: 0 }
		]
	},
	{
		label: 'Fade',
		fields: [
			{ type: 'EmitterTemplateData', field: 'CullFadeNearDistance', label: 'Near distance', unit: 'm', step: 0.1, min: 0 },
			{ type: 'EmitterTemplateData', field: 'CullFadeNearRange', label: 'Near length', unit: 'm', step: 0.1, min: 0 },
			{ type: 'EmitterTemplateData', field: 'CullFadeFarDistance', label: 'Far distance', unit: 'm', step: 0.1, min: 0 },
			{ type: 'EmitterTemplateData', field: 'CullFadeFarRange', label: 'Far length', unit: 'm', step: 0.1, min: 0 }
		]
	}
];

// The author's words for the plain fields of the ranges and shapes.
export const shapeLabels: Record<string, string> = {
	Dimensions: 'Box size',
	Pivot: 'Center',
	Radius: 'Radius',
	Scale: 'Stretch'
};

export interface FoundField {
	info: EffectField;
	processor: Processor;
}

export function fieldsOf(emitter: Emitter, group: FieldGroup): FoundField[] {
	const records: Processor[] = [emitter.template, ...emitter.processors];
	return group.fields.flatMap((info) =>
		records
			.filter(({ type, pre }) => type === info.type && (info.field || pre))
			.map((processor) => ({ info, processor }))
	);
}

// The members of EmittableField.
const fixed = [0, 1];
const particleClock = 2;
const emitterClock = 3;

// What a curve of a processor runs over.
export function clockOf({ values }: Processor) {
	if (values.EvaluatorInput === particleClock) return 'Over the life of a particle';
	return values.EvaluatorInput === emitterClock ? 'Over the length of the emitter' : '';
}

export function isFixed({ values }: Processor) {
	return fixed.includes(values.EvaluatorInput);
}

export interface Cubic {
	x: number;
	y: number;
	z: number;
	w: number;
}

export interface Colour {
	x: number;
	y: number;
	z: number;
}

export function cubicAt({ x, y, z, w }: Cubic, t: number) {
	return ((x * t + y) * t + z) * t + w;
}

// The times of the points that the author drags.
export const curveTimes = [0, 1 / 3, 2 / 3, 1];

// The cubic through the values at curveTimes.
export function cubicThrough([a, b, c, d]: number[]): Cubic {
	return {
		x: (-9 * a + 27 * b - 27 * c + 9 * d) / 2,
		y: (18 * a - 45 * b + 36 * c - 9 * d) / 2,
		z: (-11 * a + 18 * b - 9 * c + 2 * d) / 2,
		w: a
	};
}

function clamp(value: number, low: number, high: number) {
	return Math.min(high, Math.max(low, value));
}

// How much of Color0 a PolynomialColorInterpData shows. The rest is Color1.
function mixAt({ values }: EffectRecord, t: number) {
	return clamp(cubicAt(values.Coefficients, t), 0, 1);
}

export function colourAt(record: EffectRecord, t: number): Colour {
	const { Color0: first, Color1: second } = record.values;
	const mix = mixAt(record, t);
	return {
		x: second.x + (first.x - second.x) * mix,
		y: second.y + (first.y - second.y) * mix,
		z: second.z + (first.z - second.z) * mix
	};
}

export function cssColour({ x, y, z }: Colour) {
	const peak = Math.max(1, x, y, z);
	const byte = (value: number) => Math.round(255 * Math.pow(clamp(value / peak, 0, 1), 1 / 2.2));
	return `rgb(${byte(x)}, ${byte(y)}, ${byte(z)})`;
}

// The smallest and the largest value that a random range gives a field.
export function rangeOf(value: number, { values }: EffectRecord): [number, number] {
	return [value * values.Min, value * values.Max];
}

export function rangeEdits({ info, processor }: FoundField, [low, high]: [number, number]): EffectEdit[] {
	const edits: EffectEdit[] = [];
	let value = processor.values[info.field];
	if (!value) {
		value = 1;
		edits.push({ record: processor, field: info.field, value });
	}
	return edits.concat([
		{ record: processor.pre!, field: 'Min', value: low / value },
		{ record: processor.pre!, field: 'Max', value: high / value }
	]);
}
