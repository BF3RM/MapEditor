import Vue from 'vue';
import {
	AssetPreview,
	Asset,
	AssetEdits,
	LibraryEntry,
	Material,
	Piece,
	PreviewOptions,
	renderTarget
} from './AssetPreview';
import type { ShaderEditRequest } from './InspectionGraph';
import type { AnimationInspectionRequest, CatalogRequest, ProgramEdits, ShaderInspectionRequest } from './RimeRequests';
import { asList, inEngine, on } from '@/script/modules/VEXT';

// Rime's diagnostic for a failed save. node and pin are the graph's own identifiers. command and args are the Rime
// command that failed.
export interface SaveError {
	code?: string;
	message?: string;
	slot?: string;
	field?: string;
	surface?: string;
	node?: string;
	pin?: string;
	line?: number;
	profile?: string;
	state?: string;
	command?: string;
	args?: string[];
}

// The result of a preview pick. An empty object is a miss.
export interface PickResult {
	kind?: 'world' | 'bone';
	distance?: number;
	position?: number[];
	name?: string;
}

// A read-only Rime inspection of the loaded level or, for catalog, of all installed content. surfaceKey and poolIndex name a live draw's exact solution.
// shader-edit makes the edits of a surface's pixel programs in every pixel program that renders in the same mode, and
// makes the game run the edited surface when apply is set. shader-revert restores the level's own surface of an edited
// surface key. saved-maps and saved-map are the maps that the author saved, and the installed assets of one of them.
export type InspectRequest =
	| ({ kind: 'shader' } & ShaderInspectionRequest)
	| ({ kind: 'shader-edit' } & ShaderEditRequest)
	| { kind: 'shader-revert'; target: string }
	| ({ kind: 'animation' } & Omit<AnimationInspectionRequest, 'level' | 'configuration'>)
	| { kind: 'saved-maps' }
	| { kind: 'saved-map'; project: number }
	| ({ kind: 'catalog' } & Omit<CatalogRequest, 'cache'>);

// A failed inspection. status is the HTTP status of the server's reply.
export type InspectionError = Error & { status: number };

export const session = Vue.observable({
	asset: null as Asset | null,
	revision: 0,
	status: 'Waiting for Blender',
	owner: false,
	// The name of the model that the material editor shows in place of the project's asset, such as a weapon's.
	guest: '',
	shared: null as PreviewOptions | null,
	frame: 0,
	error: null as SaveError | null,
	// What the loaded model supports, as reported by the client once it is ready.
	physics: { boneCollision: false, ragdoll: false, breakable: false },
	pick: null as PickResult | null,
	ragdoll: false,
	// Counts server resets: the project changed or was restored, and the history of the earlier asset is void.
	resets: 0
});

// The edited surfaces the game runs, by surface key, with the edits by the program they were made on and the surface the
// programs belong to. name is set on a surface that one material names in place of that surface. The client sends the
// whole set whenever it changes, also while no asset view is open.
export interface LiveSurface {
	programs: ProgramEdits[];
	surface?: string;
	name?: string;
}
export const liveShaders = Vue.observable({
	surfaces: {} as Record<string, LiveSurface>
});

on('ShaderLive', (list: any) => {
	const surfaces: typeof liveShaders.surfaces = {};
	for (const entry of asList(list)) {
		if (entry.target) {
			surfaces[entry.target] = { programs: asList(entry.programs), surface: entry.surface, name: entry.name };
		}
	}
	liveShaders.surfaces = surfaces;
});

function clearPhysics() {
	session.physics = { boneCollision: false, ragdoll: false, breakable: false };
	session.pick = null;
	session.ragdoll = false;
}

// An edit of a guest model, as an ordinary edit goes to the server.
export interface GuestEdit {
	change: 'layout' | 'materials' | 'model';
	editor: AssetEdits;
	library?: Library;
	// The library before the edit.
	savedLibrary: Library;
}

// Saves an edit of a guest model. A refused edit rejects with the message, and with Rime's diagnostic as details.
type GuestSave = (edit: GuestEdit) => Promise<void>;

let saveGuest: GuestSave | undefined;
// Whether this client owns the project's asset. A guest model needs no ownership.
let ownsAsset = false;
let view: AssetPreview | undefined;
let timer = 0;
let connected = false;
let users = 0;
let flight: { id: string } | undefined;
let pending: AssetEdits | undefined;
let onRefused: ((saved: AssetEdits) => void) | undefined;
let checking = false;
let browserSession: string | undefined;
let buildRequested = false;
let resync = false;
let closing = false;
let rebased = false;
let expected = 0;
let inspection:
	| {
			id: number;
			resolve: (report: unknown) => void;
			reject: (error: InspectionError) => void;
	  }
	| undefined;
let inspections = 0;
let queue: Promise<unknown> = Promise.resolve();

