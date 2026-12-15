import * as THREE from 'three';

import type { THREEManager } from './THREEManager';
import type { AnimationGraph, MaterialGraph } from './AssetGraph';

export interface Piece {
	id: string;
	name: string;
	fixed: boolean;
	positions: number[];
	normals: number[];
	uv: number[];
	indices: number[];
	slots: number[];
	joints?: number[];
	weights?: number[];
}
export interface Clip {
	id: string;
	name: string;
	frames: number;
	rate: number;
	samples: number[];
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
	bones: { name: string; bind: number[]; parent: number }[];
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
	colors?: Record<string, number[]>;
	fixed?: Record<string, boolean>;
	connections?: string[][];
	scopes?: Record<string, string>;
	graphs?: Record<string, MaterialGraph>;
	animation?: AnimationGraph;
}

export interface PreviewOptions {
	view: string;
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

type Part = {
	source: Piece;
	mesh: THREE.Mesh<THREE.BufferGeometry, THREE.MeshStandardMaterial[]>;
};
type Box = { source: Collider; lines: THREE.LineSegments };

function detachedParts(asset: Asset, editor: AssetEdits, broken: string) {
	const neighbors = new Map<string, string[]>();
	const supported = new Set<string>();
	for (const part of asset.parts) {
		neighbors.set(part.id, []);
		if (part.id !== broken && (editor.fixed?.[part.id] ?? part.fixed)) supported.add(part.id);
	}
	for (const [a, b] of editor.connections || []) {
		if (a !== broken && b !== broken) {
			neighbors.get(a)?.push(b);
			neighbors.get(b)?.push(a);
		}
	}
	// Only detach islands when the author supplied a support graph.
	const result = new Set([broken]);
	if (editor.connections?.length) {
		for (const part of supported) {
			for (const other of neighbors.get(part) || []) supported.add(other);
		}
		for (const part of asset.parts) if (!supported.has(part.id)) result.add(part.id);
	}
	return result;
}

export class AssetPreview {
	private manager: THREEManager = window.editor.threeManager;
	private native = (window as any).WebUI;
	private root = new THREE.Group();
	private parts: Part[] = [];
	private boxes: Box[] = [];
	private materials: THREE.MeshStandardMaterial[] = [];
	private supports = new THREE.MeshStandardMaterial({ color: 0x4fe599, side: THREE.DoubleSide });
	private editor: AssetEdits;
	private options: PreviewOptions = { mesh: true, view: 'map', frame: 0 };
	private inverseBind: THREE.Matrix4[] = [];
	private origin = new THREE.Vector3();
	private size = 1;
	private start = 0;
	private broken = '';
	private detached = new Set<string>();
	private fallStart = 0;
	private request = 0;
	private lastFrame = -1;
	private dirty = true;
	private clip?: Clip;
	private center = new THREE.Vector3();
	private transition?: { clip: Clip; frame: number; start: number; duration: number };

	constructor(private asset: Asset, private setFrame: (frame: number) => void, previous?: THREE.Vector3) {
		this.editor = asset.editor;
		const camera = this.manager.camera;
		for (const slot of asset.materials) {
			const mat = new THREE.MeshStandardMaterial({ side: THREE.DoubleSide });
			if (slot.texture && !this.native) {
				mat.map = new THREE.TextureLoader().load(slot.texture, () => this.manager.setPendingRender());
				mat.map.flipY = false;
				mat.map.encoding = THREE.sRGBEncoding;
			}
			this.materials.push(mat);
		}
		for (const source of asset.parts) {
			const geometry = new THREE.BufferGeometry();
			geometry.setAttribute('position', new THREE.Float32BufferAttribute(source.positions, 3));
			geometry.setAttribute('normal', new THREE.Float32BufferAttribute(source.normals, 3));
			geometry.setAttribute('uv', new THREE.Float32BufferAttribute(source.uv, 2));
			geometry.setIndex(source.indices);
			for (let i = 0; i < source.slots.length; ) {
				const first = i;
				while (i < source.slots.length && source.slots[i] === source.slots[first]) i++;
				geometry.addGroup(first * 3, (i - first) * 3, source.slots[first]);
			}
			const mesh = new THREE.Mesh(geometry, this.materials);
			this.root.add(mesh);
			this.parts.push({ source, mesh });
		}
		for (const bone of asset.bones) this.inverseBind.push(new THREE.Matrix4().fromArray(bone.bind).invert());
		const bounds = new THREE.Box3().setFromObject(this.root);
		bounds.getCenter(this.center);
		const diameter = Math.max(bounds.getSize(new THREE.Vector3()).length(), 0.1);
		this.size = diameter / Math.tan(THREE.MathUtils.degToRad(camera.fov / 2));
		if (previous) this.origin.copy(previous);
		else this.origin.copy(this.framedPosition(this.size)).sub(this.center);
		for (const source of asset.colliders) {
			const box = new THREE.BoxGeometry();
			const lines = new THREE.LineSegments(
				new THREE.EdgesGeometry(box),
				new THREE.LineBasicMaterial({ color: 0xffae38, depthTest: false })
			);
			box.dispose();
			lines.matrixAutoUpdate = false;
			lines.renderOrder = 10;
			this.boxes.push({ source, lines });
			this.root.add(lines);
		}
		if (!this.native) this.manager.scene.add(this.root);
		this.edit(asset.editor);
	}

