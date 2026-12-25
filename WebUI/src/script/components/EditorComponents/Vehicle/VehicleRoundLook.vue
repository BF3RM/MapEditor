<template>
	<div>
		<Picker label="Looks like" :current="current" :value="value" :options="options" @open="read" @input="choose" />
		<div v-if="model" class="link" @click="editMaterials">Edit materials</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { referenceAt, targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { editVehicle, restoreVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import { editVehicleMaterials } from '../Weapon/WeaponMaterials';
import { importedModel, readWeaponModels, weaponModels } from '../Weapon/WeaponModels';

const original = 'original';

// The model of what a gun shoots: that of the game or one from Blender.
@Component({ components: { Picker } })
export default class VehicleRoundLook extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) projectile!: Owner;

	read = readWeaponModels;

	get model() {
		return importedModel(referenceAt(this.projectile, 'Mesh'));
	}

	get current() {
		return this.model?.name || 'As in the game';
	}

	get value() {
		return this.model?.instance.toLowerCase() || original;
	}

	// The latest version of every model that was made for a round, and the version that the gun has.
	get rounds() {
		const models = weaponModels.imported || [];
		return models.filter(
			(model, i) =>
				model.use === 'Projectile' &&
				(model === this.model || !models.slice(i + 1).some(({ key }) => key === model.key))
		);
	}

	get options(): PickerOption[] | null {
		if (!weaponModels.imported) return null;
		const own = this.rounds.map((model) => ({
			key: model.instance.toLowerCase(),
			label: model.name,
			detail: 'From Blender'
		}));
		return [{ key: original, label: 'As in the game' }, ...own];
	}

	mounted() {
		if (!weaponModels.imported) readWeaponModels();
	}

	choose(key: string) {
		if (key === this.value) return;
		const model = this.rounds.find(({ instance }) => instance.toLowerCase() === key);
		if (!model) {
			restoreVehicle(this.document, [targetOf(this.projectile, 'Mesh')], 'look of the round');
			return;
		}
		const value = { partition: model.partition, instance: model.instance };
		editVehicle(this.document, [{ owner: this.projectile, field: 'Mesh', value }], 'look of the round');
	}

	editMaterials() {
		editVehicleMaterials(this.document.asset.row, this.model!);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include link;
@include link-hover;
</style>
