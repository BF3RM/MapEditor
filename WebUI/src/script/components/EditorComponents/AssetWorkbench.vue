<template>
	<div class="asset-workbench" :class="{ narrow }" @keydown.stop @keyup.stop>
		<div class="head">
			<div class="field">
				<div class="title" :title="title">{{ title }}</div>
				<button v-if="session.guest" title="Go back to the project's Blender asset" @click="closeGuest">
					Back to Blender imports
				</button>
				<span v-if="doc.asset && !session.guest" class="meta"
					>r{{ session.revision }}, {{ session.owner ? 'Owner' : 'Viewer' }}</span
				>
				<button v-if="doc.asset" @click="$emit('inspect')">Details</button>
				<button :disabled="!canUndo" title="Undo (Ctrl+Z)" @click="undo">Undo</button>
				<button :disabled="!canRedo" title="Redo (Ctrl+Y)" @click="redo">Redo</button>
				<button :disabled="!hasGraph" title="Find nodes (Ctrl+F)" @click="find">Find</button>
			</div>
			<div class="status" :class="{ line: !session.error }" :title="session.status">
				{{ session.status || 'Waiting for Blender' }}
			</div>
			<div v-if="doc.incomplete && session.owner" class="status problem">
				Connect Surface Diffuse for {{ doc.incomplete.name }} before building.
			</div>
		</div>
		<div v-if="!doc.asset" class="hint">
			Choose Preview in Blender's Game Asset tab. The model and its materials will appear here.
		</div>
		<template v-else>
			<div class="sections">
				<div
					v-for="name in tabs"
					:key="name"
					class="section-tab"
					:class="{ current: doc.tab === name }"
					@click="doc.switchTab(name)"
				>
					{{ name }}
				</div>
			</div>
			<div class="workspace">
				<div key="browser" class="browser" :style="browserStyle">
					<AssetPreviewPane v-if="!session.guest" :resizing="!!stopDrag" />
					<div v-if="doc.tab !== 'Destruction'" class="contents">
						<template v-if="doc.tab === 'Materials'">
							<div class="label">Material slots</div>
							<div
								v-for="m in doc.asset.materials"
								:key="m.id"
								class="item"
								:class="{ selected: doc.slot === m.id }"
								@click="pickSlot(m.id)"
							>
								<span
									class="swatch"
									:style="{ backgroundColor: paint(doc.draft.colors[m.id] || m.color) }"
								></span>
								<span class="grow">{{ m.name }}</span>
								<span class="meta">{{ doc.draft.scopes[m.id] ? 'Override' : 'Blender' }}</span>
							</div>
							<div v-if="!doc.material" class="hint">No material slots on this asset.</div>
						</template>
						<template v-else>
							<div v-if="doc.clip" class="row">
								<button
									:disabled="session.ragdoll"
									@click="
										doc.playing = !doc.playing;
										doc.show();
									"
								>
									{{ doc.playing ? 'Pause' : 'Play' }}
								</button>
								<button :disabled="session.ragdoll" @click="doc.playState(doc.animation.initial)">
									Restart
								</button>
								<span class="grow meta"
									>{{ session.frame + 1 }} / {{ doc.clip.frames }}, {{ doc.clip.rate }} fps</span
								>
								<button
									v-if="doc.canEdit"
									title="Add a state for the selected clip"
									@click="doc.addState()"
								>
									Add state
								</button>
							</div>
							<div v-if="doc.clip" class="row">
								<!-- Gameface renders range inputs as text fields, so the frame track is a div. -->
								<div
									class="clip-track grow"
									:class="{ disabled: session.ragdoll }"
									role="slider"
									:tabindex="session.ragdoll ? -1 : 0"
									aria-label="Clip frame"
									aria-valuemin="0"
									:aria-valuemax="doc.clip.frames - 1"
									:aria-valuenow="session.frame"
									:aria-disabled="session.ragdoll"
									@mousedown="scrub"
									@keydown="scrubKey"
								>
									<div class="clip-track-bar"></div>
									<div class="clip-track-handle" :style="{ left: framePercent + '%' }"></div>
								</div>
							</div>
							<div class="label">Clips</div>
							<div
								v-for="c in doc.asset.clips"
								:key="c.id"
								class="item"
								:class="{ selected: c.id === doc.clipId, disabled: session.ragdoll }"
								@click="doc.selectClip(c.id)"
							>
								<span class="grow">{{ c.name }}</span>
								<span class="meta">{{ c.frames }} frames</span>
							</div>
							<div v-if="!doc.clip" class="hint">Send named clips from Blender to create states.</div>
						</template>
					</div>
				</div>
				<div v-if="!narrow" key="splitter" class="splitter" @mousedown="resizeBrowser"></div>
				<!-- Keyed, so showing or hiding the splitter never patches the graph column into another element. -->
				<div key="center" class="center">
					<template v-if="hasGraph">
						<AssetMaterialGraph
							v-if="doc.graph"
							ref="graph"
							:key="doc.viewKey"
							@inspect="$emit('inspect')"
						/>
						<AssetAnimationGraph
							v-else
							ref="graph"
							:key="doc.viewKey"
							@inspect="$emit('inspect')"
							@rename-state="$emit('rename-state')"
						/>
						<div class="hint">{{ doc.hint }}</div>
					</template>
					<div v-else-if="doc.tab === 'Destruction'" class="destruction">
						<div class="row">
							<strong class="grow"
								>{{ doc.asset.parts.length }} parts, {{ doc.asset.colliders.length }} colliders</strong
							>
							<button
								:class="{ active: doc.supports }"
								:aria-pressed="doc.supports"
								@click="
									doc.supports = !doc.supports;
									doc.show();
								"
							>
								Supports
							</button>
						</div>
						<div v-if="!canBreak" class="hint">
							{{
								renderTarget.id
									? 'This preview has no breakable model. Break and Replay are unavailable.'
									: 'No engine preview, so Break and Replay are unavailable.'
							}}
						</div>
						<div v-if="doc.piece" class="row">
							<button v-if="session.owner" @click="doc.toggleFixed()">
								{{ doc.fixed(doc.piece) ? 'Release support' : 'Fix support' }}
							</button>
							<div class="grow"></div>
							<button
								:disabled="doc.fixed(doc.piece) || session.ragdoll || !canBreak"
								@click="doc.show('break')"
							>
								Break selected
							</button>
							<button @click="doc.show('reset')">Reset</button>
							<button :disabled="session.ragdoll || !canBreak" @click="doc.show('replay')">Replay</button>
						</div>
						<div class="label">Parts</div>
						<div
							v-for="p in doc.asset.parts"
							:key="p.id"
							class="item"
							:class="{ selected: p.id === doc.part }"
							@click="choosePart(p.id)"
						>
							<span class="grow">{{ p.name }}</span>
							<span class="meta">{{ doc.fixed(p) ? 'Fixed' : 'Free' }}</span>
						</div>
					</div>
					<div v-else class="hint">Choose a material slot or an animation clip to show its graph.</div>
				</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { session, connect, close, closeGuest, resizePreview } from '@/script/modules/AssetSession';
