<template>
	<div class="materials" v-if="slots.length">
		<div class="material-heading">
			<strong>Materials</strong>
			<span>Selection</span>
		</div>
		<div v-for="slot in slots" :key="slot.field.name">
			<button class="material-slot" @click="expanded = expanded === slot ? null : slot">
				<span>{{ expanded === slot ? '−' : '+' }}</span>
				{{ slot.name }}
			</button>
			<template v-if="expanded === slot">
				<div v-for="parameter in slot.parameters" :key="parameter.name">
					<div v-if="!colorName(parameter)" class="parameter-name">
						{{ parameter.value.parameterName.value }}
					</div>
					<property
						:field="parameter.value.value"
						:partition="slot.partition"
						:instance="slot.instance"
						:currentPath="slot.partition.name"
						:shaderColorName="colorName(parameter)"
						:overrides="override(slot, parameter)"
						@input="edit(slot, parameter, $event)"
					/>
				</div>
			</template>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Property from './EBXComponents/Property.vue';
import { CtrRef } from '@/script/types/CtrRef';
import { Guid } from '@/script/types/Guid';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import Instance from '@/script/types/ebx/Instance';
import Field from '@/script/types/ebx/Field';
import Reference from '@/script/types/ebx/Reference';
import type { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';

interface Target {
	partition: FBPartition;
	instance: Instance;
}

interface Slot extends Target {
	field: Field<Reference>;
	name: string;
	parameters: Field<any>[];
}

async function resolve(partition: FBPartition, ref: Reference): Promise<Target | undefined> {
	if (!(ref instanceof Reference)) return;
	if (ref.partitionGuid.toString() !== Guid.EMPTY) {
		partition =
			ref.getPartition() ||
			window.editor.fbdMan.registerPartition(
				ref.partitionGuid.toString(),
				ref.partitionGuid,
				ref.instanceGuid.toString()
			);
		await partition.data;
	}
	if (!partition.getInstance(ref.instanceGuid) && !window.editor.debug) {
		const guid = ref.instanceGuid.toString();
		partition = window.editor.fbdMan.registerPartition(guid, ref.instanceGuid, guid);
		await partition.data;
	}
	const instance = partition.getInstance(ref.instanceGuid);
	return instance && { partition, instance };
}

@Component({ components: { Property } })
export default class MaterialInspector extends Vue {
	@Prop({ required: true }) blueprint!: FBPartition;
	@Prop() overrides?: any;
	object!: Target;
	mesh!: Target;
	slots: Slot[] = [];
	expanded: Slot | null = null;

	async mounted() {
		const blueprint = this.blueprint.primaryInstance;
		if (!blueprint || blueprint.fields.needNetworkId?.value) return;
		try {
			const object = await resolve(this.blueprint, blueprint.fields.object?.value);
			if (!object || object.instance.typeName !== 'StaticModelEntityData') return;
			const mesh = await resolve(object.partition, object.instance.fields.mesh?.value);
			if (!mesh) return;
			this.object = object;
			this.mesh = mesh;
			const materials: Field<Reference>[] = mesh.instance.fields.materials?.value || [];
			for (const field of materials) {
				const material = await resolve(mesh.partition, field.value);
				if (!material) continue;
				const shader = material.instance.fields.shader?.value;
				const vectors: Field<any>[] = shader?.vectorParameters?.value || [];
				const parameters = vectors.filter(
					(p) => p.value.value?.type === 'Vec4' && p.value.parameterName?.value
				);
				if (!parameters.length) continue;
				const name = shader.shader?.value?.getPartition()?.fileName || 'Material';
				this.slots.push({ ...material, field, name: field.name + ' · ' + name, parameters });
			}
		} catch (error) {
			console.warn('Could not resolve mesh materials', error);
		}
	}

	colorName(parameter: Field<any>) {
		const type = parameter.value.parameterType?.enumValue;
		return type === 'ShaderParameterType_Color' || type === 'Color' ? parameter.value.parameterName.value : '';
	}

	override(slot: Slot, parameter: Field<any>) {
		return this.overrides?.mesh?.materials?.[slot.field.name]?.shader?.vectorParameters?.[parameter.name]?.value;
	}

	edit(slot: Slot, parameter: Field<any>, value: IEBXFieldData) {
		const current = this.override(slot, parameter);
		if (current) value.oldValue = current;
		const wrap = (owner: Target, field: Field<any>, child: IEBXFieldData): IEBXFieldData => ({
			reference: new CtrRef('', '', owner.partition.guid, owner.instance.guid),
			field: field.name,
			type: field.type,
			value: child
		});
		const shader = slot.instance.fields.shader;
		const vectors = wrap(slot, shader.value.vectorParameters, wrap(slot, parameter, value));
		const material = wrap(this.mesh, slot.field, wrap(slot, shader, vectors));
		const materials = wrap(this.mesh, this.mesh.instance.fields.materials, material);
		this.$emit('input', wrap(this.object, this.object.instance.fields.mesh, materials));
	}
}
</script>

<style lang="scss" scoped>
.materials {
	border-bottom: 1px solid #394550;
	padding-bottom: 8px;
	margin-bottom: 8px;
}
.material-heading,
.material-slot {
	display: flex;
	align-items: center;
	padding: 6px 0;
}
.material-heading {
	justify-content: space-between;
}
.material-slot {
	border: 0;
	color: inherit;
	background: transparent;
	width: 100%;
	cursor: pointer;
	text-align: left;
}
.material-slot span {
	width: 18px;
}
.material-slot:hover {
	color: white;
}
.parameter-name {
	padding-top: 6px;
}
</style>
