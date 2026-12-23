import { Component, Vue, Watch } from 'vue-property-decorator';
import { on } from '@/script/modules/VEXT';

export interface PreviewReply {
	id: string;
	viewId: number;
	message: string;
}

export type PreviewTransform = Record<'left' | 'up' | 'forward' | 'trans', { x: number; y: number; z: number }>;

// A weapon socket object to draw on the previewed weapon. The key changes when its models do.
export interface PreviewAttachment {
	key: string;
	partition: string;
	instance: string;
	transform: PreviewTransform;
}

// The camera of a rendered view, in the space of the preview's models. fov is vertical, in radians.
export type PreviewCameraView = PreviewTransform & { fov: number };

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
