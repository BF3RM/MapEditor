import * as THREE from 'three';
import Vue from 'vue';

import type { AnimationGraph, MaterialGraph } from './AssetGraph';

export interface Piece {
	id: string;
	name: string;
	fixed: boolean;
}
export interface Clip {
	id: string;
	name: string;
	frames: number;
	rate: number;
}
export interface Material {
	id: string;
	name: string;
	color: number[];
	texture?: string;
}

export interface Asset {
	id: string;
	name: string;
	materials: Material[];
	parts: Piece[];
	clips: Clip[];
	revision: number;
	bounds: [number[], number[]];
	colliders: Collider[];
	editor: AssetEdits;
}

interface Collider {
	part: string;
	min: number[];
	max: number[];
	bone?: number;
	localMin?: number[];
	localMax?: number[];
}

export interface AssetEdits {
	placement?: number[];
	sources?: Record<string, string>;
	colors?: Record<string, number[]>;
	fixed?: Record<string, boolean>;
	connections?: string[][];
	scopes?: Record<string, string>;
	graphs?: Record<string, MaterialGraph>;
	animation?: AnimationGraph;
}

export interface PreviewOptions {
	view: string;
	ortho: boolean;
	shading: string;
	orbit: number;
	tilt: number;
	zoom: number;
	frame: number;
	mesh: boolean;
	collision?: boolean;
	supports?: boolean;
	part?: string;
	clip?: string;
	playing?: boolean;
	event?: string;
	blend?: number;
	state?: string;
	inputs?: Record<string, number>;
	origin?: number[];
}

export const renderTarget = Vue.observable({ id: 0, style: {} });

export class AssetPreview {
	private origin: THREE.Vector3;
	private options?: PreviewOptions;
	private timer = 0;

	constructor(private asset: Asset, private setFrame: (frame: number) => void, previous?: THREE.Vector3) {
		const [low, high] = asset.bounds.map((xyz) => new THREE.Vector3().fromArray(xyz));
		const center = low.clone().lerp(high, 0.5);
		const camera = window.editor.threeManager.camera;
		const distance = Math.max(1, low.distanceTo(high) / Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)));
		this.origin =
			previous ||
			camera.getWorldDirection(new THREE.Vector3()).multiplyScalar(distance).add(camera.position).sub(center);
		if (asset.editor.placement) this.origin.fromArray(asset.editor.placement);
		window.addEventListener('resize', this.resize);
	}

	public placement() {
		return this.origin.clone();
	}

	resize = () => {
		if (this.options) this.send(this.options);
	};

	private send(options: PreviewOptions) {
		const native = (window as any).WebUI;
		if (!native) return;
		const view = document.querySelector('.fx-viewport')?.getBoundingClientRect();
		const panel = document.querySelector('.asset-overlay')?.getBoundingClientRect();
		const left = Math.max(0, view?.left || 0);
		const top = Math.max(0, view?.top || 0);
		const right = Math.min(window.innerWidth, view?.right || window.innerWidth, panel?.left || window.innerWidth);
		const bottom = Math.min(window.innerHeight, view?.bottom || window.innerHeight);
		const width = Math.max(0, right - left);
		const height = Math.max(0, bottom - top);
		renderTarget.style = {
			left: left + 'px',
			top: top + 'px',
			width: width + 'px',
			height: height + 'px'
		};
		const rect = [
			left / window.innerWidth,
			top / window.innerHeight,
			width / window.innerWidth,
			height / window.innerHeight
		];
		const message = JSON.stringify({ ...options, origin: this.origin.toArray(), rect });
		native.Call('DispatchEventLocal', 'MapEditor:AssetControls', message);
	}

	public update(options: PreviewOptions) {
		if (options.origin) this.origin.fromArray(options.origin);
		this.options = { ...options, event: undefined };
		this.send(options);
		window.clearInterval(this.timer);
		this.setFrame(options.frame);
		const clip = this.asset.clips.find((item) => item.id === options.clip);
		if (!clip || !options.playing) return;
		const start = performance.now();
		this.timer = window.setInterval(() => {
			const elapsed = Math.floor(((performance.now() - start) * clip.rate) / 1000);
			this.setFrame((options.frame + elapsed) % clip.frames);
		}, 1000 / clip.rate);
	}

	public dispose() {
		window.clearInterval(this.timer);
		window.removeEventListener('resize', this.resize);
	}
}
