/**
 * Reads the schematic of a level, a subworld or one of its layers (world parts).
 *
 * A layer owns no wires. Its objects are wired by the LevelData or SubWorldData that references it,
 * in that owner's connection arrays, next to the wires of every other layer. So each schematic here
 * shows the objects of one partition and the wires of the owner that touch them.
 * Filtering only hides wires: indices, order and endpoint guids stay as the owner stores them.
 */
import Instance from '@/script/types/ebx/Instance';
import { Guid } from '@/script/types/Guid';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { GameObject } from '@/script/types/GameObject';
import {
	BlueprintConnection,
	BlueprintEbx,
	ConnectionEndRef,
	readPartition
} from '@/script/modules/BlueprintConnections';
import {
	applyLevelEdits,
	LevelConnection,
	levelConnections,
	LevelOwnerRef,
	ownerKey,
	watchOwner
} from '@/script/modules/LevelConnections';
import { newObject } from '@/script/modules/GraphTypes';
import { loadLevelFields } from '@/script/modules/LevelFields';
import { assetNameOf } from '@/script/modules/BlueprintAssets';
import {
	BlueprintComponent,
	fileNameOfPartition,
	friendlyType,
	idOf,
	partitionFileName,
	partitionPath
} from '@/script/modules/BlueprintGraph';
import { GAMEOBJECT_ORIGIN } from '@/script/types/Enums';

export interface LevelGraphFocus {
	/** The LevelData or SubWorldData whose arrays hold the wires. Upper case. */
	owner: LevelOwnerRef;
	ownerName: string;
	/** The owner's connections as stored, unfiltered. */
	base: BlueprintConnection[];
}

/** A schematic around a placed object: a prefab, a layer, a subworld or the level. */
export interface SchematicPlace {
	name: string;
	/** Lowercase guid of the partition whose objects the schematic shows. */
	partitionGuid: string;
	/** Lowercase guid of the level or subworld partition that holds the wires. Empty for a prefab. */
	ownerGuid: string;
	/** Null for the level, which is not a placed object. */
	object: GameObject | null;
	/** Lowercase guid of the reference object that leads down to the placed object, or empty. */
	childId: string;
}

const levelTypes = ['LevelData', 'SubWorldData'];

export function isLevelPart(typeName: string) {
	return typeName === 'WorldPartData' || levelTypes.includes(typeName);
}

// The whole partition, never the server's single-instance fallback: a schematic must be complete.
// An endpoint partition passes its first wanted instance as the hint.
export async function loadPartition(partitionGuid: string, instanceHint?: string): Promise<FBPartition | null> {
	const guid = new Guid(partitionGuid);
	if (guid.isEmpty()) {
		return null;
	}

	const fbdMan = window.editor.fbdMan;
	const partition =
		fbdMan.getPartition(guid) ||
		fbdMan.registerPartition(partitionPath(partitionGuid) || partitionGuid, guid, instanceHint);

	try {
		await partition.data;
	} catch {
		return null;
	}

	return partition;
}

// The partition holding a placement's reference object. The ext leaves it empty for some children
// and their parent's blueprint partition holds them.
export function holderOf(placement: GameObject) {
	const ref = placement.originalRef;
	if (ref && !new Guid(ref.partitionGuid.toString()).isEmpty()) {
		return ref.partitionGuid;
	}
	return placement.parentData.partitionGuid;
}

// An asset has no inputs and outputs, so nothing in the level can connect to it.
function isWirable(object: GameObject) {
	return object.origin === GAMEOBJECT_ORIGIN.CUSTOM && !assetNameOf(object);
}

async function levelGuid() {
	const editor = window.editor;
	const [running] = editor.gameContext.levelData.values();
	if (running) return idOf(running.partitionGuid);

	// The page without a game is not told its level. The level holds the reference objects of the stock objects
	// without a parent, except those of a spawned soldier.
	const holders = editor.gameObjects
		.values()
		.filter(
			({ origin, parentData }) =>
				origin === GAMEOBJECT_ORIGIN.VANILLA && !editor.getGameObjectByGuidStr(parentData.guid.toString())
		)
		.map((object) => idOf(holderOf(object)));
	const partitions = await Promise.all([...new Set(holders)].map((guid) => loadPartition(guid)));
	const level = partitions.find((partition) => partition?.primaryInstance?.typeName === 'LevelData');
	return idOf(level!.guid);
}

// The schematics that lead down to a placed object, the level first.
export async function placesAbove(target: GameObject): Promise<SchematicPlace[]> {
	const placements: GameObject[] = [];
	let placement: GameObject | undefined = target;
	while (placement && placement.originalRef && placement.origin !== GAMEOBJECT_ORIGIN.CUSTOM) {
		placements.unshift(placement);
		placement = window.editor.getGameObjectByGuidStr(placement.parentData.guid.toString());
	}

	const partitions = await Promise.all(placements.map((placement) => loadPartition(idOf(holderOf(placement)))));
	const places: SchematicPlace[] = [];
	let ownerGuid = '';

	if (placement && isWirable(placement)) {
		const partitionGuid = await levelGuid();
		places.push({
			name: fileNameOfPartition(partitionGuid),
			partitionGuid,
			ownerGuid: partitionGuid,
			object: null,
			childId: idOf(placement.guid)
		});
	}

	partitions.forEach((partition, i) => {
		const primary = partition && partition.primaryInstance;
		if (!partition || !primary) {
			return;
		}

		const partitionGuid = idOf(partition.guid);
		if (levelTypes.includes(primary.typeName)) ownerGuid = partitionGuid;
		places.push({
			name: fileNameOfPartition(partitionGuid) || primary.typeName,
			partitionGuid,
			ownerGuid: isLevelPart(primary.typeName) ? ownerGuid : '',
			object: window.editor.getGameObjectByGuidStr(placements[i].parentData.guid.toString()) || null,
			childId: idOf(placements[i].originalRef!.instanceGuid)
		});
	});

	return places;
}

