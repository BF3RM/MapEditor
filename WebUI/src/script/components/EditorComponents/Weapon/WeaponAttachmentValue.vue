<template>
	<div>
		<div class="line">
			<div class="label">{{ label }}</div>
			<div v-if="flag" class="check" :class="{ on: value }" @click="$emit(value ? 'restore' : 'commit', !value)">
				<div class="box"></div>
				{{ value ? 'Yes' : 'No' }}
			</div>
			<NumberInput
				v-else
				:value="value"
				:step="step"
				:min="min"
				:max="max"
				:integer="integer"
				:special="special"
				:unit="unit"
				@drag="$emit('drag', $event)"
				@commit="$emit('commit', $event)"
				@cancel="$emit('cancel')"
			/>
			<span v-if="detail" class="detail">{{ detail }}</span>
		</div>
		<div v-if="note" class="origin">{{ note }}</div>
		<div v-if="$listeners.restore" class="origin">
			<span v-if="was !== undefined">This weapon: {{ was }}</span>
			<span class="restore" @click="$emit('restore')">Restore</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import NumberInput from '@/script/components/widgets/NumberInput.vue';

// One value of an attachment: a coordinate, or a change it makes to its weapon.
@Component({ components: { NumberInput } })
export default class WeaponAttachmentValue extends Vue {
	@Prop({ required: true }) label!: string;
	@Prop({ required: true }) value!: number | boolean;
	@Prop({ default: '' }) unit!: string;
	@Prop({ default: 1 }) step!: number;
	@Prop() min!: number;
	@Prop() max!: number;
	@Prop({ default: false }) integer!: boolean;
	@Prop({ default: false }) flag!: boolean;
	@Prop({ default: null }) special!: { value: number; label: string } | null;
	// Shown beside the value.
	@Prop({ default: '' }) detail!: string;
	// The weapon's own value.
	@Prop() was!: string | undefined;
	@Prop({ default: '' }) note!: string;
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include line;
@include label;
.detail {
	margin-left: 10px;
}
.origin {
	margin-left: 44%;
	padding-bottom: 3px;
	color: #8d96a0;
	font-size: 12px;
	line-height: 16px;
}
.origin span {
	margin-right: 10px;
}
.restore {
	color: #65b5ed;
	cursor: pointer;
}
.restore:hover {
	text-decoration: underline;
}
@include check;
.box {
	width: 11px;
	height: 11px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
</style>
