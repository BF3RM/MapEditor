import Command from '../libs/three/Command';
import { VextCommand } from '@/script/types/VextCommand';

/** One brush stroke: the dabs of one mouse-down..up (ext/Shared/Modules/TerrainEdits.lua). */
export interface ITerrainStroke {
	id: string;
	op: string;
	/** "x,z,radius,delta;..." exactly as every realm applies it. */
	dabs: string;
}

const OP_NAMES: { [op: string]: string } = {
	raise: 'Raise',
	lower: 'Lower',
	flatten: 'Flatten',
	smooth: 'Smooth'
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
		this.name = 'Terrain ' + (OP_NAMES[stroke.op] || stroke.op) + ' (' + dabs + (dabs === 1 ? ' dab)' : ' dabs)');
	}

	private send(type: string) {
		const data: any = {
			guid: this.stroke.id,
			terrainStroke: { op: this.stroke.op, dabs: this.stroke.dabs }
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
