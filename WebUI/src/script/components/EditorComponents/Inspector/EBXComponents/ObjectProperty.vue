<template>
	<div class="table">
		<div v-if="field.value" class="struct-body">
			<property
				v-for="value in field.value"
				:key="value.name"
				:shaderColorName="value.name === 'value' ? shaderColorName : ''"
				:overrides="getOverrides(value.name)"
				:partition="partition"
				:instance="instance"
				:field="value"
				:currentPath="currentPath"
				@input="$emit('input', $event)"
			></property>
		</div>
		<div v-else>
			<Reference-property
				:overrides="getOverrides(field.name)"
				:class="field.type"
				:type="field.type"
				:currentPath="currentPath"
				:partition="partition"
				:field="field"
				:value="field.value"
				:instance="instance"
				:reference="null"
				@input="$emit('input', $event)"
			></Reference-property>
		</div>
	</div>
</template>

<style lang="scss" scoped>
/* Nested struct: indent its fields under the field header with a guide line,
   matching the instance-body nesting cue. */
.struct-body {
	padding-left: 10px;
	margin-left: 1px;
	border-left: 1px solid rgba(141, 161, 182, 0.18);
}
</style>

<script lang="ts">
import Vue, { PropType } from 'vue';

import Partition from '../../../../types/ebx/Partition';
import Field from '../../../../types/ebx/Field';
import Instance from '@/script/types/ebx/Instance';

export default Vue.extend({
	name: 'ObjectProperty',
	components: {
		ReferenceProperty: () => import('./ReferenceProperty.vue'),
		Property: () => import('./Property.vue')
	},
	props: {
		partition: {
			type: Object as PropType<Partition>,
			required: true
		},
		field: {
			type: Object as PropType<Field<any>>,
			required: true
		},
		currentPath: {
			type: String,
			required: true
		},
		instance: {
			type: Object as PropType<Instance>,
			required: true
		},
		overrides: {
			type: Object,
			default() {
				return {};
			},
			required: false
		}
	},
	computed: {
		shaderColorName(): string {
			const parameter = this.field.value;
			if (this.field.type !== 'VectorShaderParameter' || parameter?.value?.type !== 'Vec4') return '';
			const type = parameter.parameterType?.enumValue;
			if (type !== 'ShaderParameterType_Color' && type !== 'Color') return '';
			return parameter.parameterName?.value || 'Color';
		}
	},
	methods: {
		getOverrides(field: string): any {
			if (this.overrides) {
				return this.overrides[field];
			}
		}
	}
});
</script>
