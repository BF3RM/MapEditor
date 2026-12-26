import { CatalogItem, searchWhenIndexed } from '@/script/modules/AssetCatalog';
import { close, connect } from '@/script/modules/AssetSession';
import { nameHash } from '@/script/modules/BlueprintConnections';
import { levelOf, placeOf } from '@/script/modules/Creations';
import type { RecordRef } from '@/script/modules/Gameplay';
import { getFilename } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';

/** A variation of an object that a level of the game has. */
export interface OtherVariation {
	hash: number;
	name: string;
	/** Such as Grand Bazaar. */
	level: string;
	item: CatalogItem;
}

const PAGE = 500;

const found: Record<string, Promise<OtherVariation[]>> = {};

/** The variations that the game has for an object, by name. Those of the running level are among them. */
export function variationsInGame(blueprint: RecordRef): Promise<OtherVariation[]> {
	const key = blueprint.instance.toUpperCase();

	found[key] =
		found[key] ||
		read(blueprint).catch((error) => {
			delete found[key];
			throw error;
		});

	return found[key];
}

async function read({ partition, instance }: RecordRef): Promise<OtherVariation[]> {
	const reply = await window.vext.request<{ meshes: string[] }>('VariedMeshes', { partition, instance });
	const meshes = asList<string>(reply.meshes);
	if (meshes.length === 0) return [];

	const { maps } = await window.vext.request<{ maps: Record<string, string> }>('GameNames', { identifiers: [] });
	const query = { search: '', offset: 0, limit: PAGE, category: 'Materials', type: 'ObjectVariation', meshes };
	connect();

	try {
		return (await searchWhenIndexed(query)).map((item) => ({
			hash: nameHash(item.name.toLowerCase()) >>> 0,
			name: getFilename(item.name),
			level: placeOf(levelOf(item), maps),
			item
		}));
	} finally {
		close();
	}
}

/** Brings a variation of an object into the level, for every author. */
export function importVariation({ partition }: RecordRef, { hash, item }: OtherVariation) {
	const { id, name, type, source } = item;

	return window.vext.request(
		'GetObject',
		{
			item: {
				// Several objects can get the same variation.
				id: id.slice(0, 18) + partition.toLowerCase().slice(18),
				name,
				type,
				source,
				blueprint: partition.toLowerCase(),
				variation: id,
				hash
			},
			place: false
		},
		0
	);
}
