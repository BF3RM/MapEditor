<template>
	<div class="materials" v-if="shown.length || cullScale">
		<property
			v-if="cullScale"
			:field="cullScale"
			:partition="mesh.partition"
			:instance="mesh.instance"
			:currentPath="mesh.partition.name"
			:overrides="overrides && overrides.mesh && overrides.mesh.cullScale"
			@input="editMesh"
		/>
		<div v-for="slot in shown" :key="slot.field.name">
			<button
				v-if="slotIndex === undefined"
				class="material-slot"
				@click="expanded = expanded === slot ? null : slot"
			>
				<span>{{ expanded === slot ? '−' : '+' }}</span>
				{{ slot.name }}
			</button>
			<template v-if="slotIndex !== undefined || expanded === slot">
				<div v-if="!groupsOf(slot).length" class="parameter-name">This material has no named parameters.</div>
				<div v-for="group in groupsOf(slot)" :key="group.label">
					<div class="group-label">{{ group.label }}</div>
					<div v-for="parameter in group.parameters" :key="parameter.name">
						<div v-if="!colorName(parameter)" class="parameter-name" :title="parameterName(parameter)">
							{{ readableName(parameterName(parameter)) }}
						</div>
						<property
							:field="parameter.value.value"
							:partition="slot.partition"
							:instance="slot.instance"
							:currentPath="slot.partition.name"
							:shaderColorName="colorName(parameter)"
							:overrides="override(slot, group, parameter)"
							@input="edit(slot, group, parameter, $event)"
						/>
					</div>
					<div v-for="added in group.added" :key="added.key">
						<div v-if="!added.color" class="parameter-name" :title="added.name">
							{{ readableName(added.name) }}
						</div>
						<property
							:field="added.value"
							:partition="slot.partition"
							:instance="slot.instance"
							:currentPath="slot.partition.name"
							:shaderColorName="added.color ? readableName(added.name) : ''"
							@input="editAdded(slot, added, $event)"
						/>
					</div>
				</div>
			</template>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Property from './EBXComponents/Property.vue';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import Field from '@/script/types/ebx/Field';
import { getFilename } from '@/script/modules/Utils';
import { meshMaterials } from '@/script/modules/MeshMaterials';
import type { MeshMaterial, Target } from '@/script/modules/MeshMaterials';
import Reference from '@/script/types/ebx/Reference';
import { addRecord, fieldStep, withSteps } from '@/script/modules/StructuralOverrides';
import type { IEbxRecord, IEbxRecordDraft, PathStep } from '@/script/modules/StructuralOverrides';
import { Vec4 } from '@/script/types/primitives/Vec4';

interface Group {
	label: string;
	// The shader instance array that holds the parameters, e.g. vectorParameters.
	array: string;
	parameters: Field<any>[];
	// Vector groups only: whether the group lists colors.
	color?: boolean;
	// Parameters this object adds to the material, for parameters the mesh asset leaves at the shader's default.
	added: Added[];
}

interface Added {
	key: string;
	name: string;
	color: boolean;
	value: Field<Vec4>;
	record: IEbxRecord;
}

interface Slot extends MeshMaterial {
	name: string;
	groups: Group[];
}

function isColor(parameter: Field<any>) {
	const type = parameter.value.parameterType?.enumValue;
	return type === 'ShaderParameterType_Color' || type === 'Color';
}

function named(shader: any, array: string): Field<any>[] {
	const parameters: Field<any>[] = shader?.[array]?.value || [];
	return parameters.filter((p) => p.value.parameterName?.value && p.value.value);
}

function groups(shader: any): Group[] {
	const vectors = named(shader, 'vectorParameters').filter((p) => p.value.value.type === 'Vec4');
	return [
		{ label: 'Colors', array: 'vectorParameters', parameters: vectors.filter(isColor), color: true, added: [] },
		{
			label: 'Values',
			array: 'vectorParameters',
			parameters: vectors.filter((p) => !isColor(p)),
			color: false,
			added: []
		},
		{ label: 'Textures', array: 'textureParameters', parameters: named(shader, 'textureParameters'), added: [] },
		{ label: 'Switches', array: 'boolParameters', parameters: named(shader, 'boolParameters'), added: [] }
	];
}

function step(field: Field<any>): PathStep {
	const value = field.value;
	return fieldStep(field.name, value instanceof Reference ? value.instanceGuid.toString() : undefined);
}

