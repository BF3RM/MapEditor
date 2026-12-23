// Searchable materials and surface shaders of the level's meshes, read from loaded EBX. Nothing is read on
// startup: indexObject reads one object on request and scanLevel reads the whole level when a view asks for it.
// Each blueprint is read once and its result is shared by every object that uses it.
import Vue from 'vue';
import { Guid } from '@/script/types/Guid';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import type { GameObject } from '@/script/types/GameObject';
import { displayPath } from '@/script/modules/StructuralOverrides';
import { signals } from '@/script/modules/Signals';
import { getFilename } from '@/script/modules/Utils';
import { meshMaterials, partitionName, resolve } from '@/script/modules/MeshMaterials';

export interface MaterialEntry {
	id: string;
	name: string;
	surface: string;
	objectGuid: string;
	slot: number;
	path: string;
}

// One mesh material of an object or of a model nested in its blueprint.
export interface ObjectSlot {
	// Unique within the object: the nesting chain and the slot index.
	key: string;
	model: string;
	blueprint: FBPartition;
	// The level object that places the static model. Edits are its own overrides. null when the model has no object
	// of its own in the level, which makes the slot read-only.
	owner: GameObject | null;
	index: number;
	field: string;
	// The surface shader name with the owner's override applied, or '' when no name is known.
	surface: string;
	overridden: boolean;
	meshGuid: string;
	// The mesh resource path, or the owning blueprint's name when the mesh has no known name.
	mesh: string;
}

export const library = Vue.observable({
	materials: [] as MaterialEntry[],
	shaders: [] as string[],
	scanning: false
});

// One mesh slot of a blueprint, without the object that places it.
interface Slot {
	blueprint: FBPartition;
	mesh: FBPartition;
	slot: number;
	field: string;
	surface: string;
	// The surface shader asset the mesh asset gives the slot.
	shader?: Reference;
	// Instance guids of the ReferenceObjectData chain from the blueprint down to the static model. Empty when the
	// blueprint is the static model.
	refs: string[];
}

// Blueprints nest through prefabs, which are rarely deeper than a few levels.
const MAX_DEPTH = 8;
// Partition reads in flight during a scan. In game each read is a request to the server.
const SCAN_READS = 6;

const blueprintSlots = new Map<string, Promise<Slot[]>>();
const materialSet = new Set<string>();
const shaderSet = new Set<string>();
const indexed = new Set<string>();
let scan: Promise<void> | null = null;
// Bumped on level load, so reads that started in the previous level add nothing.
let generation = 0;

signals.levelLoaded.connect(() => {
	generation++;
	blueprintSlots.clear();
	materialSet.clear();
	shaderSet.clear();
	indexed.clear();
	scan = null;
	library.materials = [];
	library.shaders = [];
	library.scanning = false;
});

// The ReferenceObjectData a blueprint places: the members of a prefab, or the object of a blueprint that wraps one.
function nestedRefs(primary: any): Reference[] {
	const objects: Field<Reference>[] = primary.fields.objects?.value || [];
	const refs = objects.map((object) => object.value);
	const object = primary.fields.object?.value;
	if (object instanceof Reference) refs.push(object);
	return refs;
}

async function readSlots(blueprint: FBPartition, depth: number, visited: Set<string>): Promise<Slot[]> {
	await blueprint.data;
	const primary = blueprint.primaryInstance;
	if (!primary) return [];

	const resolved = await meshMaterials(blueprint);
	if (resolved) {
		return resolved.materials.map((m) => {
			const shader = m.instance.fields.shader?.value?.shader?.value;
			return {
				blueprint,
				mesh: resolved.mesh.partition,
				slot: m.index,
				field: m.field.name,
				surface: m.surface,
				shader: shader instanceof Reference ? shader : undefined,
				refs: []
			};
		});
	}
	if (depth >= MAX_DEPTH) return [];

	const slots: Slot[] = [];
	for (const ref of nestedRefs(primary)) {
		const data = await resolve(blueprint, ref);
		const nested = data && (await resolve(data.partition, data.instance.fields.blueprint?.value));
		if (!nested || visited.has(nested.partition.id)) continue;

		// Siblings may place the same model. Only ancestors form a cycle.
		const inner = await readSlots(nested.partition, depth + 1, new Set(visited).add(nested.partition.id));
		const id = ref.instanceGuid.toString().toLowerCase();
		slots.push(...inner.map((s) => ({ ...s, refs: [id, ...s.refs] })));
	}
	return slots;
}

function blueprintSlotsOf(blueprint: FBPartition): Promise<Slot[]> {
	let slots = blueprintSlots.get(blueprint.id);
	if (!slots) {
		slots = readSlots(blueprint, 0, new Set([blueprint.id])).catch((error) => {
			console.warn('Could not read the mesh materials of ' + blueprint.name, error);
			return [];
		});
		blueprintSlots.set(blueprint.id, slots);
	}
	return slots;
}

// Follows the chain through the child objects the level spawned for each ReferenceObjectData. null where one is
// missing.
function ownerOf(object: GameObject, refs: string[]): GameObject | null {
	let owner = object;
	for (const ref of refs) {
		const child = (owner.children as GameObject[]).find(
			(c) => c.originalRef?.instanceGuid?.toString().toLowerCase() === ref
		);
		if (!child) return null;
		owner = child;
	}
	return owner;
}

