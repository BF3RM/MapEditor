<template>
	<div class="row" :class="{ own: changed, focused }" :title="tooltip || hint">
		<div class="line">
			<div class="label">
				<span :class="{ explained: hint }">{{ label }}</span>
			</div>
			<div class="value">
				<span v-if="isReadOnly" class="read-only">{{ shownValue }}</span>
				<SelectMenu
					v-else-if="options"
					class="grow"
					:value="Number(value)"
					:options="options"
					@input="commit"
				/>
				<div v-else-if="kind === 'bool'" class="check" :class="{ on: value }" @click="commit(!value)">
					<div class="box"></div>
					{{ value ? 'Yes' : 'No' }}
				</div>
				<NumberInput
					v-else
					:value="slid === null ? Number(value) : slid"
					:step="step"
					:min="min"
					:max="max"
					:unit="unit"
					:integer="kind === 'int'"
					:special="special"
					:changed="changed"
					@commit="commit"
				/>
				<span v-if="unit && isReadOnly" class="unit">{{ unit }}</span>
			</div>
		</div>
		<div v-if="slider && !isReadOnly && isFinite(sliderMax)" class="slider-line">
			<Slider
				:value="slid === null ? Number(value) : slid"
				:min="min"
				:max="sliderMax"
				:step="step"
				@input="slid = $event"
				@done="release"
			/>
		</div>
		<slot name="source"></slot>
		<div v-if="changed" class="origin stacked">
			<span>Was {{ format(was) }}</span>
			<span class="restore" @click="$emit('restore')">Restore</span>
		</div>
		<slot></slot>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import Slider from '@/script/components/widgets/Slider.vue';
import { formatSetting } from '@/script/modules/Settings';
import type { SettingOption } from '@/script/modules/Settings';

// One line with a value to change. The source slot is above the line with the value it was, the other slot below.
// v-bind can give it a whole Setting.
@Component({ components: { NumberInput, SelectMenu, Slider }, inheritAttrs: false })
export default class SettingRow extends Vue {
	@Prop({ required: true }) label!: string;
	@Prop() kind!: 'int' | 'bool' | undefined;
	@Prop() options!: SettingOption[] | undefined;
	@Prop() unit!: string | undefined;
	@Prop() step!: number | undefined;
	@Prop() min!: number | undefined;
	@Prop() max!: number | undefined;
	@Prop() special!: SettingOption | undefined;
	@Prop() hint!: string | undefined;
	@Prop({ type: Boolean }) slider!: boolean;
	@Prop({ required: true }) value!: unknown;
	// The value that Restore gives back.
	@Prop() was!: unknown;
	@Prop({ default: false }) changed!: boolean;
	// Marks the row that a search or a warning leads to.
	@Prop({ default: false }) focused!: boolean;
	// Shown in place of the input when something else decides the value.
	@Prop() readOnly!: unknown;
	// The text of the whole row. The hint when it is not set.
	@Prop() tooltip!: string | undefined;

	// The value while the slider is dragged.
	slid: number | null = null;

	get isReadOnly() {
		return this.readOnly !== undefined;
	}

	get shownValue() {
		return this.format(this.readOnly);
	}

	format(value: unknown) {
		return formatSetting(this, value);
	}

	// A typed value can be higher than what the slider reaches.
	get sliderMax() {
		const usual = 3 * Math.abs(Number(this.was));
		return Math.max(Math.min(this.max ?? Infinity, usual || Infinity), Number(this.value));
	}

	release() {
		const value = this.slid;
		this.slid = null;
		if (value !== null) this.commit(value);
	}

	commit(value: unknown) {
		if (value !== this.value) this.$emit('commit', value);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

.row {
	padding: 1px 0;
}
.row.focused {
	background-color: #2f4b63;
}
.line {
	display: flex;
	align-items: center;
	min-height: 26px;
}
.label {
	flex: 0 0 auto;
	// Gameface keeps a flex-basis in percent when the panel gets narrower.
	width: 44%;
	min-width: 0;
	padding-right: 6px;
	color: #abb3bd;
	line-height: 16px;
}
.value {
	flex: 1 1 0;
	display: flex;
	align-items: center;
	min-width: 0;
	color: #e4e9ef;
}
.grow {
	flex: 1 1 auto;
	min-width: 0;
}
.own .value {
	color: #65b5ed;
}
.value .read-only {
	color: #f2b354;
}
.unit {
	margin-left: 6px;
	color: #8d96a0;
	white-space: nowrap;
}
.slider-line {
	display: flex;
	margin: -2px 8px 4px 44%;
}
@include origin;
@include check;
.box {
	width: 10px;
	height: 10px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
</style>
