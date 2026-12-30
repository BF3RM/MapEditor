import { inspect } from './AssetSession';

// An installed asset from Rime's catalog. id is the partition guid, source the superbundle, type the exact EBX type and
// category the browser category Rime derives from the type.
export interface CatalogItem {
	name: string;
	type: string;
	category: string;
	id: string;
	source: string;
	bundles: string[];
	revision: string;
	// The levels that have it in their own files, and those that only take it from the shared files of the game.
	maps: string[];
	sharedMaps: string[];
	// Of a VehicleBlueprint: its icon on the map, and the number of its name in the menus.
	vehicle?: { icon: string; identifier: number } | null;
}

// What Rime needs to read an object from the game.
export type ObjectItem = Pick<CatalogItem, 'id' | 'name' | 'source'>;

export interface CatalogFacet {
	name: string;
	count: number;
}

// A browser category and the EBX types Rime puts in it.
export interface CatalogCategory {
	name: string;
	types: string[];
}

// While indexing, the results come from the last complete index, or are empty if there is none yet. error is the
// message of the last failed index refresh. categories count every search match, types every match in the category.
// categoryTypes is every category in browser order with the indexed types in it.
export interface CatalogPage {
	total: number;
	items: CatalogItem[];
	indexing: boolean;
	error: string | null;
	categories: CatalogFacet[];
	types: CatalogFacet[];
	categoryTypes: CatalogCategory[];
}

export interface CatalogQuery {
	// Only the assets of this level, such as MP_007.
	map?: string;
	// Only these assets.
	partitions?: string[];
	search: string;
	offset: number;
	limit: number;
	// An empty category matches the high-level categories only.
	category: string;
	// An empty type matches every type in the category.
	type: string;
	// The instances of the meshes of an object: only the object variations that one level has for all of them, with that
	// level as their source.
	meshes?: string[];
}

// The blueprint types the editor spawns.
const PLACEABLE_TYPES = [
	'ObjectBlueprint',
	'PrefabBlueprint',
	'SpatialPrefabBlueprint',
	'VehicleBlueprint',
	'EffectBlueprint'
];

export function isPlaceableType(type: string): boolean {
	return PLACEABLE_TYPES.indexOf(type) !== -1;
}

// Whether a preview can show the object. An effect draws no mesh.
export function hasMesh(type: string): boolean {
	return isPlaceableType(type) && type !== 'EffectBlueprint';
}

export function objectItem({ id, name, source, type }: CatalogItem): ObjectItem | null {
	return hasMesh(type) ? { id, name, source } : null;
}

// A readable name for an EBX type: SoldierWeaponBlueprint is "Soldier weapon", RigidMeshAsset "Rigid mesh".
export function typeLabel(type: string): string {
	const words = type
		.replace(/(Blueprint|Asset|Data)$/, '')
		.replace(/([a-z0-9])([A-Z])/g, '$1 $2')
		.replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2')
		.split(' ');

	const label = words
		.map((word, i) => (i === 0 || word.toUpperCase() === word ? word : word.toLowerCase()))
		.join(' ');
	return label || type;
}

// Searches all installed content, loaded in the level or not. Rejects with the server's message.
export async function searchCatalog(query: CatalogQuery): Promise<CatalogPage> {
	const page = (await inspect({ kind: 'catalog', ...query })) as CatalogPage | null;

	if (!page || typeof page.total !== 'number' || !Array.isArray(page.items)) {
		throw new Error("The list of assets can't be read. Try again.");
	}

	return page;
}

const INDEX_WAIT_MS = 2000;

/** The first page of a query, once the catalog of the game is there. */
export async function searchWhenIndexed(query: CatalogQuery): Promise<CatalogItem[]> {
	const { items, indexing, error } = await searchCatalog(query);
	if (!items.length && !indexing && error) throw new Error(error);
	if (items.length || !indexing) return items;

	await new Promise((resolve) => window.setTimeout(resolve, INDEX_WAIT_MS));
	return searchWhenIndexed(query);
}