// The surface that shader edits for one material alone are generated under. The ext creates its asset.
export function privateSurfaceName(surface: string, ownerGuid: string, index: number) {
	return surface + '/MapEditor/' + ownerGuid + '/' + index;
}

// The surface an object's own override points the slot's shader at, or '' without one. private is set when it
// is the slot's own private surface, which the level's shader databases do not hold. The ext makes a private
// surface in the partition of the surface it copies, so it is the only other instance an override can name there.
function overriddenSurface(object: GameObject, slot: Slot, privateName: string) {
	const path = ['object', 'mesh', 'materials', slot.field, 'shader', 'shader'].join('.');
	let found = { surface: '', private: false };
	// The object's own records apply after the blueprint's shared records, so they win.
	for (const overrides of [object.blueprintOverrides, object.overrides]) {
		for (const record of Object.values(overrides || {})) {
			if (record.op !== 'set' || !record.ref || !record.value?.partition) continue;
			if (displayPath(record.path) !== path) continue;
			const partition = new Guid(String(record.value.partition));
			if (
				slot.shader &&
				partition.equals(slot.shader.partitionGuid) &&
				!new Guid(String(record.value.instance)).equals(slot.shader.instanceGuid)
			) {
				found = { surface: privateName, private: true };
				continue;
			}
			const surface = partitionName(partition);
			if (surface) found = { surface, private: false };
		}
	}
	return found;
}

// The mesh materials of an object, including those of the models nested in its blueprint.
export async function objectSlots(object: GameObject): Promise<ObjectSlot[]> {
	const ref = object.blueprintCtrRef;
	if (!ref?.partitionGuid || ref.partitionGuid.toString() === Guid.EMPTY) return [];
	const blueprint = window.editor.fbdMan.registerPartition(ref.name, ref.partitionGuid);
	const slots = await blueprintSlotsOf(blueprint);

	return slots.map((slot) => {
		const owner = ownerOf(object, slot.refs);
		const override = owner
			? overriddenSurface(owner, slot, privateSurfaceName(slot.surface, owner.guid.toString(), slot.slot))
			: { surface: '', private: false };
		return {
			key: [...slot.refs, slot.slot].join(':'),
			model: slot.refs.join(':'),
			blueprint: slot.blueprint,
			owner,
			index: slot.slot,
			field: slot.field,
			// A private surface opens as the surface it was made from. The edits show on that one.
			surface: override.private ? slot.surface : override.surface || slot.surface,
			overridden: override.surface !== '',
			meshGuid: slot.mesh.guid.toString().toLowerCase(),
			mesh: partitionName(slot.mesh.guid) || (owner || object).blueprintCtrRef.name
		};
	});
}

export function slotName(slot: ObjectSlot) {
	const mesh = getFilename(slot.mesh).replace(/_Mesh$/i, '');
	return mesh + ' - Slot ' + slot.field;
}

function add(object: GameObject, slot: ObjectSlot) {
	const owner = slot.owner || object;
	// An unchanged slot is the same material wherever the mesh is placed. An overridden one belongs to its object.
	const id = (slot.overridden ? owner.guid.toString() + ':' : '') + slot.meshGuid + ':' + slot.index;
	if (!materialSet.has(id)) {
		materialSet.add(id);
		const entry: MaterialEntry = Object.freeze({
			id,
			name: slotName(slot),
			surface: slot.surface,
			objectGuid: owner.guid.toString(),
			slot: slot.index,
			path: slot.mesh
		});
		library.materials.push(entry);
	}
	if (slot.surface && !shaderSet.has(slot.surface)) {
		shaderSet.add(slot.surface);
		library.shaders.push(slot.surface);
	}
}

export async function indexObject(object: GameObject): Promise<void> {
	const guid = object.guid.toString();
	if (indexed.has(guid)) return;
	indexed.add(guid);

	const current = generation;
	const slots = await objectSlots(object);
	if (current !== generation) return;
	for (const slot of slots) add(object, slot);
}

export function scanLevel(): Promise<void> {
	if (scan) return scan;
	library.scanning = true;

	const current = generation;
	const pending: GameObject[] = window.editor.gameObjects.values().filter((o) => !indexed.has(o.guid.toString()));
	const next = async () => {
		for (let object = pending.shift(); object && current === generation; object = pending.shift()) {
			await indexObject(object);
		}
	};
	const workers = Array.from({ length: SCAN_READS }, next);
	const run: Promise<void> = Promise.all(workers).then(() => {
		// A level load during the scan has already reset the state.
		if (scan !== run) return;
		library.scanning = false;
		// Objects added to the level later are read by the next scan.
		scan = null;
	});
	scan = run;
	return run;
}

function dispatch(panel: 'material' | 'shader', surface: string, entry?: MaterialEntry) {
	signals.openSurface.emit(panel, surface, entry);
}

export function openMaterial(entry: MaterialEntry) {
	dispatch('material', entry.surface, entry);
}

export function openShader(surface: string, entry?: MaterialEntry) {
	dispatch('shader', surface, entry);
}
