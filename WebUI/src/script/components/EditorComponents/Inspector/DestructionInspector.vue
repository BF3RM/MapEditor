<template>
	<div class="destruction">
		<div v-if="loaded && !parts.length" class="hint">This object has no parts with health.</div>
		<template v-else-if="loaded">
			<div v-if="destructible.length > 1" class="row">
				<span class="label">All parts</span>
				<div class="states">
					<div class="state" @click="startAll(false)">Intact</div>
					<div class="state" @click="startAll(true)">Destroyed</div>
				</div>
			</div>
			<div v-for="part in destructible" :key="part.name" class="row">
				<span class="label">{{ part.name }}</span>
				<div class="states">
					<div
						v-for="(name, state) in names(part)"
						:key="name"
						class="state"
						:class="{ active: stateOf(part) === state }"
						@click="start(part, state)"
					>
						{{ name }}
					</div>
				</div>
			</div>
			<div v-if="destructible.length" class="hint">
				How the object starts in the level. Nothing breaks while you edit, only in a Test Build and in the built mod.
			</div>

			<div v-if="canAdd" class="row">
				<span class="label" title="The object disappears when its health is used up">Can be destroyed</span>
				<div class="fx-checkbox" :class="{ checked: !!added }">
					<span class="fx-checkbox-box" @click="toggleDestructible">
						<span class="fx-check"></span>
					</span>
				</div>
			</div>
			<div v-if="canAdd && added" class="row">
				<span class="label">Health</span>
				<input class="health" type="number" min="1" :value="health" @change="setHealth($event.target)" />
			</div>
			<div v-if="!canAdd && !destructible.length" class="hint">The game cannot destroy this object.</div>
		</template>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { GameObject } from '@/script/types/GameObject';
import Field from '@/script/types/ebx/Field';
import Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { resolve } from '@/script/modules/MeshMaterials';
import { fieldStep, newElementKey, recordId } from '@/script/modules/StructuralOverrides';
import type { IEbxRecord, IEbxRecordDraft, PathStep } from '@/script/modules/StructuralOverrides';
import { canBecomeDestructible, makeDestructible, startIn, stateNames } from '@/script/modules/Destruction';
import type { DestructionPart, NetworkFields, Value } from '@/script/modules/Destruction';

function step(field: Field<any>): PathStep {
	const value = field.value;
	return fieldStep(field.name, value instanceof Reference ? value.instanceGuid.toString() : undefined);
}

function read(field: Field<any>, path: PathStep[]): Value {
	return { path: [...path, step(field)], type: field.type, value: field.value };
}

// The records apply to the object alone, like every edit in Details.
@Component
export default class DestructionInspector extends Vue {
	@Prop({ required: true }) blueprint!: FBPartition;
	@Prop({ required: true }) gameObject!: GameObject;
	parts: DestructionPart[] = [];
	network: NetworkFields | null = null;
	loaded = false;
	// Vue does not see changes of gameObject.overrides.
	@Prop() overrides?: any;

	@Watch('blueprint', { immediate: true })
	async onBlueprint(blueprint: FBPartition) {
		this.loaded = false;
		this.parts = [];
		this.network = null;
		try {
			const object = await resolve(blueprint, blueprint.primaryInstance?.fields.object?.value);
			if (object && object.instance.typeName === 'StaticModelEntityData') {
				const parts = await this.readParts(object.partition, object.instance);
				if (blueprint !== this.blueprint) return;
				this.parts = parts;
				this.network = this.readNetwork(object.instance);
			}
		} catch (error) {
			console.warn('Could not read the health states', error);
		}
		if (blueprint === this.blueprint) this.loaded = true;
	}

	async readParts(partition: FBPartition, model: Instance) {
		const parts: DestructionPart[] = [];
		const shapes: Field<any>[] = model.fields.physicsPartInfos?.value || [];
		for (const field of (model.fields.components?.value || []) as Field<Reference>[]) {
			const component = await resolve(partition, field.value);
			const list = component?.instance.fields.healthStates;
			if (!component || !list) continue;

			const number = parts.length;
			const path = [step(model.fields.components), step(field), step(list)];
			const part: DestructionPart = { name: 'Part ' + (number + 1), path, states: [], shapes: [] };
			for (const stateField of (list.value || []) as Field<Reference>[]) {
				const state = await resolve(component.partition, stateField.value);
				if (!state) throw new Error('A health state is not loaded');
				const { health, partIndex, physicsEnabled, canSupportOtherParts } = state.instance.fields;
				const statePath = [...path, step(stateField)];
				part.states.push({
					health: read(health, statePath),
					partIndex: read(partIndex, statePath),
					physicsEnabled: read(physicsEnabled, statePath),
					canSupportOtherParts: read(canSupportOtherParts, statePath)
				});
			}
			part.shapes = shapes
				.filter((shape) => shape.value.partComponentIndex.value === number)
				.map((shape) => read(shape.value.healthStateIndex, [step(model.fields.physicsPartInfos), step(shape)]));
			parts.push(part);
		}
		return parts;
	}

