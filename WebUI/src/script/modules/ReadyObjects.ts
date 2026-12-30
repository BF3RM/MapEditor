import Vue from 'vue';
import ServerEditCommand from '@/script/commands/ServerEditCommand';
import { onGameplayPush, request, settleGameplayEdits } from './Gameplay';
import { settleLevelConnections } from './LevelConnections';
import type { OutlinePoint } from './OutlineEditor';
import { definitions, hasSet } from './ReadyDefinitions';
import { signals } from './Signals';
import { errorText } from './Utils';
import { asList, inEngine } from './VEXT';

/** A connection to another object. The delay is in seconds. */
export interface ReadyLink {
	output: string;
	target: string;
	action: string;
	delay: number;
}

/** One of the ready-made objects of the project. ReadyObjects.lua keeps them and explains the fields. */
export interface ReadyObject {
	id: string;
	type: string;
	name: string;
	/** What the author should know about it in the open mode. */
	hint?: string;
	parent?: string;
	modes: string[];
	v: Record<string, string | number | boolean | number[]>;
	x: number;
	y: number;
	z: number;
	rot: number;
	points?: OutlinePoint[];
	links: ReadyLink[];
}

interface Problem {
	id?: string;
	text: string;
	/** The text of the button that repairs it with the action. */
	fix?: string;
	action?: string;
}

interface Reply {
	mode: string;
	newMap: boolean;
	modes: string[];
	modeNames: Record<string, string>;
	objects: ReadyObject[];
	problems: Problem[];
	nextLetter: string;
	nextStation: string;
	pictures: Record<string, string>;
}

interface Change {
	id: string;
	before: ReadyObject[];
	after: ReadyObject[];
}

const ACTIONS = {
	place: 'Place object',
	copy: 'Copy object',
	delete: 'Delete object',
	edit: 'Edit object',
	spawns: 'Add spawns',
	fix: 'Fix problem'
};

// Meters to a flag or base that a new object joins, and to the selected one, as in ReadyObjects.lua.
const JOIN_DISTANCE = 40;
const JOIN_DISTANCE_SELECTED = 70;

export const ready = Vue.observable({
	/** The open game mode, and all of the map. */
	mode: '',
	modes: [] as string[],
	modeNames: {} as Record<string, string>,
	/** Whether the map was made with New Map. */
	newMap: false,
	/** Of all modes. */
	objects: [] as ReadyObject[],
	problems: [] as Problem[],
	/** The first letter that no flag has. Empty when all are in use. */
	nextLetter: '',
	/** The same for a station of Rush, such as "5 A". */
	nextStation: '',
	/** The asset whose picture a type shows. */
	pictures: {} as Record<string, string>,
	selected: '',
	/** The output waiting for a target in the view or Outliner. */
	output: '',
	graphOpen: false,
	/** The object whose spawn protection Details should open. */
	protection: '',
	error: ''
});

/** The objects of the open mode. */
export function currentObjects() {
	return ready.objects.filter(inMode);
}

export function inMode(item: ReadyObject) {
	return item.modes.includes(ready.mode);
}

/** The game modes of this map that can have the type, and their text. */
export function modesOf(type: string) {
	return (ready.newMap && definitions[type].newMap) || definitions[type];
}

export function supports(type: string, mode: string) {
	return modesOf(type).modes.test(mode);
}

export function selectedObject() {
	return ready.objects.find((item) => item.id === ready.selected);
}

export function selectReady(id: string) {
	ready.output = '';
	ready.protection = '';
	window.editor.DeselectAll();
	ready.selected = id;
}

/** Waits for a target of the object's first output. */
export function startLink(item: ReadyObject) {
	selectReady(item.id);
	ready.output = Object.keys(definitions[item.type].outputs!)[0];
}

/** What a connection from the selected object can make this one do. */
export function linkTarget(item: ReadyObject) {
	return item.id !== ready.selected && inMode(item) && definitions[item.type].actions;
}

