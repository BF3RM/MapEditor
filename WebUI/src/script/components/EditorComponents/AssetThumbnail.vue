<template>
	<img v-if="url" :src="url" />
	<div v-else>
		<slot></slot>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { Blueprint, type BlueprintSource } from '@/script/types/Blueprint';
import { assetSource } from '@/script/modules/BlueprintAssets';
import { signals } from '@/script/modules/Signals';
import { on } from '@/script/modules/VEXT';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import { objectItem, type CatalogItem, type ObjectItem } from '@/script/modules/AssetCatalog';
import { shippedPicture } from '@/script/modules/ShippedPictures';

// Change SETTINGS whenever the capture framing or lighting
// in ext/Client/AssetThumbnail.lua changes, so cached images from the old setup are not reused.
const SIZE = 144;
const SETTINGS = 'v3';
const MEMORY_LIMIT = 256;

interface ThumbnailRequest {
	key: string;
	partition?: string;
	instance?: string;
	variation?: number;
	guid?: string;
	// An object that the level does not have.
	item?: ObjectItem;
}

type Listener = (url: string) => void;

// Data URLs by key, oldest first. The client remembers which keys it could not render, until the next level.
const urls = new Map<string, string>();
const listeners = new Map<string, Set<Listener>>();

// Material keys hash the object's overrides. Bumped after every echoed EBX field change, so the
// keys of edited objects are computed again.
const overrideState = Vue.observable({ tick: 0 });

signals.setEBXField.connect(() => setTimeout(() => overrideState.tick++, 0));

// url is missing when the level went away before the picture was made. The tile keeps its icon and asks again the next
// time it is shown.
on('Thumbnail', receive);

function receive({ key, url }: { key: string; url?: string }) {
	const waiting = listeners.get(key);
	listeners.delete(key);

	if (url === undefined) {
		return;
	}

	if (url) {
		urls.delete(key);
		urls.set(key, url);
	}

	if (urls.size > MEMORY_LIMIT) {
		urls.delete(urls.keys().next().value as string);
	}

	if (waiting) {
		waiting.forEach((listener) => listener(url));
	}
}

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
	}

	waiting.add(listener);
	// Also when a tile waits already, because one out of view has asked with the key only.
	send(message);
}

async function send(message: ThumbnailRequest) {
	const url = await shippedPicture(message.key);

	if (url !== null) {
		receive({ key: message.key, url });
	} else if (listeners.has(message.key)) {
		window.vext.SendEvent('Thumbnail', message);
	}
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

function blueprintRequest(source: BlueprintSource): ThumbnailRequest {
	return { key: ['bp', source.partition, source.instance, source.variation, SIZE, SETTINGS].join(':'), ...source };
}

// The key does not need the blueprint, so a picture that was made once also shows on levels that do not have the asset.
function catalogRequest(catalog: CatalogItem, blueprint: Blueprint | null): ThumbnailRequest {
	const key = ['catalog', catalog.id.toLowerCase(), catalog.revision, SIZE, SETTINGS].join(':');

	if (blueprint) {
		return { key, ...blueprint.getSource() };
	}

	return { key, item: objectItem(catalog) || undefined };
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

	// A tile out of view only shows a picture that exists.
	@Prop({ default: true })
	inView!: boolean;

	url = '';

	private key = '';

	// Loaded blueprints, prefabs of the project, installed catalog items, and materials of level objects. Anything else keeps the default slot.
	get request(): ThumbnailRequest | null {
		const request = this.assetRequest;
		return request && !this.inView ? { key: request.key } : request;
	}

	private get assetRequest(): ThumbnailRequest | null {
		const asset = this.asset;

		if (asset instanceof Blueprint) {
			return blueprintRequest(asset.getSource());
		}

		if (asset && asset.recipe) {
			return blueprintRequest(assetSource(asset.recipe));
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
		if (next && next.key === last?.key && (this.url || JSON.stringify(next) === JSON.stringify(last))) {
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
