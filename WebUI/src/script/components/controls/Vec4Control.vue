<template>
	<div class="Vec4Control" :class="{ 'has-label': !!label }">
		<!-- v-if on the div, not the span: Gameface has no :empty, so an empty label div kept
		     its 50px column and starved the value boxes of every EBX vector field. -->
		<div class="label" v-if="label">
			<span>{{ label }}</span>
		</div>
		<DraggableNumberInput
			class="x"
			:label="axes[0]"
			type="Float"
			dragDirection="X"
			:hideLabel="hideLabel"
			:value="local.x"
			:step="step"
			:min="min"
			@input="onChangeValue('x', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
		<DraggableNumberInput
			class="y"
			:label="axes[1]"
			type="Float"
			dragDirection="X"
			:hideLabel="hideLabel"
			:value="local.y"
			:step="step"
			:min="min"
			@input="onChangeValue('y', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
		<DraggableNumberInput
			class="z"
			:label="axes[2]"
			type="Float"
			dragDirection="X"
			:hideLabel="hideLabel"
			:value="local.z"
			:step="step"
			:min="min"
			@input="onChangeValue('z', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
		<DraggableNumberInput
			class="w"
			:label="axes[3]"
			type="Float"
			dragDirection="X"
			:hideLabel="hideLabel"
			:value="local.w"
			:step="step"
			:min="min"
			@input="onChangeValue('w', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import DraggableNumberInput from '@/script/components/widgets/DraggableNumberInput.vue';
import { Vec4 } from '@/script/types/primitives/Vec4';

export default defineComponent({
    name: 'Vec4Control',
    components: {
        DraggableNumberInput
    },
    props: {
        label: {
            type: String,
            required: false
        },
        step: {
            type: Number,
            default: 0.014
        },
        value: {
            type: Object as () => Vec4,
            required: true
        },
        min: {
            type: Number,
            required: false
        },
        hideLabel: {
            type: Boolean,
            default: false
        },
        axes: {
            type: Array as () => string[],
            default: () => ['X', 'Y', 'Z', 'W']
        }
    },
    data() {
        return {
            // Persistent working copy so multi-axis edits accumulate (see Vec3Control).
            local: (this.value as Vec4).clone()
        };
    },
    watch: {
        value(newVal: Vec4) {
            this.local = newVal.clone();
        }
    },
    methods: {
        onChangeValue(axis: string, val: number) {
            const newVal = (this.local as Vec4).clone();

            switch (axis) {
                case 'x':
                    newVal.x = val;
                    break;
                case 'y':
                    newVal.y = val;
                    break;
                case 'z':
                    newVal.z = val;
                    break;
                case 'w':
                    newVal.w = val;
            }

            this.local = newVal;
            this.$emit('input', newVal.clone());
        }
    }
});
</script>

<style lang="scss" scoped>
.Vec4Control {
	/* Gameface (Cohtml 2.2.7) does NOT render CSS Grid -> flexbox. */
	display: flex;
	flex-direction: row;
	flex-wrap: nowrap;
	align-items: center;

	> .label {
		flex: 0 0 auto;
		width: 20%;
		overflow: hidden;
		min-width: 0;
	}

	/* Sized by percentage, not by flex-grow: inside the EBX tree Gameface left grow-from-zero
	   axes at their content width (29px inputs, "0.0(") in a 272px row, while a percentage
	   of the control resolves. flex-grow stays for the browser to spend any remainder. */
	> .x,
	> .y,
	> .z,
	> .w {
		flex-grow: 1;
		flex-shrink: 1;
		flex-basis: auto;
		width: 24%;
		min-width: 0;
		margin-left: 3px;
	}

	&.has-label {
		> .x,
		> .y,
		> .z,
		> .w {
			width: 19%;
		}
	}

	.vue-draggable-number-container {
		font-weight: 700;
		font-size: 11px;

		&::v-deep input {
			margin-left: 0;
		}

		&::v-deep label {
			padding-left: 2px;
			padding-right: 0;
		}

		&.x {
			color: #ff2a2a;
		}

		&.y {
			color: #35ff68;
		}

		&.z {
			color: #037fff;
		}

		&.w {
			color: #c58bff;
		}
	}

	span {
		font-size: 10px;
		text-transform: uppercase;
		font-weight: 500;
		letter-spacing: 0.3px;
		color: #dfe4ea;
	}
}
</style>
