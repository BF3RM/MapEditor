<template>
	<!-- Own virtualisation: only the rows in view (plus a buffer) exist, in a fixed pool of
	     elements. A row keeps its element while it is in view, so nothing changes under the
	     cursor between mousedown and mouseup unless the list scrolls; clicks and the eye button
	     go through one delegated listener on the scroller, which reads the row's data-node-id. -->
	<div class="it-root">
		<div :class="className" class="it-scroller" ref="scroller" @scroll="onScroll">
			<div class="it-sizer" :style="{ height: totalHeight + 'px' }">
				<div
					class="it-row"
					v-for="row in rows"
					:key="row.slot"
					:style="{ height: rh + 'px', transform: 'translateY(' + row.index * rh + 'px)' }"
				>
					<slot
						v-bind="{
							node: row.node,
							tree: tree,
							index: row.index,
							data: data
						}"
					/>
				</div>
			</div>
		</div>
		<!-- Gameface draws no scrollbar of its own. -->
		<div class="it-track" ref="track" v-show="thumb" @mousedown.prevent.stop="onTrackDown">
			<div
				v-if="thumb"
				class="it-thumb"
				:class="{ dragging: dragOffset !== null }"
				:style="{ height: thumb.height + 'px', transform: 'translateY(' + thumb.top + 'px)' }"
			></div>
		</div>
	</div>
</template>

<script lang="ts">
import InfiniteTree, { Node } from 'infinite-tree';
import { Component, Prop, Ref, Vue, Watch } from 'vue-property-decorator';
import { clampScroll, scrollForThumb, scrollToReveal, thumbFor, visibleRange } from '@/script/modules/ListWindow';

const lcfirst = (str: string) => {
	str += '';
	return str.charAt(0).toLowerCase() + str.substr(1);
};

// PERF: mark the whole InfiniteTree node graph `_isVue` so Vue's observe() skips it.
// Without this, passing a node to a slot as :node would deep-observe that node AND its
// entire children subtree (a top-level folder = thousands of nodes) -> the ~2s freeze.
// One O(n) pass right after loadData covers every node (infinite-tree builds all Node
// objects upfront, even for unopened branches).
function markNodesRaw(tree: any) {
	if (!tree) {
		return;
	}
	tree._isVue = true;
	const stack: any[] = [];
	if (typeof tree.getRootNode === 'function') {
		const root = tree.getRootNode();
		if (root) {
			stack.push(root);
		}
	}
	if (Array.isArray(tree.nodes)) {
		for (let i = 0; i < tree.nodes.length; i++) {
			stack.push(tree.nodes[i]);
		}
	}
	while (stack.length) {
		const n = stack.pop();
		if (!n || n.__raw) {
			continue;
		}
		n._isVue = true;
		n.__raw = true;
		const ch = n.children;
		if (Array.isArray(ch)) {
			for (let i = 0; i < ch.length; i++) {
				stack.push(ch[i]);
			}
		}
	}
}
@Component
export default class InfiniteTreeComponent extends Vue {
	@Ref('scroller')
	scroller: HTMLElement;

	@Prop()
	search: string;

	@Prop({ default: 'scroll-box' })
	className: string;

	@Prop({ default: true })
	autoOpen: boolean;

	@Prop({ default: true })
	selectable: boolean;

	@Prop({ default: 0 })
	tabIndex: number;

	@Prop({ default: [] })
	data: object[];

	@Prop({ default: 32 })
	rowHeight: number;

	@Prop({ default: true })
	loadNodes: boolean;

	// Virtualization state (reactive so the visible window recomputes).
	private scrollTop = 0;
	private viewportH = 400;
	private readonly BUFFER = 6; // rows rendered above/below the viewport
	private scrollFrame = 0;
	private lastScrollAt = 0;
	// Scrollbar drag: where on the thumb it was grabbed, null when not dragging.
	private dragOffset: number | null = null;

	@Prop({
		type: Function,
		default() {
			return true;
		}
	})
	getNodeById: () => boolean;

	@Prop({
		type: Function,
		default(node: Node) {
			return (this as any).scrollTo(node);
		}
	})
	public scrollToNode: () => void;

	@Prop({
		type: Function,
		default(node: Node) {
			return !(node.children.length > 0) && node.loadOnDemand;
		}
	})
	shouldLoadNodes: boolean;

	@Prop({
		type: Function,
		default(node: Node) {
			if (!node || node === (this as any).tree.getSelectedNode()) {
				return false; // Prevent from deselecting the current node
			}
			return true;
		}
	})
	shouldSelectNode: boolean;

	@Prop({ type: Function }) onSelectNode: void;

