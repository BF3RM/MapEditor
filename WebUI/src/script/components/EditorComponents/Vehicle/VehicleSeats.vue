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
		<template v-else>
			<div class="line">
				<div class="button" :title="addHint" @click="duplicateSeat(document, usualSeat)">Add a seat</div>
			</div>
			<VehicleExits :document="document" />
		</template>
	</div>
	<div v-else>
		<div class="line">
			<div class="link" @click="openVehiclePage(document, 'seats')">All seats</div>
			<div class="grow"></div>
			<div v-if="eye" class="button" @click="document.look = document.look ? '' : 'seat'">
				{{ document.look ? 'Back outside' : 'Look from this seat' }}
			</div>
			<div class="button gap" :class="{ off: !canShift(-1) }" title="Key before" @click="shift(-1)">Up</div>
			<div class="button gap" :class="{ off: !canShift(1) }" title="Key after" @click="shift(1)">Down</div>
		</div>
		<div v-if="seat.needsUpgrade" class="muted small">{{ upgradeHint }}</div>
		<div v-if="isUnseen(document.model, seat)" class="muted small">{{ unseenHint }}</div>
		<div class="section">Who sits here?</div>
		<VehicleSeatWho :key="'who ' + seat.index" :document="document" :seat="seat" />
		<VehicleSettingRow :key="'entry ' + seat.index" :document="document" :setting="entrySetting(seat)" />
		<VehicleNeed v-if="seat.index" :document="document" :part="seat.record" />
		<VehicleSeatPose :row="document.asset.row" :seat="record" />
		<template v-if="settings.length">
			<div class="section">What does this seat see?</div>
			<VehicleSettingRow
				v-for="setting in settings"
				:key="seat.index + setting.label"
				:document="document"
				:setting="setting"
			/>
		</template>
		<VehicleSight v-if="eye && !seat.isOpen" :document="document" :camera="eye" />
		<div class="section">What does it shoot?</div>
		<div v-if="seat.isOpen" class="muted small">The soldier's own weapon.</div>
		<VehicleGuns v-else :key="'guns ' + seat.index" :document="document" />
		<VehicleMore :key="'more ' + seat.index" :document="document" />
		<div class="line end">
			<div class="button" @click="duplicateSeat(document, seat)">Duplicate seat</div>
			<div v-if="seat.index" class="button gap" @click="removeSeat(document, seat)">Remove seat</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { guidOf } from '@/script/modules/GameplayRecords';
import { openVehiclePage } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { entrySetting, eyeOf, seatSettings } from '@/script/modules/VehicleFields';
import { duplicateSeat, removeSeat, shiftSeat } from '@/script/modules/VehicleSeatEdits';
import { isUnseen, turretSettings, zoomSwitches } from '@/script/modules/VehicleSeatSettings';
import VehicleExits from './VehicleExits.vue';
import VehicleGuns from './VehicleGuns.vue';
import VehicleMore from './VehicleMore.vue';
import VehicleNeed from './VehicleNeed.vue';
import { seatSummary } from './VehiclePages';
import VehicleSeatPose from './VehicleSeatPose.vue';
import VehicleSeatWho from './VehicleSeatWho.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';
import VehicleSight from './VehicleSight.vue';

// The seats, or one of them: what it sees and what it shoots.
@Component({
	components: {
		VehicleExits,
		VehicleGuns,
		VehicleMore,
		VehicleNeed,
		VehicleSeatPose,
		VehicleSeatWho,
		VehicleSettingRow,
		VehicleSight
	}
})
export default class VehicleSeats extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;

	duplicateSeat = duplicateSeat;
	entrySetting = entrySetting;
	isUnseen = isUnseen;
	openVehiclePage = openVehiclePage;
	removeSeat = removeSeat;
	seatSummary = seatSummary;
	unseenHint =
		"This turret works, but players can't see it. To show it, send a model with a second turret from Blender.";
	upgradeHint = 'Only players with its upgrade have this seat. For everyone else, the next seat uses its key.';

	get model() {
		return this.document.model!;
	}

	get seat() {
		return this.model.seats[this.document.seat] || null;
	}

	// The seat that a new one is a copy of. One that needs an upgrade would leave the copy out for most players.
	get usualSeat() {
		const { seats } = this.model;
		const always = seats.filter(({ needsUpgrade }) => !needsUpgrade);
		return always.find(({ isOpen }) => isOpen) || always[always.length - 1] || seats[0];
	}

	get addHint() {
		return `Copies ${this.usualSeat.name}. Then move it to its place in the preview.`;
	}

	get record() {
		const { owner } = this.seat!.record;
		return { partition: owner.partition, instance: guidOf(owner) };
	}

	get eye() {
		return eyeOf(this.model, this.seat!)?.record || null;
	}

	get settings() {
		const { model, seat } = this;
		const { row } = this.document.asset;
		return [
			...seatSettings(model, seat!),
			...zoomSwitches(model, row, seat!),
			...turretSettings(model, row, seat!)
		];
	}

	// The first seat drives the vehicle, so it stays the first.
	canShift(by: 1 | -1) {
		const { index } = this.seat!;
		return index > 0 && index + by > 0 && index + by < this.model.seats.length;
	}

	shift(by: 1 | -1) {
		if (this.canShift(by)) shiftSeat(this.document, this.seat!, by);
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
.gap {
	margin-left: 6px;
}
.end {
	margin-top: 10px;
}
.summary {
	flex: 1 1 auto;
	margin-left: 10px;
	text-align: right;
}
</style>
