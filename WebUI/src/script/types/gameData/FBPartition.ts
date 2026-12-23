import { Guid } from '@/script/types/Guid';
import { getFilename, getPaths } from '@/script/modules/Utils';
import { AxiosResponse } from 'axios';
import Partition from '@/script/types/ebx/Partition';
import Instance from '@/script/types/ebx/Instance';
import { Dictionary } from 'typescript-collections';
import { GameObject } from '@/script/types/GameObject';
import Vue from 'vue';
const axios = require('axios').default;

// In game the server serializes the live partition (ext/Server/PartitionSerializer.lua). `instance` is a
// target-instance-guid hint: for an external reference whose partition is not in the server's Partition:Loaded
// cache, the server resolves that single instance and returns a one-instance partition.
function requestPartitionFromGame(guid: string, name: string, instance?: string): Promise<EBX.JSON.Partition> {
	return window.vext.request<EBX.JSON.Partition>('RequestPartitionData', { guid, name, instance });
}

export class FBPartition {
	public typeName: string;
	public instanceCount: number;
	public _data: any = undefined;
	public isLoaded = false;
	// Set when loading threw, so callers can distinguish a failure from a genuinely empty partition.
	public loadError: Error | null = null;
	// Optional target-instance-guid hint for the server's single-instance fallback (set when this
	// partition is registered to resolve one external reference).
	public instanceHint: string | null = null;

	private promise: Promise<AxiosResponse<EBX.JSON.Partition>> | undefined;
	constructor(
		public name: string,
		public guid: Guid,
		public primaryInstanceGuid: Guid | null = null,
		public instances: { [guid: string]: Instance } = {}
	) {}

	get primaryInstance(): Instance | null {
		if (this.primaryInstanceGuid) {
			return this.instances[this.primaryInstanceGuid.toString().toLowerCase()];
		}
		return null;
	}

	get bundlesReferencedIn() {
		return editor.fbdMan.getBundlesReferencedIn(this.name);
	}

	get paths() {
		return getPaths(this.name);
	}

	get id() {
		return this.guid.toString();
	}

	get fileName() {
		return getFilename(this.name);
	}

	public get data() {
		if (this.promise) {
			// In case the same thing is requested rapidly
			return this.promise;
		}
		return this.getData();
	}

	// Load the partition's instances from JSON, wire up the primary instance, and mark
	// loaded. Shared by both the browser (webx/proxy) and in-game (live serializer) paths.
	// Instances are keyed lowercase to match getInstance()/primaryInstance lookups — the
	// server serializer returns uppercase GUIDs, so this can't be skipped.
	// A failure here used to be swallowed by `.catch(e => console.error(e))`, which resolved the
	// promise anyway. Callers then saw a partition that had simply loaded as empty, with no error
	// and no way to tell "this partition has no instances" from "parsing it blew up". That is how a
	// single empty Vec3[] array turned into a silently blank inspector for every vehicle. Surface
	// it: identify the partition, keep it marked unloaded, and rethrow so the promise rejects.
	private reportLoadFailure(e: any): Error {
		const err = e instanceof Error ? e : new Error(String(e));
		this.isLoaded = false;
		this.loadError = err;
		// Without an answer of the game the next request asks again.
		if (e?.reply === null) this.promise = undefined;
		console.error(`[FBPartition] failed to load ${this.name} (${this.guid.toString()}):`, err);
		return err;
	}

	private ingest(json: EBX.JSON.Partition): Partition {
		const data = Partition.fromJSON(this.name, json);
		// register-on-demand partitions are created without a primary-instance guid;
		// the JSON carries it, so adopt it once the data actually arrives.
		if (!this.primaryInstanceGuid && json.$primaryInstance) {
			this.primaryInstanceGuid = new Guid(json.$primaryInstance);
		}
		// They are also named by their guid.
		if (json.$name && this.name.toLowerCase() === this.guid.toString().toLowerCase()) this.name = json.$name;
		for (const instance of json.$instances) {
			this.isLoaded = true;
			Vue.set(this.instances, instance.$guid.toLowerCase(), Instance.fromJSON(this._data, instance));
		}
		return data;
	}

	public getData(): Promise<AxiosResponse<EBX.JSON.Partition>> {
		if (this.promise) {
			// In case the same thing is requested rapidly
			return this.promise;
		}
		const webx = (window as any).webxSource;
		if (editor.debug && webx) {
			// Standalone editor: the level came from WebX, so its blueprints do too. Ask the same
			// source by partition GUID -- the object's name is only the blueprint's short name
			// ("acunit_01"), not a WebX path, and the old localhost:8899 CORS proxy is gone, so the
			// path below left the inspector at "Error: Network Error" for every object.
			this.promise = webx
				.partition(this.guid.toString(), this.instanceHint || undefined)
				.then((json: EBX.JSON.Partition | null) => {
					if (json === null) {
						throw new Error('WebX has no partition ' + this.guid.toString());
					}
					return this.ingest(json);
				})
				.catch((e: any) => {
					throw this.reportLoadFailure(e);
				});
		} else if (editor.debug) {
			// Browser dev: no game to ask, so pull the prebaked JSON from the local CORS
			// proxy (localhost) or webx directly.
			this.promise = axios
				.get(
					(location.hostname === 'localhost'
						? 'http://localhost:8899/'
						: 'https://webx.powback.com/Games/Venice/') +
						this.name +
						'.json'
				)
				.then((response: AxiosResponse<EBX.JSON.Partition>) => this.ingest(response.data))
				.catch((e: any) => {
					throw this.reportLoadFailure(e);
				});
		} else {
			// In-game: request live serialization from the server over the NetEvent bridge.
			// (Cast: the resolved value is ignored by the GameObject.partition getter, which
			// returns the FBPartition itself — same as the axios/any path above.)
			this.promise = requestPartitionFromGame(this.guid.toString(), this.name, this.instanceHint || undefined)
				.then((json: EBX.JSON.Partition) => this.ingest(json))
				.catch((e: any) => {
					throw this.reportLoadFailure(e);
				}) as unknown as Promise<AxiosResponse<EBX.JSON.Partition>>;
		}
		return this.promise!;
	}

	public getInstance(guid: Guid): Instance {
		return this.instances[guid.toString().toLowerCase()];
	}
}