// By instance, because the live serializer cannot always tell the partition of a reference.
function holds(partition: FBPartition, end: ConnectionEndRef) {
	return end.instanceGuid.toLowerCase() in partition.instances;
}

/** The schematic of a placed layer or subworld. Null for any other object. */
export async function levelPlaceOf(object: GameObject): Promise<SchematicPlace | null> {
	const { typeName, partitionGuid } = object.blueprintCtrRef;
	if (!isLevelPart(typeName)) {
		return null;
	}

	const guid = idOf(partitionGuid);
	const parent = (await placesAbove(object)).pop();
	const ownerGuid = typeName === 'WorldPartData' ? parent && parent.ownerGuid : guid;
	return ownerGuid ? { name: object.name, partitionGuid: guid, ownerGuid, object, childId: '' } : null;
}

/** The owner's connections with the current level edits that touch the shown objects. Reactive on the edits. */
export function focusConnections(ebx: BlueprintEbx): LevelConnection[] {
	const level = ebx.level!;
	const authored = new Set(ebx.authored!.filter(({ outside }) => !outside).map(({ id }) => id));
	return applyLevelEdits(level.owner, level.base).filter((connection) =>
		[connection.source, connection.target].some(
			(end) => holds(ebx.partition, end) || authored.has(idOf(end.instanceGuid))
		)
	);
}

// The objects that the author added to the owner, and for a level also the ones placed in it.
async function authoredObjects(owner: LevelOwnerRef, ownerPartition: FBPartition): Promise<BlueprintComponent[]> {
	const { objects } = levelConnections.owners[ownerKey(owner)];
	const instances = await Promise.all(objects.map(({ type, guid }) => newObject(ownerPartition._data, type, guid)));
	const added = objects.map(({ guid, type }, i) => ({
		id: guid.toLowerCase(),
		name: friendlyType(type),
		typeName: type,
		partitionGuid: idOf(owner.partitionGuid),
		instance: instances[i],
		nested: null,
		drawnUnwired: true
	}));
	if (ownerPartition.primaryInstance!.typeName !== 'LevelData') return added;

	const placed = window.editor.gameObjects
		.values()
		.filter(isWirable)
		.map((object) => ({
			id: idOf(object.guid),
			name: partitionFileName(object.name),
			typeName: 'ReferenceObjectData',
			partitionGuid: '',
			instance: null,
			nested: idOf(object.blueprintCtrRef.partitionGuid)
		}));
	return [...added, ...placed];
}

/** One layer with the wires its owner holds for it, or the owner itself when both guids are the same. */
export async function readLevelGraph(partitionGuid: string, ownerGuid: string): Promise<BlueprintEbx> {
	const [partition, ownerPartition] = await Promise.all([loadPartition(partitionGuid), loadPartition(ownerGuid)]);
	const ownerData = ownerPartition && ownerPartition.primaryInstance;
	if (!partition || !ownerPartition || !ownerData) {
		throw new Error("Couldn't load " + (partitionPath(partitionGuid) || partitionGuid));
	}

	const ebx = readPartition(partition);
	const owner: LevelOwnerRef = {
		partitionGuid: ownerPartition.guid.toString().toUpperCase(),
		instanceGuid: ownerData.guid.toString().toUpperCase()
	};
	ebx.level = {
		owner,
		ownerName: fileNameOfPartition(ownerGuid) || ownerData.typeName,
		base: readPartition(ownerPartition).connections
	};

	await Promise.all([watchOwner(owner), loadLevelFields()]);
	const ownerObjects = await authoredObjects(owner, ownerPartition);
	ebx.authored = partition === ownerPartition ? ownerObjects : [];
	ebx.connections = focusConnections(ebx);

	if (partition !== ownerPartition) {
		const wired = new Set(
			ebx.connections.flatMap(({ source, target }) => [source, target]).map((end) => idOf(end.instanceGuid))
		);
		ebx.authored = ownerObjects
			.filter((component) => wired.has(component.id))
			.map((component) => ({ ...component, outside: ebx.level!.ownerName }));
	}
	const authored = new Set(ebx.authored.map((component) => component.id));

	// The other end of a wire can be in the owner or in another layer. Each partition loads once, all at once.
	const ends = new Map<string, ConnectionEndRef>();
	const loads: Record<string, Promise<FBPartition | null>> = {};
	for (const connection of ebx.connections) {
		for (const end of [connection.source, connection.target]) {
			if (holds(partition, end) || authored.has(idOf(end.instanceGuid))) {
				continue;
			}
			const guid = idOf(holds(ownerPartition, end) ? ownerPartition.guid : end.partitionGuid);
			ends.set(idOf(end.instanceGuid), { ...end, partitionGuid: guid });
			loads[guid] = loads[guid] || loadPartition(guid, end.instanceGuid);
		}
	}

	const loaded: Record<string, FBPartition | null> = {};
	await Promise.all(Object.keys(loads).map(async (guid) => (loaded[guid] = await loads[guid])));

	const others: Instance[] = [];
	ebx.instancePartitions = {};
	for (const [id, end] of ends) {
		const other = loaded[end.partitionGuid];
		if (other && holds(other, end)) {
			others.push(other.instances[id]);
			ebx.instancePartitions[id] = end.partitionGuid;
		}
	}

	ebx.instances = [...ebx.instances, ...others];
	return ebx;
}
