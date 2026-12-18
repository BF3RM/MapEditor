import Vue from 'vue';
import { AssetPreview, Asset, AssetEdits, PreviewOptions, renderTarget } from './AssetPreview';

// Rime's diagnostic for a failed save. node and pin are the graph's own identifiers.
export interface SaveError {
	code?: string;
	message?: string;
	slot?: string;
	field?: string;
	node?: string;
	pin?: string;
	line?: number;
	profile?: string;
}

// The result of a preview pick. An empty object is a miss.
export interface PickResult {
	kind?: 'world' | 'bone';
	distance?: number;
	position?: number[];
	name?: string;
}

// A read-only Rime inspection of the loaded level. surfaceKey and poolIndex name a live draw's exact solution.
export type InspectRequest =
	| {
			kind: 'shader';
			surface?: string;
			surfaceKey?: string;
			poolIndex?: number;
			database?: string;
			path?: string;
			state?: string;
			stages?: string[];
			recover?: boolean;
	  }
	| { kind: 'animation'; subject: string; depth?: number; packages?: string[] };

// A failed inspection. status is the HTTP status of the server's reply.
export type InspectionError = Error & { status: number };

export const session = Vue.observable({
	asset: null as Asset | null,
	revision: 0,
	status: 'Waiting for Blender',
	owner: false,
	shared: null as PreviewOptions | null,
	frame: 0,
	error: null as SaveError | null,
	// What the loaded model supports, as reported by the client once it is ready.
	physics: { boneCollision: false, ragdoll: false, breakable: false },
	pick: null as PickResult | null,
	ragdoll: false
});

function clearPhysics() {
	session.physics = { boneCollision: false, ragdoll: false, breakable: false };
	session.pick = null;
	session.ragdoll = false;
}

let view: AssetPreview | undefined;
let timer = 0;
let connected = false;
let flight: { id: string } | undefined;
let pending: AssetEdits | undefined;
let checking = false;
let buildRequested = false;
let resync = false;
let rebased = false;
let expected = 0;
let inspection:
	| {
			id: number;
			resolve: (report: unknown) => void;
			reject: (error: InspectionError) => void;
			pieces: string[];
			received: number;
	  }
	| undefined;
let inspections = 0;

// Structured replies arrive as objects from the engine and as JSON text from a bridge that serializes them.
function asObject(data: unknown): any {
	return typeof data === 'string' ? JSON.parse(data) : data || {};
}

function native() {
	return (window as any).WebUI;
}

function send(operation: string, data = {}) {
	native().Call('DispatchEventLocal', 'MapEditor:Asset', operation + ':' + JSON.stringify(data));
}

function receive(asset: Asset) {
	// After a conflict the base is taken whatever its revision. In normal saves the result sets the
	// revision before the matching base arrives, and that base must not replace the editor draft.
	if (connected && (resync || asset.revision !== session.revision)) {
		const previous = session.asset?.id === asset.id ? view?.placement() : undefined;
		session.revision = asset.revision;
		pending = undefined;
		buildRequested = false;
		view?.dispose();
		session.asset = Object.freeze(asset);
		clearPhysics();
		if (!resync) session.status = native() ? 'Loading model' : 'Open MapEditor in the game to preview';
		view = new AssetPreview(asset, (frame) => (session.frame = frame), previous);
		rebased = resync;
		resync = false;
	}
}

async function call(path: string, data?: any) {
	const response = await fetch(
		'/authoring/' + path,
		data
			? {
					method: 'POST',
					headers: { 'Content-Type': 'application/json' },
					body: JSON.stringify(data)
			  }
			: { cache: 'no-store' }
	);
	return { status: response.status, result: await response.json() };
}

function succeeded(status: number) {
	return status >= 200 && status < 300;
}

async function request(path: string, data?: any) {
	const { status, result } = await call(path, data);
	if (!succeeded(status)) throw new Error(result.message || 'MapEditor server unavailable');
	return result;
}