// The effective editor, raw editor and library the server saved last, to tell what an edit changes.
let saved: AssetEdits = {};
let savedRaw: AssetEdits = {};
let savedLibrary: Record<string, LibraryEntry> = {};
let sent:
	| {
			editor: AssetEdits;
			raw: AssetEdits;
			library: Record<string, LibraryEntry>;
			refused?: (saved: AssetEdits) => void;
	  }
	| undefined;

type Library = Record<string, LibraryEntry>;

function clone<T>(value: T): T {
	return JSON.parse(JSON.stringify(value));
}

// The key that the edits for every use of a slot's material have in the library.
export function materialKey(material: Material) {
	return material.material || material.id;
}

// Null, an empty string or array, or an object of empty members.
function isEmpty(value: unknown): boolean {
	if (value === null || value === undefined || value === '') return true;
	if (Array.isArray(value)) return !value.length;
	return typeof value === 'object' && Object.values(value as object).every(isEmpty);
}

// JSON with sorted keys and without empty members, so editors that differ only in member order or empty fields match.
// The members named in ignored are left out at every depth.
function canonical(value: unknown, ignored: string[] = []): string {
	return JSON.stringify(value, (_key, item) => {
		if (!item || typeof item !== 'object' || Array.isArray(item)) return item;
		const sorted: Record<string, unknown> = {};
		for (const key of Object.keys(item).sort()) {
			if (!isEmpty(item[key]) && !ignored.includes(key)) sorted[key] = item[key];
		}
		return sorted;
	});
}

// JSON with sorted keys and every member, so libraries that differ only in member order match and a null entry, an
// empty entry and no entry differ.
function sorted(value: unknown): string {
	return JSON.stringify(value, (_key, item) => {
		if (!item || typeof item !== 'object' || Array.isArray(item)) return item;
		const result: Record<string, unknown> = {};
		for (const key of Object.keys(item).sort()) result[key] = item[key];
		return result;
	});
}

// Without placement, graph layouts and node positions, which only move the preview and the graph views.
function withoutLayout(editor: AssetEdits) {
	return canonical(editor, ['placement', 'layout', 'x', 'y']);
}

// What the build reads outside the materials: fixed parts, supports and the animation graph.
function structure(editor: AssetEdits, parts: Piece[]) {
	const fixed = parts.map((part) => editor.fixed?.[part.id] ?? part.fixed);
	const connections = (editor.connections || []).map((pair) => pair.slice().sort().join('\n')).sort();
	const animation = editor.animation?.states.length ? editor.animation : undefined;
	return canonical({ fixed, connections, animation }, ['x', 'y']);
}

// layout changes no build input. materials changes only shaders. model changes the mesh, physics or animation.
function changeOf(before: AssetEdits, after: AssetEdits, parts: Piece[]) {
	if (withoutLayout(before) === withoutLayout(after)) return 'layout';
	return structure(before, parts) === structure(after, parts) ? 'materials' : 'model';
}

// The library after an edit. A material shared with every use stores its graph and color, and a slot that stops being
// shared records a reset. A layout edit only moves the shared graph's nodes.
function shareOf(before: AssetEdits, after: AssetEdits, library: Library, materials: Material[], layout: boolean) {
	const result = clone(library);
	for (const material of materials) {
		const { id } = material;
		const key = materialKey(material);
		const scope = after.scopes?.[id];
		const entry = result[key];
		if (layout) {
			const graph = after.graphs?.[id];
			if (scope === 'material' && entry?.graphs && graph) entry.graphs.layout = clone(graph.layout);
		} else if (scope === 'material') {
			// Slots with one material share the entry. The one that changed gives the new value.
			if (entry && canonical(slotOf(before, id)) === canonical(slotOf(after, id))) continue;
			result[key] = {};
			if (after.graphs?.[id]) result[key]!.graphs = clone(after.graphs[id]);
			if (after.colors?.[id]) result[key]!.colors = clone(after.colors[id]);
		} else if (!scope && before.scopes?.[id] === 'material') {
			result[key] = null;
		}
	}
	return result;
}

function slotOf(editor: AssetEdits, id: string) {
	return { scope: editor.scopes?.[id], graph: editor.graphs?.[id], color: editor.colors?.[id] };
}

// The editor to save: the draft, except that a slot the edit leaves as it was keeps its saved raw edits, which the
// library may hide.
function rawOf(after: AssetEdits, materials: Material[]): AssetEdits {
	const result = clone(after);
	for (const { id } of materials) {
		if (canonical(slotOf(saved, id)) !== canonical(slotOf(after, id))) continue;
		for (const member of ['scopes', 'graphs', 'colors'] as const) {
			const value = savedRaw[member]?.[id];
			if (value === undefined) delete result[member]?.[id];
			else ((result[member] ||= {}) as Record<string, unknown>)[id] = clone(value);
		}
	}
	return result;
}

