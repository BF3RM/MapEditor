<template>
	<div class="StringControl">
		<LazyInput :value="value" @input="onInput" />
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import LazyInput from '@/script/components/widgets/LazyInput.vue';

export default defineComponent({
	name: 'StringControl',
	components: {
		LazyInput
	},
	props: {
		value: {
			type: String,
			required: true
		}
	},
	methods: {
		onInput(text: string) {
			if (text !== this.value) {
				this.$emit('input', text);
			}
		}
	}
});
</script>
