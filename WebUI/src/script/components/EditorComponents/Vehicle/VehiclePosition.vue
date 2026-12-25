<template>
	<div class="position">
		<div v-for="field in fields" :key="field.name" class="line">
			<div class="label">{{ field.label }}</div>
			<NumberInput
				:value="Math.round(placement[field.name] * 10) / 10"
				:step="1"
				:unit="field.unit"
				@commit="set(field.name, $event)"
			/>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { PreviewTransform } from '@/script/components/EditorComponents/EnginePreview';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import type { Owner } from '@/script/modules/GameplayRecords';
import { editVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { fromMatrix, matrixOf, toPlacement } from '../Weapon/WeaponAttachments';
import { placeOf, turnedRound } from './VehicleEffects';

// Where a part is on the vehicle. The author can drag it in the picture.
@Component({ components: { NumberInput } })
export default class VehiclePosition extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) part!: Owner;
	@Prop({ default: false }) visible!: boolean;
	// The part works backwards, as a light does.
	@Prop({ default: false }) isTurned!: boolean;

	fields = [
		{ name: 'forward', label: 'Forward', unit: 'cm' },
		{ name: 'up', label: 'Up', unit: 'cm' },
		{ name: 'right', label: 'Right', unit: 'cm' },
		{ name: 'turn', label: 'Turn', unit: 'deg' },
		{ name: 'tilt', label: 'Tilt', unit: 'deg' },
		{ name: 'roll', label: 'Roll', unit: 'deg' }
	];
	dragged: Placement | null = null;

	turn(place: PreviewTransform) {
		return this.isTurned ? turnedRound(place) : place;
	}

	get placement() {
		return this.dragged || toPlacement(this.turn(placeOf(this.part)));
	}

	get handle(): MoveHandle | null {
		if (!this.visible) return null;
		return { placement: this.placement, drag: this.drag, drop: this.drop, cancel: this.cancel };
	}

	@Watch('handle', { immediate: true })
	showHandle(handle: MoveHandle | null) {
		this.document.handle = handle;
	}

	set(name: keyof Placement, value: number) {
		return this.move({ ...this.placement, [name]: value });
	}

	move(placement: Placement) {
		const value = this.turn(fromMatrix(matrixOf(placement)));
		return editVehicle(this.document, [{ owner: this.part, field: 'Transform', value }], 'the position');
	}

	drag(placement: Placement) {
		this.dragged = placement;
	}

	async drop(placement: Placement) {
		await this.move(placement);
		this.cancel();
	}

	cancel() {
		this.dragged = null;
	}

	beforeDestroy() {
		this.document.handle = null;
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.position {
	margin: 0 0 8px;
	padding: 4px 8px;
	background-color: #22262a;
	border-radius: 3px;
}
@include line;
@include label;
</style>
