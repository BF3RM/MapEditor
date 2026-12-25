<template>
	<div class="dock-empty" v-if="view.imports && !view.asset">
		{{ view.tab.pinned ? 'Imported asset unavailable' : 'Send an asset from Blender to see its details' }}
	</div>
	<AssetDetails v-else-if="view.asset" ref="asset" @open="$emit('open-imports')" />
	<EffectDetails v-else-if="view.gameplay && view.gameplay.kind === 'effect'" :target="view.gameplay" />
	<GameplayDocument
		v-else-if="view.gameplay"
		v-bind="view.gameplay"
		:inspector="true"
		:focus="view.tab.pinned ? '' : propertyFocus"
		:visible="view.visible"
	/>
	<WeaponPrototypeDetails v-else-if="view.prototype === 'weaponPrototype'" />
	<VehiclePrototypeDetails v-else-if="view.prototype === 'vehiclePrototype'" />
	<BlueprintDetails v-else-if="view.blueprint" :editor="view.blueprint" />
	<InspectionDetails v-else-if="view.shader" :inspection="view.shader" />
	<InspectorComponent v-else :pinned-object="view.target" />
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { GameObject } from '@/script/types/GameObject';
import type { Tab } from '@/script/modules/DockLayout';
import type { GameplayTarget } from '@/script/modules/Gameplay';
import AssetDetails from './EditorComponents/AssetDetails.vue';
import EffectDetails from './EditorComponents/Effect/EffectDetails.vue';
import GameplayDocument from './EditorComponents/GameplayDocument.vue';
import BlueprintDetails from './EditorComponents/BlueprintDetails.vue';
import InspectionDetails from './EditorComponents/InspectionDetails.vue';
import InspectorComponent from './EditorComponents/Inspector/InspectorComponent.vue';
import type BlueprintEditor from './EditorComponents/BlueprintEditor.vue';
import type InspectionDocument from '@/script/modules/InspectionDocument';

// What one Details tab shows. An unpinned tab follows the focused document, a pinned one keeps what it showed.
export interface DetailsView {
	tab: Tab;
	visible: boolean;
	gameplay?: GameplayTarget;
	blueprint: BlueprintEditor | null;
	shader: InspectionDocument | null;
	prototype: '' | 'weaponPrototype' | 'vehiclePrototype';
	imports: boolean;
	asset: boolean;
	target: GameObject | null;
}

@Component({
	components: {
		AssetDetails,
		EffectDetails,
		GameplayDocument,
		BlueprintDetails,
		InspectionDetails,
		InspectorComponent,
		...(process.env.NODE_ENV !== 'production' && {
			WeaponPrototypeDetails: () => import('@/prototype/weapon/WeaponPrototypeDetails.vue'),
			VehiclePrototypeDetails: () => import('@/prototype/vehicle/VehiclePrototypeDetails.vue')
		})
	}
})
export default class DetailsPanel extends Vue {
	@Prop({ required: true }) view!: DetailsView;
	@Prop({ default: '' }) propertyFocus!: string;

	focusName() {
		(this.$refs.asset as AssetDetails | undefined)?.focusName();
	}
}
</script>
