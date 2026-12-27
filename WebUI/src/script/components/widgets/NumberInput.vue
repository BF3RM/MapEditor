<template>
	<div class="number">
		<div class="entry">
			<input
				ref="input"
				class="input"
				:class="{ wide: isSpecial && dragged === null, changed }"
				:value="typed === null ? text : typed"
				@mousedown="startDrag"
				@focus="focus"
				@input="typed = $event.target.value"
				@keydown.enter="$event.target.blur()"
				@keydown.esc.stop="cancel"
				@blur="submit"
			/>
			<span v-if="unit && !isSpecial" class="unit">{{ unit }}</span>
		</div>
		<div v-if="problem" class="problem">{{ problem }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { trackDrag } from '@/script/modules/Drag';
import { parseNumber } from '@/script/modules/Utils';

// A number to type or to drag sideways. drag fires while the mouse moves it, commit once at the end, or cancel when it
// ends at the number of the press.
@Component
export default class NumberInput extends Vue {
	@Prop({ required: true }) value!: number;
	@Prop({ default: 1 }) step!: number;
	@Prop({ default: -Infinity }) min!: number;
	@Prop({ default: Infinity }) max!: number;
	@Prop({ default: '' }) unit!: string;
	@Prop({ default: false }) integer!: boolean;
	// A stored value that means something else than its number.
	@Prop({ default: null }) special!: { value: number; label: string } | null;

	// The author changed it.
	@Prop({ default: false }) changed!: boolean;

	// The value while the mouse drags it.
	dragged: number | null = null;
	// The text while the input has the focus. A new value does not change it.
	typed: string | null = null;
	problem = '';
	stopDrag: (() => void) | null = null;

	get isSpecial() {
		return !!this.special && this.value === this.special.value;
	}

	get text() {
		if (this.dragged !== null) return String(this.dragged);
		return this.isSpecial ? this.special!.label : String(Math.round(this.value * 10000) / 10000);
	}

	@Watch('value')
	clearProblem() {
		this.problem = '';
	}

	limit(value: number) {
		const limited = Math.min(this.max, Math.max(this.min, value));
		return this.integer ? Math.round(limited) : limited;
	}

	focus(event: FocusEvent) {
		this.clearProblem();
		this.typed = this.text;
		(event.target as HTMLInputElement).select();
	}

	submit() {
		const text = (this.typed || '').trim();
		if (text && text !== this.text) this.read(text);
		this.typed = null;
	}

	read(text: string) {
		const { special } = this;
		const value = parseNumber(text, this.unit);
		if (special && (value === special.value || special.label.toLowerCase().startsWith(text.toLowerCase())))
			this.commit(special.value);
		else if (Number.isFinite(value)) this.commit(this.limit(value));
		else
			this.problem =
				'"' + text + '" isn\'t a number.' + (special ? ' Type a number or ' + special.label + '.' : '');
	}

	commit(value: number) {
		if (value !== this.value) this.$emit('commit', value);
	}

	cancel() {
		this.typed = null;
		(this.$refs.input as HTMLInputElement).blur();
	}

	startDrag(event: MouseEvent) {
		if (event.button !== 0 || document.activeElement === this.$refs.input || this.isSpecial) return;
		const start = this.value;
		this.stopDrag = trackDrag(
			event,
			(moved) => this.drag(start, moved),
			(released) => released && this.endDrag(start)
		);
	}

	drag(start: number, moved: number) {
		if (Math.abs(moved) < 3 && this.dragged === null) return;
		const perPixel = Math.max(this.step / 4, Math.abs(start) / 200);
		const stepped = Math.round((start + moved * perPixel) / this.step) * this.step;
		this.dragged = this.limit(Math.round(stepped * 10000) / 10000);
		this.$emit('drag', this.dragged);
	}

	// The drag can have changed the value already.
	endDrag(start: number) {
		if (this.dragged === null) {
			(this.$refs.input as HTMLInputElement).focus();
			return;
		}
		if (this.dragged === start) this.$emit('cancel');
		else this.$emit('commit', this.dragged);
		this.dragged = null;
	}

	beforeDestroy() {
		this.stopDrag?.();
	}
}
</script>
<style lang="scss" scoped>
// Gameface shrinks only what has a flex-shrink.
.number {
	flex-shrink: 1;
	min-width: 0;
}
.entry {
	display: flex;
	align-items: center;
}
.input {
	flex: 0 1 auto;
	width: 80px;
	min-width: 36px;
	height: 22px;
	padding: 0 6px;
	background: #1e2125 !important;
	border: 1px solid #15181b;
	border-radius: 3px;
	color: #e4e9ef;
	font-size: 13px;
	cursor: ew-resize;
}
.input.changed {
	color: #65b5ed;
}
.input.wide {
	width: 170px;
	cursor: text;
}
.input:focus {
	border-color: #65b5ed;
	outline: none;
	cursor: text;
}
.unit {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #8d96a0;
	white-space: nowrap;
}
.problem {
	padding: 3px 0;
	color: #ecd9b4;
	font-size: 12px;
	line-height: 16px;
}
</style>
