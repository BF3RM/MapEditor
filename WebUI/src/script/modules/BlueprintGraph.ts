import type { BlueprintMember } from '@/script/modules/BlueprintMembers';
import type { GraphComment, GraphEdge, GraphNode, GraphPin, PinRef } from '@/script/modules/Graph';
import { propertyHelp } from '@/script/modules/PropertyHelp';
import type Instance from '@/script/types/ebx/Instance';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import { normalizeFieldName } from '@/script/types/ebx/Field';
import { typedTable } from '@/script/types/GameObject';
import { Guid } from '@/script/types/Guid';
import { plainValue } from '@/script/modules/ListValues';
import { addToTree, isNewRecord, treeValue } from '@/script/modules/StructuralOverrides';
import type { IEbxRecord, PathStep } from '@/script/modules/StructuralOverrides';
import { hashName, idOf as fieldId, nameHash } from '@/script/modules/BlueprintConnections';
import type { BlueprintConnection, BlueprintEbx, ConnectionKind } from '@/script/modules/BlueprintConnections';
import { layoutGraph } from '@/script/modules/GraphLayout';
import eventHashes from '@/data/eventHashes.json';
import entityPins from '@/data/entityPins.json';

export interface BlueprintComponent {
	// Lowercase instance guid. Also the graph node id and the tree row id.
	id: string;
	name: string;
	typeName: string;
	partitionGuid: string;
	instance: Instance | null;
	// Partition guid of the blueprint this component references, for nested blueprints.
	nested: string | null;
	// The interface descriptor. Each of its pins is a node of its own in the graph.
	isInterface?: boolean;
	// Drawn in the graph even without a wire. Other objects wait in the list until they are wired or dragged in.
	drawnUnwired?: boolean;
	// Name of the partition that holds this object, when that is not the one the graph shows.
	outside?: string;
}

// A pin the author added to a component before it has a connection.
export interface AddedPin {
	kind: ConnectionKind;
	direction: 'in' | 'out';
	id: number;
}

export interface Position {
	x: number;
	y: number;
}

// How the authors arranged a graph.
export interface BlueprintLayout {
	// By graph node id. An unwired object is drawn when it has an entry, and the automatic layout places a null.
	positions: Record<string, Position | null>;
	pins: Record<string, AddedPin[]>;
	comments: GraphComment[];
}

type PinIds = Record<ConnectionKind, number[]>;

export interface ComponentPins {
	in: PinIds;
	out: PinIds;
}

export interface PinChoice {
	kind: ConnectionKind;
	id: number;
	label: string;
}

function fieldValue(fields: any, name: string): any {
	const field = fields && fields[name];
	return field instanceof Field ? field.value : undefined;
}

function shortType(typeName: string) {
	return typeName.replace(/EntityData$|ObjectData$|Data$/, '') || typeName;
}

// "EventSplitterEntityData" reads as "Event Splitter".
export function friendlyType(typeName: string) {
	return shortType(typeName).replace(/([a-z0-9])([A-Z])/g, '$1 $2');
}

export function partitionFileName(name: string) {
	return name.slice(name.lastIndexOf('/') + 1);
}

export function idOf(guid: { toString(): string }) {
	return guid.toString().toLowerCase();
}

const guidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// The partition's EBX path, or '' when unknown. A partition registered on demand is named by its
// guid until the level loader registers its path, so WebX's dictionary answers for it meanwhile.
export function partitionPath(partitionGuid: { toString(): string }) {
	const guid = idOf(partitionGuid);
	const name = window.editor.fbdMan.getPartitionName(new Guid(guid));
	if (name && !guidPattern.test(name)) {
		return name;
	}

	const webx = (window as any).webxSource;
	return (webx && webx.pathForPartition(guid)) || '';
}

// The last part of the partition's EBX path, or '' when unknown.
export function fileNameOfPartition(partitionGuid: { toString(): string }) {
	return partitionFileName(partitionPath(partitionGuid));
}

// The section of a component in the list.
export function groupOf(component: BlueprintComponent): string {
	const { typeName, instance, nested } = component;
	if (/^(WorldPart|SubWorld)ReferenceObjectData$/.test(typeName)) return 'Layers';
	if (nested) return 'Prefabs';
	if (!instance || /ComponentData$/.test(typeName)) return 'Components';
	if (isLogic(instance)) return 'Logic';
	return instance.fields.transform ? 'Objects' : 'Other';
}

