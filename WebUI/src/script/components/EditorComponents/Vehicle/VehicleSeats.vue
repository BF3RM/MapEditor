<template>
	<div v-if="!seat">
		<div
			v-for="item in model.seats"
			:key="item.index"
			class="item"
			@click="openVehiclePage(document, 'seats', item.index)"
		>
			<span class="number">F{{ item.index + 1 }}</span>
			<span class="cut">{{ item.name }}</span>
			<span v-if="item.needsUpgrade" class="muted upgrade" :title="upgradeHint">with upgrade</span>
			<span class="muted cut summary">{{ seatSummary(model, item) }}</span>
		</div>
		<div v-if="!model.seats.length" class="muted small">Nobody can sit in it.</div>
	</div>
	<div v-else>
		<div class="line">
			<div class="link" @click="openVehiclePage(document, 'seats')">All seats</div>
			<div class="grow"></div>
			<div v-if="canLook" class="button" @click="document.look = document.look ? '' : 'seat'">
				{{ document.look ? 'Back outside' : 'Look from this seat' }}
			</div>
		</div>
		<div v-if="seat.needsUpgrade" class="muted small">{{ upgradeHint }}</div>
		<VehicleSettingRow :key="'entry ' + seat.index" :document="document" :setting="entrySetting(seat)" />
		<template v-if="settings.length">
			<div class="section">What does this seat see?</div>
			<VehicleSettingRow
				v-for="setting in settings"
				:key="seat.index + setting.label"
				:document="document"
				:setting="setting"
			/>
		</template>
		<div class="section">What does it shoot?</div>
		<VehicleGuns v-if="seat.guns.length" :key="'guns ' + seat.index" :document="document" />
		<div v-else class="muted small">
			{{ seat.isOpen ? 'The weapon of the soldier.' : 'Nothing.' }}
		</div>
		<VehicleMore :key="'more ' + seat.index" :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { openVehiclePage } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { entrySetting, eyeOf, seatSettings } from '@/script/modules/VehicleFields';
import VehicleGuns from './VehicleGuns.vue';
import VehicleMore from './VehicleMore.vue';
import { seatSummary } from './VehiclePages';
import VehicleSettingRow from './VehicleSettingRow.vue';

// The seats, or one of them: what it sees and what it shoots.
@Component({ components: { VehicleGuns, VehicleMore, VehicleSettingRow } })
export default class VehicleSeats extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	entrySetting = entrySetting;
	openVehiclePage = openVehiclePage;
	seatSummary = seatSummary;
	upgradeHint = 'This seat exists only for players who chose the upgrade for it.';

	get model() {
		return this.document.model!;
	}

	get seat() {
		return this.model.seats[this.document.seat] || null;
	}

	get canLook() {
		return !!eyeOf(this.model, this.seat!);
	}

	get settings() {
		return seatSettings(this.model, this.seat!);
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.number {
	flex: 0 0 26px;
	color: #65b5ed;
}
.upgrade {
	margin-left: 8px;
	font-size: 11px;
}
.summary {
	flex: 1 1 auto;
	margin-left: 10px;
	text-align: right;
}
</style>