	private framedPosition(distance: number) {
		const camera = this.manager.camera;
		const viewport = document.querySelector('.fx-viewport')?.getBoundingClientRect();
		const panel = document.querySelector('.asset-overlay')?.getBoundingClientRect();
		const x =
			viewport && panel?.width
				? (viewport.left + Math.min(viewport.right, panel.left)) / 2
				: window.innerWidth / 2;
		const y = viewport?.height ? viewport.top + viewport.height / 2 : window.innerHeight / 2;
		const halfHeight = distance * Math.tan(THREE.MathUtils.degToRad(camera.fov / 2));
		const offset = new THREE.Vector3(
			((2 * x) / window.innerWidth - 1) * halfHeight * camera.aspect,
			(1 - (2 * y) / window.innerHeight) * halfHeight,
			-distance
		);
		return offset.applyQuaternion(camera.quaternion).add(camera.position);
	}

	public placement() {
		return this.origin.clone();
	}

	public edit(editor: AssetEdits) {
		this.editor = editor;
		this.asset.materials.forEach((slot, i) => {
			const color = editor.colors?.[slot.id] || slot.color;
			const material = this.materials[i];
			material.color.fromArray(color);
			material.opacity = color[3] ?? 1;
			material.transparent = material.opacity < 1;
			material.depthWrite = !material.transparent;
		});
		this.dirty = true;
		this.draw();
	}

	public update(options: PreviewOptions) {
		const clip = this.asset.clips.find((c) => c.id === options.clip);
		if (options.origin) this.origin.fromArray(options.origin);
		if (clip && this.clip && options.blend && this.lastFrame >= 0) {
			this.transition = {
				clip: this.clip,
				frame: this.lastFrame,
				start: performance.now(),
				duration: options.blend * 1000
			};
		} else if (clip !== this.clip || !options.playing) {
			this.transition = undefined;
		}
		if (clip !== this.clip) this.lastFrame = -1;
		if (clip !== this.clip || options.playing !== this.options.playing || options.frame !== this.options.frame) {
			this.start = performance.now() - (1000 * (options.frame || 0)) / (clip?.rate || 1);
		}
		this.options = options;
		this.clip = clip;
		if (options.event === 'break' && options.part) this.broken = options.part;
		if (options.event === 'reset') this.detached.clear();
		if (this.broken && (options.event === 'break' || options.event === 'replay')) {
			this.detached = detachedParts(this.asset, this.editor, this.broken);
			this.fallStart = performance.now();
		}
		this.dirty = true;
		this.draw();
	}

	private pose(frame: number) {
		const model: THREE.Matrix4[] = [];
		if (!this.clip) return model;
		const q = new THREE.Quaternion();
		const position = new THREE.Vector3();
		const scale = new THREE.Vector3();
		const samples = this.clip.samples;
		const previous = this.transition;
		const amount = previous ? Math.min(1, (performance.now() - previous.start) / previous.duration) : 1;
		if (amount === 1) this.transition = undefined;
		const oldRotation = new THREE.Quaternion();
		const oldPosition = new THREE.Vector3();
		for (const bone of this.asset.bones) {
			const offset = (frame * this.asset.bones.length + model.length) * 8;
			position.fromArray(samples, offset + 4);
			q.fromArray(samples, offset);
			let size = samples[offset + 7];
			if (previous) {
				const from = (previous.frame * this.asset.bones.length + model.length) * 8;
				const old = previous.clip.samples;
				position.lerp(oldPosition.fromArray(old, from + 4), 1 - amount);
				q.slerp(oldRotation.fromArray(old, from), 1 - amount);
				size = THREE.MathUtils.lerp(old[from + 7], size, amount);
			}
			const m = new THREE.Matrix4().compose(position, q, scale.setScalar(size));
			if (bone.parent >= 0) m.premultiply(model[bone.parent]);
			model.push(m);
		}
		return model;
	}