// An entity without a place in the world, such as a delay or an event gate.
export function isLogic(instance: Instance) {
	if (/^Logic.*ReferenceObjectData$/.test(instance.typeName)) {
		return true;
	}
	return /EntityData$/.test(instance.typeName) && !instance.fields.transform;
}

function describe(instance: Instance, partitionGuid: string): BlueprintComponent {
	const blueprint = fieldValue(instance.fields, 'blueprint');
	const nested = blueprint instanceof Reference ? idOf(blueprint.partitionGuid) : null;
	const nestedName = nested ? fileNameOfPartition(nested) : '';
	const ownName = fieldValue(instance.fields, 'name');

	let name = friendlyType(instance.typeName);
	if (nestedName) {
		name = nestedName;
	} else if (typeof ownName === 'string' && ownName) {
		name = partitionFileName(ownName);
	} else if (instance.typeName === 'HealthStateData') {
		name = 'Health ' + fieldValue(instance.fields, 'health');
	}

	return {
		id: idOf(instance.guid),
		name,
		typeName: instance.typeName,
		partitionGuid,
		instance,
		nested
	};
}

// The blueprint first, then its instances. Connection ends outside the partition that the
// reader could not resolve still get a row, so no wire points at nothing.
export function components(ebx: BlueprintEbx, members: BlueprintMember[] = []): BlueprintComponent[] {
	const partitionGuid = idOf(ebx.partition.guid);
	const root = ebx.blueprint;
	const list: BlueprintComponent[] = [
		{
			id: idOf(root.guid),
			name: fileNameOfPartition(partitionGuid) || friendlyType(root.typeName),
			typeName: root.typeName,
			partitionGuid,
			instance: root,
			nested: null
		}
	];
	const seen = new Set<string>([list[0].id]);
	const objects = new Set<string>();
	for (const element of fieldValue(root.fields, 'objects') || []) {
		if (element.value instanceof Reference) objects.add(idOf(element.value.instanceGuid));
	}

	// An owner graph also holds external endpoints, each in its own partition.
	const partitions = ebx.instancePartitions || {};
	for (const instance of ebx.instances) {
		const id = idOf(instance.guid);
		if (!seen.has(id)) {
			seen.add(id);
			const component = describe(instance, partitions[id] || partitionGuid);
			component.drawnUnwired = objects.has(id) && isLogic(instance);
			if (component.partitionGuid !== partitionGuid) {
				component.outside = fileNameOfPartition(component.partitionGuid) || 'Another partition';
			}
			list.push(component);
		}
	}

	for (const member of members) {
		const id = member.instanceGuid.toLowerCase();
		if (member.removed) {
			const index = list.findIndex((node) => node.id === id);
			if (index > 0) list.splice(index, 1);
		} else if (member.added && !seen.has(id)) {
			seen.add(id);
			list.push({
				id,
				name: friendlyType(member.typeName),
				typeName: member.typeName,
				partitionGuid,
				instance: member.instance || null,
				nested: null,
				drawnUnwired: true
			});
		}
	}

	for (const component of ebx.authored || []) {
		seen.add(component.id);
		list.push({ ...component });
	}

	for (const connection of ebx.connections) {
		for (const end of [connection.source, connection.target]) {
			const id = end.instanceGuid.toLowerCase();
			if (!seen.has(id)) {
				seen.add(id);
				list.push({
					id,
					name: 'Object ' + id.slice(0, 8),
					typeName: 'Unloaded',
					partitionGuid: end.partitionGuid.toLowerCase(),
					instance: null,
					nested: null,
					outside: fileNameOfPartition(end.partitionGuid) || 'Another partition'
				});
			}
		}
	}

	// The interface descriptor is where a blueprint's own inputs and outputs connect.
	const descriptor = fieldValue(root.fields, 'descriptor');
	if (descriptor instanceof Reference) {
		const component = list.find((c) => c.id === idOf(descriptor.instanceGuid));
		if (component) {
			component.name = 'Inputs and outputs';
			component.isInterface = true;
		}
	}

	numberSiblings(list);
	return list;
}

