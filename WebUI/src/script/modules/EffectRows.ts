import type { Effect, EffectComponent, Emitter, Processor } from './EffectDocumentState';

// The timed parts of an effect, as the engine plays them (EffectEntity::update, EmitterInstance::processEmittablePost).

export interface EffectRow {
	// The place in the effect, such as 2 or 2.0 for the first emitter below it. It stays the same in a copy.
	key: string;
	label: string;
	depth: number;
	component: EffectComponent;
	emitter: Emitter | null;
	// It has the settings of the emitter.
	sends: boolean;
	// It has the settings of the emitter's point light.
	light: boolean;
	// Seconds from the start of the effect.
	start: number;
	// Seconds that it sends out particles or shines, 0 until the effect stops.
	length: number;
	// Seconds that the last particle stays after that.
	tail: number;
	repeats: boolean;
	// It stops after this number of frames instead of a time, or 0.
	frames: number;
}

export function processorOf(emitter: Emitter, type: string): Processor | undefined {
	return emitter.processors.find((processor) => processor.type === type);
}

// fx/ambient/generic/firesmoke/em_smoke_m_01 shows as Smoke m 01. A copy has its own guid after a #.
function emitterName(name: string) {
	const words = name
		.replace(/[#@].*$/, '')
		.split('/')
		.pop()!
		.replace(/^(em|fx|e)_/i, '')
		.replace(/_/g, ' ');
	return words.charAt(0).toUpperCase() + words.slice(1);
}

function hasLight(emitter: Emitter) {
	return !!emitter.template.values.ActAsPointLight;
}

function emitterRows(component: EffectComponent, emitter: Emitter, key: string, depth: number, start: number) {
	const { values } = emitter.template;
	const speed = values.TimeScale || 1;
	const life = processorOf(emitter, 'UpdateAgeData')?.values.Lifetime || 0;
	const row: EffectRow = {
		key,
		label: emitterName(emitter.name),
		depth,
		component,
		emitter,
		sends: true,
		light: emitter.onlyLight,
		start,
		length: values.Lifetime / speed,
		tail: values.KillParticlesWithEmitter || emitter.onlyLight ? 0 : life / speed,
		repeats: !!values.RepeatParticleSpawning,
		frames: values.LifetimeFrameCount || 0
	};
	const rows = [row];
	if (hasLight(emitter) && !emitter.onlyLight) {
		rows.push({
			...row,
			key: key + '.light',
			label: 'Light',
			depth: depth + 1,
			sends: false,
			light: true,
			tail: 0
		});
	}
	emitter.children.forEach((child, index) => {
		rows.push(...emitterRows(component, child, key + '.' + index, depth + 1, start));
	});
	return rows;
}

// Leaves out the words that most emitters of the effect have in their names.
function shortenLabels(rows: EffectRow[]) {
	const wordsOf = (row: EffectRow) => row.label.split(' ');
	const emitters = rows.filter(({ sends }) => sends);
	const counts = new Map<string, number>();
	emitters.forEach((row) => new Set(wordsOf(row)).forEach((word) => counts.set(word, (counts.get(word) || 0) + 1)));
	emitters.forEach((row) => {
		const rest = wordsOf(row).filter((word) => counts.get(word)! <= emitters.length / 2);
		if (rest.some((word) => /[a-z]{2}/i.test(word))) row.label = rest.join(' ');
	});
	return rows;
}

const componentLabels: Record<string, string> = {
	SoundEffectEntityData: 'Sound',
	VisualEnvironmentEffectEntityData: 'Screen colours'
};

export function effectRows({ object, components }: Effect): EffectRow[] {
	const delay = object.values.StartDelay || 0;
	const rows = components.flatMap((component, index) => {
		const key = String(index);
		const start = delay + (component.values.StartDelay || 0);
		if (component.emitter) return emitterRows(component, component.emitter, key, 0, start);
		return [
			{
				key,
				label: componentLabels[component.type] || component.type.replace(/EntityData$/, ''),
				depth: 0,
				component,
				emitter: null,
				sends: false,
				light: false,
				start,
				length: component.values.Lifetime || 0,
				tail: 0,
				repeats: false,
				frames: 0
			}
		];
	});
	return shortenLabels(rows);
}
