<template>
	<!-- Gameface does not draw the native placeholder. The slot holds the input or textarea. -->
	<div class="input-placeholder" :class="{ multiline }">
		<slot />
		<span v-show="!value" class="input-hint">{{ text }}</span>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';

export default defineComponent({
	name: 'InputPlaceholder',
	props: {
		/** What the input holds. */
		value: {
			type: String,
			default: ''
		},
		text: {
			type: String,
			required: true
		},
		multiline: {
			type: Boolean,
			default: false
		}
	}
});
</script>

<style scoped>
.input-placeholder {
	position: relative;
	display: flex;
	flex: 1 1 0px;
	min-width: 0;
}
.input-hint {
	position: absolute;
	left: 8px;
	right: 8px;
	top: 50%;
	transform: translateY(-50%);
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
	color: #6b7a8d;
	font-size: 12px;
	line-height: 16px;
	pointer-events: none;
}
.multiline {
	height: 100%;
}
.multiline .input-hint {
	top: 8px;
	transform: none;
}
</style>
