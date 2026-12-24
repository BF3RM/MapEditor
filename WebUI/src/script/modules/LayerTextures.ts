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
	/** A ground surface that shows the textures. */
	surface: string;
}

export const layerTextures = Vue.observable({
	entries: [] as ILayerTextures[],
	pending: 0,
	error: ''
});

type LayerTextureChange = { textures: string[]; scale: number; size: number };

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

/** "Levels/MP_007/Textures/MP_007_Asphalt01_D" gives "Asphalt01". */
export function textureTitle(texture: string): string {
	const parts = texture.split('/');
	const name = parts[parts.length - 1].replace(/^T_|_[CD]$/gi, '');
	const level = parts[1] + '_';
	return (name.startsWith(level) ? name.slice(level.length) : name).replace(/_/g, ' ');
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