// Same type siblings get a number, so the tree and the graph tell them apart. The first entry is the blueprint.
export function numberSiblings(list: BlueprintComponent[]) {
	const counts: Record<string, number> = {};
	for (const component of list.slice(1)) {
		counts[component.name] = (counts[component.name] || 0) + 1;
	}
	const numbers: Record<string, number> = {};
	for (const component of list.slice(1)) {
		if (counts[component.name] > 1) {
			numbers[component.name] = (numbers[component.name] || 0) + 1;
			component.name += ' ' + numbers[component.name];
		}
	}
}

// A pin of the interface or of an object outside the graph is a node of its own.
export function pinNode(id: string, direction: 'in' | 'out', kind: ConnectionKind, pin: number) {
	return [id, direction, pinKey(kind, pin)].join(':');
}

// The component a graph node shows.
export function componentOf(nodeId: string) {
	const split = nodeId.indexOf(':');
	return split < 0 ? nodeId : nodeId.slice(0, split);
}

export function liveConnections(ebx: BlueprintEbx): BlueprintConnection[] {
	return ebx.connections.filter((connection) => !connection.removed);
}

export function pinKey(kind: ConnectionKind, id: number) {
	return kind + ':' + id;
}

export function parsePin(key: string): { kind: ConnectionKind; id: number } {
	const split = key.indexOf(':');
	return { kind: key.slice(0, split) as ConnectionKind, id: Number(key.slice(split + 1)) };
}

export const kindNames: Record<ConnectionKind, string> = { event: 'Event', property: 'Property', link: 'Link' };

// EventConnectionTargetType by value.
const targetTypes = [
	'Invalid',
	'Client and server',
	'Client',
	'Server',
	'Networked client',
	'Networked client and server'
];

const realmNames: Record<string, GraphNode['realm']> = {
	Client: 'Client',
	Server: 'Server',
	ClientAndServer: 'Both'
};

// Shown in the graph by other means, or bookkeeping that every entity has.
const hiddenFields = new Set([
	'realm',
	'name',
	'blueprint',
	'descriptor',
	'transform',
	'indexInBlueprint',
	'isEventConnectionTarget',
	'isPropertyConnectionTarget'
]);

// A link to field 0 targets the object itself.
export function isSelfLink(kind: ConnectionKind, id: number) {
	return kind === 'link' && id === 0;
}

// hashName falls back to the hex hash when no name is known.
function hasName(id: number) {
	return !/^0x[0-9A-F]+$/.test(hashName(id));
}

function pinHint(kind: ConnectionKind, id: number, defaultValue?: string) {
	const lines = [kindNames[kind] + ' id ' + id + ' (0x' + (id >>> 0).toString(16).toUpperCase() + ')'];
	if (isSelfLink(kind, id)) {
		lines.push('Field 0: the object itself');
	} else if (!hasName(id)) {
		lines.push('Name not in the hash table');
	}
	if (defaultValue !== undefined) {
		lines.push('Default ' + defaultValue);
	}
	return lines.join('\n');
}

// Pins without a known name get a readable placeholder. The pin hint keeps the hash.
function pinLabel(list: GraphPin[], kind: ConnectionKind, id: number) {
	if (isSelfLink(kind, id)) {
		return 'Self';
	}
	if (hasName(id)) {
		return hashName(id);
	}

	const label = 'Unnamed ' + kindNames[kind].toLowerCase();
	const count = list.filter((pin) => pin.label === label || pin.label.startsWith(label + ' ')).length;
	return count ? label + ' ' + (count + 1) : label;
}

function addPin(list: GraphPin[], kind: ConnectionKind, id: number, tracks?: TrackPins) {
	const key = pinKey(kind, id);
	const track = kind === 'property' && tracks?.get(id);
	if (!list.some((pin) => pin.key === key)) {
		list.push({
			key,
			label: track ? track.label : pinLabel(list, kind, id),
			type: kind,
			hint: track ? track.hint + '\n' + pinHint(kind, id) : pinHint(kind, id)
		});
	}
}

