<template>
	<div class="position">
		<div v-for="field in fields" :key="field.label" class="line">
			<div class="label">{{ field.label }}</div>
			<NumberInput :value="field.value" :step="field.step" :unit="field.unit" @commit="field.set" />
		</div>
		<div v-for="flag in flags" :key="flag.field" class="line">
			<div class="label">{{ flag.label }}</div>
			<div class="check" :class="{ on: flag.value }" @click="set(flag.field, !flag.value)">
				<div class="box"></div>
				{{ flag.value ? 'Yes' : 'No' }}
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { MoveHandle, MovePosition } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import { currentValue } from '@/script/modules/WeaponData';
import type { Owner } from '@/script/modules/WeaponData';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { placeHandle } from './WeaponAttachments';
import NumberInput from './WeaponNumberInput.vue';

interface Vector {
	x: number;
	y: number;
	z: number;
}

const degrees = [
	{ axis: 'y', label: 'Turn' },
	{ axis: 'x', label: 'Tilt' },
	{ axis: 'z', label: 'Roll' }
];

const sides: { side: keyof MovePosition; label: string }[] = [
	{ side: 'forward', label: 'Forward' },
	{ side: 'up', label: 'Up' },
	{ side: 'right', label: 'Right' }
];

const aimed = 'UseZoomOffset';

// Where an effect of a fire effect list plays on the weapon. The author can drag it in the preview.
@Component({ components: { NumberInput } })
export default class WeaponEffectPosition extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) owner!: Owner;
	// The element of the list, such as FireEffects1p[0].
	@Prop({ required: true }) entry!: string;
	@Prop({ default: false }) visible!: boolean;

	dragged: MovePosition | null = null;

	read(field: string) {
		return currentValue(this.owner, this.entry + '.' + field);
	}

	set(field: string, value: unknown) {
		return editWeapon(this.document, this.owner, this.entry + '.' + field, value);
	}

	// Centimetres in the weapon's space, whose x axis points left.
	placement(field: string): MovePosition {
		const { x, y, z } = this.read(field) as Vector;
		return { forward: z * 100, up: y * 100, right: -x * 100 };
	}

	move(field: string, position: MovePosition) {
		return this.set(field, { x: -position.right / 100, y: position.up / 100, z: position.forward / 100 });
	}

	positionFields(field: string, suffix: string) {
		const position = this.placement(field);
		return sides.map(({ side, label }) => ({
			label: label + suffix,
			value: field === 'Offset' && this.dragged ? this.dragged[side] : position[side],
			step: 1,
			unit: 'cm',
			set: (value: number) => this.move(field, { ...position, [side]: value })
		}));
	}

	get fields() {
		const rotation = this.read('Rotation') as unknown as Record<string, number>;
		const { x, y, z } = rotation;
		const turns = degrees.map(({ axis, label }) => ({
			label,
			value: rotation[axis],
			step: 1,
			unit: 'deg',
			set: (value: number) => this.set('Rotation', { x, y, z, [axis]: value })
		}));
		const inAim = this.read(aimed) ? this.positionFields('ZoomOffset', ', aimed') : [];
		return [...this.positionFields('Offset', ''), ...turns, ...inAim];
	}

	get flags() {
		const flags = [
			{ field: 'UpdateTransform', label: 'Moves with the weapon' },
			{ field: 'DisableDuringZoom', label: 'Hidden while aiming' },
			{ field: aimed, label: 'Other position while aiming' }
		];
		return flags.map((flag) => ({ ...flag, value: !!this.read(flag.field) }));
	}

	get handle(): MoveHandle | null {
		if (!this.visible) return null;
		const { forward, up, right } = this.dragged || this.placement('Offset');
		return { forward, up, right, drag: this.drag, drop: this.drop };
	}

	@Watch('handle', { immediate: true })
	showHandle(handle: MoveHandle | null) {
		placeHandle(this.document, handle);
	}

	drag(position: MovePosition) {
		this.dragged = position;
	}

	async drop(position: MovePosition) {
		await this.move('Offset', position);
		this.dragged = null;
	}

	beforeDestroy() {
		this.showHandle(null);
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

.position {
	margin: 0 0 8px;
	padding: 4px 8px;
	background-color: #22262a;
	border-radius: 3px;
}
@include line;
@include label;
@include check;
.box {
	width: 12px;
	height: 12px;
	margin-right: 6px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 2px;
}
.check.on .box {
	background-color: #65b5ed;
}
</style>
