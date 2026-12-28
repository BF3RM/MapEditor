import { Message } from '@/script/messages/Message';
import { ILinearTransform } from '@/script/types/primitives/LinearTransform';

/**
 * Editor prefabs (ext/Server/PrefabManager.lua). The client ext (MessageActions) forwards each of
 * these as a NetEvent and the server answers every change with `SetPrefabs` (the whole list).
 * Field names are what the Lua reads off the message: name, guids, transform, instanceId.
 */

/** Save the given objects (editor guids, as strings) as prefab `name`; an existing name gets a new version. */
export class SavePrefabMessage extends Message {
	constructor(public name: string, public guids: string[]) {
		super('SavePrefabMessage');
	}
}

export class ListPrefabsMessage extends Message {
	constructor() {
		super('ListPrefabsMessage');
	}
}

/** Place a new instance of prefab `name` with its pivot at `transform` ({left,up,forward,trans} table). */
export class PlacePrefabMessage extends Message {
	constructor(public name: string, public transform: ILinearTransform) {
		super('PlacePrefabMessage');
	}
}

/** Write the current state of placed instance `instanceId` back into its prefab (new version). */
export class UpdatePrefabMessage extends Message {
	constructor(public instanceId: string) {
		super('UpdatePrefabMessage');
	}
}

/** Rebuild placed instance `instanceId` from its prefab's definition (same instance id, fresh objects). */
export class RevertPrefabMessage extends Message {
	constructor(public instanceId: string) {
		super('RevertPrefabMessage');
	}
}

/** Rebuild every placed instance of prefab `name` that is older than its current version. */
export class UpdatePrefabCopiesMessage extends Message {
	constructor(public name: string) {
		super('UpdatePrefabCopiesMessage');
	}
}

export class DeletePrefabMessage extends Message {
	constructor(public name: string) {
		super('DeletePrefabMessage');
	}
}
