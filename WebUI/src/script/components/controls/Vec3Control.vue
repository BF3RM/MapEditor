<template>
	<div class="Vec3Control" :class="{ 'has-label': !!label }">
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
			:leastSize="leastSize"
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
			:leastSize="leastSize"
			@input="onChangeValue('y', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
		<DraggableNumberInput
			class="z"
			type="Float"
			:label="axes[2]"
			dragDirection="X"
			:hideLabel="hideLabel"
			:value="local.z"
			:step="step"
			:leastSize="leastSize"
			@input="onChangeValue('z', $event)"
			@blur="$emit('blur')"
			@dragstart="$emit('dragstart')"
			@dragend="$emit('dragend')"
		/>
		<!-- Copy/paste of a whole Position/Rotation/Scale row now lives one level up, in
		     LinearTransformControl.vue: pasting has to emit `input` AND `dragend` on the full
		     LinearTransform, which only that component owns. -->
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import DraggableNumberInput from '@/script/components/widgets/DraggableNumberInput.vue';
import { Vec3 } from '@/script/types/primitives/Vec3';

export default defineComponent({
    name: 'Vec3Control',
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
            type: Object as () => Vec3,
            required: true
        },
        leastSize: {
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
            // Persistent working copy. Editing one axis mutates THIS (not a fresh clone of the
            // prop), so multi-axis edits accumulate even before the prop round-trips back — the
            // reason "0,0,0 -> 1,1,1" used to collapse to 0,0,1 (each axis cloned the stale base).
            local: (this.value as Vec3).clone()
        };
    },
    watch: {
        // Re-seed on genuine external changes (revert, reselect, apply). During the user's own
        // edits the incoming value equals local, so this is a harmless no-op.
        value(newVal: Vec3) {
            this.local = newVal.clone();
        }
    },
    methods: {
        onChangeValue(axis: string, val: number) {
            const newVal = (this.local as Vec3).clone();

            switch (axis) {
                case 'x':
                    newVal.x = val;
                    break;
                case 'y':
                    newVal.y = val;
                    break;
                case 'z':
                    newVal.z = val;
            }

            this.local = newVal;
            this.$emit('input', newVal.clone());
        }
        // The old commented-out localStorage copy/paste scaffolding (and its
        // "TODO: Instead of localStorage we must use a state!") is resolved in
        // LinearTransformControl.vue, which keeps the clipboard in module-scoped state.
    }
});
</script>

<style lang="scss" scoped>
/* Compact: the value boxes get the width. The row label was 42px of 14px/900 type and each value
   box ~38px, so in-game positions read "76.2!" and "157.!". Margins rather than `gap`. */
.Vec3Control {
	/* Gameface (Cohtml 2.2.7) does NOT render CSS Grid -> flexbox. */
	display: flex;
	flex-direction: row;
	flex-wrap: nowrap;
	align-items: center;

	> .label {
		flex: 0 0 auto;
		width: 20%;
		min-width: 50px;
		overflow: hidden;
	}

	/* Sized by percentage, not by flex-grow: inside the EBX tree Gameface left grow-from-zero
	   axes at their content width (29px inputs, "0.0(") in a 272px row, while a percentage
	   of the control resolves. flex-grow stays for the browser to spend any remainder. */
	> .x,
	> .y,
	> .z {
		flex-grow: 1;
		flex-shrink: 1;
		flex-basis: auto;
		width: 32%;
		min-width: 0;
		margin-left: 3px;
	}

	&.has-label {
		> .x,
		> .y,
		> .z {
			width: 25%;
		}
	}

	.vue-draggable-number-container {
		font-weight: 700;
		font-size: 11px;

		&::v-deep input {
			margin-left: 0;
			padding: 0 2px;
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
