import Vue from 'vue';
import { gameplay, request, runOp } from './Gameplay';
import type { GameplayTarget, OpReply, RecordRef } from './Gameplay';
import { errorText } from './Utils';
import { asList } from './VEXT';

// The state that an effect document shares with its Details window: the effect's records and the selected row.

// A game record with its plain fields.
export interface EffectRecord extends RecordRef {
	type: string;
	values: Record<string, any>;
}

export interface Processor extends EffectRecord {
	// What gives the processor its value: a curve, a range or a shape.
	pre?: EffectRecord;
}

export interface Emitter {
	name: string;
	template: EffectRecord;
	processors: Processor[];
	mesh?: string;
	// The emitters that its particles start.
	children: Emitter[];
	// Its particles have no size in the game. They only keep its light on.
	onlyLight: boolean;
}

export interface EffectComponent extends EffectRecord {
	emitter?: Emitter;
}

export interface Effect {
	effect: RecordRef;
	name: string;
	// The name an author gave it.
	title?: string;
	// Made in this project.
	isNew: boolean;
	object: EffectRecord;
	components: EffectComponent[];
}

export interface EffectDocumentState {
	target: GameplayTarget;
	// null while the records are read, and when they cannot be.
	effect: Effect | null;
	error: string;
	// The place of the selected row, see effectRows.
	selected: string;
	// Edits change every use of the effect, also when it was opened from a weapon.
	everywhere: boolean;
	// Edits without an answer yet. effect shows them, and is read again after the last one.
	waiting: number;
}

export interface EffectEdit {
	record: RecordRef;
	field: string;
	value: unknown;
	// The template that the game has to build again to show the change.
	template?: RecordRef;
}

const states: Record<string, EffectDocumentState> = Vue.observable({});
// The changes that each effect was last read with.
const readWith = new Map<EffectDocumentState, unknown>();

// Every view of an effect shares one state.
export function effectDocument(target: GameplayTarget): EffectDocumentState {
	const key = (target.instance + '/' + (target.placement || '')).toLowerCase();
	if (!states[key]) {
		Vue.set(states, key, { target, effect: null, error: '', selected: '', everywhere: false, waiting: 0 });
	}
	states[key].target = target;
	return states[key];
}

function readEmitter(emitter: Emitter): Emitter {
	return {
		...emitter,
		processors: asList<Processor>(emitter.processors),
		children: asList<Emitter>(emitter.children).map(readEmitter)
	};
}

// Reads the records again after a change of the project.
export async function refreshEffect(document: EffectDocumentState) {
	const { changes } = gameplay;
	if (document.waiting || readWith.get(document) === changes) return;
	readWith.set(document, changes);
	const { partition, instance, use } = document.target;
	try {
		const reply = await request<Effect>('effect', {
			effect: { partition, instance },
			weapon: use?.weapon,
			place: use?.place
		});
		if (document.waiting || readWith.get(document) !== changes) return;
		const components = asList<EffectComponent>(reply.components).map((component) =>
			component.emitter ? { ...component, emitter: readEmitter(component.emitter) } : component
		);
		document.effect = Object.freeze({ ...reply, components });
		document.error = '';
	} catch (error) {
		if (document.waiting || readWith.get(document) !== changes) return;
		document.effect = null;
		document.error = errorText(error);
	}
}

function scopeOf(document: EffectDocumentState) {
	const { kind, path, use } = document.target;
	const args = { kind, path, effect: document.effect!.effect };
	if (!use) return args;
	const scoped = { ...args, kind: 'weapon', path: use.path };
	return document.everywhere ? scoped : { ...scoped, weapon: use.weapon, place: use.place };
}

// The records below node with the new values.
function withEdits(node: any, edits: EffectEdit[]): any {
	if (Array.isArray(node)) return node.map((item) => withEdits(item, edits));
	if (!node || typeof node !== 'object') return node;
	const copy: any = {};
	for (const key of Object.keys(node)) {
		copy[key] = key === 'values' ? { ...node.values } : withEdits(node[key], edits);
	}
	for (const { record, field, value } of edits) {
		if (copy.values && record.instance === node.instance) copy.values[field] = value;
	}
	return copy;
}

// The History shows label. A refusal is shown in the document.
export async function editEffect(document: EffectDocumentState, label: string, edits: EffectEdit[]) {
	const sent = edits.map(({ record, field, value, template }) => ({
		partition: record.partition,
		instance: record.instance,
		field,
		value,
		template: template && { partition: template.partition, instance: template.instance }
	}));
	const args = { ...scopeOf(document), edits: sent };
	document.effect = Object.freeze(withEdits(document.effect, edits));
	document.waiting++;
	try {
		return await runOp('Change ' + label, 'editEffect', args);
	} catch {
		return undefined;
	} finally {
		document.waiting--;
		readWith.delete(document);
		refreshEffect(document);
	}
}

export function saveEffect(document: EffectDocumentState, name: string) {
	return runOp<OpReply & { effect: RecordRef }>('Save the effect ' + name, 'saveEffect', {
		...scopeOf(document),
		name
	});
}
