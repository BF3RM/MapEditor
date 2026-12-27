<template>
	<div>
		<div class="line" :class="{ range }">
			<div class="label">{{ found.info.label }}</div>
			<template v-if="range">
				<NumberInput v-bind="numberProps" :value="range[0]" unit="" @commit="setRange($event, range[1])" />
				<span class="muted to">to</span>
				<NumberInput v-bind="numberProps" :value="range[1]" @commit="setRange(range[0], $event)" />
			</template>
			<ColorPicker
				v-else-if="isColour"
				:value="colourList(value)"
				@change="set(field, { ...value, ...colourOf($event) })"
			/>
			<template v-else-if="isVector">
				<NumberInput
					v-for="axis in axes"
					:key="axis"
					class="axis-value"
					:value="value[axis]"
					:step="found.info.step"
					@commit="set(field, { ...value, [axis]: $event })"
				/>
			</template>
			<NumberInput v-else-if="field" v-bind="numberProps" :value="value" @commit="set(field, $event)" />
			<span v-else-if="note" class="muted">{{ note }}</span>
		</div>

		<template v-if="curve">
			<div class="muted clock">{{ clock }}</div>
			<EffectCurve
				:value="pre.values.Coefficients"
				:low="pre.values.MinClamp"
				:high="pre.values.MaxClamp"
				@commit="setPre('Coefficients', $event)"
			/>
			<div v-if="pre.values.ScaleValue !== 1 || !field" class="line">
				<div class="label inner">Strength</div>
				<NumberInput :value="pre.values.ScaleValue" :step="0.05" @commit="setPre('ScaleValue', $event)" />
			</div>
		</template>

		<template v-if="gradient">
			<div class="muted clock">{{ clock }}</div>
			<div class="line">
				<div class="label inner">Top color</div>
				<ColorPicker :value="colourList(pre.values.Color0)" @change="setPre('Color0', colourOf($event))" />
			</div>
			<div class="line">
				<div class="label inner">Bottom color</div>
				<ColorPicker :value="colourList(pre.values.Color1)" @change="setPre('Color1', colourOf($event))" />
			</div>
			<EffectCurve
				:value="pre.values.Coefficients"
				:low="0"
				:high="1"
				:background="gradient"
				@commit="setPre('Coefficients', $event)"
			/>
		</template>

		<div v-for="row in shape" :key="row.field" class="line">
			<div class="label inner">{{ row.label }}</div>
			<NumberInput
				v-if="typeof row.value === 'number'"
				:value="row.value"
				:step="0.05"
				@commit="setPre(row.field, $event)"
			/>
			<template v-else>
				<NumberInput
					v-for="axis in axes"
					:key="axis"
					class="axis-value"
					:value="row.value[axis]"
					:step="0.05"
					@commit="setPre(row.field, { ...row.value, [axis]: $event })"
				/>
			</template>
		</div>
		<div v-for="axis in spread" :key="axis.label" class="line range">
			<div class="label inner">{{ axis.label }}</div>
			<NumberInput :value="axis.low" :step="0.05" @commit="setPre(axis.fields[0], $event)" />
			<span class="muted to">to</span>
			<NumberInput :value="axis.high" :step="0.05" @commit="setPre(axis.fields[1], $event)" />
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import { editEffect } from '@/script/modules/EffectDocumentState';
import type { EffectDocumentState } from '@/script/modules/EffectDocumentState';
import {
	clockOf,
	colourAt,
	constant,
	cssColour,
	isFixed,
	rangeEdits,
	rangeOf,
	shapeLabels
} from '@/script/modules/EffectFields';
import type { Colour, FoundField } from '@/script/modules/EffectFields';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import EffectCurve from './EffectCurve.vue';

const gradientSteps = 12;

const shapeTypes = ['BoxEvaluatorData', 'SphereEvaluatorData'];
const known = ['RandomEvaluatorData', 'PolynomialData', 'PolynomialColorInterpData', 'RandomXYZEvaluatorData'].concat(
	shapeTypes
);

// One value of an emitter: a number, a range, a curve, a gradient or the area where particles start.
@Component({ components: { ColorPicker, EffectCurve, NumberInput } })
export default class EffectValue extends Vue {
	@Prop({ required: true }) document!: EffectDocumentState;
	@Prop({ required: true }) found!: FoundField;

	axes = ['x', 'y', 'z'];

	get pre() {
		return this.found.processor.pre || null;
	}

	// The field that counts, or ''.
	get field() {
		const { field } = this.found.info;
		return field === constant && this.pre ? '' : field;
	}

	get value() {
		return this.found.processor.values[this.field];
	}

	get isVector() {
		return !!this.value && typeof this.value === 'object';
	}

	get isColour() {
		return this.isVector && this.found.processor.type === 'UpdateColorData';
	}

	get numberProps() {
		const { step, min, integer, unit } = this.found.info;
		return { step, min, integer, unit };
	}

	get range() {
		const { pre, value } = this;
		if (pre?.type !== 'RandomEvaluatorData' || typeof value !== 'number') return null;
		return rangeOf(value, pre);
	}

	get curve() {
		return this.pre?.type === 'PolynomialData' && !isFixed(this.found.processor);
	}

	get clock() {
		return clockOf(this.found.processor);
	}

	get gradient() {
		const { pre } = this;
		if (pre?.type !== 'PolynomialColorInterpData') return '';
		const stops = Array.from({ length: gradientSteps + 1 }, (_, index) =>
			cssColour(colourAt(pre, index / gradientSteps))
		);
		return `linear-gradient(to right, ${stops.join(', ')})`;
	}

	get shape() {
		const { pre } = this;
		if (!pre || !shapeTypes.includes(pre.type)) return [];
		return Object.keys(shapeLabels)
			.filter((field) => pre.values[field] !== undefined)
			.map((field) => ({ field, label: shapeLabels[field], value: pre.values[field] }));
	}

	get spread() {
		const { pre } = this;
		if (pre?.type !== 'RandomXYZEvaluatorData') return [];
		const labels: Record<string, string> = { X: 'Sideways', Y: 'Up', Z: 'Forward' };
		return Object.keys(labels).map((axis) => ({
			label: labels[axis],
			low: pre.values['Min' + axis],
			high: pre.values['Max' + axis],
			fields: ['Min' + axis, 'Max' + axis]
		}));
	}

	get note() {
		const { pre } = this;
		if (pre && !known.includes(pre.type)) return 'Set in the blueprint graph';
		return '';
	}

	get name() {
		return this.found.info.label.toLowerCase();
	}

	colourList({ x, y, z }: Colour) {
		return [x, y, z];
	}

	colourOf([x, y, z]: number[]): Colour {
		return { x, y, z };
	}

	set(field: string, value: unknown) {
		editEffect(this.document, this.name, [{ record: this.found.processor, field, value }]);
	}

	setPre(field: string, value: unknown) {
		editEffect(this.document, this.name, [{ record: this.pre!, field, value }]);
	}

	setRange(low: number, high: number) {
		editEffect(this.document, this.name, rangeEdits(this.found, [Math.min(low, high), Math.max(low, high)]));
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
.label {
	flex: 0 0 auto;
	// Gameface keeps a flex-basis in percent when the panel gets narrower.
	width: 40%;
	color: #abb3bd;
}
.label.inner {
	padding-left: 12px;
	box-sizing: border-box;
}
.to {
	margin: 0 5px;
}
.range ::v-deep .input,
.axis-value ::v-deep .input {
	width: 58px;
	box-sizing: border-box;
}
.axis-value {
	margin-right: 3px;
}
.clock {
	margin: 0 8px;
	font-size: 12px;
}
</style>