// The descriptor's field defaults by field id. The engine stores them as text.
function interfaceDefaults(descriptor: BlueprintComponent | undefined): Record<number, string> {
	const defaults: Record<number, string> = {};
	const list = descriptor && descriptor.instance ? fieldValue(descriptor.instance.fields, 'fields') : null;
	if (!Array.isArray(list)) {
		return defaults;
	}

	for (const element of list) {
		const value = fieldValue(element.value, 'value');
		if (typeof value === 'string' && value) {
			defaults[fieldId(fieldValue(element.value, 'id'))] = value;
		}
	}
	return defaults;
}

function wireHint(connection: BlueprintConnection) {
	const lines = [kindNames[connection.kind] + (connection.index === null ? ', added' : ' slot ' + connection.index)];
	if (connection.targetType !== null) {
		lines.push('Route: ' + (targetTypes[connection.targetType] || connection.targetType));
	}
	return lines.join('\n');
}

function fieldLabel(name: string) {
	return (name[0].toUpperCase() + name.slice(1)).replace(/([a-z0-9])([A-Z])/g, '$1 $2');
}

// Flags that are on unless the author turned them off, so off is worth a mention.
const defaultOnFields = new Set(['playOnCreation', 'enabled']);

const summaryLength = 24;

// Long names keep their last words, which tell assets of one folder apart.
function shortText(text: string) {
	if (text.length <= summaryLength) {
		return text;
	}

	const words = text.split('_');
	let short = words.pop()!;
	if (short.length > summaryLength) {
		return '...' + text.slice(-summaryLength);
	}
	while (words.length && short.length + words[words.length - 1].length < summaryLength) {
		short = words.pop() + '_' + short;
	}
	return '...' + short;
}

// Short text for a scalar value, empty for a set flag, null for anything not worth a summary.
function valueText(field: Field<any>, value: any, partitionGuid: string): string | null {
	if (field.enumValue !== undefined) {
		const name = value === field.value ? field.enumValue : String(value);
		return name.replace(/^[^_]+_/, '');
	}
	if (value === true) {
		return '';
	}
	if (value === false) {
		return defaultOnFields.has(field.name) ? 'false' : null;
	}
	// Handles are runtime ids, and -1 is the usual "none".
	if (typeof value === 'number' && (value === -1 || /Handle$/.test(field.name))) {
		return null;
	}
	if (typeof value === 'number') {
		const text = String(Math.round(value * 1000) / 1000);
		return /(delay|time|duration)$/i.test(field.name) ? text + ' s' : text;
	}
	if (typeof value === 'string' && value) {
		return value;
	}
	if (value instanceof Reference && idOf(value.partitionGuid) !== partitionGuid) {
		return fileNameOfPartition(value.partitionGuid) || null;
	}
	return null;
}

// The first few scalar fields the component's own type declares, with the effective values.
// `full` holds the values that a line shortens, for the node hint.
function nodeValues(
	component: BlueprintComponent,
	overrides: any
): { values: string[]; help: string[]; full: string[] } {
	const instance = component.instance;
	const values: string[] = [];
	const help: string[] = [];
	const full: string[] = [];
	if (!instance || component.nested || component.isInterface) {
		return { values, help, full };
	}

	const own = instance.groups.find((group) => group.typeName === instance.typeName);
	const fields = own ? own.fields : Object.values(instance.fields);
	for (const field of fields) {
		if (values.length === 3) {
			break;
		}
		if (hiddenFields.has(field.name)) {
			continue;
		}

		const override = overrides[field.name];
		const value = override !== undefined && typeof override !== 'object' ? override : field.value;
		const text = valueText(field, value, component.partitionGuid);
		if (text === null) {
			continue;
		}

		const label = fieldLabel(field.name);
		const short = shortText(text);
		values.push(text ? label + ': ' + short : label);
		help.push(propertyHelp(field.name, field.declaringType));
		if (short !== text) {
			full.push(label + ': ' + text);
		}
	}
	return { values, help, full };
}

// The instance's own Realm, where its type has one. Realm_None and unknown values show nothing.
export function nodeRealm(component: BlueprintComponent, overrides: any): GraphNode['realm'] {
	const field = component.instance && component.instance.fields.realm;
	if (!field) {
		return undefined;
	}

	const value = overrides.realm !== undefined ? overrides.realm : field.value;
	const name = typeof value === 'number' ? ['Client', 'Server', 'ClientAndServer'][value] : String(value);
	return name ? realmNames[name.replace(/^Realm_/, '')] : undefined;
}

