import Command from '../libs/three/Command';
import { VextCommand } from '@/script/types/VextCommand';

/** One brush stroke: the dabs of one mouse-down..up (ext/Shared/Modules/TerrainEdits.lua). */
export interface ITerrainStroke {
	id: string;
	op: string;
	/** "x,z,radius,delta;..." (flatten: "x,z,radius,delta,height;...") exactly as every realm applies it. */
	dabs: string;
	/** Native visual layer index, op 'paint' only. */
	layer?: number;
	/** Color of the color map as "#rrggbb", op 'color' only. */
	color?: string;
	/** Material grid index, op 'material' only. */
	material?: number;
	/** Heightmap file name in the server's terrain folder, op 'heightmap' only. */
	source?: string;
}

export const OP_NAMES: { [op: string]: string } = {
	raise: 'Raise',
	lower: 'Lower',
	flatten: 'Flatten',
	smooth: 'Smooth',
	paint: 'Layer Paint',
	color: 'Color Paint',
	material: 'Physical Material',
	heightmap: 'Heightmap Import'
};

/**
 * Undoable terrain stroke. Execute (and redo) apply the stroke, undo reverts it; both carry the whole
 * stroke, so either is safe on a realm that has or has not seen it (the ext side is idempotent), and
 * the revert takes out exactly the engine edits the apply made: the prior heights come back exactly.
 */
export class TerrainStrokeCommand extends Command {
	constructor(public stroke: ITerrainStroke) {
		super('TerrainStrokeCommand');
		const dabs = stroke.dabs ? stroke.dabs.split(';').length : 0;
		this.name = 'Terrain ' + (OP_NAMES[stroke.op] || stroke.op);
		if (dabs > 0) {
			this.name += ' (' + dabs + (dabs === 1 ? ' dab)' : ' dabs)');
		}
	}

	/** @param before id of the stroke that comes after this one in the layer. Without it the stroke becomes the last. */
	protected send(type: string, before?: string) {
		const data: any = {
			guid: this.stroke.id,
			terrainStroke: {
				op: this.stroke.op,
				dabs: this.stroke.dabs,
				layer: this.stroke.layer,
				color: this.stroke.color,
				material: this.stroke.material,
				source: this.stroke.source,
				before
			}
		};
		window.vext.SendCommand(new VextCommand(type, data));
	}

	public execute() {
		this.send('ApplyTerrainStrokeCommand');
	}

	public undo() {
		this.send('RevertTerrainStrokeCommand');
	}
}

/** Takes one stroke out of the layer. Undo puts it back in its place. */
export class DeleteTerrainStrokeCommand extends TerrainStrokeCommand {
	constructor(stroke: ITerrainStroke, private before?: string) {
		super(stroke);
		this.type = 'DeleteTerrainStrokeCommand';
		this.name = 'Delete ' + this.name;
	}

	public execute() {
		this.send('RevertTerrainStrokeCommand');
	}

	public undo() {
		this.send('ApplyTerrainStrokeCommand', this.before);
	}
}