import { renderTarget } from '@/script/modules/AssetPreview';
import type { Asset } from '@/script/modules/AssetPreview';
import { assetDocument, preferences, savePreferences } from '@/script/modules/AssetDocument';
import { trackDrag } from '@/script/modules/Drag';
import { signals } from '@/script/modules/Signals';
import { SignalConnection } from 'typed-signals';
import AssetDocumentCommand from '@/script/commands/AssetDocumentCommand';
import AssetPreviewPane from './AssetPreviewPane.vue';
import AssetMaterialGraph from './AssetMaterialGraph.vue';
import AssetAnimationGraph from './AssetAnimationGraph.vue';

// Blender imports: the frame around the asset document, with its tabs, the preview, slot and clip lists, and the
// material or animation graph.
@Component({ components: { AssetPreviewPane, AssetMaterialGraph, AssetAnimationGraph } })
export default class AssetWorkbench extends Vue {
	@Prop({ default: true }) visible!: boolean;

	doc = assetDocument;
	session = session;
	renderTarget = renderTarget;
	closeGuest = closeGuest;
	stopDrag: (() => void) | null = null;
	undoCount = 0;
	redoCount = 0;
	historyChanged: SignalConnection | null = null;
	narrow = false;
	browserWidth = preferences.left;
	sizeObserver: ResizeObserver | null = null;

	get tabs() {
		return session.guest ? ['Materials'] : ['Materials', 'Animation', 'Destruction'];
	}
	get title() {
		const asset = this.doc.asset;
		if (!asset) return 'Blender imports';
		const document = this.doc.graph ? this.doc.material?.name : this.doc.tab;
		return [asset.name, document].filter(Boolean).join(' / ');
	}
	get hasGraph() {
		return !!this.doc.graph || (this.doc.tab === 'Animation' && !!this.doc.clip);
	}
	get browserStyle() {
		return this.narrow ? {} : { width: this.browserWidth + 'px' };
	}
	get canUndo() {
		return this.undoCount > 0;
	}
	get canRedo() {
		return this.redoCount > 0;
	}
	get canBreak() {
		return !!this.renderTarget.id && this.session.physics.breakable;
	}
	get framePercent() {
		const last = (this.doc.clip?.frames || 1) - 1;
		return last ? (Math.min(this.session.frame, last) / last) * 100 : 0;
	}
	// A method, since a computed property would cache the first ref.
	graphPane() {
		return this.$refs.graph as AssetMaterialGraph | AssetAnimationGraph | undefined;
	}

