<template>
	<input
		:class="{ empty: typed === null && !value }"
		:value="typed === null ? value || placeholder : typed"
		@focus="focus"
		@input="typed = $event.target.value"
		@keydown.enter="$event.target.blur()"
		@keydown.esc.stop="cancel"
		@blur="submit"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';

// A text to type. commit fires once at the end when the text changed. A new value does not change the text while the
// author types.
@Component
export default class TextInput extends Vue {
	@Prop({ required: true }) value!: string;
	// Shown while there is no text. Gameface does not draw the placeholder of an input.
	@Prop({ default: '' }) placeholder!: string;

	typed: string | null = null;

	focus() {
		this.typed = this.value;
		this.$emit('focus');
	}

	submit() {
		const text = (this.typed || '').trim();
		const isChanged = this.typed !== null && text !== this.value;
		if (isChanged) this.$emit('commit', text);
		this.typed = null;
	}

	cancel(event: KeyboardEvent) {
		this.typed = null;
		(event.target as HTMLInputElement).blur();
	}
}
</script>
<style lang="scss" scoped>
.empty {
	color: #6b7a8d;
}
</style>
