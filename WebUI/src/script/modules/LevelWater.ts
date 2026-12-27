import Vue from 'vue';
import ServerEditCommand from '@/script/commands/ServerEditCommand';
import { onGameplayPush, request } from '@/script/modules/Gameplay';
import type { OutlinePoint } from '@/script/modules/OutlineEditor';
import { errorText } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';

export interface Water {
	id: number;
	// A key of ProjectLevel.WATER_LOOKS in Lua.
	look: string;
	height: number;
	// The corners as x and z. Without it the water is a sea around the whole level.
	outline?: [number, number][];
	// What differs from the look: a linear color, how many meters deep the ground can be seen, and how steep the waves are.
	color?: number[];
	clarity?: number;
	waves?: number;
}

interface WaterState {
	// The water of the level itself stays.
	level: boolean;
	waters: Water[];
}

interface WaterReply {
	water: WaterState;
	hasLevelWater: boolean;
	making: boolean;
	// The clarity of each look that has one.
	clarity: Record<string, number>;
	error?: string;
}

export const levelWater = Vue.observable({
	state: null as WaterState | null,
	hasLevelWater: false,
	// The server makes the water of the last change.
	making: false,
	clarity: {} as Record<string, number>,
	error: ''
});

function stateOf({ level, waters }: WaterState): WaterState {
	return {
		level,
		waters: asList<Water>(waters).map((water) => ({
			...water,
			outline: water.outline && asList(water.outline).map((corner) => asList<number>(corner) as [number, number]),
			color: water.color && asList<number>(water.color)
		}))
	};
}

function receive({ water, hasLevelWater, making, clarity, error }: WaterReply) {
	levelWater.state = stateOf(water);
	levelWater.hasLevelWater = hasLevelWater;
	levelWater.making = making;
	levelWater.clarity = clarity;
	if (error) levelWater.error = error;
}

onGameplayPush('water', receive);

export async function loadWater() {
	receive(await request<WaterReply>('water'));
}

// A change of one value on the server, which refuses it when before is no longer the value.
interface Change<T> {
	before?: T;
	after?: T;
}

function change<T>(name: string, op: string, first: () => Change<T>) {
	levelWater.error = '';
	const command = new ServerEditCommand<Change<T>>(
		name,
		() => request<Change<T>>(op, { ...first() }),
		({ before, after }, undo) => request(op, undo ? { before: after, after: before } : { before, after }),
		(error) => (levelWater.error = errorText(error))
	);
	window.editor.execute(command);
	return command.reply;
}

export function keepLevelWater(after: boolean) {
	change('Change the water of the level', 'setLevelWater', () => ({ before: levelWater.state!.level, after }));
}

/** Resolves to the id of the new water. */
export async function addWater(name: string, water: Omit<Water, 'id'>) {
	const { after } = await change(name, 'setWater', () => ({ after: water as Water }));
	return after!.id;
}

const waterWith = (id: number) => levelWater.state!.waters.find((water) => water.id === id);

export function editWater(name: string, id: number, values: Partial<Water>) {
	change(name, 'setWater', () => {
		const before = waterWith(id)!;
		return { before, after: { ...before, ...values } };
	});
}

export function removeWater(id: number) {
	change('Remove water', 'setWater', () => ({ before: waterWith(id) }));
}

/** The height at which a lake fills its outline without running over, or at which a sea is just below the ground. */
export async function fittingHeight(outline?: [number, number][]) {
	return (await request<{ height: number }>('waterHeight', { outline })).height;
}

export const cornersOf = (points: OutlinePoint[]) => points.map(({ x, z }) => [x, z] as [number, number]);
export const pointsOf = (corners: [number, number][]) => corners.map(([x, z]) => ({ x, z }));
