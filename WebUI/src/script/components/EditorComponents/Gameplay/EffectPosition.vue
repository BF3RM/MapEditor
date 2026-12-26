<template>
	<div class="position">
		<div v-if="hasAimedPosition" class="line">
			<div class="label">In the preview</div>
			<SelectMenu v-model="handleField" class="grow" :options="handleFields" />
		</div>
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
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import { currentValue } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import type { EffectHolder } from './Effects';

interface Vector {
	x: number;
	y: number;
	z: number;
}

type Position = Pick<Placement, 'forward' | 'up' | 'right'>;
type Rotation = Omit<Placement, keyof Position>;

const angles: { angle: keyof Rotation; label: string }[] = [
	{ angle: 'turn', label: 'Turn' },
	{ angle: 'tilt', label: 'Tilt' },
	{ angle: 'roll', label: 'Roll' }
];

const sides: { side: keyof Position; label: string }[] = [
	{ side: 'forward', label: 'Forward' },
	{ side: 'up', label: 'Up' },
	{ side: 'right', label: 'Right' }
];

const aimed = 'UseZoomOffset';

// Where an effect of a shot or of overheating plays on the weapon. The author can drag it in the preview.
@Component({ components: { NumberInput, SelectMenu } })
export default class EffectPosition extends Vue {
	@Prop({ required: true }) holder!: EffectHolder;
	@Prop({ required: true }) owner!: Owner;
	// The field that holds it, such as FireEffects1p[0].
	@Prop({ required: true }) entry!: string;
	@Prop({ default: false }) visible!: boolean;
	// The game reads only the position and the rotation of the effect of overheating.
	@Prop({ default: false }) overheats!: boolean;

	handleFields = [
		{ value: 'Offset', label: 'Position' },
		{ value: 'ZoomOffset', label: 'Position while aiming' }
	];
	handleField = 'Offset';
	dragged: Placement | null = null;

	read(field: string) {
		return currentValue(this.owner, this.entry + '.' + field);
	}

	set(field: string, value: unknown) {
		return this.holder.edit(this.owner, this.entry + '.' + field, value);
	}

	// Centimetres in the weapon's space, whose x axis points left.
	position(field: string): Position {
		const { x, y, z } = this.read(field) as Vector;
		return { forward: z * 100, up: y * 100, right: -x * 100 };
	}

	get hasAimedPosition() {
		return !this.overheats && !this.isOnVehicle && !!this.read(aimed);
	}

	// The position that the handle moves.
	get field() {
		return this.hasAimedPosition ? this.handleField : 'Offset';
	}

	placement(field: string): Placement {
		if (this.dragged && field === this.field) return this.dragged;
		const { x, y, z } = this.read('Rotation') as Vector;
		return { ...this.position(field), turn: y, tilt: x, roll: z };
	}

	move(field: string, { forward, up, right }: Position) {
		return this.set(field, { x: -right / 100, y: up / 100, z: forward / 100 });
	}

	rotate({ turn, tilt, roll }: Rotation) {
		return this.set('Rotation', { x: tilt, y: turn, z: roll });
	}

	positionFields(field: string, suffix: string, position: Position) {
		return sides.map(({ side, label }) => ({
			label: label + suffix,
			value: position[side],
			step: 1,
			unit: 'cm',
			set: (value: number) => this.move(field, { ...position, [side]: value })
		}));
	}

	get fields() {
		const placement = this.placement('Offset');
		const turns = angles.map(({ angle, label }) => ({
			label,
			value: placement[angle],
			step: 1,
			unit: 'deg',
			set: (value: number) => this.rotate({ ...placement, [angle]: value })
		}));
		const inAim = this.hasAimedPosition
			? this.positionFields('ZoomOffset', ', aimed', this.placement('ZoomOffset'))
			: [];
		return [...this.positionFields('Offset', '', placement), ...turns, ...inAim];
	}

	// Zooming changes nothing about the effects of a vehicle.
	get isOnVehicle() {
		return this.holder.row.kind === 'vehicle';
	}

	get flags() {
		if (this.overheats) return [];
		const flags = this.isOnVehicle
			? [{ field: 'UpdateTransform', label: 'Moves with the gun' }]
			: [
					{ field: 'UpdateTransform', label: 'Moves with the weapon' },
					{ field: 'DisableDuringZoom', label: 'Hidden while aiming' },
					{ field: aimed, label: 'Other position while aiming' }
			  ];
		return flags.map((flag) => ({ ...flag, value: !!this.read(flag.field) }));
	}

	get handle(): MoveHandle | null {
		if (!this.visible) return null;
		return {
			placement: this.placement(this.field),
			turns: this.field === 'ZoomOffset' ? [] : undefined,
			space: this.holder.muzzle,
			drag: this.drag,
			drop: this.drop,
			cancel: this.cancel
		};
	}

	@Watch('handle', { immediate: true })
	showHandle(handle: MoveHandle | null) {
		this.holder.showHandle(handle);
	}

	drag(placement: Placement) {
		this.dragged = placement;
	}

	async drop(placement: Placement, dragged: keyof Placement | 'middle') {
		const isAngle = angles.some(({ angle }) => angle === dragged);
		await (isAngle ? this.rotate(placement) : this.move(this.field, placement));
		this.cancel();
	}

	cancel() {
		this.dragged = null;
	}

	beforeDestroy() {
		this.showHandle(null);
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