// The effective editor is the saved editor with the library applied, as Rime builds it.
function rebase(asset: Asset) {
	savedLibrary = clone(asset.library || {});
	saved = clone(asset.effective || {});
	savedRaw = clone(asset.editor || {});
}

// The saved edits for every use of a slot's material.
export function libraryEntry(material: Material): LibraryEntry | undefined {
	return savedLibrary[materialKey(material)];
}

// The server changed or restored the project. Its revisions are the new project's, so nothing of the earlier asset
// stays, even when the next one has the same id. The next asset event is the new base.
function reset() {
	session.resets++;
	session.revision = 0;
	pending = undefined;
	buildRequested = false;
	resync = false;
	rebased = false;
	expected = 0;
	saved = {};
	savedRaw = {};
	savedLibrary = {};
	view?.dispose();
	view = undefined;
	session.asset = null;
	clearPhysics();
}

// Structured replies arrive as objects from the engine and as JSON text from a bridge that serializes them.
function asObject(data: unknown): any {
	return typeof data === 'string' ? JSON.parse(data) : data || {};
}

function send(op: string, data = {}) {
	window.vext.SendEvent('Asset', { op, data: JSON.stringify(data) });
}

function receive(asset: Asset) {
	// After a conflict the base is taken whatever its revision. In normal saves the result sets the
	// revision before the matching base arrives, and that base must not replace the editor draft.
	if (connected && (resync || asset.revision !== session.revision)) {
		const previous = session.asset?.id === asset.id ? view?.placement() : undefined;
		session.revision = asset.revision;
		rebase(asset);
		pending = undefined;
		buildRequested = false;
		view?.dispose();
		session.asset = Object.freeze(asset);
		clearPhysics();
		if (!resync) session.status = inEngine ? 'Loading model' : 'Open VeniceEditor in the game to preview';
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
	if (!succeeded(status)) throw new Error(result.message || 'VeniceEditor server unavailable');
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

// The game answers with Rime's report as JSON text and the HTTP status of the server's reply.
function receiveInspection(id: number, { status, report }: { status: number; report: string }) {
	let result: unknown;
	try {
		result = JSON.parse(report);
	} catch {
		settleInspection(id, 500, { message: "The answer of the server can't be read. Try again." });
		return;
	}
	settleInspection(id, status, result);
}

// Resolves with Rime's inspection report. One inspection runs at a time and later requests wait in turn. It changes
// neither the asset nor its preview.
export function inspect(request: InspectRequest): Promise<unknown> {
	const run = () => startInspection(request);
	const result = queue.then(run, run);
	queue = result.catch(() => undefined);
	return result;
}

function startInspection(request: InspectRequest): Promise<unknown> {
	if (!connected) return Promise.reject(inspectionError(503, 'The asset view is closed.'));
	const id = ++inspections;
	const promise = new Promise<unknown>((resolve, reject) => {
		inspection = { id, resolve, reject };
	});
	if (inEngine) {
		// Rime can take longer than any fixed timeout. Closing the view settles the inspection instead.
		window.vext
			.request('Asset', { op: 'inspect', data: JSON.stringify(request) }, 0)
			.then((reply) => receiveInspection(id, reply));
	} else {
		call('inspect', request).then(
			({ status, result }) => settleInspection(id, status, result),
			() => settleInspection(id, 503, { message: 'VeniceEditor server unavailable' })
		);
	}
	return promise;
}

async function refresh() {
	if (flight || checking) return;
	checking = true;
	try {
		const current = await request('session');
		if (!connected || flight) return;
		if (current.session !== browserSession) {
			reset();
			browserSession = current.session;
		}
		if (!current.revision) session.status = 'Send an asset from Blender';
		else if (current.revision !== session.revision || resync) {
			const { status, result: asset } = await call('metadata');
			if (!succeeded(status)) {
				session.status = asset.message;
				return;
			}
			if (!flight && asset.session === browserSession && (resync || asset.revision >= session.revision)) {
				receive(asset);
			}
		}
	} catch {
		session.status = 'Join a VeniceEditor server in the game';
	} finally {
		checking = false;
	}
}

on('AssetEvent', ({ kind, data }: { kind: string; data: any }) => {
	if (!connected) return;
	if (session.guest) {
		// The project's asset comes again when the guest model closes.
		if (kind === 'owner') ownsAsset = data === 'yes';
		// This client's own import arrived.
		if (kind === 'reset' || kind === 'show') closeGuest();
		return;
	}
	if (kind === 'reset') reset();
	if (kind === 'asset') receive(JSON.parse(data));
	if (kind === 'shaders' && session.asset) {
		const update = JSON.parse(data);
		const newer = update.revision > session.revision || (rebased && update.revision === session.revision);
		if (!resync && newer) {
			rebased = false;
			pending = undefined;
			buildRequested = false;
			session.revision = update.revision;
			session.asset = Object.freeze({
				...session.asset,
				editor: update.editor,
				library: update.library,
				effective: update.effective,
				revision: update.revision
			});
			rebase(session.asset);
		}
	}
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
});

// Each view that uses the session calls connect() once and close() once. The session stays open while any
// view uses it.
export function connect() {
	users++;
	closing = false;
	if (connected) return;
	connected = true;
	if (inEngine) {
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
	const edit = sent;
	sent = undefined;
	if (done.id === session.asset?.id) {
		session.error = succeeded(status) || status === 409 ? null : result.error || null;
		if (succeeded(status)) {
			if (edit) {
				saved = edit.editor;
				savedRaw = edit.raw;
				savedLibrary = edit.library;
			}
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
			edit?.refused?.(saved);
		}
	}
	flush();
	if (closing && !flight) disconnect();
}

// Shows a model that is not the project's asset in the material editor. The project's asset stays as it is on the server.
export async function showGuest(asset: Asset, save: GuestSave) {
	while (flight && !session.guest) await new Promise((resolve) => window.setTimeout(resolve, 100));
	if (!session.guest) ownsAsset = session.owner;
	saveGuest = save;
	pending = undefined;
	resync = false;
	expected = 0;
	buildRequested = false;
	view?.dispose();
	view = undefined;
	clearPhysics();
	rebase(asset);
	session.guest = asset.name;
	session.owner = true;
	session.revision = asset.revision;
	session.error = null;
	session.status = 'You see a change when the model is built.';
	session.asset = Object.freeze(asset);
}

// Goes back to the project's asset.
export function closeGuest() {
	if (!session.guest) return;
	saveGuest = undefined;
	session.guest = '';
	session.owner = ownsAsset;
	session.asset = null;
	session.revision = 0;
	session.error = null;
	session.status = 'Send an asset from Blender';
	pending = undefined;
	saved = {};
	savedRaw = {};
	savedLibrary = {};
	if (connected && inEngine) send('open');
}

async function flush() {
	// After a conflict the base is older than the server's revision until the shader update arrives.
	if (!connected || !session.owner || flight || resync || session.revision < expected || !session.asset) return;
	if (!pending && !buildRequested) return;
	const action = pending ? 'edit' : 'build';
	const data: { id: string; revision: number; session: string; [member: string]: unknown } = {
		id: session.asset.id,
		revision: session.revision,
		session: session.asset.session
	};
	if (pending) {
		const { materials, parts } = session.asset;
		const change = changeOf(saved, pending, parts);
		const library = shareOf(saved, pending, savedLibrary, materials, change === 'layout');
		const raw = rawOf(pending, materials);
		Object.assign(data, { change, editor: raw, effective: pending });
		if (sorted(library) !== sorted(savedLibrary)) data.library = library;
		sent = { editor: pending, raw, library, refused: onRefused };
	}
	pending = undefined;
	rebased = false;
	if (action === 'build') buildRequested = false;
	const mine = (flight = { id: data.id });
	if (saveGuest) {
		const { change, editor, library } = data as unknown as GuestEdit;
		if (change !== 'layout') session.status = 'Building the model...';
		saveGuest({ change, editor, library, savedLibrary }).then(
			() => finish(mine, 200, { message: 'Saved' }),
			(error) => finish(mine, 500, { message: error.message, error: error.details })
		);
		return;
	}
	if (inEngine) {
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

// refused gets the saved editor when the server refuses the edit.
export function publish(editor: AssetEdits, refused?: (saved: AssetEdits) => void) {
	if (!session.owner) return;
	pending = inEngine ? { ...editor, placement: view?.placement().toArray() } : editor;
	onRefused = refused;
	flush();
}

export function preview(options: PreviewOptions) {
	// The weapon shows a guest model.
	if (session.guest) return;
	view?.update(options);
	if (inEngine && session.owner) send('preview', { ...options, origin: view?.placement().toArray() });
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
	if (!session.owner || session.guest) return;
	buildRequested = true;
	session.status = 'Building with Rime…';
	flush();
}

export function close() {
	if (!users) return;
	users--;
	if (users) return;

	// Closing the last view right after an edit still delivers it. The session ends when the save finishes.
	if (flight) {
		closing = true;
		return;
	}
	disconnect();
}

function disconnect() {
	closing = false;
	connected = false;
	if (inspection) settleInspection(inspection.id, 503, { message: 'The asset view was closed.' });
	if (inEngine) send('close');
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
	session.guest = '';
	saveGuest = undefined;
	session.owner = false;
	session.shared = null;
	session.frame = 0;
	clearPhysics();
}
