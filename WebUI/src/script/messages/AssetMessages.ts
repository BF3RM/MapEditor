import { Message } from '@/script/messages/Message';
import { IAssetConnection, IAssetMember } from '@/script/modules/Signals';
import { ICommandHistory, VextCommand } from '@/script/types/VextCommand';

/**
 * Editor-authored blueprint assets (ext/Server/AssetManager.lua). The client ext (MessageActions)
 * forwards each as one JSON NetEvent; the server answers with `AssetResult` and publishes the changed
 * recipes with `SetAssets`. Field names are what the Lua decodes.
 */

/**
 * A new asset: empty (a GameObject from nothing) or with initial members, on which `ops` run. It gets the graph layout of
 * the prefab `from`.
 */
export class CreateAssetMessage extends Message {
	constructor(
		public name: string,
		public members?: Partial<IAssetMember>[],
		public connections?: Partial<IAssetConnection>[],
		public ops?: any[],
		public from?: string
	) {
		super('CreateAssetMessage');
	}
}

/**
 * One batch of edits = one new version. Ops: addMember {member, index?}, removeMember {key},
 * moveMember {key, index}, setField {key, field, type, value}, clearField {key, field},
 * setTransform {key, transform}, setMember {key, member}, connect {connection}, disconnect {id}, revertOverride {index},
 * goBack {version, from?}.
 * `change` says what the author did, for the list of versions.
 */
export class EditAssetMessage extends Message {
	constructor(
		public name: string,
		public ops: any[],
		public change: string,
		public history: ICommandHistory,
		/** They run only when the server takes the edit. */
		public commands: VextCommand[]
	) {
		super('EditAssetMessage');
	}
}

export class DeleteAssetMessage extends Message {
	constructor(public name: string) {
		super('DeleteAssetMessage');
	}
}

/** Brings back a deleted asset with its versions. */
export class RestoreAssetMessage extends Message {
	constructor(public name: string) {
		super('RestoreAssetMessage');
	}
}

/** A variant of `base`: overrides recorded over the base, which keep tracking it. */
export class CreateAssetVariantMessage extends Message {
	constructor(public name: string, public base: string) {
		super('CreateAssetVariantMessage');
	}
}

/** A new asset with the selected objects as members. The objects stay. */
export class CreateAssetFromSelectionMessage extends Message {
	constructor(public name: string, public guids: string[]) {
		super('CreateAssetFromSelectionMessage');
	}
}

export class ListAssetsMessage extends Message {
	constructor() {
		super('ListAssetsMessage');
	}
}

/** Asks for the versions that the library keeps of an asset. The answer is `SetAssetVersions`. */
export class ListAssetVersionsMessage extends Message {
	constructor(public name: string) {
		super('ListAssetVersionsMessage');
	}
}