	private draw = () => {
		cancelAnimationFrame(this.request);
		const now = performance.now();
		const opts = this.options;
		const camera = this.manager.camera;
		const seconds = (now - this.fallStart) / 1000;
		const playing = opts.playing ? this.clip : undefined;
		const frame = playing
			? Math.floor(((now - this.start) * playing.rate) / 1000) % playing.frames
			: Math.min(opts.frame, (this.clip?.frames || 1) - 1);
		if (playing || (this.detached.size && seconds < 1.5) || opts.view !== 'map')
			this.request = requestAnimationFrame(this.draw);
		if (
			playing &&
			this.lastFrame === frame &&
			!this.transition &&
			!this.detached.size &&
			opts.view === 'map' &&
			!this.dirty
		)
			return;
		this.dirty = false;
		this.setFrame(frame);
		this.root.position.copy(this.origin);
		if (opts.view !== 'map') {
			const position = this.framedPosition(opts.view === 'firstPerson' ? 0.75 : this.size);
			this.root.position.copy(position).sub(this.center.clone().applyQuaternion(camera.quaternion));
			this.root.quaternion.copy(camera.quaternion);
		} else this.root.quaternion.identity();

		const changed = this.lastFrame !== frame || !!this.transition;
		const model = this.pose(frame);
		const delta = model.map((m, i) => m.clone().multiply(this.inverseBind[i]));
		const point = new THREE.Vector3();
		const sum = new THREE.Vector3();
		const fall = -Math.min(4.905 * seconds * seconds, 10);
		for (const { source, mesh } of this.parts) {
			mesh.visible = opts.mesh;
			mesh.position.y = this.detached.has(source.id) ? fall : 0;
			const fixed = this.editor.fixed?.[source.id] ?? source.fixed;
			mesh.material = opts.supports && fixed ? this.materials.map(() => this.supports) : this.materials;
			if (source.joints && source.weights && changed) {
				const positions = mesh.geometry.getAttribute('position');
				for (let v = 0; v < positions.count; v++) {
					sum.set(0, 0, 0);
					if (!delta.length) sum.fromArray(source.positions, v * 3);
					else
						for (let i = 4 * v; i < 4 * v + 4; i++) {
							if (!source.weights[i]) continue;
							point.fromArray(source.positions, v * 3).applyMatrix4(delta[source.joints[i]]);
							sum.addScaledVector(point, source.weights[i]);
						}
					positions.setXYZ(v, sum.x, sum.y, sum.z);
				}
				positions.needsUpdate = true;
				mesh.geometry.computeVertexNormals();
				mesh.geometry.computeBoundingSphere();
			}
		}
		this.lastFrame = frame;
		for (const { source, lines } of this.boxes) {
			lines.visible = !!opts.collision;
			const bone = source.bone === undefined ? undefined : model[source.bone];
			const min = new THREE.Vector3().fromArray(bone && source.localMin ? source.localMin : source.min);
			const max = new THREE.Vector3().fromArray(bone && source.localMax ? source.localMax : source.max);
			lines.matrix.makeScale(...(max.clone().sub(min).toArray() as [number, number, number]));
			lines.matrix.setPosition(max.add(min).multiplyScalar(0.5));
			if (bone) lines.matrix.premultiply(bone);
			if (this.detached.has(source.part)) lines.matrix.elements[13] += fall;
			lines.matrixWorldNeedsUpdate = true;
		}
		this.root.updateMatrixWorld(true);
		if (this.native) this.overlay();
		else this.manager.setPendingRender();
	};

	private overlay() {
		const point = new THREE.Vector3();
		const vertices: number[] = [];
		const normal = new THREE.Vector3();
		const light = new THREE.Vector3(0.6, 1, 0.4).normalize();
		const add = (object: THREE.Mesh | THREE.LineSegments, index: number) => {
			point.fromBufferAttribute(object.geometry.getAttribute('position'), index).applyMatrix4(object.matrixWorld);
			vertices.push(point.x, point.y, point.z);
		};
		for (const { source, mesh } of this.parts) {
			if (!mesh.visible) continue;
			for (let i = 0; i < source.indices.length; i += 3) {
				const color = mesh.material[source.slots[i / 3]].color;
				normal
					.fromBufferAttribute(mesh.geometry.getAttribute('normal'), source.indices[i])
					.transformDirection(mesh.matrixWorld);
				const shade = 0.4 + 0.6 * Math.max(0, normal.dot(light));
				vertices.push(color.r * shade, color.g * shade, color.b * shade);
				for (let j = i; j < i + 3; j++) add(mesh, source.indices[j]);
			}
		}
		const triangles = vertices.length / 12;
		for (const { lines } of this.boxes) {
			if (lines.visible) for (let i = 0; i < lines.geometry.getAttribute('position').count; i++) add(lines, i);
		}
		this.native.Call('DispatchEventLocal', 'MapEditor:AssetGeometry', JSON.stringify({ triangles, vertices }));
	}

	public dispose() {
		cancelAnimationFrame(this.request);
		this.root.removeFromParent();
		for (const { mesh } of this.parts) mesh.geometry.dispose();
		for (const { lines } of this.boxes) {
			lines.geometry.dispose();
			(lines.material as THREE.Material).dispose();
		}
		for (const mat of this.materials) {
			mat.map?.dispose();
			mat.dispose();
		}
		this.supports.dispose();
		this.manager.setPendingRender();
	}
}
