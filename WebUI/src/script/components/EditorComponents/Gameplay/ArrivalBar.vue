<template>
	<div class="arrival" :class="{ failed: errors.length }">
		<div class="grow text">
			<div v-if="building">
				{{ isChoice ? 'Building the model again.' : 'Building what Blender sent.' }} The {{ noun }} keeps its
				last version until it is ready.
			</div>
			<div v-else-if="text" :title="hint">{{ text }}</div>
			<div class="messages" :class="{ all: showAll, cut: lines.length > 1 && !showAll }">
				<div v-for="(error, i) in showAll ? lines : lines.slice(0, 3)" :key="i" :title="error">
					{{ error }}
				</div>
				<template v-if="showAll">
					<div v-for="remark in remarks" :key="remark" class="muted">{{ remark }}</div>
				</template>
			</div>
		</div>
		<div v-if="lines.length > 1 || remarks.length" class="link" @click="showAll = !showAll">
			{{ showAll ? 'Show less' : plural(lines.length + remarks.length, 'message') }}
		</div>
		<slot></slot>
		<div
			v-if="command"
			class="button"
			:class="{ off: !canUndo }"
			:title="
				!canUndo
					? 'Undo your later changes first'
					: isChoice
					? 'Take back this change'
					: 'Take back what arrived'
			"
			@click="canUndo && undo()"
		>
			Undo
		</div>
		<div v-if="!building" class="button" @click="$emit('close')">Close</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { SignalConnection } from 'typed-signals';
import type ServerEditCommand from '@/script/commands/ServerEditCommand';
import { signals } from '@/script/modules/Signals';
import { plural } from '@/script/modules/Utils';

// Says what arrived from Blender. The slot has a button for what is left to do.
@Component
export default class ArrivalBar extends Vue {
	// What the author works on, such as weapon.
	@Prop({ required: true }) noun!: string;
	@Prop({ default: false }) building!: boolean;
	// A choice on the page was built, not something from Blender.
	@Prop({ default: false }) isChoice!: boolean;
	@Prop({ default: '' }) text!: string;
	@Prop({ default: '' }) hint!: string;
	// What was not used. A message of the server can have one line for each problem.
	@Prop({ default: () => [] }) errors!: string[];
	@Prop({ default: () => [] }) remarks!: string[];
	// Gives the history entry that takes the file back. A function, because Vue would observe the entry itself.
	@Prop({ default: null }) command!: (() => ServerEditCommand<any>) | null;

	canUndo = false;
	showAll = false;
	plural = plural;
	historyChanged: SignalConnection | null = null;

	get lines() {
		return this.errors.flatMap((error) => error.split('\n'));
	}

	@Watch('command')
	arrived() {
		this.showAll = false;
		this.checkHistory();
	}

	checkHistory() {
		const command = this.command?.();
		if (!command) return;
		const { undos } = window.editor.history;
		this.canUndo = undos[undos.length - 1] === command;
		if (!undos.includes(command)) this.$emit('close');
	}

	mounted() {
		this.historyChanged = signals.historyChanged.connect(() => this.checkHistory());
		this.checkHistory();
	}

	beforeDestroy() {
		this.historyChanged?.disconnect();
	}

	undo() {
		window.editor.undo();
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include link;
@include link-hover;

.arrival {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	padding: 5px 8px;
	border-bottom: 1px solid #15181b;
	background-color: #22303c;
	line-height: 17px;
}
.arrival.failed {
	background-color: #332f27;
}
// The page stays in view below many messages.
.messages.cut div {
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.messages.all {
	max-height: 170px;
	overflow-y: auto;
}
.link {
	flex: 0 0 auto;
	margin: 0 6px;
}
.button {
	margin-left: 6px;
}
</style>