	@Watch('session.shared')
	followPreview() {
		this.doc.followPreview();
	}

	@Watch('session.asset', { immediate: true })
	receive(a: Asset | null, previous?: Asset | null) {
		this.doc.receive(a, previous);
	}

	@Watch('visible')
	shown() {
		if (this.visible) this.relayout();
	}

	mounted() {
		connect();
		this.historyChanged = signals.historyChanged.connect(this.countHistory);
		this.countHistory();
		if (typeof ResizeObserver !== 'undefined') {
			this.sizeObserver = new ResizeObserver(this.measure);
			this.sizeObserver.observe(this.$el);
		} else {
			window.addEventListener('resize', this.measure);
		}
		this.measure();
	}
	beforeDestroy() {
		this.stopDrag?.();
		this.sizeObserver?.disconnect();
		window.removeEventListener('resize', this.measure);
		this.historyChanged?.disconnect();
		window.editor.history.remove((cmd: unknown) => cmd instanceof AssetDocumentCommand);
		close();
	}
	// An inactive dock tab reports a zero width. It keeps its layout until it is shown again.
	measure() {
		const width = (this.$el as HTMLElement).clientWidth;
		if (!width) return;
		const narrow = width < 700;
		if (narrow === this.narrow) return;
		this.narrow = narrow;
		this.relayout();
	}
	// Runs after the layout change has applied. Gameface runs animation callbacks before layout, so wait two frames.
	relayout() {
		requestAnimationFrame(() =>
			requestAnimationFrame(() => {
				this.graphPane()?.resized();
				resizePreview();
			})
		);
	}
	resizeBrowser(e: MouseEvent) {
		if (e.button !== 0) return;
		const start = this.browserWidth;
		const total = (this.$el as HTMLElement).clientWidth;
		const graph = this.graphPane();
		this.stopDrag = trackDrag(
			e,
			(dx) => {
				this.browserWidth = Math.round(Math.max(260, Math.min(start + dx, total * 0.7, total - 320)));
				this.$nextTick(() => graph?.resized());
			},
			() => {
				this.stopDrag = null;
				preferences.left = this.browserWidth;
				savePreferences();
				resizePreview();
			}
		);
	}
	countHistory() {
		this.undoCount = window.editor.history.undos.length;
		this.redoCount = window.editor.history.redos.length;
	}
	undo() {
		window.editor.undo();
	}
	redo() {
		window.editor.redo();
	}
	find() {
		this.graphPane()?.openFind();
	}
	pickSlot(id: string) {
		this.doc.chooseSlot(id);
		this.$emit('inspect');
	}
	choosePart(id: string) {
		this.doc.part = id;
		this.doc.show();
		this.$emit('inspect');
	}
	paint(value: number[]) {
		const rgb = value.slice(0, 3).map((v) => Math.round(255 * Math.pow(Math.max(0, Math.min(v, 1)), 1 / 2.2)));
		return 'rgb(' + rgb.join(',') + ')';
	}
	scrub(e: MouseEvent) {
		if (session.ragdoll || !this.doc.clip || (e.button !== undefined && e.button !== 0)) return;
		const rect = (e.currentTarget as HTMLElement).getBoundingClientRect();
		const last = this.doc.clip.frames - 1;
		let sent = -1;
		const seekAt = (ev: MouseEvent) => {
			const fraction = Math.max(0, Math.min(1, (ev.clientX - rect.left) / rect.width));
			const frame = Math.round(fraction * last);
			if (frame === sent) return;
			sent = frame;
			this.doc.seek(frame);
		};
		const move = (ev: MouseEvent) => {
			if (ev.buttons === 0) up();
			else seekAt(ev);
		};
		const up = () => {
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', up);
			window.removeEventListener('blur', up);
			this.stopDrag = null;
		};
		seekAt(e);
		this.stopDrag = up;
		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', up);
		window.addEventListener('blur', up);
	}
	scrubKey(e: KeyboardEvent) {
		if (!this.doc.clip) return;
		const frame = this.session.frame;
		const last = this.doc.clip.frames - 1;
		const page = Math.max(1, Math.round(last / 10));
		// Gameface can leave e.key undefined, so keys are identified by their key code.
		const targets: Record<number, number> = {
			33: frame + page,
			34: frame - page,
			35: last,
			36: 0,
			37: frame - 1,
			38: frame + 1,
			39: frame + 1,
			40: frame - 1
		};
		const target = targets[e.keyCode || e.which];
		if (target === undefined) return;
		e.preventDefault();
		this.doc.seek(target);
	}
}
</script>
<style lang="scss" scoped>
.asset-workbench {
	height: 100%;
	display: flex;
	flex-direction: column;
	color: #dfe3e8;
	font-size: 12px;
	line-height: 18px;
	overflow: hidden;
	user-select: none;

	strong {
		font-weight: bold;
	}
	.head {
		flex: 0 0 auto;
		padding: 6px 10px;
		border-bottom: 1px solid #15181b;
	}
	.field,
	.row,
	.item {
		display: flex;
		flex-direction: row;
		align-items: center;
		min-width: 0;
	}
	.field {
		min-height: 25px;
	}
	.title {
		flex: 1 1 auto;
		min-width: 0;
		font-weight: bold;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.grow {
		flex: 1 1 auto;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.meta,
	.label,
	.hint,
	.status {
		color: #abb3bd;
	}
	.meta {
		margin: 0 6px;
		white-space: nowrap;
	}
	.status {
		max-height: 54px;
		overflow: auto;
		overflow-wrap: anywhere;
		user-select: text;
	}
	.status.line {
		white-space: nowrap;
		overflow: hidden;
	}
	.status.problem {
		color: #ffb3b3;
	}
	.hint {
		padding: 6px 10px;
	}
	.label {
		padding: 8px 0 2px;
	}
	.sections {
		flex: 0 0 auto;
		display: flex;
		flex-direction: row;
		flex-wrap: wrap;
		padding: 0 10px;
		border-bottom: 1px solid #15181b;
	}
	.section-tab {
		padding: 4px 10px;
		border-bottom: 2px solid transparent;
		color: #abb3bd;
		cursor: pointer;
	}
	.section-tab.current {
		color: #fff;
		border-bottom-color: #65b5ed;
	}
	button {
		flex: 0 0 auto;
		height: 24px;
		margin: 0 0 0 6px;
		padding: 0 10px;
		font-size: 12px;
		color: #dfe3e8;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
		cursor: pointer;
		white-space: nowrap;
	}
	.row > button:first-child {
		margin-left: 0;
	}
	button:hover,
	button.active,
	button:focus-visible {
		border-color: #65b5ed;
	}
	button.active {
		color: #fff;
	}
	button[disabled] {
		color: #6b737c;
		cursor: default;
		pointer-events: none;
	}
	.workspace {
		flex: 1 1 auto;
		min-height: 0;
		display: flex;
		flex-direction: row;
		overflow: hidden;
	}
	.browser {
		flex: 0 0 auto;
		display: flex;
		flex-direction: column;
		min-height: 0;
		padding: 0 10px 6px;
		box-sizing: border-box;
	}
	.row {
		min-height: 28px;
	}
	.contents {
		flex: 0 1 auto;
		max-height: 40%;
		overflow-y: auto;
	}
	.item {
		height: 22px;
		padding: 0 4px;
		border-radius: 2px;
		cursor: pointer;
	}
	.item:hover {
		background-color: #343941;
	}
	.item.selected {
		background-color: #2f4b63;
	}
	.item.disabled {
		color: #6b737c;
		pointer-events: none;
	}
	.swatch {
		flex: 0 0 auto;
		width: 12px;
		height: 12px;
		margin-right: 6px;
		border: 1px solid #15181b;
		border-radius: 2px;
	}
	.clip-track {
		position: relative;
		height: 16px;
		margin: 0 5px;
		cursor: pointer;
		overflow: visible;
	}
	.clip-track.disabled {
		cursor: default;
		opacity: 0.55;
	}
	.clip-track:focus-visible {
		outline: 1px solid #65b5ed;
	}
	.clip-track-bar {
		position: absolute;
		top: 6px;
		left: 0;
		right: 0;
		height: 4px;
		background-color: #15181b;
		border-radius: 2px;
		pointer-events: none;
	}
	.clip-track-handle {
		position: absolute;
		top: 1px;
		width: 10px;
		height: 14px;
		background-color: #dfe3e8;
		border-radius: 3px;
		transform: translateX(-50%);
		pointer-events: none;
	}
	.splitter {
		flex: 0 0 4px;
		cursor: col-resize;
		background-color: #15181b;
	}
	.splitter:hover {
		background-color: #65b5ed;
	}
	.center {
		flex: 1 1 auto;
		min-width: 0;
		min-height: 0;
		display: flex;
		flex-direction: column;
	}
	.center > .hint {
		flex: 0 0 auto;
		border-top: 1px solid #15181b;
	}
	.destruction {
		flex: 1 1 auto;
		min-height: 0;
		overflow-y: auto;
		padding: 4px 10px 8px;
	}
	.destruction > .hint {
		padding: 0 0 4px;
	}
	.graph {
		flex: 1;
		height: auto;
		min-height: 0;
		border-top: none;
	}
	&.narrow {
		.workspace {
			flex-direction: column;
			overflow-y: auto;
		}
		.browser {
			flex: 0 0 auto;
			height: 55%;
			min-height: 260px;
			border-bottom: 1px solid #15181b;
		}
		.center {
			min-height: 260px;
		}
	}
}
</style>
