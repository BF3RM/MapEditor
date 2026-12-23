<template>
	<div>
		<template v-if="mode === 'Vec4'">
			<div class="label">
				<b v-if="label">{{ label }}</b>
			</div>
			<DraggableNumberInput
				:hideLabel="hideLabel"
				class="x"
				dragDirection="X"
				:value="value.x"
				label="X"
				@input="onChangeValue('x', $event)"
			/>
			<DraggableNumberInput
				:hideLabel="hideLabel"
				class="y"
				dragDirection="X"
				:value="value.y"
				label="Y"
				@input="onChangeValue('y', $event)"
			/>
			<DraggableNumberInput
				:hideLabel="hideLabel"
				class="z"
				dragDirection="X"
				:value="value.z"
				label="Z"
				@input="onChangeValue('z', $event)"
			/>
			<DraggableNumberInput
				:hideLabel="hideLabel"
				class="w"
				dragDirection="X"
				:value="value.w"
				label="W"
				@input="onChangeValue('w', $event)"
			/>
		</template>
		<template v-else>
			<Vec3Control
				:value="euler"
				:hideLabel="hideLabel"
				:label="label"
				:step="step"
				@input="onChangeEuler"
				@blur="$emit('blur')"
				@dragstart="$emit('dragstart')"
				@dragend="$emit('dragend')"
			/>
		</template>
	</div>
</template>

<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import DraggableNumberInput from '@/script/components/widgets/DraggableNumberInput.vue';
import { Quat } from '@/script/types/primitives/Quat';
import { Vec3 } from '@/script/types/primitives/Vec3';
import { Euler, MathUtils } from 'three';
import Vec3Control from '@/script/components/controls/Vec3Control.vue';
import RAD2DEG = MathUtils.RAD2DEG;
import DEG2RAD = MathUtils.DEG2RAD;

// Radians. Above float noise, below what the inputs can display.
const SAME_ROTATION_TOLERANCE = 1e-5;

function quatToEuler(quat: Quat): Vec3 {
    const euler = new Euler().setFromQuaternion(quat);
    return new Vec3(euler.x * RAD2DEG, euler.y * RAD2DEG, euler.z * RAD2DEG);
}

function eulerToQuat(euler: Vec3): Quat {
    return new Quat().setFromEuler(
        new Euler(euler.x * DEG2RAD, euler.y * DEG2RAD, euler.z * DEG2RAD)
    ) as Quat;
}

export default defineComponent({
    name: 'QuatControl',
    components: {
        DraggableNumberInput,
        Vec3Control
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
            type: Quat,
            required: true
        },
        mode: {
            type: String,
            default: 'Vec4'
        },
        hideLabel: {
            type: Boolean,
            default: false
        }
    },
    data() {
        return {
            // Kept as typed: a quaternion can't tell (0, 120, 0) from (180, 60, 180).
            euler: quatToEuler(this.value)
        };
    },
    watch: {
        value: {
            deep: true,
            handler(newVal: Quat) {
                // angleTo treats q and -q as the same rotation.
                if (newVal.angleTo(eulerToQuat(this.euler)) > SAME_ROTATION_TOLERANCE) {
                    this.euler = quatToEuler(newVal);
                }
            }
        }
    },
    methods: {
        onChangeEuler(newEulerVec3: Vec3) {
            this.euler = newEulerVec3;
            this.$emit('input', eulerToQuat(newEulerVec3));
        },
        onChangeValue(axis: string, val: number) {
            const newVal = this.value.clone();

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

            this.$emit('input', newVal);
        }
    }
});
</script>
