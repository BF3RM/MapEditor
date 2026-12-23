<template>
	<EditorComponent id="history-component" class="history-panel" title="History" :showHeader="false">
		<div v-if="undos.length === 0 && redos.length === 0" class="history-empty">No edits yet.</div>
		<ul class="undos">
			<li
				v-for="undoEntry in undos"
				:key="undoEntry.id"
				class="history-entry"
				:class="{ current: undoEntry.id === currentId }"
				@click="goToState(undoEntry.id)"
			>
				<span class="history-time">{{ FormatTime(undoEntry.timeStamp) }}</span>
				<span class="history-name">{{ undoEntry.name }}</span>
			</li>
		</ul>
		<ul class="redos">
			<li v-for="redoEntry in redos" :key="redoEntry.id" class="history-entry" @click="goToState(redoEntry.id)">
				<span class="history-time">{{ FormatTime(redoEntry.timeStamp) }}</span>
				<span class="history-name">{{ redoEntry.name }}</span>
			</li>
		</ul>
	</EditorComponent>
</template>

<script lang="ts">
import { Component, Prop, Watch } from 'vue-property-decorator';
import EditorComponent from './EditorComponent.vue';
import { signals } from '@/script/modules/Signals';
import Command from '@/script/libs/three/Command';
@Component({
	components: {
		EditorComponent
	}
})
export default class HistoryComponent extends EditorComponent {
	@Prop(Boolean) readonly visible!: boolean;

	private connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.historyChanged.connect(this.onHistoryChanged.bind(this));
		this.onHistoryChanged();
	}

	beforeDestroy() {
		if (this.connection) {
			this.connection.disconnect();
		}
	}

	// A hidden panel has no size, so the list goes to the present step when the panel comes to the front.
	@Watch('visible', { immediate: true })
	onVisible() {
		if (this.visible) this.scrollToCurrent();
	}

	undos: Command[] = [];
	redos: Command[] = [];

	// Tracked separately because `this.undos` is the SAME array instance as
	// `window.editor.history.undos` (History pushes/pops it in place), so its length can't be
	// diffed across the assignment below.
	private lastUndoCount = 0;

	// Id of the command the scene currently reflects (the newest applied one). Bound as a class in
	// the template. The Gameface port previously marked "current" with a `.undos :last-child` CSS
	// rule — a descendant combinator plus :last-child, both restricted in Cohtml, so the highlight
	// silently disappeared. It also carried no actual notion of the stack pointer. The three.js
	// original this was ported from highlighted by id (outliner.setValue(cmd.id)); this restores
	// that, using only a simple class selector.
	currentId = -1;

	onHistoryChanged() {
		const history = window.editor.history;
		const newUndoCount = history.undos.length;
		this.currentId = newUndoCount > 0 ? history.undos[newUndoCount - 1].id : -1;
		// Only follow the list when a NEW action was appended. Undo/redo and clicking an older
		// entry to time-travel also emit historyChanged; auto-scrolling on those would yank the
		// view back to the bottom right after the user scrolled up to pick an entry.
		// Redoing raises the undo count too, so the count alone can't tell "new action" from
		// "time-travelling back to an entry the user scrolled up to click". History sets
		// timeTravelling for the duration of a goToState walk; never follow the tail then.
		const appended = newUndoCount > this.lastUndoCount && !history.timeTravelling;
		this.lastUndoCount = newUndoCount;

		this.undos = window.editor.history.undos;
		this.redos = window.editor.history.redos.slice().reverse();

		if (appended) {
			this.scrollToCurrent();
		}
	}

	// Gameface: scrollIntoView is unreliable, so set scrollTop on the scrolling container
	// (EditorComponent's .panel-body) directly, once the page has laid the entries out.
	private scrollToCurrent() {
		requestAnimationFrame(() =>
			requestAnimationFrame(() => {
				const body = this.$el.querySelector('.panel-body');
				const current = this.$el.querySelector('.current');
				if (!body || !current) return;

				const offset = current.getBoundingClientRect().top - body.getBoundingClientRect().top;
				body.scrollTop += offset - body.clientHeight / 2;
			})
		);
	}

	goToState(id: number) {
		window.editor.history.goToState(id);
	}

	FormatTime(unixTimestamp: number, type: string = 'timestamp') {
		if (type === 'since') {
			unixTimestamp = Date.now() - unixTimestamp;
		}
		const date = new Date(unixTimestamp);
		const hours = date.getHours();
		const minutes = '0' + date.getMinutes();
		const seconds = '0' + date.getSeconds();

		return hours + ':' + minutes.substr(-2) + ':' + seconds.substr(-2);
	}

	/*
	onHistoryChanged(cmd: Command) {
		const scope = this;
		scope.dom.html('');
		for (let i = 0; i < history.undos.length; i++) {
			const entry = document.createElement('li');
			entry.className += 'undo';
			entry.innerText = (history.undos[i].name);
			entry.attr('historyStep', history.undos[i].id);
			scope.dom.append(entry);

			entry.on('click', function (e) {
				editor.history.goToState(parseInt(this.getAttribute('historyStep')));
			});
		}

		for (let i = history.redos.length - 1; i >= 0; i--) {
			const entry = document.createElement('li');
			entry.addClass('redo');
			entry.text(history.redos[i].name);
			entry.attr('historyStep', history.redos[i].id);
			scope.dom.append(entry);

			entry.on('click', function (e) {
				editor.history.goToState(parseInt(this.getAttribute('historyStep')));
			});
		}
	}
    */
}
</script>

<style lang="scss" scoped>
/* Gameface (Cohtml) restricts descendant combinators and :last-child, so the current step is
   marked with an explicitly bound class instead of inferring it from tree position. */
.history-panel {
	background: #292d32;
	color: #dfe4ea;
}

.history-empty {
	padding: 8px 10px;
	font-size: 12px;
	color: #abb3bd;
}

.undos,
.redos {
	margin: 0;
	padding: 0;
	list-style: none;
}

.history-entry {
	display: flex;
	align-items: center;
	height: 25px;
	cursor: pointer;
	padding: 0 10px;
	font-size: 13px;
	color: #dfe4ea;
}

.history-time {
	flex: 0 0 auto;
	margin-right: 8px;
	color: #abb3bd;
	font-size: 12px;
}

.history-name {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
}

.history-entry:hover {
	background-color: #33383f;
}

.history-entry.current {
	background-color: #305b83;
	color: #ffffff;
}

.history-entry.current .history-time {
	color: #dfe4ea;
}

/* Undone entries that can still be redone: dimmed, and separated from the applied ones. */
.redos {
	opacity: 0.55;
	border-top: 1px solid #15181b;
}
</style>
