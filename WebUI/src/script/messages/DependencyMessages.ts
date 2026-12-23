import { Message } from '@/script/messages/Message';
import { CatalogItem } from '@/script/modules/AssetCatalog';

/**
 * Project dependencies (ext/Shared/Modules/ProjectDependencies.lua): installed partitions from other levels whose
 * bundles the project loads. The client ext (MessageActions) forwards each message as a NetEvent. The server sends
 * every client the whole list as WebUpdater 'SetDependencies' on change, on project load and on ListDependenciesMessage.
 * The sender of an add or remove gets WebUpdater 'DependencyResult'.
 */

// pending loads at the next level load, loaded can be placed, missing says why in reason.
export interface IProjectDependency {
	id: string;
	name: string;
	type: string;
	source: string;
	bundles: string[];
	revision: string;
	state: 'pending' | 'loaded' | 'missing';
	reason?: string;
}

// The server's answer to this player's add or remove, or a failed save or reload.
export interface IDependencyResult {
	op: 'add' | 'remove' | 'save' | 'reload';
	id?: string;
	ok: boolean;
	reason?: string;
}

/** Add an installed partition to the current project. It loads at the next level load. */
export class AddDependencyMessage extends Message {
	constructor(public item: CatalogItem) {
		super('AddDependencyMessage');
	}
}

/** Remove the dependency on partition `id`. The server refuses while a placed object uses it. */
export class RemoveDependencyMessage extends Message {
	constructor(public id: string) {
		super('RemoveDependencyMessage');
	}
}

/** Ask for the current list. The server answers this player with SetDependencies. */
export class ListDependenciesMessage extends Message {
	constructor() {
		super('ListDependenciesMessage');
	}
}