function nodeHint(component: BlueprintComponent, owner: BlueprintComponent, full: string[]) {
	const lines = [component.typeName, 'Instance ' + component.id];
	if (component.partitionGuid && component.partitionGuid !== owner.partitionGuid) {
		const name = partitionPath(component.partitionGuid);
		lines.push('Partition ' + (name || component.partitionGuid));
	}
	return lines.concat(full).join('\n');
}

const kinds: ConnectionKind[] = ['link', 'event', 'property'];

function noPins(): ComponentPins {
	return { in: { link: [], event: [], property: [] }, out: { link: [], event: [], property: [] } };
}

function addId(list: number[], id: number) {
	if (!list.includes(id)) list.push(id);
}

const typePins: Record<string, ComponentPins> = {};

// The pins an entity type is known to have. The game has no such list, so entityPins.json is generated.
function pinsOfType(typeName: string): ComponentPins {
	if (!typePins[typeName]) {
		const pins = noPins();
		const known = (entityPins as any)[typeName] || {};
		for (const direction of ['in', 'out'] as const) {
			for (const kind of kinds) {
				pins[direction][kind] = ((known[direction] || {})[kind] || []).map(fieldId);
			}
		}
		typePins[typeName] = pins;
	}
	return typePins[typeName];
}

// The pins a blueprint declares in its interface descriptor, as seen from an object that references it.
export function interfacePins(blueprint: Instance, instanceOf: (guid: Guid) => Instance | null): ComponentPins {
	const pins = noPins();
	const reference = fieldValue(blueprint.fields, 'descriptor');
	const descriptor = reference instanceof Reference ? instanceOf(reference.instanceGuid) : null;
	if (!descriptor) {
		return pins;
	}

	const idsIn = (name: string): number[] =>
		(fieldValue(descriptor.fields, name) || []).map((element: Field<any>) =>
			fieldId(fieldValue(element.value, 'id'))
		);
	pins.in.event = idsIn('inputEvents');
	pins.out.event = idsIn('outputEvents');
	pins.in.link = idsIn('inputLinks');
	pins.out.link = idsIn('outputLinks');

	// FieldAccessType: Source 0, Target 1, SourceAndTarget 2.
	for (const element of fieldValue(descriptor.fields, 'fields') || []) {
		const id = fieldId(fieldValue(element.value, 'id'));
		const access = fieldValue(element.value, 'accessType');
		if (access !== 0) pins.in.property.push(id);
		if (access !== 1) pins.out.property.push(id);
	}
	return pins;
}

// Undefined when the referenced blueprint is not loaded.
function knownPins(
	component: BlueprintComponent,
	interfaces: Record<string, ComponentPins>
): ComponentPins | undefined {
	return component.nested ? interfaces[component.nested] : pinsOfType(component.typeName);
}

// The outputs that the tracks of a sequence write, by pin id and in the order of the tracks.
export type TrackPins = Map<number, { label: string; hint: string }>;

export function trackPins(
	list: BlueprintComponent[],
	connections: BlueprintConnection[],
	overrides: (id: string) => any
): Record<string, TrackPins> {
	const byId = new Map(list.map((component) => [component.id, component] as [string, BlueprintComponent]));
	const pins: Record<string, TrackPins> = {};

	for (const { id: sequence, instance } of list) {
		const field = instance && instance.fields.propertyTracks;
		if (!field) continue;

		pins[sequence] = new Map();
		plainValue(field, overrides(sequence).propertyTracks).forEach((track: any, i: number) => {
			const { type, id } = isNewRecord(track)
				? { type: track.type, id: fieldId(track.fields.id?.value || 0) }
				: trackOf(byId.get(idOf(track.instance)), overrides);
			if (!id) return;

			const pin = pins[sequence].get(id);
			// Several tracks can write parts of one output.
			if (pin) {
				pin.hint += ', ' + (i + 1);
				return;
			}
			const name = friendlyType(type.replace(/PropertyTrackData$/, '')) + ' track ' + (i + 1);
			pins[sequence].set(id, { label: hasName(id) ? hashName(id) : name, hint: 'From track ' + (i + 1) });
		});
	}

	for (const { kind, source, target } of connections) {
		const pin = kind === 'property' && pins[source.instanceGuid.toLowerCase()]?.get(source.id);
		const to = byId.get(target.instanceGuid.toLowerCase());
		if (pin && to) pin.hint += '\nGoes to ' + to.name;
	}
	return pins;
}

