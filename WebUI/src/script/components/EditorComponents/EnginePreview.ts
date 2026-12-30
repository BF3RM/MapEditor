import { Component, Vue, Watch } from 'vue-property-decorator';
import { Vector3 } from 'three';
import type { Matrix4 } from 'three';
import { on } from '@/script/modules/VEXT';

export interface PreviewReply {
	id: string;
	viewId: number;
	message: string;
}

export type PreviewTransform = Record<'left' | 'up' | 'forward' | 'trans', { x: number; y: number; z: number }>;

// A weapon socket object to draw on the previewed weapon.
export interface PreviewAttachment {
	partition: string;
	instance: string;
	transform: PreviewTransform;
}

// The camera of a rendered view, in the space of the preview's models. fov is vertical, in radians.
export type PreviewCameraView = PreviewTransform & { fov: number };

// A mesh to draw beside those of the previewed asset.
export type PreviewMesh = PreviewAttachment;

// A soldier in a seat, with a clip of the game: its number, the time that a still picture shows, and if it is a motion.
export interface PreviewPerson {
	id: number;
	stand: PreviewTransform;
	clip: { asset: number; time: number; moves: boolean; build: string };
}

// A named place to look from. fov is vertical, in radians.
export interface PreviewLook {
	id: string;
	label: string;
	transform: PreviewTransform;
	fov: number;
	guides?: PreviewGuide[];
}

// A line over the whole view through a far point, such as the horizon.
export interface PreviewGuide {
	label: string;
	axis: 'across' | 'down';
	at: PreviewMarker['at'];
}

// A place of the previewed asset that the author can click.
export interface PreviewMarker {
	id: string;
	label: string;
	// Drawn in the marker.
	text: string;
	at: { x: number; y: number; z: number };
	isOpen: boolean;
	// The author can drag it without opening it first.
	opensOnPress?: boolean;
}

export function focalLength(camera: PreviewCameraView, height: number) {
	return height / 2 / Math.tan(camera.fov / 2);
}

// Where a point is in the view, in pixels. It is in the models' space, or in another space with its place in that one.
// depth is in metres, and not above 0 behind the camera.
export function projectPoint(
	camera: PreviewCameraView,
	width: number,
	height: number,
	point: PreviewMarker['at'],
	space?: Matrix4 | null
) {
	const { left, up, forward, trans } = camera;
	const at = space ? new Vector3(point.x, point.y, point.z).applyMatrix4(space) : point;
	const [x, y, z] = [at.x - trans.x, at.y - trans.y, at.z - trans.z];
	const along = (axis: PreviewMarker['at']) => x * axis.x + y * axis.y + z * axis.z;
	// The camera looks along -forward, with left to the right of the view.
	const depth = -along(forward);
	const scale = focalLength(camera, height) / depth;
	return { x: width / 2 + along(left) * scale, y: height / 2 - along(up) * scale, depth };
}

export const defaultCamera = { yaw: 30, pitch: 20, zoom: 1, panX: 0, panY: 0 };

const previews = new Map<string, EnginePreview>();
const listening = new Set<string>();
let nextId = 0;

// An engine render target that Lua keeps open under this component's id. Subclasses name the event and give the
// request. The request goes to MapEditor:<event> at most once a frame and only when it changed, and closes once the
// preview is inactive. Lua answers on the update path <event> with the id.
@Component
export default class EnginePreview extends Vue {
	id = 'engine-preview-' + ++nextId;
	viewId = 0;
	message = '';
	width = 0;
	height = 0;
	open = false;
	sent = '';
	frameRequest = 0;
	camera = { ...defaultCamera };
	mode = 'lit';
	modes = [
		{ value: 'lit', label: 'Lit' },
		{ value: 'shaded', label: 'Simple shaded' },
		{ value: 'wireframe', label: 'Wireframe' },
		{ value: 'shadedWireframe', label: 'Shaded wireframe' },
		{ value: 'normals', label: 'Normals' }
	];

	get event() {
		return '';
	}

	get active() {
		return false;
	}

	get request(): Record<string, unknown> {
		return {};
	}

	receive(reply: PreviewReply) {
		this.viewId = reply.viewId;
		this.message = reply.message;
	}

	mounted() {
		previews.set(this.id, this);
		if (listening.has(this.event)) return;
		listening.add(this.event);
		on(this.event, (reply: PreviewReply) => {
			const preview = previews.get(reply.id);
			if (preview?.open) preview.receive(reply);
		});
	}

	beforeDestroy() {
		cancelAnimationFrame(this.frameRequest);
		previews.delete(this.id);
		this.close();
	}

	resize(width: number, height: number) {
		this.width = width;
		this.height = height;
	}

	@Watch('request')
	@Watch('active')
	schedule() {
		if (!this.active) {
			cancelAnimationFrame(this.frameRequest);
			this.frameRequest = 0;
			this.close();
			return;
		}
		if (!this.frameRequest) this.frameRequest = requestAnimationFrame(this.send);
	}

	send() {
		this.frameRequest = 0;
		if (!this.active) return;

		// Parents may pass new but equal props on every render.
		const request = JSON.stringify(this.request);
		if (request === this.sent) return;
		this.open = true;
		this.sent = request;
		window.vext.SendEvent(this.event, { ...this.request, id: this.id });
	}

	close() {
		if (!this.open) return;
		this.open = false;
		this.sent = '';
		this.viewId = 0;
		this.message = '';
		window.vext.SendEvent(this.event, { id: this.id, close: true });
	}
}