/** Connects the object while an output waits for a target, and else selects it. */
export function pickReady(item: ReadyObject) {
	if (!ready.output) return selectReady(item.id);

	const actions = linkTarget(item);
	if (!actions) return;

	const source = selectedObject()!;
	const link = { output: ready.output, target: item.id, action: Object.keys(actions)[0], delay: 0 };
	ready.output = '';
	editReady(source, { links: [...source.links, link] });
}

/** Repairs one of the problems. */
export function repair(id: string, action: string) {
	if (action === 'connect') startLink(ready.objects.find((object) => object.id === id)!);
	else changeReady('fix', { objectId: id, fix: action });
}

export function modeName(mode: string) {
	return ready.modeNames[mode] || mode;
}

function receive(reply: Reply) {
	ready.mode = reply.mode;
	ready.newMap = reply.newMap;
	ready.modes = asList<string>(reply.modes);
	ready.modeNames = reply.modeNames;
	ready.objects = asList<ReadyObject>(reply.objects).map((item) => ({
		...item,
		modes: asList<string>(item.modes),
		links: asList<ReadyLink>(item.links),
		points: item.points && asList<OutlinePoint>(item.points)
	}));
	ready.problems = asList<Problem>(reply.problems);
	ready.nextLetter = reply.nextLetter;
	ready.nextStation = reply.nextStation;
	ready.pictures = reply.pictures;
	ready.error = '';
	const selected = selectedObject();
	if (!selected) ready.selected = '';
	if (!selected || !inMode(selected)) ready.output = '';
}

function refused(error: unknown) {
	ready.error = errorText(error);
}

function load() {
	if (inEngine) request<Reply>('readyObjects').then(receive, refused);
}

onGameplayPush('readyObjects', receive);
signals.levelLoaded.connect(load);
signals.editor.Ready.connect(load);
signals.selectedGameObject.connect(() => {
	ready.output = '';
	ready.selected = '';
});

/** Saves the project and loads it in another game mode. */
export async function openReadyMode(mode: string) {
	try {
		await Promise.all([settleLevelConnections(), settleGameplayEdits()]);
		await request('readyMode', { mode });
	} catch (error) {
		refused(error);
	}
}

/** One entry of the History. The server makes the change and answers with the objects before and after it. */
export function changeReady(action: keyof typeof ACTIONS, args: Record<string, unknown>) {
	ready.error = '';
	const command = new ServerEditCommand<Change>(
		ACTIONS[action],
		() => request<Change>('editReadyObject', { action, ...args }),
		({ before, after }, undo) =>
			request('restoreReadyObjects', {
				before: asList(undo ? after : before),
				after: asList(undo ? before : after)
			}),
		refused
	);
	window.editor.execute(command);

	if (action === 'edit' || action === 'delete') return;
	command.reply.then(
		({ id }) => {
			selectReady(id);
			if (args.protection) ready.protection = id;
		},
		() => undefined
	);
}

/** Sends only what changes. The settings in v that it leaves out stay. */
export function editReady(item: ReadyObject, values: Partial<ReadyObject>) {
	changeReady('edit', { objectId: item.id, ...values });
}

export function copyReady(item: ReadyObject) {
	const { id, x, y, z, rot } = item;
	changeReady('copy', { objectId: id, x: x + 5, y, z: z + 5, rot });
}

/** The flag or base that a new object at this place joins: the nearest one, or the selected one also farther away. */
export function ownerAt(x: number, z: number) {
	const selected = [ready.selected, selectedObject()?.parent];
	let distance = JOIN_DISTANCE;
	let nearest: ReadyObject | undefined;

	for (const item of currentObjects()) {
		if (!hasSet(item.type)) continue;

		const meters = Math.hypot(item.x - x, item.z - z);
		if (selected.includes(item.id) && meters < JOIN_DISTANCE_SELECTED) return item;
		if (meters < distance) {
			distance = meters;
			nearest = item;
		}
	}
	return nearest;
}
