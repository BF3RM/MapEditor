import Vue from 'vue';
import Command from '@/script/libs/three/Command';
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

/** A texture that the level loads. color is false for one that holds other data, such as normals. */
export interface ILoadedTexture {
	name: string;
	color: boolean;
}

export const layerTextures = Vue.observable({
	entries: [] as ILayerTextures[],
	/** Read by readLoadedTextures. */
	loaded: null as readonly ILoadedTexture[] | null,
	pending: 0,
	error: ''
});

type LayerTextureChange =
	| { textures: string[]; scale: number; size: number }
	| { textures: [string]; replacement: string };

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
export async function readLoadedTextures() {
	if (layerTextures.loaded) return;
	const reply = await terrainRequest('loadedTextures');
	if (reply.ok) layerTextures.loaded = Object.freeze(asList<ILoadedTexture>(reply.loaded));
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