function trackOf(track: BlueprintComponent | undefined, overrides: (id: string) => any) {
	if (!track || !track.instance) return { type: '', id: 0 };
	const id = treeValue(overrides(track.id).id) ?? fieldValue(track.instance.fields, 'id');
	return { type: track.typeName, id: fieldId(id) };
}

// The pins on one side of an object that the graph does not draw, with the object itself as the first input.
export function undrawnPins(
	component: BlueprintComponent,
	direction: 'in' | 'out',
	interfaces: Record<string, ComponentPins>,
	tracks?: TrackPins
): GraphPin[] {
	const pins = (knownPins(component, interfaces) || noPins())[direction];
	if (direction === 'in') return [headPin(), ...toPins(pins)];
	return toPins(withTracks(pins, tracks), tracks);
}

function withTracks(pins: PinIds, tracks?: TrackPins): PinIds {
	return tracks ? { ...pins, property: [...new Set([...pins.property, ...tracks.keys()])] } : pins;
}

function headPin(): GraphPin {
	return { key: pinKey('link', 0), label: '', type: 'link', hint: pinHint('link', 0) };
}

// Links first, then events, then properties, with a gap between the groups.
function toPins(ids: PinIds, tracks?: TrackPins): GraphPin[] {
	const pins: GraphPin[] = [];
	for (const kind of kinds) {
		const first = pins.length;
		for (const id of ids[kind]) addPin(pins, kind, id, tracks);
		if (first && pins.length > first) pins[first].startsGroup = true;
	}
	return pins;
}

// Components with a wire, logic entities, objects the author placed and the one of `unwiredId`. The blueprint itself
// needs a wire.
export function drawnComponents(
	list: BlueprintComponent[],
	connections: BlueprintConnection[],
	layout: BlueprintLayout,
	unwiredId = ''
): BlueprintComponent[] {
	const wired = new Set<string>();
	for (const connection of connections) {
		wired.add(connection.source.instanceGuid.toLowerCase());
		wired.add(connection.target.instanceGuid.toLowerCase());
	}

	return list.filter((component, i) => {
		if (wired.has(component.id)) return true;
		if (component.isInterface) return !!layout.pins[component.id];
		if (i === 0) return false;
		return component.drawnUnwired || component.id === unwiredId || component.id in layout.positions;
	});
}

function entityNode(
	component: BlueprintComponent,
	owner: BlueprintComponent,
	pins: ComponentPins,
	overrides: any,
	tracks?: TrackPins
): GraphNode {
	const { values, help, full } = nodeValues(component, overrides);
	const type = friendlyType(component.typeName);
	const named = !component.nested && !component.name.startsWith(type);
	const placed = component.instance && (component.instance.fields.transform || component.nested);

	return {
		id: component.id,
		title: named ? type : component.name,
		subtitle: named ? component.name : undefined,
		values,
		valueHelp: help,
		realm: nodeRealm(component, overrides),
		realmHelp: propertyHelp('realm'),
		category: component.nested ? 'prefab' : placed ? 'object' : undefined,
		hint: nodeHint(component, owner, full),
		keywords: [component.name, component.typeName, component.id].join(' '),
		x: 0,
		y: 0,
		inputs: toPins(pins.in),
		outputs: toPins(pins.out, tracks),
		headPin: headPin()
	};
}

