import { Message } from '@/script/messages/Message';
import { ILinearTransform } from '@/script/types/primitives/LinearTransform';

/**
 * Editor prefabs (ext/Server/PrefabManager.lua). The client ext (MessageActions) forwards each of
 * these as a NetEvent. The server answers the sender with `PrefabResult` and every client with
 * `SetPrefabs` (the whole list) when the library changed.
 * Field names are what the Lua reads off the message: name, guids, transform, instanceId.
 */

/**
 * Save the given objects (editor guids, as strings) as prefab `name`; an existing name gets a new version.
 * Objects that belong to a use leave it only with `moveFromUses`, otherwise the server refuses.
 */
export class SavePrefabMessage extends Message {
	constructor(public name: string, public guids: string[], public moveFromUses = false) {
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

/**
 * Write the current state of placed instance `instanceId` back into its prefab (new version).
 * `baseVersion` is the library version the author saw: the server refuses if it moved on meanwhile.
 * `updateUses` are other uses to rebuild from the new version. The server rebuilds only those that
 * still match the previous version exactly.
 */
export class UpdatePrefabMessage extends Message {
	constructor(public instanceId: string, public baseVersion: number, public updateUses: string[] = []) {
		super('UpdatePrefabMessage');
	}
}

/** Rebuild placed instance `instanceId` from its prefab's definition (same instance id, fresh objects). */
export class RevertPrefabMessage extends Message {
	constructor(public instanceId: string) {
		super('RevertPrefabMessage');
	}
}

export class DeletePrefabMessage extends Message {
	constructor(public name: string) {
		super('DeletePrefabMessage');
	}
}

/** Ask for one prefab definition with its members; the answer is `SetPrefab`. */
export class GetPrefabMessage extends Message {
	constructor(public name: string) {
		super('GetPrefabMessage');
	}
}

/** Write one member of placed instance `instanceId` into its prefab (new version). `updateUses` as in UpdatePrefabMessage. */
export class ApplyPrefabMemberMessage extends Message {
	constructor(public instanceId: string, public member: number, public updateUses: string[] = []) {
		super('ApplyPrefabMemberMessage');
	}
}

/** Rebuild one member of placed instance `instanceId` from its prefab's definition. */
export class ResetPrefabMemberMessage extends Message {
	constructor(public instanceId: string, public member: number) {
		super('ResetPrefabMemberMessage');
	}
}

/** Make the given objects new members of placed instance `instanceId`. Its prefab changes only on apply. */
export class AddPrefabMembersMessage extends Message {
	constructor(public instanceId: string, public guids: string[]) {
		super('AddPrefabMembersMessage');
	}
}

/** Take the given members out of placed instance `instanceId`; they stay as plain objects. Not the pivot. */
export class RemovePrefabMembersMessage extends Message {
	constructor(public instanceId: string, public guids: string[]) {
		super('RemovePrefabMembersMessage');
	}
}
