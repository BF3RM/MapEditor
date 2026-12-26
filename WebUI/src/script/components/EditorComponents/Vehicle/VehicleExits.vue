<template>
	<div>
		<div class="section" title="Players get out at the nearest free place.">Where do players get out?</div>
		<div v-for="exit in exits" :key="exit.id">
			<div class="item" :class="{ on: exit.id === document.exit }" @click="toggle(exit.id)">
				<span class="cut">{{ exit.name }}</span>
			</div>
			<div v-if="exit.id === document.exit" class="place">
				<VehicleSettingList :document="document" :settings="exit.settings" />
				<div class="line">
					<div class="link" @click="removeExit(row, exit.record)">Remove</div>
				</div>
			</div>
		</div>
		<div v-if="!exits.length" class="muted small">At their seat.</div>
		<div class="line">
			<div class="button" @click="addExit(document)">Add a place</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { guidOf } from '@/script/modules/GameplayRecords';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { exitsOf } from '@/script/modules/VehicleMoves';
import { addExit, removeExit } from '@/script/modules/VehicleSeatEdits';
import { exitSettings } from '@/script/modules/VehicleSeatSettings';
import VehicleSettingList from './VehicleSettingList.vue';

// The places beside the vehicle where people get out. All seats share them.
@Component({ components: { VehicleSettingList } })
export default class VehicleExits extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	addExit = addExit;
	removeExit = removeExit;

	get row() {
		return this.document.asset.row;
	}

	get exits() {
		return exitsOf(this.document.model!).map(({ name, record }) => ({
			id: guidOf(record.owner),
			name,
			record,
			settings: exitSettings(record)
		}));
	}

	toggle(id: string) {
		this.document.exit = this.document.exit === id ? '' : id;
	}
}
</script>
<style lang="scss" scoped>
@import './details';
</style>
