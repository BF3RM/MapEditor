/**
 * The health states of a static model as EbxEdits records. A part starts in its first state and goes to the next one
 * when its health is used up. An object that starts damaged gets the look of a later state in its first one, because
 * the shapes of the physics (physicsPartInfos) name the states by their position in the list.
 *
 * Paths start at the model. The only import is of types, so that WebUI/tests can compile this file on its own.
 */
import type { IEbxRecordDraft, PathStep } from './StructuralOverrides';

export interface Value {
	path: PathStep[];
	type: string;
	value: any;
}

export interface HealthState {
	health: Value;
	partIndex: Value;
	physicsEnabled: Value;
	canSupportOtherParts: Value;
}

export interface DestructionPart {
	name: string;
	// The healthStates array.
	path: PathStep[];
	states: HealthState[];
	// The healthStateIndex of each physics shape of this part, counted from 0.
	shapes: Value[];
}

/** The network fields of a model that is not destructible in the game. */
export interface NetworkFields {
	count: Value;
	first: Value;
	last: Value;
}

// The game writes this for a state without a mesh and for a part without a network id.
const NONE = 4294967295;

// The editor gives the same health to every object of the level (HealthStatePatcher).
const INDESTRUCTIBLE = 10000000;

const LOOK: (keyof HealthState)[] = ['partIndex', 'physicsEnabled', 'canSupportOtherParts'];

function set({ path, type, value }: Value, next: any): IEbxRecordDraft {
	return { op: 'set', path, type, value: next, stock: value };
}

export function stateNames(part: DestructionPart): string[] {
	const last = part.states.length - 1;
	return part.states.map((_, index) => {
		if (index === 0) return 'Intact';
		if (index === last) return 'Destroyed';
		return last === 2 ? 'Damaged' : 'Damaged ' + index;
	});
}

/** The records that let `part` start in `state`. All of them are stock for state 0. */
export function startIn(part: DestructionPart, state: number): IEbxRecordDraft[] {
	const first = part.states[0];
	const shown = part.states[state];
	return [
		...LOOK.map((name) => set(first[name], shown[name].value)),
		// Without this, a hit would change the part to the state that it already shows.
		set(first.health, state === 0 ? first.health.value : INDESTRUCTIBLE),
		...part.shapes.map((shape) => {
			const swapped = shape.value === state ? 0 : shape.value === 0 ? state : shape.value;
			return set(shape, swapped);
		})
	];
}

/** A part that the game never destroys, and whether these records can change that. */
export function canBecomeDestructible(parts: DestructionPart[], network: NetworkFields | null): boolean {
	return (
		!!network &&
		network.count.value === 0 &&
		network.first.value >>> 0 === NONE &&
		parts.length === 1 &&
		parts[0].states.length === 1
	);
}

/**
 * The records that let an object with one part and one state disappear when it is destroyed. The result has the values
 * of the destructible props of the game: a second state without health and mesh, and one network id.
 */
export function makeDestructible(part: DestructionPart, network: NetworkFields, guid: string): IEbxRecordDraft[] {
	return [
		{
			op: 'add',
			path: part.path,
			element: {
				type: 'HealthStateData',
				guid,
				fields: {
					health: { value: 0 },
					partIndex: { value: NONE },
					physicsEnabled: { value: true },
					copyDamageToBanger: { value: true },
					canSupportOtherParts: { value: false }
				}
			}
		},
		set(network.count, 1),
		set(network.first, 0),
		set(network.last, 0)
	];
}
