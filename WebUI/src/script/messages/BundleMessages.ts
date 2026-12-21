import { Message } from '@/script/messages/Message';

/**
 * Bundle Manager (ext/Shared/BundleManager, ext/Server/BundleSync.lua): the content packs and extra
 * bundles a project's level loads with. They load with the level on the server and every client, so a
 * change reloads the level.
 */

/** One extra mount: a superbundle and bundles from it (lowercase names, as the catalog lists them). */
export interface IBundleMount {
	superBundle: string;
	bundles: string[];
}

export interface IBundleManifest {
	packs: string[];
	packBundles?: string[];
	mounts: IBundleMount[];
}

/** The server's state (BundleSync:Status) plus what this client loaded. */
export interface IBundleStatus {
	manifest: IBundleManifest;
	applied?: IBundleManifest;
	clientApplied?: IBundleManifest;
	availablePacks: string[];
	clients: { name: string; matches: boolean }[];
	project?: { id: number; name: string };
	level?: string;
	gameMode?: string;
	message?: string;
	error?: string;
}

/** Superbundle -> its mountable bundles (generated from the game files). */
export type IBundleCatalog = { [superBundle: string]: string[] };

/** The catalog is local to the client: answered with `BundleCatalog`. */
export class RequestBundleCatalogMessage extends Message {
	constructor() {
		super('RequestBundleCatalogMessage');
	}
}

/** Answered by the server with `BundleStatus`. */
export class RequestBundleStatusMessage extends Message {
	constructor() {
		super('RequestBundleStatusMessage');
	}
}

/** Save the manifest into the loaded project (if any) and reload the level with it. */
export class ApplyBundlesMessage extends Message {
	constructor(public manifest: IBundleManifest) {
		super('ApplyBundlesMessage');
	}
}
