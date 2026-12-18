import Vue from 'vue';
import { signals } from './Signals';
import type { GameObject } from '@/script/types/GameObject';

// Read-only inspection of the running game: the draw of a selected static model and a player's
// animation controllers. Engine tables are passed on unchanged and frozen, so Vue does not walk them.

export interface LiveSlot {
	index: number; // MeshSubset.materialIndex
	shader: string | null; // authored shader asset name
}

export interface LiveModel {
	instanceId: number;
	indexInBlueprint: number;
	data: { partition: string; instance: string } | null;
	slots: LiveSlot[];
}

export interface SelectedObject {
	guid: string;
	name?: string;
	status: 'ok' | 'missing' | 'noStaticModel';
	entityTypes: string[];
	models: LiveModel[];
}

export interface DrawTarget {
	guid: string;
	instanceId: number;
	slot: number;
	pass?: string;
}

// status is result.status when the engine answered. Without a result: pending, missing, stale,
// unsupported or unavailable.
export interface DrawReply {
	target: DrawTarget;
	status: string;
	result?: any;
}

export interface LivePlayer {
	id: number;
	name: string;
	local: boolean;
	soldier: boolean;
}

export interface AnimationReply {
	playerId: number | null;
	local: boolean;
	subjects: { weapon?: string; vehicle?: string };
	snapshot: any;
}

export const live = Vue.observable({
	native: false,
	selection: [] as string[],
	models: null as readonly SelectedObject[] | null,
	draw: null as DrawReply | null,
	players: null as readonly LivePlayer[] | null,
	snapshot: null as AnimationReply | null
});

let drawRequest = 0;

function native() {
	return (window as any).WebUI;
}

function send(event: string, data: unknown) {
	native().Call('DispatchEventLocal', 'MapEditor:' + event, JSON.stringify(data));
}

export function models() {
	if (!live.native) return;
	send('LiveModels', live.selection);
}

export function inspectDraw(target: DrawTarget) {
	if (!live.native) {
		live.draw = Object.freeze({ target, status: 'unavailable' });
		return;
	}
	drawRequest++;
	live.draw = Object.freeze({ target, status: 'pending' });
	send('LiveDraw', { ...target, request: drawRequest });
}

export function cancelDraw() {
	if (live.draw?.status !== 'pending') return;
	send('LiveDrawCancel', null);
	live.draw = null;
}

export function players() {
	if (!live.native) return;
	send('LivePlayers', null);
}

export function snapshotPlayer(playerId?: number) {
	if (!live.native) return;
	send('LiveAnimation', { playerId });
}

function updateSelection() {
	live.selection = window.editor.selectionGroup.selectedGameObjects.map((go: GameObject) => go.guid.toString());
	if (live.draw && !live.selection.includes(live.draw.target.guid)) {
		cancelDraw();
		live.draw = null;
	}
	if (live.models && live.models.some((object) => !live.selection.includes(object.guid))) {
		live.models = null;
	}
}

// Lua's json.encode writes an empty list as {}.
function list<T>(value: T[] | object): T[] {
	return Array.isArray(value) ? value : [];
}

function receive(kind: string, data: string) {
	const value = JSON.parse(data);
	if (kind === 'models') {
		live.models = Object.freeze(
			list<SelectedObject>(value).map((object) => ({
				...object,
				entityTypes: list(object.entityTypes),
				models: list(object.models).map((model) => ({ ...model, slots: list(model.slots) }))
			}))
		);
	} else if (kind === 'draw') {
		// A reply for a request that was replaced or cancelled meanwhile.
		if (!live.draw || live.draw.status !== 'pending' || value.request !== drawRequest) return;
		live.draw = Object.freeze({ target: live.draw.target, status: value.status, result: value.result });
	} else if (kind === 'players') {
		live.players = Object.freeze(list<LivePlayer>(value));
	} else if (kind === 'animation') {
		live.snapshot = Object.freeze(value);
	} else if (kind === 'level') {
		live.models = null;
		live.draw = null;
		live.players = null;
		live.snapshot = null;
	}
}

if (native()) {
	live.native = true;
	(window as any).__liveInspection = receive;
}

// Deselecting emits its signal before the object leaves the selection group, so read the group afterwards.
signals.selectedGameObject.connect(() => Promise.resolve().then(updateSelection));
signals.deselectedGameObject.connect(() => Promise.resolve().then(updateSelection));