	@Watch('data')
	onDataChange(newValue: any) {
		this.tree.loadData(newValue);
		// Tag every freshly-built node non-reactive BEFORE it can be rendered/observed.
		markNodesRaw(this.tree);
		this.treeVersion++; // force re-render (tree is non-reactive)
	}

	@Watch('search')
	onSearchChange(newValue: string) {
		if (newValue === '') {
			this.tree.unfilter();
		}
		this.tree.filter(newValue);
		this.treeVersion++; // force re-render (tree is non-reactive)

		// When the search changes, it makes sense to view the results from the top.
		this.setScroll(0);
	}

	@Prop({
		type: InfiniteTree,
		default() {
			const t = new InfiniteTree({
				...(this as any).$props
			});
			// Gameface port / PERF: Vue 2 deep-observes prop objects. The InfiniteTree
			// holds thousands of Node objects; deep-observing them made every internal
			// tree op (selectNode / openNode) trigger huge reactivity cascades — clicking
			// a folder froze the thread ~2s. Mark the instance + its nodes `_isVue` so
			// Vue's observe() SKIPS them entirely. We drive re-renders ourselves via
			// `treeVersion` bumped on the tree's contentWillUpdate event.
			markNodesRaw(t);
			return t;
		}
	})
	tree: InfiniteTree;

	// Bumped on every tree mutation (contentWillUpdate) to invalidate filteredNodes,
	// since the tree itself is no longer reactive.
	private treeVersion = 0;

	private onTreeContentWillUpdate = () => {
		// Force filteredNodes (and the window) to recompute after a tree mutation.
		this.treeVersion++;
	};

	mounted() {
		// Patch the tree's update() to emit the content lifecycle events (as the
		// original did) and drive our own measurement.
		this.tree.update = () => {
			this.tree.emit('contentWillUpdate');
			this.$nextTick(() => {
				this.tree.emit('contentDidUpdate');
			});
		};
		// Re-render on every tree mutation (the tree is non-reactive now).
		this.tree.on('contentWillUpdate', this.onTreeContentWillUpdate);
		// Belt-and-suspenders: ensure any nodes built at construction are tagged raw
		// before the first interaction.
		markNodesRaw(this.tree);
		Object.keys(this.eventHandlers).forEach((key) => {
			if (!(this as any)[key]) {
				return;
			}
			const eventName = lcfirst(key.substr(2)); // e.g. onSelectNode -> selectNode
			this.eventHandlers[key] = (this as any)[key];
			this.tree.on(eventName, this.eventHandlers[key]);
		});
		this.$nextTick(() => this.measure());
		window.addEventListener('resize', this.measure);
		window.addEventListener('mouseup', this.measureLater);

		// Gameface port: DELEGATED row activation. Per-row @mousedown listeners silently
		// fail on the Scene Instances tree (rows are rebuilt as objects stream in). One
		// listener on the stable scroll container catches every click and maps it back to
		// a node via data-node-id. Fires for both mousedown and click (parent dedupes).
		const sc = this.$refs.scroller as HTMLElement;
		if (sc) {
			sc.addEventListener('mousedown', this.onDelegatedActivate);
			sc.addEventListener('click', this.onDelegatedActivate);
		}
	}

	private onDelegatedActivate = (e: MouseEvent) => {
		let t = e.target as HTMLElement | null;
		const root = this.$refs.scroller as HTMLElement;
		let row: HTMLElement | null = null;
		let control: string | null = null;
		while (t && t !== root) {
			const cls = t.className && typeof t.className === 'string' ? t.className : '';
			// Note which per-row control (if any) the click landed on. The control divs are
			// descendants of the [data-node-id] row, so we keep walking to resolve the node.
			if (!control) {
				if (cls.indexOf('enable-container') !== -1) {
					control = 'enable';
				} else if (cls.indexOf('raycast-container') !== -1) {
					control = 'raycast';
				} else if (cls.indexOf('selectable-container') !== -1) {
					control = 'select';
				} else if (cls.indexOf('expand-container') !== -1) {
					control = 'expand';
				}
			}
			if (t.getAttribute && t.getAttribute('data-node-id') !== null) {
				row = t;
				break;
			}
			t = t.parentElement;
		}
		if (!row) {
			return;
		}
		const id = row.getAttribute('data-node-id');
		if (!id || !this.tree) {
			return;
		}
		const node = this.tree.getNodeById(id);
		if (!node) {
			return;
		}
		// Gameface port: the eye (visibility) button's per-row @click is unreliable in Cohtml
		// — its <img> is the click target and the parent div's @click doesn't fire — so drive
		// it from here. Fire ONCE, on mousedown only: a toggle fired on both mousedown AND
		// click would cancel itself out. The multi-select checkbox and the expand chevron keep
		// their own working per-row handlers, so we just skip them (no row-select).
		if (control === 'enable' || control === 'raycast') {
			if (e.type === 'mousedown') {
				this.$emit('node-toggle-' + control, { node, event: e });
			}
			return;
		}
		if (control) {
			return;
		}
		this.$emit('node-activate', { node, event: e });
	};

