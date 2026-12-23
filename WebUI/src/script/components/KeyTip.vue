<template>
	<div class="key-tip" v-if="description">
		<div v-if="needsCtrl" class="key-outline">CTRL</div>
		<div v-if="needsShift" class="key-outline">SHIFT</div>
		<div v-if="needsAlt" class="key-outline">ALT</div>
		<!--div v-if="multiKey" class="multi-key-container">
			<div v-for="key in keys"
					:key="key"
					class="key-outline">
				{{ key }}
			</div>
		</div-->
		<!-- always the last key-outline; class replaces the Gameface-unsupported :last-of-type -->
		<div class="key-outline key-outline-last">{{ keys }}</div>
		<span class="key-description">{{ description }}</span>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';

export default defineComponent({
    name: 'KeyTip',
    props: {
        keys: {
            type: [String, Array],
            required: true
        },
        needsCtrl: {
            type: Boolean,
            required: false
        },
        needsShift: {
            type: Boolean,
            required: false
        },
        needsAlt: {
            type: Boolean,
            required: false
        },
        description: {
            type: String,
            required: false
        }
    },
    computed: {
        multiKey(): boolean {
            return Array.isArray(this.keys);
        }
    }
});
</script>

<style lang="scss" scoped>
.key-tip,
.multi-key-container {
	display: flex;
	flex-direction: row;
	align-items: center;
	justify-content: flex-start;
	user-select: none;
	color: #fff;
	font-size: 13px;
	line-height: 16px;

	.key-description {
		min-width: 0;
	}

	.key-outline {
		border: 0.2vmin solid #fff;
		border-radius: 0.75vmin;
		margin: 0 0.5vmin 0 0;
		height: 3.25vmin;
		box-sizing: border-box;
		min-width: 5vmin;
		padding: 0 0.75vmin;
		flex-shrink: 0;
		display: flex;
		align-items: center;
		justify-content: center;
		font-size: 1.25vmin;
		line-height: 1.25vmin;
		color: #fff;
		text-transform: uppercase;
		font-variant-numeric: tabular-nums;
		font-weight: 700;
		font-size: 1.25vmin;
		line-height: 1.45vmin;

		/* Gameface (Cohtml) has no :last-of-type -> target the last key via an explicit class. */
		&.key-outline-last {
			margin-right: 14px;
		}
	}
}
</style>
