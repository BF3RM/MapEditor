/**
 * How the authors arranged the graphs of blueprints. The server keeps it with the project and merges it by item
 * (ext/Server/BlueprintLayouts.lua). A build has none of it.
 */
import Vue from 'vue';
import ServerEditCommand, { queueServerEdit } from '@/script/commands/ServerEditCommand';
import type { NodePosition } from '@/script/modules/AssetGraph';
import type { AddedPin, BlueprintLayout, Position } from '@/script/modules/BlueprintGraph';
import { componentOf } from '@/script/modules/BlueprintGraph';
import { onGameplayPush, request } from '@/script/modules/Gameplay';
import type { GraphComment } from '@/script/modules/Graph';
import { errorText } from '@/script/modules/Utils';
import { asList, inEngine } from '@/script/modules/VEXT';

/**
 * A change without a value removes the item. The id of a node is its graph id, and that of a pin is the graph id of a
 * node that shows only this pin. The automatic layout places a node with `auto`. A place with `kept` comes from the
 * automatic layout too: a drag of another node stored it.
 */
export type LayoutItem =
	| { kind: 'node'; id: string; value?: (Position & { kept?: true }) | { auto: true } }
	| { kind: 'pin'; id: string; value?: AddedPin }
	| { kind: 'comment'; id: string; value?: GraphComment };

interface GraphItems {
	graph: string;
	items: LayoutItem[];
}

interface LayoutReply {
	before: LayoutItem[];
}

export const blueprintLayouts = Vue.observable({
	graphs: {} as Record<string, Record<string, LayoutItem>>,
	error: ''
});

let loading: Promise<void> | null = null;

const keyOf = ({ kind, id }: LayoutItem) => kind + ' ' + id;

const isAutomatic = (item?: LayoutItem) => !item?.value || 'auto' in item.value;

function receive({ graph, items }: GraphItems) {
	const now = { ...blueprintLayouts.graphs[graph] };
	for (const item of asList<LayoutItem>(items)) {
		if (item.value) now[keyOf(item)] = item;
		else delete now[keyOf(item)];
	}
	Vue.set(blueprintLayouts.graphs, graph, Object.freeze(now));
}

function receiveAll(graphs: GraphItems[]) {
	blueprintLayouts.graphs = {};
	asList<GraphItems>(graphs).forEach(receive);
}

onGameplayPush('blueprintLayout', receive);
onGameplayPush('blueprintLayouts', ({ graphs }) => receiveAll(graphs));

/** Loads the layouts of the project once. Pushes keep them current after that. */
export function loadLayouts(): Promise<void> {
	if (!inEngine) return Promise.resolve();
	loading =
		loading ||
		request<{ graphs: GraphItems[] }>('blueprintLayouts').then(
			({ graphs }) => {
				blueprintLayouts.error = '';
				receiveAll(graphs);
			},
			(error) => {
				loading = null;
				blueprintLayouts.error = "Couldn't load the places of the nodes: " + errorText(error);
			}
		);
	return loading;
}

export function layoutOf(graph: string): BlueprintLayout {
	const layout: BlueprintLayout = { positions: {}, pins: {}, comments: [] };
	const items = Object.values(blueprintLayouts.graphs[graph] || {});

	// The server has no order, and the ids of comments grow with time.
	for (const item of items.sort((a, b) => (a.id < b.id ? -1 : 1))) {
		if (item.kind === 'node') {
			layout.positions[item.id] = 'auto' in item.value! ? null : item.value!;
		} else if (item.kind === 'pin') {
			const component = componentOf(item.id);
			layout.pins[component] = [...(layout.pins[component] || []), item.value!];
		} else {
			layout.comments.push({ ...item.value!, members: asList<string>(item.value!.members) });
		}
	}
	return layout;
}

function refuse(error: unknown) {
	loading = null;
	loadLayouts().then(() => (blueprintLayouts.error = errorText(error)));
}

// Shows the changes at once. Returns what sends them. The items to keep are added where the graph has none yet, and the
// server refuses the change when it does not have the items to expect.
function change(
	graph: string,
	changes: LayoutItem[],
	keep: LayoutItem[] = [],
	expect: LayoutItem[] = []
): () => Promise<LayoutReply> {
	blueprintLayouts.error = '';
	const items = blueprintLayouts.graphs[graph] || {};
	const added = keep.filter((item) => isAutomatic(items[keyOf(item)]));
	const before = changes.map((item) => items[keyOf(item)] || ({ kind: item.kind, id: item.id } as LayoutItem));
	receive({ graph, items: [...added, ...changes] });

	if (!inEngine) return () => Promise.resolve({ before });
	return () => request<LayoutReply>('changeBlueprintLayout', { graph, changes, keep: added, expect });
}

/** One History entry. Undo is refused when another author changed one of the items since. */
export function editLayout(graph: string, name: string, changes: LayoutItem[], keep: LayoutItem[] = []) {
	if (!changes.length) return;
	window.editor.execute(
		new ServerEditCommand<LayoutReply>(
			name,
			change(graph, changes, keep),
			({ before }, undo) => (undo ? change(graph, before, [], changes) : change(graph, changes, [], before))(),
			refuse
		)
	);
}

/** A change that belongs to another edit, without a History entry. */
export function addToLayout(graph: string, changes: LayoutItem[]) {
	if (changes.length) queueServerEdit(change(graph, changes)).catch(refuse);
}

/** Gives nodes without a place the one they have now. */
export function keepPlaces(graph: string, nodes: NodePosition[]) {
	const items = blueprintLayouts.graphs[graph] || {};
	const places = nodes.map(keptAt);
	if (places.some((place) => isAutomatic(items[keyOf(place)])))
		queueServerEdit(change(graph, [], places)).catch(refuse);
}

export function nodeAt(id: string, { x, y }: Position): LayoutItem {
	return { kind: 'node', id, value: { x, y } };
}

function placeOf(place: NodePosition): LayoutItem {
	return nodeAt(place.id, place);
}

function keptAt({ id, x, y }: NodePosition): LayoutItem {
	return { kind: 'node', id, value: { x, y, kept: true } };
}

/** The other nodes keep their places, because the automatic layout moves a node that the moved ones cover. */
export function moveNodes(graph: string, places: NodePosition[], nodes: NodePosition[]) {
	const name = places.length === 1 ? 'Move node' : `Move ${places.length} nodes`;
	editLayout(graph, name, places.map(placeOf), nodes.map(keptAt));
}