	@Watch('totalHeight')
	onTotalHeightChange() {
		// The list got longer or shorter: keep our position on the real one. Reading the element
		// forces a layout, which is why this does not run for updates that a scroll caused.
		this.$nextTick(() => {
			this.measure();
			this.setScroll(this.scrollTop);
		});
	}

	// Dragging a dock divider or toggling a panel resizes the list without a window resize.
	private measureLater() {
		setTimeout(() => this.measure(), 50);
	}

	measure() {
		const el = this.scroller;
		if (el && el.clientHeight && el.clientHeight !== this.viewportH) {
			this.viewportH = el.clientHeight;
		}
	}

	// At most one update per frame, however many scroll events a frame brings.
	onScroll() {
		this.lastScrollAt = Date.now();
		if (this.scrollFrame) {
			return;
		}
		this.scrollFrame = requestAnimationFrame(() => {
			this.scrollFrame = 0;
			if (this.scroller) {
				this.measure();
				this.scrollTop = this.scroller.scrollTop;
			}
		});
	}

	/** True while the list is moving: the row under the cursor then says nothing about intent. */
	public isScrolling(): boolean {
		return this.dragOffset !== null || Date.now() - this.lastScrollAt < 150;
	}

	// Never beyond the last row. The element is not read back: straight after the list changed
	// its height is not laid out yet, and Gameface returns the value unclamped.
	private setScroll(top: number) {
		this.scrollTop = clampScroll(top, this.totalHeight, this.viewportH);
		if (this.scroller) {
			this.scroller.scrollTop = this.scrollTop;
		}
	}

	private onTrackDown(e: MouseEvent) {
		if (e.button !== 0 || !this.thumb) {
			return;
		}
		const y = e.clientY - (this.$refs.track as HTMLElement).getBoundingClientRect().top;
		const onThumb = y >= this.thumb.top && y <= this.thumb.top + this.thumb.height;
		// Beside the thumb: the thumb jumps there and can be dragged on.
		this.dragOffset = onThumb ? y - this.thumb.top : this.thumb.height / 2;
		window.addEventListener('mousemove', this.onThumbMove, true);
		window.addEventListener('mouseup', this.stopThumbDrag, true);
		this.onThumbMove(e);
	}

	// Methods, not arrow properties: in those, `this` has only the initial data.
	private onThumbMove(e: MouseEvent) {
		// Gameface can lose the mouseup, for example outside the window.
		if (e.buttons === 0) {
			this.stopThumbDrag();
			return;
		}
		e.preventDefault();
		e.stopPropagation();
		const y = e.clientY - (this.$refs.track as HTMLElement).getBoundingClientRect().top;
		this.setScroll(scrollForThumb(y - (this.dragOffset || 0), this.totalHeight, this.viewportH, this.viewportH));
	}

	private stopThumbDrag() {
		this.dragOffset = null;
		window.removeEventListener('mousemove', this.onThumbMove, true);
		window.removeEventListener('mouseup', this.stopThumbDrag, true);
	}

	private get filteredNodes(): Node[] {
		// Touch treeVersion so this computed re-evaluates on tree mutations (the tree is
		// intentionally non-reactive now — see the `_isVue` note above).
		// eslint-disable-next-line @typescript-eslint/no-unused-vars
		const _dep = this.treeVersion;
		const tree = this.tree;
		if (tree === undefined) {
			return [];
		}
		return tree.nodes.filter((node) => !(node.state.filtered === false));
	}

	private get rh(): number {
		return this.rowHeight || 25;
	}

	private get thumb() {
		// The track is as high as the viewport.
		return thumbFor(this.scrollTop, this.totalHeight, this.viewportH, this.viewportH);
	}

