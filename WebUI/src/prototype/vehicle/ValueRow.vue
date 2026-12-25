<template>
	<div :class="{ asked }">
		<FieldRow :field="row.field" :target="row.target" />
		<div v-if="row.field.slider" class="below">
			<Slider
				:value="Number(row.target.value)"
				:min="row.field.min"
				:max="row.field.max"
				:step="row.field.step"
				@input="row.target.set"
			/>
		</div>
		<div v-if="measured" class="below measured">{{ measured }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Slider from '@/script/components/widgets/Slider.vue';
import FieldRow from '../weapon/FieldRow.vue';
import { measuredText, notesFor } from './state';
import type { Row } from './state';

// One setting of the vehicle, a seat or a gun, with its slider and what the test drive measured.
@Component({ components: { FieldRow, Slider } })
export default class ValueRow extends Vue {
	@Prop({ required: true }) row!: Row;

	// A note of this page is about this setting.
	get asked() {
		return !this.row.seat && notesFor(this.row.part).some((note) => note.key === this.row.field.key);
	}

	get measured() {
		return measuredText(this.row);
	}
}
</script>
<style lang="scss" scoped>
.asked {
	background-color: #332f27;
}
.below {
	display: flex;
	margin: -2px 8px 4px 40%;
}
.measured {
	color: #8d96a0;
	font-size: 12px;
}
</style>
