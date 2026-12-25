<template>
	<div>
		<div class="section" title="The game takes the nearest place that is free.">Where do people get out?</div>
		<div v-for="exit in exits" :key="exit.id">
			<div class="item" :class="{ on: exit.id === document.exit }" @click="toggle(exit.id)">
				<span class="cut">{{ exit.name }}</span>
			</div>
			<div v-if="exit.id === document.exit" class="place">
				<VehicleSettingRow
					v-for="setting in exit.settings"
					:key="setting.label"
					:document="document"
					:setting="setting"
				/>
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
import { placeOfPart } from '@/script/modules/VehicleShape';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The places beside the vehicle where people get out. All seats share them.
@Component({ components: { VehicleSettingRow } })
export default class VehicleExits extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	addExit = addExit;
	removeExit = removeExit;

	get row() {
		return this.document.asset.row;
	}

	get exits() {
		const names: string[] = [];
		return exitsOf(this.document.model!).map((record) => {
			const { x, z } = placeOfPart(record);
			const side =
				Math.abs(x) > Math.abs(z) ? (x > 0 ? 'Left side' : 'Right side') : z > 0 ? 'In front' : 'Behind';
			names.push(side);
			const count = names.filter((name) => name === side).length;
			return {
				id: guidOf(record.owner),
				name: count > 1 ? `${side} ${count}` : side,
				record,
				settings: exitSettings(record)
			};
		});
	}

	toggle(id: string) {
		this.document.exit = this.document.exit === id ? '' : id;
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