	readNetwork(model: Instance): NetworkFields | null {
		const info = model.fields.networkInfo;
		const ranges: Field<any>[] = info?.value?.partNetworkIdRanges?.value || [];
		if (ranges.length !== 1) return null;
		const range = [step(info), step(info.value.partNetworkIdRanges), step(ranges[0])];
		return {
			count: read(info.value.networkIdCount, [step(info)]),
			first: read(ranges[0].value.first, range),
			last: read(ranges[0].value.last, range)
		};
	}

	get destructible() {
		return this.parts.filter((part) => part.states.length > 1);
	}

	get canAdd() {
		return canBecomeDestructible(this.parts, this.network);
	}

	names(part: DestructionPart) {
		return stateNames(part);
	}

	recordOf(draft: IEbxRecordDraft): IEbxRecord | undefined {
		return this.gameObject.overrides[recordId({ ...draft, path: ['object', ...draft.path] })];
	}

	/** The state in which the part starts, or -1 when its fields were set by hand. */
	stateOf(part: DestructionPart): number {
		void this.overrides;
		return part.states.findIndex((_, state) =>
			startIn(part, state).every((draft) => (this.recordOf(draft)?.value ?? draft.stock) === draft.value)
		);
	}

	start(part: DestructionPart, state: number) {
		if (this.stateOf(part) !== state) {
			this.$emit('input', startIn(part, state), 'Start as ' + stateNames(part)[state].toLowerCase());
		}
	}

	startAll(isDestroyed: boolean) {
		const drafts = this.destructible.flatMap((part) => startIn(part, isDestroyed ? part.states.length - 1 : 0));
		this.$emit('input', drafts, 'Start as ' + (isDestroyed ? 'destroyed' : 'intact'));
	}

	/** The record that added the state without a mesh. */
	get added(): IEbxRecord | undefined {
		void this.overrides;
		const prefix = recordId({ op: 'set', path: ['object', ...this.parts[0].path] }) + '#add:';
		const id = Object.keys(this.gameObject.overrides).find((key) => key.startsWith(prefix));
		return id === undefined ? undefined : this.gameObject.overrides[id];
	}

	get healthDraft(): IEbxRecordDraft {
		const { path, type, value } = this.parts[0].states[0].health;
		return { op: 'set', path, type, value, stock: value };
	}

	get health() {
		void this.overrides;
		return this.recordOf(this.healthDraft)?.value ?? this.healthDraft.stock;
	}

	setHealth(input: HTMLInputElement) {
		const value = Number(input.value);
		if (!(value > 0)) {
			input.value = String(this.health);
			return;
		}
		this.$emit('input', [{ ...this.healthDraft, value }], 'Change health');
	}

	toggleDestructible() {
		const guid = this.added ? this.added.element!.guid : newElementKey();
		const drafts = makeDestructible(this.parts[0], this.network!, guid);
		if (this.added) {
			this.$emit('remove', [...drafts, this.healthDraft], 'Make indestructible');
		} else {
			this.$emit('input', drafts, 'Make destructible');
		}
	}
}
</script>

<style lang="scss" scoped>
.row {
	display: flex;
	align-items: center;
	margin-bottom: 4px;
}

.label {
	width: 110px;
	flex-shrink: 0;
}

.states {
	display: flex;
	flex-wrap: wrap;
}

.state {
	padding: 2px 8px;
	margin-right: 4px;
	border: 1px solid #394550;
	border-radius: 3px;
	cursor: pointer;

	&.active {
		border-color: #037fff;
		background-color: rgba(3, 127, 255, 0.25);
	}
}

.health {
	width: 80px;
}

.hint {
	margin-bottom: 6px;
	opacity: 0.7;
}
</style>
