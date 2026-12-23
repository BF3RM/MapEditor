<template>
	<InputPlaceholder class="search-wrap" :value="value" :text="placeholder">
		<input
			class="search"
			type="text"
			:value="value"
			@change="$emit('search', $event.target.value)"
			@input="$emit('input', $event.target.value)"
			@keydown.enter="$event.target.blur()"
		/>
	</InputPlaceholder>
</template>

<style scoped>
/* Some parents are columns, where the zero basis of InputPlaceholder would give no height. */
.search-wrap {
	flex: 1 1 auto;
}
.search-wrap .search {
	flex: 1 1 auto;
	min-width: 0;
}
</style>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import InputPlaceholder from './InputPlaceholder.vue';

export default defineComponent({
	name: 'Search',
	components: { InputPlaceholder },
	props: {
		value: {
			type: String,
			required: false
		},
		placeholder: {
			type: String,
			default: 'Search...'
		}
	}
});
</script>