	// The rows in view. `slot` picks the element: a fixed pool is reused in turn, so scrolling by
	// one row changes one element and creates none.
	get rows(): { slot: number; node: Node; index: number }[] {
		const items = this.filteredNodes;
		const { start, end } = visibleRange(this.scrollTop, this.viewportH, this.rh, items.length, this.BUFFER);
		const pool = Math.ceil(this.viewportH / this.rh) + 1 + 2 * this.BUFFER;
		const out: { slot: number; node: Node; index: number }[] = [];
		for (let i = start; i < end; i++) {
			const node = items[i] as any;
			// PERF (Gameface): markNodesRaw only tags nodes present at loadData. Nodes that
			// STREAM in afterwards (added via addChildNodes as the level loads its objects) stay
			// untagged, so the first time one is bound to a slot as :node, Vue deep-observes it
			// AND its whole prefab subtree — the ~2s-per-node freeze that, across B2K/XP1's ~17k
			// objects, became a multi-second (perceived "forever") hang. Tag each node right
			// before it renders so observe() skips it and its subtree. O(window) => never O(n²).
			if (node && node.__raw !== true) {
				node._isVue = true;
				node.__raw = true;
			}
			out.push({ slot: i % pool, node, index: i });
		}
		// In pool order, so that scrolling does not move elements around either.
		return out.sort((a, b) => a.slot - b.slot);
	}

	get totalHeight(): number {
		return this.filteredNodes.length * this.rh;
	}

	public scrollTo(node: Node) {
		this.openParentNodes(node);
		this.measure();
		const index = this.filteredNodes.indexOf(node);
		if (index < 0) {
			return;
		}
		const top = scrollToReveal(index, this.scrollTop, this.viewportH, this.rh, this.filteredNodes.length);
		if (top !== null) {
			this.settleScroll(top);
		}
	}

	// Opened folders make the list longer, and the element can only scroll there once that is
	// rendered (next tick) and laid out (in Gameface, up to a frame later).
	private settleScroll(top: number) {
		this.setScroll(top);
		const target = this.scrollTop;
		const again = () => {
			// Unless the user has scrolled on in the meantime.
			if (this.scroller && this.scrollTop === target) {
				this.setScroll(target);
			}
		};
		this.$nextTick(() => {
			this.setScroll(target);
			requestAnimationFrame(() => requestAnimationFrame(again));
		});
	}

	/** Opens the node and puts it at the top of the list. */
	public jumpTo(node: Node) {
		this.openParentNodes(node);
		this.tree.openNode(node);
		const index = this.filteredNodes.indexOf(node);
		if (index >= 0) {
			this.settleScroll(index * this.rh);
		}
	}

	private openParentNodes(node: Node) {
		const parent = node.getParent();
		if (parent && parent.id != null && parent.id.length !== 0) {
			this.openParentNodes(parent);
			this.tree.openNode(parent);
		}
	}

	public isNodeFiltered(node: Node) {
		const tree = this.tree;

		if (tree === undefined) {
			return false;
		}

		return node.state.filtered === false;
	}

	nodes: Node[] = [];
	private eventHandlers = {
		onSelectNode: null
	} as any;

	beforeDestroy() {
		window.removeEventListener('resize', this.measure);
		window.removeEventListener('mouseup', this.measureLater);
		if (this.scrollFrame) {
			cancelAnimationFrame(this.scrollFrame);
		}
		this.stopThumbDrag();
		const sc = this.$refs.scroller as HTMLElement;
		if (sc) {
			sc.removeEventListener('mousedown', this.onDelegatedActivate);
			sc.removeEventListener('click', this.onDelegatedActivate);
		}
		this.tree.removeListener('contentWillUpdate', this.onTreeContentWillUpdate);
		Object.keys(this.eventHandlers).forEach((key) => {
			if (!this.eventHandlers[key]) {
				return;
			}

			const eventName = lcfirst(key.substr(2));
			this.tree.removeListener(eventName, this.eventHandlers[key]);
			this.eventHandlers[key] = null;
		});
	}
}
</script>
<style scoped>
.scroll-box {
	overflow: auto;
}
.it-root {
	position: relative;
	overflow: hidden;
}
.it-scroller {
	position: absolute;
	top: 0;
	left: 0;
	right: 12px;
	bottom: 0;
	/* Rows are reused for other nodes, so they are no anchor to hold the position by. */
	overflow-anchor: none;
}
/* Browsers: only the bar below, not theirs as well. */
.it-scroller::-webkit-scrollbar {
	width: 0;
	height: 8px;
}
.it-scroller::-webkit-scrollbar-thumb {
	background: #4a566b;
}
.it-sizer {
	position: relative;
	width: 100%;
}
/* Positioned, so the node's `.selected::after` blue bar anchors to its own row. */
.it-row {
	position: absolute;
	top: 0;
	left: 0;
	right: 0;
}
.it-track {
	position: absolute;
	top: 0;
	right: 0;
	bottom: 0;
	width: 12px;
	background: rgba(5, 7, 11, 0.35);
}
.it-thumb {
	position: absolute;
	top: 0;
	left: 2px;
	right: 2px;
	border-radius: 4px;
	background: #4a566b;
}
.it-thumb:hover,
.it-thumb.dragging {
	background: #6b7a8d;
}
</style>
