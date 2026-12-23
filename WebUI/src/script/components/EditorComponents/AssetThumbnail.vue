<template>
	<img v-if="url" class="asset-thumbnail" :src="url" />
	<div v-else class="asset-thumbnail-slot">
		<slot></slot>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { Blueprint } from '@/script/types/Blueprint';
import { signals } from '@/script/modules/Signals';
import { on } from '@/script/modules/VEXT';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import type { CatalogItem } from '@/script/modules/AssetCatalog';

// Captured at twice the 36px tile icon. Change SETTINGS whenever the capture framing or lighting
// in ext/Client/AssetThumbnail.lua changes, so cached images from the old setup are not reused.
const SIZE = 72;
const SETTINGS = 'v2';
const MEMORY_LIMIT = 256;

interface ThumbnailRequest {
	key: string;
	partition?: string;
	instance?: string;
	variation?: number;
	guid?: string;
}

type Listener = (url: string) => void;

// Data URLs by key, oldest first. '' marks a key the client could not render.
const urls = new Map<string, string>();
const listeners = new Map<string, Set<Listener>>();

// Material keys hash the object's overrides. Bumped after every echoed EBX field change, so the
// keys of edited objects are computed again.
const overrideState = Vue.observable({ tick: 0 });

signals.setEBXField.connect(() => setTimeout(() => overrideState.tick++, 0));

// url is missing when the client dropped the request from its full queue. The tile keeps its icon and asks again
// the next time it is shown.
on('Thumbnail', ({ key, url }: { key: string; url?: string }) => {
	const waiting = listeners.get(key);
	listeners.delete(key);

	if (url === undefined) {
		return;
	}

	urls.delete(key);
	urls.set(key, url);

	if (urls.size > MEMORY_LIMIT) {
		urls.delete(urls.keys().next().value as string);
	}

	if (waiting) {
		waiting.forEach((listener) => listener(url));
	}
});

function request(message: ThumbnailRequest, listener: Listener) {
	const url = urls.get(message.key);

	if (url !== undefined) {
		listener(url);
		return;
	}

	let waiting = listeners.get(message.key);

	if (!waiting) {
		waiting = new Set();
		listeners.set(message.key, waiting);
		window.vext.SendEvent('Thumbnail', message);
	}

	waiting.add(listener);
}

function cancel(key: string, listener: Listener) {
	const waiting = listeners.get(key);

	if (!waiting || !waiting.delete(listener) || waiting.size > 0) {
		return;
	}

	listeners.delete(key);
	window.vext.SendEvent('Thumbnail', { key, cancel: true });
}

function hash(text: string): string {
	let value = 0x811c9dc5;

	for (let i = 0; i < text.length; i++) {
		value ^= text.charCodeAt(i);
		value = Math.imul(value, 0x01000193);
	}

	return (value >>> 0).toString(16);
}

function blueprintRequest(blueprint: Blueprint): ThumbnailRequest {
	const source = blueprint.getSource();
	return { key: ['bp', source.partition, source.instance, source.variation, SIZE, SETTINGS].join(':'), ...source };
}

// The key does not need the blueprint, so a picture that was made once also shows on levels that do not have the asset.
function catalogRequest(catalog: CatalogItem, blueprint: Blueprint | null): ThumbnailRequest {
	const key = ['catalog', catalog.id.toLowerCase(), catalog.revision, SIZE, SETTINGS].join(':');
	return { key, ...blueprint?.getSource() };
}

function materialRequest(entry: MaterialEntry): ThumbnailRequest | null {
	const object = window.editor.getGameObjectByGuidStr(entry.objectGuid);

	if (!object) {
		return null;
	}

	const guid = entry.objectGuid.toLowerCase();
	const overrides = hash(JSON.stringify([object.overrides, object.blueprintOverrides]));

	return {
		key: ['mat', guid, entry.slot, overrides, SIZE, SETTINGS].join(':'),
		guid
	};
}

@Component
export default class AssetThumbnail extends Vue {
	@Prop()
	asset: any;

	url = '';

	private key = '';

	// Loaded blueprints, installed catalog items, and materials of level objects. Anything else keeps the default slot.
	get request(): ThumbnailRequest | null {
		const asset = this.asset;

		if (asset instanceof Blueprint) {
			return blueprintRequest(asset);
		}

		if (asset && asset.catalog) {
			return catalogRequest(asset.catalog, asset.blueprint || asset.shown);
		}

		if (asset && asset.entry) {
			// Read the tick so the key is computed again after an override change.
			return overrideState.tick >= 0 ? materialRequest(asset.entry) : null;
		}

		return null;
	}

	@Watch('request', { immediate: true })
	onRequest(next: ThumbnailRequest | null, last?: ThumbnailRequest | null) {
		if (next && next.key === last?.key && next.partition === last.partition) {
			return;
		}

		this.release();
		this.url = '';

		if (next) {
			this.key = next.key;
			request(next, this.onUrl);
		}
	}

	beforeDestroy() {
		this.release();
	}

	private onUrl(url: string) {
		this.url = url;
	}

	private release() {
		if (this.key) {
			cancel(this.key, this.onUrl);
			this.key = '';
		}
	}
}
</script>

<style scoped>
.asset-thumbnail {
	width: 36px;
	height: 36px;
	flex: 0 0 auto;
	margin-bottom: 4px;
}
.asset-thumbnail-slot {
	display: flex;
	flex: 0 0 auto;
}
</style>
