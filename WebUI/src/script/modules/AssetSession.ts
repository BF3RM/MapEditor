import Vue from 'vue';
import { AssetPreview, Asset, AssetEdits, PreviewOptions, renderTarget } from './AssetPreview';

export const session = Vue.observable({
	asset: null as Asset | null,
	revision: 0,
	status: 'Waiting for Blender',
	owner: false,
	shared: null as PreviewOptions | null,
	frame: 0
});

let view: AssetPreview | undefined;
let timer = 0;
let connected = false;
let sending = false;
let pending: AssetEdits | undefined;
let checking = false;
let buildRequested = false;

function native() {
	return (window as any).WebUI;
}

function send(operation: string, data = {}) {
	native().Call('DispatchEventLocal', 'MapEditor:Asset', operation + ':' + JSON.stringify(data));
}

function receive(asset: Asset) {
	if (connected && asset.revision !== session.revision) {
		const previous = session.asset?.id === asset.id ? view?.placement() : undefined;
		session.revision = asset.revision;
		pending = undefined;
		buildRequested = false;
		view?.dispose();
		session.asset = Object.freeze(asset);
		session.status = native() ? 'Loading model' : 'Open MapEditor in the game to preview';
		view = new AssetPreview(asset, (frame) => (session.frame = frame), previous);
	}
}

async function request(path: string, data?: any) {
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
	const result = await response.json();
	if (!response.ok) throw new Error(result.message || 'MapEditor server unavailable');
	return result;
}

async function refresh() {
	if (sending || checking) return;
	checking = true;
	try {
		const current = await request('revision');
		if (!current) session.status = 'Send an asset from Blender';
		else if (current !== session.revision && !sending) {
			const asset = await request('metadata');
			if (!sending && asset.revision >= session.revision) receive(asset);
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
			if (kind === 'owner') session.owner = data === 'yes';
			if (kind === 'status') session.status = data;
			if (kind === 'target') renderTarget.id = Number(data);
			if (kind === 'preview' && !session.owner) {
				const options = JSON.parse(data);
				view?.update(options);
				session.shared = options;
			}
			if (kind === 'saved') {
				const result = JSON.parse(data);
				sending = false;
				if (result.revision) session.revision = result.revision;
				else pending = undefined;
				session.status = result.message;
				flush();
			}
		};
		send('open');
	} else {
		session.owner = true;
		refresh();
		timer = window.setInterval(refresh, 800);
	}
}

async function flush() {
	if (!connected || !session.owner || sending || !session.asset) return;
	if (!pending && !buildRequested) return;
	const action = pending ? 'edit' : 'build';
	const data = { id: session.asset.id, revision: session.revision, editor: pending };
	pending = undefined;
	if (action === 'build') buildRequested = false;
	sending = true;
	if (native()) {
		send(action, data);
		return;
	}
	try {
		const result = await request(action, data);
		if (!connected || data.id !== session.asset?.id) return;
		if (action === 'edit') session.revision = result.revision;
		session.status = result.message;
	} catch (error) {
		session.status = String(error);
		pending = undefined;
		buildRequested = false;
		if (action === 'edit') session.revision = 0;
	} finally {
		sending = false;
		flush();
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
	if (native()) send('close');
	window.clearInterval(timer);
	view?.dispose();
	view = undefined;
	renderTarget.id = 0;
	session.revision = 0;
	sending = false;
	buildRequested = false;
	pending = undefined;
	session.asset = null;
	session.owner = false;
	session.shared = null;
	session.frame = 0;
}
