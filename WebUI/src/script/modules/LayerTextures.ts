import Vue from 'vue';
import Command from '@/script/libs/three/Command';
import type { CatalogItem } from '@/script/modules/AssetCatalog';
import { terrainRequest } from '@/script/modules/TerrainBrush';
import { asList } from '@/script/modules/VEXT';

/** Textures that the ground repeats with one size, and the layers that show them. */
export interface ILayerTextures {
	textures: string[];
	/** Native visual layer indices. */
	layers: number[];
	/** With the textures, this names the entry in a request. It stays the same when the size changes. */
	scale: number;
	/** Metres that one repeat covers. */
	size: number;
	/** What the ground shows now for each of the textures. */
	shown: string[];
	/** A ground surface that shows the textures. */
	surface: string;
}

export const layerTextures = Vue.observable({
	entries: [] as ILayerTextures[],
	/** The textures that the level loads, read by readGroundTextures. */
	loaded: null as readonly string[] | null,
	/** The ground textures of all maps. Null until the server has its index of the game. */
	catalog: null as readonly CatalogItem[] | null,
	pending: 0,
	error: ''
});

export type LayerTextureChange =
	| { textures: string[]; scale: number; size: number }
	/** item is there for a texture that the level does not load. */
	| { textures: [string]; replacement: string; item?: CatalogItem };

/** Reads the layer textures of the loaded level. With a change, the server makes it first. */
export async function requestLayerTextures(change?: LayerTextureChange) {
	layerTextures.pending++;
	layerTextures.error = '';
	const reply = await terrainRequest('layerTextures', change);
	layerTextures.pending--;
	if (reply.ok) {
		// Lua writes an empty list as {}.
		layerTextures.entries = asList<ILayerTextures>(reply.textures).map((entry) => ({
			...entry,
			layers: asList(entry.layers)
		}));
	} else {
		layerTextures.error = reply.message as string;
	}
}

/** Reads the textures that the ground can show, once per level. */
export async function readGroundTextures() {
	if (layerTextures.catalog) return;
	const reply = await terrainRequest('groundTextures');
	if (!reply.ok) return;
	layerTextures.loaded = Object.freeze(asList<string>(reply.loaded));
	if (reply.catalog) layerTextures.catalog = Object.freeze(asList<CatalogItem>(reply.catalog));
}

/** "Levels/MP_007/Textures/MP_007_Asphalt01_D" gives "Asphalt 01". */
export function textureTitle(texture: string): string {
	const parts = texture.split('/');
	const level = parts.length > 2 ? '|' + parts[1].replace(/_/g, '_?') : '';
	return parts[parts.length - 1]
		.replace(new RegExp(`^(T${level})_|_[CD]$`, 'gi'), '')
		.replace(/_/g, ' ')
		.replace(/([a-z])([A-Z0-9])/g, '$1 $2')
		.replace(/([0-9])([A-Z])/g, '$1 $2');
}

/** What the name of a ground texture says that it is for. */
export function textureUse(texture: string): string {
	if (/_[CD]$/i.test(texture)) return 'Texture';
	return /_Nm?$/i.test(texture) ? 'Normals' : 'Mask';
}

/** A change of layer textures, and the change that takes it back. */
export class LayerTextureCommand extends Command {
	constructor(name: string, private change: LayerTextureChange, private original: LayerTextureChange) {
		super('LayerTextureCommand');
		this.name = name;
	}

	public execute() {
		requestLayerTextures(this.change);
	}

	public undo() {
		requestLayerTextures(this.original);
	}
}
