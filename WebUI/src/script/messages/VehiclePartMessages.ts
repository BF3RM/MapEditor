import { Message } from '@/script/messages/Message';

/**
 * Vehicle parts (ext/Server/VehiclePartManager.lua): components added to a vehicle BLUEPRINT's chassis,
 * carried by every vehicle spawned from it. The client ext (MessageActions) forwards each as a NetEvent;
 * the server answers with `VehiclePartResult` ({ ok, error?, entry? } for an edit, { describe } for a describe).
 */

/** A part: a copy of any loaded component (`source`) or a new container of `typeName`. */
export interface IVehiclePart {
	key?: string;
	label?: string;
	typeName?: string;
	source?: { partitionGuid: string; instanceGuid: string };
	transform?: { trans: { x: number; y: number; z: number } };
	/** Override chains applied to the part ({ field, value: { field, type, value } }). */
	edits?: any[];
}

/** One edit op: add / remove / move / set / edit / clear (VehiclePartManager:Edit). */
export interface IVehiclePartOp {
	op: 'add' | 'remove' | 'move' | 'set' | 'edit' | 'clear';
	part?: IVehiclePart;
	key?: string;
	index?: number;
	transform?: any;
	label?: string;
	edits?: any[];
	chain?: any;
}

/** Apply ops to `vehicle` (a vehicle blueprint name or guid) as one new layer version. */
export class VehiclePartEditMessage extends Message {
	constructor(public vehicle: string, public ops: IVehiclePartOp[]) {
		super('VehiclePartEditMessage');
	}
}

/** Ask for `vehicle`'s chassis components (the picker's source list) and its current parts. */
export class VehiclePartDescribeMessage extends Message {
	constructor(public vehicle: string) {
		super('VehiclePartDescribeMessage');
	}
}
