<template>
	<div>
		<div v-for="(group, i) in groups" :key="keyOf(group)">
			<div v-if="hasParts && group.part !== (groups[i - 1] || {}).part" class="section">{{ group.part }}</div>
			<div class="group" @click="toggle(group)">
				<span class="caret" :class="{ open: isOpen(group) }"></span>
				<span class="cut">{{ group.title }}</span>
				<span v-if="group.fields.some(isEdited)" class="dot"></span>
			</div>
			<template v-if="isOpen(group)">
				<VehicleRecordRow v-for="field in group.fields" :key="field.key" :document="document" :field="field" />
				<div v-if="!group.fields.length" class="muted small">No values.</div>
			</template>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { changeFor, recordKey } from '@/script/modules/Gameplay';
import { referenceTo, targetOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import type { RecordField, RecordGroup } from '@/script/modules/VehicleRecordFields';
import VehicleRecordRow from './VehicleRecordRow.vue';

// Single values of a vehicle, sorted by the part that has them. A part is closed until a click or a search.
@Component({ components: { VehicleRecordRow } })
export default class VehicleRecords extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ required: true }) groups!: RecordGroup[];
	@Prop({ default: false }) opened!: boolean;

	toggled: Record<string, boolean> = {};

	get hasParts() {
		return this.groups.some(({ part }) => part !== this.groups[0].part);
	}

	keyOf({ record }: RecordGroup) {
		return recordKey(referenceTo(record.owner));
	}

	isOpen(group: RecordGroup) {
		return this.toggled[this.keyOf(group)] ?? this.opened;
	}

	toggle(group: RecordGroup) {
		Vue.set(this.toggled, this.keyOf(group), !this.isOpen(group));
	}

	isEdited({ owner, field }: RecordField) {
		return !!changeFor(targetOf(owner, field));
	}

	@Watch('document.focus', { immediate: true })
	focusChanged(focus: string) {
		const group = focus && this.groups.find(({ fields }) => fields.some(({ key }) => key === focus));
		if (group) Vue.set(this.toggled, this.keyOf(group), true);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.group {
	display: flex;
	align-items: center;
	min-height: 26px;
	color: #f2f6fb;
	cursor: pointer;
}
.group:hover {
	background-color: #30353b;
}
.caret {
	flex: 0 0 auto;
	margin-right: 6px;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
	border-left: 5px solid #abb3bd;
}
.caret.open {
	transform: rotate(90deg);
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-left: 8px;
	border-radius: 3px;
	background-color: #65b5ed;
}
</style>