function inspectionError(status: number, message: string): InspectionError {
	return Object.assign(new Error(message), { status });
}

// Settles the current inspection. A reply for an earlier one is ignored.
function settleInspection(id: number, status: number, result: unknown) {
	const done = inspection;
	if (!done || done.id !== id) return;
	inspection = undefined;
	if (succeeded(status)) done.resolve(result);
	else done.reject(inspectionError(status, (result as { message?: string } | null)?.message || 'Inspection failed'));
}

// The length of text in UTF-8 bytes, which is how the server counts.
function utf8Length(text: string) {
	return /[\u0080-\uffff]/.test(text) ? encodeURIComponent(text).replace(/%../g, 'x').length : text.length;
}

// The server sends the report in pieces of "id:status:first:total:data", where first and total count bytes. It is
// parsed once, when the last piece has arrived. A reply that cannot belong to a whole report fails the inspection.
function receiveInspection(text: string) {
	const current = inspection;
	if (!current) return;
	const header = /^(\d+):(\d+):(\d+):(\d+):/.exec(text);
	if (!header) {
		settleInspection(current.id, 500, { message: 'The inspection reply is malformed.' });
		return;
	}
	if (Number(header[1]) !== current.id) return;
	const [status, first, total] = header.slice(2).map(Number);
	if (first === 1) {
		current.pieces = [];
		current.received = 0;
	}
	const data = text.slice(header[0].length);
	const received = current.received + utf8Length(data);
	if (current.received + 1 !== first || received > total) {
		settleInspection(current.id, 500, { message: 'The inspection reply is incomplete or out of order.' });
		return;
	}
	current.pieces.push(data);
	current.received = received;
	if (current.received < total) return;
	let result: unknown;
	try {
		result = JSON.parse(current.pieces.join(''));
	} catch {
		settleInspection(current.id, 500, { message: 'The inspection reply is unreadable.' });
		return;
	}
	settleInspection(current.id, status, result);
}

// Resolves with Rime's inspection report. One inspection runs at a time. It changes neither the asset nor its preview.
export function inspect(request: InspectRequest): Promise<unknown> {
	if (!connected) return Promise.reject(inspectionError(503, 'The asset view is closed.'));
	if (inspection) return Promise.reject(inspectionError(503, 'An inspection is already running.'));
	const id = ++inspections;
	const promise = new Promise<unknown>((resolve, reject) => {
		inspection = { id, resolve, reject, pieces: [], received: 0 };
	});
	if (native()) {
		send('inspect', { ...request, id });
	} else {
		call('inspect', request).then(
			({ status, result }) => settleInspection(id, status, result),
			() => settleInspection(id, 503, { message: 'MapEditor server unavailable' })
		);
	}
	return promise;
}

async function refresh() {
	if (flight || checking) return;
	checking = true;
	try {
		const current = await request('revision');
		if (!current) session.status = 'Send an asset from Blender';
		else if ((current !== session.revision || resync) && !flight) {
			const asset = await request('metadata');
			if (!flight && (resync || asset.revision >= session.revision)) receive(asset);
		}
	} catch {
		session.status = 'Start the local MapEditor server';
	} finally {
		checking = false;
	}
}

