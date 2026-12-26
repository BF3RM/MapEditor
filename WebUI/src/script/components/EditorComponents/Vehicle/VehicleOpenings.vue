<template>
	<div>
		<div class="section" title="Doors, hatches, ramps">What opens with a key?</div>
		<div v-for="opening in openings" :key="opening.id">
			<div class="item" :class="{ on: opening.id === document.opening }" @click="pickPart(document, opening.id)">
				<span class="cut">{{ opening.name }}</span>
			</div>
			<div v-if="opening.id === document.opening" class="place">
				<VehicleSettingRow
					v-for="setting in openingSettings(row, document.model, opening)"
					:key="setting.label"
					:document="document"
					:setting="setting"
				/>
				<div class="muted small">{{ howItOpens(opening) }}</div>
				<div class="line">
					<div class="link" @click="fixPart(row, opening)">Keep it closed</div>
				</div>
			</div>
		</div>
		<div v-if="!openings.length && !isChoosing" class="muted small">Nothing.</div>
		<div class="line">
			<div class="button" :class="{ on: isChoosing }" @click="choose">Let a part open</div>
		</div>
		<template v-if="isChoosing">
			<div class="muted small">
				{{ parts.length ? 'Click a part here or in the picture.' : 'This vehicle has no more parts.' }}
			</div>
			<div v-for="part in parts" :key="part.id" class="item" @click="pickPart(document, part.id)">
				<span class="cut">{{ part.name }}</span>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import {
	choosing,
	fixedParts,
	fixPart,
	howItOpens,
	openingSettings,
	openingsOf,
	pickPart
} from '@/script/modules/VehicleOpenings';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The parts that a player opens with a key, such as doors and ramps.
@Component({ components: { VehicleSettingRow } })
export default class VehicleOpenings extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	fixPart = fixPart;
	howItOpens = howItOpens;
	openingSettings = openingSettings;
	pickPart = pickPart;

	get row() {
		return this.document.asset.row;
	}

	get openings() {
		return openingsOf(this.row, this.document.model!);
	}

	get isChoosing() {
		return this.document.opening === choosing;
	}

	get parts() {
		return fixedParts(this.row, this.document.model!);
	}

	choose() {
		this.document.opening = this.isChoosing ? '' : choosing;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.item.on {
	background-color: #2f4b63;
}
.place {
	padding: 0 8px;
}
</style>
