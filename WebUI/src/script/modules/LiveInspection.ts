import Vue from 'vue';
import { signals } from './Signals';
import type { GameObject } from '@/script/types/GameObject';
import { inEngine, on } from '@/script/modules/VEXT';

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
// unsupported or unavailable. A pinned draw belongs to a document and outlives selection changes.
export interface DrawReply {
	target: DrawTarget;
	status: string;
	pinned: boolean;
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
	// Game ticks per second.
	tickrate: number;
	snapshot: any;
}

export const live = Vue.observable({
	native: inEngine,
	selection: [] as string[],
	// The selected objects. objects keeps every object read since the level loaded, by guid.
	models: null as readonly SelectedObject[] | null,
	objects: {} as Readonly<Record<string, SelectedObject>>,
	draw: null as DrawReply | null,
	players: null as readonly LivePlayer[] | null,
	snapshot: null as AnimationReply | null
});

let drawRequest = 0;

export function models(guids: string[] = live.selection) {
	if (!live.native) return;
	window.vext.SendEvent('LiveModels', guids);
}

// The engine captures one draw at a time. A new request replaces the pending one.
export function inspectDraw(target: DrawTarget, pinned = false) {
	if (!live.native) {
		live.draw = Object.freeze({ target, status: 'unavailable', pinned });
		return;
	}
	drawRequest++;
	live.draw = Object.freeze({ target, status: 'pending', pinned });
	window.vext.SendEvent('LiveDraw', { ...target, request: drawRequest });
}

export function cancelDraw() {
	if (live.draw?.status !== 'pending') return;
	window.vext.SendEvent('LiveDrawCancel', null);
	live.draw = null;
}

export function players() {
	if (!live.native) return;
	window.vext.SendEvent('LivePlayers', null);
}

export function snapshotPlayer(playerId?: number) {
	if (!live.native) return;
	window.vext.SendEvent('LiveAnimation', { playerId });
}

function updateSelection() {
	live.selection = window.editor.selectionGroup.selectedGameObjects.map((go: GameObject) => go.guid.toString());
	if (live.draw && !live.draw.pinned && !live.selection.includes(live.draw.target.guid)) {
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

on('LiveInspection', ({ kind, data: value }: { kind: string; data: any }) => {
	if (kind === 'models') {
		const objects = list<SelectedObject>(value).map((object) =>
			Object.freeze({
				...object,
				entityTypes: list(object.entityTypes),
				models: list(object.models).map((model) => ({ ...model, slots: list(model.slots) }))
			})
		);
		const byGuid = { ...live.objects };
		for (const object of objects) byGuid[object.guid] = object;
		live.objects = Object.freeze(byGuid);
		// A document reads its own object, which need not be selected.
		if (objects.every((object) => live.selection.includes(object.guid))) live.models = Object.freeze(objects);
	} else if (kind === 'draw') {
		// A reply for a request that was replaced or cancelled meanwhile.
		if (!live.draw || live.draw.status !== 'pending' || value.request !== drawRequest) return;
		live.draw = Object.freeze({ ...live.draw, status: value.status, result: value.result });
	} else if (kind === 'players') {
		live.players = Object.freeze(list<LivePlayer>(value));
	} else if (kind === 'animation') {
		live.snapshot = Object.freeze(value);
	} else if (kind === 'level') {
		live.models = null;
		live.objects = {};
		live.draw = null;
		live.players = null;
		live.snapshot = null;
	}
});

// Deselecting emits its signal before the object leaves the selection group, so read the group afterwards.
signals.selectedGameObject.connect(() => Promise.resolve().then(updateSelection));
signals.deselectedGameObject.connect(() => Promise.resolve().then(updateSelection));
