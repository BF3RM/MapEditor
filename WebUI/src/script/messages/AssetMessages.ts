import { Message } from '@/script/messages/Message';
import { IAssetConnection, IAssetMember } from '@/script/modules/Signals';

/**
 * Editor-authored blueprint assets (ext/Server/AssetManager.lua). The client ext (MessageActions)
 * forwards each as one JSON NetEvent; the server answers with `AssetResult` and publishes the changed
 * recipes with `SetAssets`. Field names are what the Lua decodes.
 */

/** A new asset: empty (a GameObject from nothing) or with initial members. */
export class CreateAssetMessage extends Message {
	constructor(
		public name: string,
		public members?: Partial<IAssetMember>[],
		public connections?: Partial<IAssetConnection>[]
	) {
		super('CreateAssetMessage');
	}
}

/**
 * One batch of edits = one new version. Ops: addMember {member, index?}, removeMember {key},
 * moveMember {key, index}, setField {key, field, type, value}, clearField {key, field},
 * setTransform {key, transform}, connect {connection}, disconnect {id}, revertOverride {index}, goBack {version}.
 * `change` says what the author did, for the list of versions.
 */
export class EditAssetMessage extends Message {
	constructor(public name: string, public ops: any[], public change?: string) {
		super('EditAssetMessage');
	}
}

export class DeleteAssetMessage extends Message {
	constructor(public name: string) {
		super('DeleteAssetMessage');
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

/** Move placed objects under an asset instance: they become members of its asset (every instance gets them). */
export class ReparentToAssetMessage extends Message {
	constructor(public guids: string[], public parent: string) {
		super('ReparentToAssetMessage');
	}
}

/** Take a child object out of its asset instance: the member leaves the asset, a standalone copy stays. */
export class UnparentFromAssetMessage extends Message {
	constructor(public guid: string) {
		super('UnparentFromAssetMessage');
	}
}