// The graph of one blueprint or level part, from its drawnComponents. `interfaces` holds the pins of referenced
// blueprints by partition guid.
export function toGraph(
	list: BlueprintComponent[],
	drawn: BlueprintComponent[],
	allConnections: BlueprintConnection[],
	layout: BlueprintLayout,
	interfaces: Record<string, ComponentPins>,
	overrides: (id: string) => any,
	tracks: Record<string, TrackPins>
): { nodes: GraphNode[]; edges: GraphEdge[] } {
	const owner = list[0];
	const byId = new Map(drawn.map((component) => [component.id, component] as [string, BlueprintComponent]));
	// An edit can wire an object that is not read yet.
	const connections = allConnections.filter((connection) =>
		[connection.source, connection.target].every((end) => byId.has(end.instanceGuid.toLowerCase()))
	);
	const splitsPins = (component: BlueprintComponent) => component.isInterface || !!component.outside;

	const pins = new Map<string, ComponentPins>();
	for (const component of drawn) {
		const own = noPins();
		const known = splitsPins(component) ? undefined : knownPins(component, interfaces);
		for (const direction of ['in', 'out'] as const) {
			for (const kind of kinds) {
				if (known) own[direction][kind] = known[direction][kind].slice();
			}
		}
		if (!splitsPins(component)) own.out = withTracks(own.out, tracks[component.id]);
		for (const pin of layout.pins[component.id] || []) {
			addId(own[pin.direction][pin.kind], pin.id);
		}
		pins.set(component.id, own);
	}

	// The canvas ranks the wires of one output by `order`, the position in the owner's array order.
	const edges: GraphEdge[] = connections.map((connection, order) => {
		const { kind, source, target } = connection;
		const from = source.instanceGuid.toLowerCase();
		const to = target.instanceGuid.toLowerCase();
		addId(pins.get(from)!.out[kind], source.id);
		if (!isSelfLink(kind, target.id) || splitsPins(byId.get(to)!)) addId(pins.get(to)!.in[kind], target.id);

		return {
			id: connection.key,
			from: splitsPins(byId.get(from)!) ? pinNode(from, 'out', kind, source.id) : from,
			output: pinKey(kind, source.id),
			to: splitsPins(byId.get(to)!) ? pinNode(to, 'in', kind, target.id) : to,
			input: pinKey(kind, target.id),
			order,
			hint: wireHint(connection)
		};
	});

	const descriptor = list.find((component) => component.isInterface);
	const defaults = interfaceDefaults(descriptor);
	const nodes: GraphNode[] = [];
	for (const component of drawn) {
		const own = pins.get(component.id)!;
		if (!splitsPins(component)) {
			nodes.push(entityNode(component, owner, own, overrides(component.id) || {}, tracks[component.id]));
			continue;
		}

		for (const direction of ['out', 'in'] as const) {
			for (const pin of toPins(own[direction], direction === 'out' ? tracks[component.id] : undefined)) {
				const { kind, id } = parsePin(pin.key);
				pin.startsGroup = undefined;
				if (component.isInterface && kind === 'property') pin.hint = pinHint(kind, id, defaults[id]);
				nodes.push(pinNodeOf(component, direction, pin));
			}
		}
	}

	layoutGraph(nodes, edges, layout.positions);
	return { nodes, edges };
}

// The one-pin node of an interface pin, or of a pin on an object outside the graph.
function pinNodeOf(component: BlueprintComponent, direction: 'in' | 'out', pin: GraphPin): GraphNode {
	const { kind, id } = parsePin(pin.key);
	const isDescriptor = component.isInterface || component.typeName === 'InterfaceDescriptorData';
	const name = component.nested ? component.name : friendlyType(component.name);

	let title = pin.label;
	if (!isDescriptor) title = isSelfLink(kind, id) ? name : name + ' / ' + pin.label;

	return {
		id: pinNode(component.id, direction, kind, id),
		title,
		shape: component.outside ? 'tag' : direction === 'out' ? 'input' : 'output',
		hint: component.outside ? ['In ' + component.outside, component.typeName, pin.hint].join('\n') : pin.hint,
		keywords: component.typeName + ' ' + component.id,
		x: 0,
		y: 0,
		inputs: direction === 'in' ? [pin] : [],
		outputs: direction === 'out' ? [pin] : []
	};
}

export function connectionError(output: PinRef, input: PinRef): string {
	const from = parsePin(output.pin);
	const to = parsePin(input.pin);
	if (from.kind !== to.kind) {
		return 'Connect ' + from.kind + ' pins only to ' + from.kind + ' pins';
	}
	return '';
}

// A typed pin: a 0x hash, a decimal id or a name to hash.
export function pinIdOf(text: string): number {
	if (/^0x[0-9a-f]+$/i.test(text)) {
		return parseInt(text, 16) | 0;
	}
	if (/^-?\d+$/.test(text)) {
		return Number(text) | 0;
	}
	return nameHash(text);
}