// Edits are per-object overrides of the static model's mesh and its materials. With slotIndex set, only that mesh
// material is shown, without the slot list.
@Component({ components: { Property } })
export default class MaterialInspector extends Vue {
	@Prop({ required: true }) blueprint!: FBPartition;
	@Prop() overrides?: any;
	@Prop() slotIndex?: number;
	object!: Target;
	mesh!: Target;
	slots: Slot[] = [];
	cullScale: Field<number> | null = null;
	expanded: Slot | null = null;

	get shown() {
		if (this.slotIndex === undefined) return this.slots;
		return this.slots.filter((slot) => slot.index === this.slotIndex);
	}

	async mounted() {
		try {
			const resolved = await meshMaterials(this.blueprint);
			if (resolved) {
				this.object = resolved.object;
				this.mesh = resolved.mesh;
				if (this.slotIndex === undefined) this.cullScale = resolved.mesh.instance.fields.cullScale || null;
				for (const material of resolved.materials) {
					const name = (material.surface && getFilename(material.surface)) || 'Material';
					this.slots.push({
						...material,
						name: material.field.name + ' - ' + name,
						groups: groups(material.instance.fields.shader?.value)
					});
				}
			}
		} catch (error) {
			console.warn('Could not resolve mesh materials', error);
		}
	}

	parameterName(parameter: Field<any>): string {
		return parameter.value.parameterName.value;
	}

	// "_SpecularPowerScale" reads as "Specular Power Scale".
	readableName(name: string) {
		return name
			.replace(/^_+/, '')
			.replace(/_+/g, ' ')
			.replace(/([a-z0-9])([A-Z])/g, '$1 $2');
	}

	colorName(parameter: Field<any>) {
		return isColor(parameter) ? this.readableName(this.parameterName(parameter)) : '';
	}

	// ShaderParameterType_Color is 6.
	addedParameters(slot: Slot): Added[] {
		const records: IEbxRecord[] =
			this.overrides?.mesh?.materials?.[slot.field.name]?.shader?.vectorParameters?.__ops || [];
		return records
			.filter((record) => record.op === 'add' && record.element!.type === 'VectorShaderParameter')
			.map((record) => {
				const fields = record.element!.fields;
				return {
					key: record.element!.guid,
					name: fields.parameterName.value,
					color: Number(fields.parameterType.value) === 6,
					value: new Field('value', 'Vec4', Vec4.setFromTable(fields.value.value)),
					record
				};
			});
	}

	groupsOf(slot: Slot): Group[] {
		const added = this.addedParameters(slot);
		return slot.groups
			.map((group) => ({
				...group,
				added: group.color === undefined ? [] : added.filter((a) => a.color === group.color)
			}))
			.filter((group) => group.parameters.length || group.added.length);
	}

	override(slot: Slot, group: Group, parameter: Field<any>) {
		return this.overrides?.mesh?.materials?.[slot.field.name]?.shader?.[group.array]?.[parameter.name]?.value;
	}

	edit(slot: Slot, group: Group, parameter: Field<any>, draft: IEbxRecordDraft) {
		const shader = slot.instance.fields.shader;
		this.editShader(slot, withSteps([step(shader.value[group.array]), step(parameter)], draft));
	}

	// Sends the add again under its id, which replaces the earlier add.
	editAdded(slot: Slot, added: Added, draft: IEbxRecordDraft) {
		const { x, y, z, w } = draft.value as Vec4;
		const fields = { ...added.record.element!.fields, value: { value: { x, y, z, w } } };
		this.editShader(slot, addRecord(['vectorParameters'], 'VectorShaderParameter', fields, added.key));
	}

	editMesh(draft: IEbxRecordDraft) {
		this.$emit('input', withSteps([step(this.object.instance.fields.mesh)], draft));
	}

	// `draft` has its path from the shader. The path from the object's mesh field goes in front.
	editShader(slot: Slot, draft: IEbxRecordDraft) {
		const steps = [
			step(this.object.instance.fields.mesh),
			step(this.mesh.instance.fields.materials),
			step(slot.field),
			step(slot.instance.fields.shader)
		];
		this.$emit('input', withSteps(steps, draft));
	}
}
</script>

<style lang="scss" scoped>
.materials {
	border-bottom: 1px solid #394550;
	padding-bottom: 8px;
	margin-bottom: 8px;
}
.material-slot {
	display: flex;
	align-items: center;
	padding: 6px 0;
}
.material-slot {
	border: 0;
	color: #dfe3e8;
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
.group-label {
	padding: 10px 0 2px;
	font-weight: 500;
	color: #abb3bd;
}
.parameter-name {
	padding-top: 6px;
}
</style>
