<template>
	<div>
		<div v-if="error" class="note">Could not read the model: {{ error }}</div>
		<div v-else-if="!state" class="muted small">Reading the model ...</div>
		<template v-else-if="state.model">
			<div class="line">
				<div class="grow cut" :title="state.model.name">{{ state.model.name }}</div>
				<div class="button" title="Undo brings yours back" @click="removeModel(row)">Use the original</div>
			</div>
			<div class="link" @click="editVehicleMaterials(row, state.model)">Edit materials</div>
			<template v-if="unused.length">
				<div class="section">Not used yet</div>
				<div v-for="item in unused" :key="item.id" class="line">
					<div class="label cut" :title="item.name">{{ item.name }}</div>
					<SelectMenu
						class="grow"
						placeholder="Use as ..."
						:options="optionsFor(item)"
						@input="choose(item, $event)"
					/>
				</div>
			</template>
			<div v-if="used.length" class="section">What each object is</div>
			<div v-for="item in used" :key="item.id" class="line">
				<div class="label cut" :title="item.name">{{ item.name }}</div>
				<SelectMenu
					class="grow"
					:value="keyOf(item)"
					:options="optionsFor(item)"
					@input="choose(item, $event)"
				/>
				<div
					v-if="item.chosen"
					class="link auto"
					title="Let the editor choose again"
					@click="chooseParts(row, item)"
				>
					Reset
				</div>
			</div>
			<div v-if="rest.length" class="muted small" :title="rest.join('\n')">
				{{ plural(rest.length, 'other object') }}
				{{
					rest.length === 1
						? 'belongs to the body or moves with what it hangs on in Blender.'
						: 'belong to the body or move with what they hang on in Blender.'
				}}
			</div>
		</template>
		<div v-else class="muted small">
			It has the model of the game. To use your own, send it from the Vehicle panel in Blender while this vehicle
			is open.
		</div>
		<VehicleOpenings v-if="state" :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import { recordKey } from '@/script/modules/Gameplay';
import { plural } from '@/script/modules/Utils';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { editVehicleMaterials } from '../Weapon/WeaponMaterials';
import { chooseParts, hasUse, isUnused, namedParts, ownModel, removeModel, vehicleModels } from './VehicleModels';
import type { ModelItem } from './VehicleModels';
import VehicleOpenings from './VehicleOpenings.vue';

function joined(parts: string[]) {
	return parts
		.map((part) => part.toLowerCase())
		.sort()
		.join();
}

// The model from Blender, and which part of the vehicle each of its objects is.
@Component({ components: { SelectMenu, VehicleOpenings } })
export default class VehicleModelPage extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	chooseParts = chooseParts;
	editVehicleMaterials = editVehicleMaterials;
	plural = plural;
	removeModel = removeModel;

	get row() {
		return this.document.asset.row;
	}

	get state() {
		return ownModel(this.row);
	}

	get error() {
		return vehicleModels.errors[recordKey(this.row)] || '';
	}

	get items() {
		return this.state!.model!.items;
	}

	get unused() {
		return this.items.filter(isUnused);
	}

	get used() {
		return this.items.filter(({ parts }) => parts.length);
	}

	get rest() {
		return this.items.filter((item) => !hasUse(item)).map(({ name }) => name);
	}

	get parts() {
		return namedParts(this.state!, this.document.model!);
	}

	keyOf({ parts }: ModelItem) {
		return joined(parts);
	}

	// First the parts of its own kind, then all others. One wheel can be all wheels.
	optionsFor(item: ModelItem): SelectOption[] {
		// What a gun shoots belongs to a gun, and nothing else does.
		const isRound = item.purpose === 'Round';
		const kind = isRound ? 'Muzzle' : item.purpose;
		const own = this.parts.filter(({ word }) => word === kind);
		const others = isRound ? [] : this.parts.filter(({ word }) => word !== kind);
		const options = [...own, ...others].map(({ key, label }) => ({ value: key, label }));
		const all = joined(own.map(({ key }) => key));
		const some = joined(item.parts);
		if (some && !options.some(({ value }) => value === some) && some !== all)
			options.unshift({ value: some, label: `${item.parts.length} parts` });
		if (own.length > 1) options.unshift({ value: all, label: `All of them (${kind})` });
		return item.parts.length ? [...options, { value: '', label: 'Not used' }] : options;
	}

	choose(item: ModelItem, key: string) {
		chooseParts(this.row, item, key ? key.split(',') : []);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.label {
	flex: 0 0 45%;
	margin-right: 8px;
}
.auto {
	flex: 0 0 auto;
	margin-left: 8px;
}
</style>