export function connect() {
	if (connected) return;
	connected = true;
	if (native()) {
		(window as any).__assetEvent = (kind: string, data: string) => {
			if (!connected) return;
			if (kind === 'asset') receive(JSON.parse(data));
			if (kind === 'shaders' && session.asset) {
				const update = JSON.parse(data);
				const newer = update.revision > session.revision || (rebased && update.revision === session.revision);
				if (!resync && newer) {
					rebased = false;
					pending = undefined;
					buildRequested = false;
					session.revision = update.revision;
					session.asset = Object.freeze({ ...session.asset, editor: update.editor, revision: update.revision });
				}
			}
			if (kind === 'inspection') receiveInspection(data);
			if (kind === 'owner') session.owner = data === 'yes';
			if (kind === 'status') session.status = data;
			if (kind === 'target') renderTarget.id = Number(data);
			if (kind === 'physics') session.physics = { ...session.physics, ...asObject(data) };
			if (kind === 'pick') session.pick = asObject(data);
			if (kind === 'ragdoll') {
				const state = asObject(data);
				session.ragdoll = !!state.active;
				if (state.message) session.status = state.message;
			}
			if (kind === 'preview' && !session.owner) {
				const options = JSON.parse(data);
				view?.update(options);
				session.shared = options;
			}
			if (kind === 'saved') {
				const split = data.indexOf(':');
				finish(flight, Number(data.slice(0, split)), JSON.parse(data.slice(split + 1)));
			}
		};
		send('open');
	} else {
		session.owner = true;
		refresh();
		timer = window.setInterval(refresh, 800);
	}
}

// Native and HTTP saves both end here. A result that belongs to a closed session or another asset is dropped.
function finish(done: typeof flight, status: number, result: any) {
	if (!connected || !done || done !== flight) return;
	flight = undefined;
	if (done.id === session.asset?.id) {
		session.error = succeeded(status) || status === 409 ? null : result.error || null;
		if (succeeded(status)) {
			if (result.revision > session.revision) session.revision = result.revision;
			session.status = result.message;
		} else if (status === 409) {
			// The edit and any queued build were made against a revision the server no longer has.
			pending = undefined;
			buildRequested = false;
			resync = true;
			expected = result.revision || 0;
			session.status = result.revision
				? `${result.message} Current revision ${result.revision}.`
				: result.message;
		} else {
			// A failed save changed nothing on the server, so the preview and revision stay. A queued build would
			// package the saved state without this edit. A newer pending draft may be the correction.
			buildRequested = false;
			session.status = result.message || 'Save failed';
		}
	}
	flush();
}

async function flush() {
	// After a conflict the base is older than the server's revision until the shader update arrives.
	if (!connected || !session.owner || flight || resync || session.revision < expected || !session.asset) return;
	if (!pending && !buildRequested) return;
	const action = pending ? 'edit' : 'build';
	const data = { id: session.asset.id, revision: session.revision, editor: pending };
	pending = undefined;
	rebased = false;
	if (action === 'build') buildRequested = false;
	const mine = (flight = { id: data.id });
	if (native()) {
		send(action, data);
		return;
	}
	try {
		const { status, result } = await call(action, data);
		finish(mine, status, result);
	} catch (error) {
		finish(mine, 0, { message: String(error) });
	}
}

export function publish(editor: AssetEdits) {
	if (!session.owner) return;
	pending = native() ? { ...editor, placement: view?.placement().toArray() } : editor;
	flush();
}

export function preview(options: PreviewOptions) {
	view?.update(options);
	if (native() && session.owner) send('preview', { ...options, origin: view?.placement().toArray() });
}

// Ragdoll and pick events stay on this client. They never go through preview(), which shares with viewers.
export function pickPreview(e: MouseEvent, image: HTMLElement) {
	const point = view?.pickPoint(e, image);
	if (point) view?.sendLocal('pick', point);
}

export function ragdollPreview(start: boolean) {
	view?.sendLocal(start ? 'ragdoll' : 'ragdollReset');
}

export function resizePreview() {
	view?.resize();
}

export function build() {
	if (!session.owner) return;
	buildRequested = true;
	session.status = 'Building with Rime…';
	flush();
}

export function close() {
	if (!connected) return;
	connected = false;
	if (inspection) settleInspection(inspection.id, 503, { message: 'The asset view was closed.' });
	if (native()) send('close');
	window.clearInterval(timer);
	view?.dispose();
	view = undefined;
	renderTarget.id = 0;
	session.revision = 0;
	flight = undefined;
	resync = false;
	rebased = false;
	expected = 0;
	buildRequested = false;
	pending = undefined;
	session.asset = null;
	session.owner = false;
	session.shared = null;
	session.frame = 0;
	clearPhysics();
}