let engineNames: Record<string, string> | null = null;

// Instance fields are keyed by the normalised name. Pins hash the engine name, so map back
// through the known hash names.
function engineName(fieldName: string): string | undefined {
	if (!engineNames) {
		engineNames = {};
		for (const name of Object.values(eventHashes as Record<string, string>)) {
			const key = normalizeFieldName(name);
			if (!engineNames[key]) {
				engineNames[key] = name;
			}
		}
	}
	return engineNames[fieldName];
}

// Names a component can take as pins: the ends that components of the same type use in this
// blueprint, the pins the interface declares, and for property pins the component's own fields.
export function pinChoices(
	component: BlueprintComponent,
	list: BlueprintComponent[],
	connections: BlueprintConnection[],
	declared: ComponentPins | null
): PinChoice[] {
	const sameType = new Set(list.filter((c) => c.typeName === component.typeName).map((c) => c.id));
	const choices: PinChoice[] = [];
	const add = (kind: ConnectionKind, id: number) => {
		if (!choices.some((choice) => choice.kind === kind && choice.id === id)) {
			choices.push({ kind, id, label: hashName(id) });
		}
	};

	for (const connection of connections) {
		for (const end of [connection.source, connection.target]) {
			if (sameType.has(end.instanceGuid.toLowerCase())) {
				add(connection.kind, end.id);
			}
		}
	}

	for (const kind of declared ? kinds : []) {
		for (const id of [...declared!.in[kind], ...declared!.out[kind]]) add(kind, id);
	}

	for (const fieldName of Object.keys((component.instance && component.instance.fields) || {})) {
		const name = engineName(fieldName);
		if (name) {
			add('property', nameHash(name));
		}
	}

	return choices.sort((a, b) => a.label.localeCompare(b.label));
}

function stepValue(fields: any, step: PathStep): any {
	if (typeof step !== 'object') {
		return fieldValue(fields, String(step));
	}
	const element = (Object.values(fields || {}) as any[]).find(
		(field) =>
			field instanceof Field &&
			field.value instanceof Reference &&
			idOf(field.value.instanceGuid) === idOf(step.guid)
	);
	return element ? element.value : undefined;
}

// The part of a record's path below `instanceGuid`, following references inside the partition from the blueprint.
// Null when the record edits something else.
function pathAt(ebx: BlueprintEbx, path: PathStep[], instanceGuid: string): PathStep[] | null {
	const partitionGuid = idOf(ebx.partition.guid);
	let guid = idOf(ebx.blueprint.guid);
	let fields: any = ebx.blueprint.fields;

	for (let i = 0; i < path.length; i++) {
		if (guid === instanceGuid) {
			return path.slice(i);
		}

		// The blueprint does not have an object that the author added.
		const step = path[i];
		if (typeof step === 'object' && idOf(step.guid) === instanceGuid) {
			return path.slice(i + 1);
		}

		const value = stepValue(fields, step);
		if (value instanceof Reference) {
			const instance =
				idOf(value.partitionGuid) === partitionGuid && ebx.partition.getInstance(value.instanceGuid);
			if (!instance) {
				return null;
			}
			guid = idOf(instance.guid);
			fields = instance.fields;
		} else if (Array.isArray(value)) {
			fields = {};
			value.forEach((element: Field<any>) => (fields[element.name] = element));
		} else if (value && typeof value === 'object') {
			fields = value;
		} else {
			return null;
		}
	}

	return null;
}

/** The values that the records set in one instance. */
export function instanceEdits(ebx: BlueprintEbx, records: IEbxRecord[], instanceGuid: string) {
	return records.flatMap((record) => {
		const path = record.op === 'set' && pathAt(ebx, record.path, instanceGuid);
		return path && path.length ? [{ path, value: record.value }] : [];
	});
}

// The blueprint's shared records and the object's own records of one instance, the object's last, on top of `out`.
export function instanceOverrides(ebx: BlueprintEbx, records: IEbxRecord[], instanceGuid: string, out: any = {}): any {
	for (const record of records) {
		const path = pathAt(ebx, record.path, instanceGuid);
		if (path && path.length) {
			addToTree(out, path, { ...record, value: typedTable(record.type || '', record.value) });
		}
	}
	return out;
}
