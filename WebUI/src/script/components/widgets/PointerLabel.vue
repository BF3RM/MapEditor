<template>
	<div class="anchor">
		<div ref="label" class="pointer-label" :style="{ left: x + 'px', top: y + 'px' }">{{ text }}</div>
	</div>
</template>

<style scoped>
.anchor {
	position: absolute;
	width: 0;
	height: 0;
	pointer-events: none;
}
.pointer-label {
	position: fixed;
	z-index: 1000;
	margin: 14px 0 0 14px;
	padding: 4px 8px;
	background: #1e2125;
	border: 1px solid #65b5ed;
	color: #e6e9ed;
	white-space: nowrap;
	pointer-events: none;
}
</style>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';

// A text beside the pointer, in page pixels.
@Component
export default class PointerLabel extends Vue {
	@Prop({ required: true }) x!: number;
	@Prop({ required: true }) y!: number;
	@Prop({ required: true }) text!: string;

	// Gameface clips fixed elements to a scrolling ancestor. Vue needs the root beside its siblings for insertBefore.
	mounted() {
		document.body.appendChild(this.$refs.label as HTMLElement);
	}

	beforeDestroy() {
		(this.$refs.label as HTMLElement).remove();
	}
}
</script>
