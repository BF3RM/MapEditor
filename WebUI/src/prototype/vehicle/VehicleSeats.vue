<template>
	<div v-if="!seat">
		<div v-for="(item, i) in vehicle.seats" :key="item.id" class="item" @click="openSeat(item.id)">
			<span class="number">{{ i + 1 }}</span>
			<span class="cut">{{ item.name }}</span>
			<span v-if="item.unchecked" class="attention" :title="fitQuestion">!</span>
			<span class="muted cut summary">{{ seatSummary(item) }}</span>
		</div>
		<div v-if="!vehicle.seats.length" class="note">{{ attention('seats') }}</div>
		<div class="muted small">F1 is seat 1, F2 is seat 2.</div>
		<TakeFrom kind="seat" label="Add a seat ..." />
	</div>
	<div v-else>
		<div class="line">
			<div class="link" @click="openPart('seats')">All seats</div>
			<div class="grow"></div>
			<div class="button" :class="{ off: index === 0 }" title="Seat number down" @click="shift(-1)">Up</div>
			<div class="button gap" :class="{ off: index === last }" title="Seat number up" @click="shift(1)">Down</div>
		</div>
		<div v-if="seat.unchecked" class="note">
			{{ fitQuestion }}
			<div class="line">
				<div class="button" @click="confirmSeat(seat)">Fits</div>
			</div>
		</div>

		<div v-if="seat.needs" class="muted small">
			This seat exists only for players with the upgrade {{ seat.needs }}.
		</div>
		<div class="section">Who sits here?</div>
		<div class="line">
			<div class="label">Name</div>
			<input
				:key="seat.id"
				class="text-input grow"
				:value="seat.name"
				@change="renameSeat(seat, $event.target.value)"
			/>
		</div>
		<div class="poses">
			<div
				v-for="pose in shownPoses"
				:key="pose.value"
				class="pose"
				:class="{ on: pose.value === seat.pose }"
				:title="pose.label"
				@click="setPose(seat, pose.value)"
			>
				<div class="picture"><img v-if="pictures[pose.figure]" :src="pictures[pose.figure]" /></div>
				<div class="cut">{{ pose.label }}</div>
			</div>
		</div>
		<div class="link" @click="allPoses = !allPoses">{{ allPoses ? 'Fewer poses' : 'More poses' }}</div>
		<ValueRow v-for="row in rowsOf('protected', 'ownWeapon')" :key="row.id" :row="row" />

		<div class="section">What does this seat see?</div>
		<div class="line">
			<div class="button" :class="{ on: prototype.view === 'seat' }" @click="look">
				{{ prototype.view === 'seat' ? 'Back outside' : 'Look from this seat' }}
			</div>
		</div>
		<ValueRow
			v-for="row in rowsOf('left', 'right', 'up', 'down', 'view', 'sight', 'behind', 'distance')"
			:key="row.id"
			:row="row"
		/>

		<div class="section">What does it shoot?</div>
		<div v-for="mounted in seat.guns" :key="seat.id + mounted.id" class="gun">
			<div class="line">
				<strong class="grow cut">{{ gunOf(mounted).name }}</strong>
				<span v-if="mounted.needs" class="muted needs" :title="'Only with the upgrade ' + mounted.needs"
					>with upgrade</span
				>
				<div class="link" @click="removeGun(seat, mounted)">Remove</div>
			</div>
			<template v-if="mounted.gun !== 'horn'">
				<div v-if="gunNote(seat, mounted)" class="muted small">{{ gunNote(seat, mounted) }}</div>
				<ValueRow v-for="row in gunRows(seat, mounted)" :key="row.id" :row="row" />
			</template>
			<TakeFrom kind="gun" label="Another gun ..." :gun="mounted" />
		</div>
		<div v-if="!seat.guns.length" class="muted small">
			{{ ownWeapon ? 'The weapon of the soldier.' : 'Nothing.' }}
		</div>
		<TakeFrom kind="gun" :label="seat.guns.length ? 'Add a second gun ...' : 'Add a gun ...'" />

		<div class="section link" @click="showMore = !showMore">
			{{ showMore ? 'Fewer settings' : 'More settings' }}
		</div>
		<template v-if="showMore">
			<ValueRow v-for="row in rowsOf('reach')" :key="row.id" :row="row" />
			<div v-for="line in placeRows" :key="line.label" class="line">
				<div class="label" title="Metres from the middle of the vehicle on the ground">{{ line.label }}</div>
				<input
					v-for="axis in axes"
					:key="axis.key"
					class="text-input coordinate"
					:title="axis.label"
					:value="line.place[axis.key]"
					@change="move(line, axis.key, $event.target.value)"
				/>
			</div>
			<div class="muted small">Forward, up and to the left, in metres.</div>
		</template>
		<div class="line remove">
			<div class="button" :class="{ off: full }" :title="full" @click="full || addSeat(seat)">Duplicate seat</div>
			<div class="button gap" @click="removeSeat(seat)">Remove seat</div>
		</div>
		<div v-if="full" class="muted small">{{ full }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import TakeFrom from './TakeFrom.vue';
import ValueRow from './ValueRow.vue';
import { poses } from './data';
import type { Place } from './data';
import { posePictures } from './models';
import {
	addSeat,
	attention,
	confirmSeat,
	currentSeat,
	fitQuestion,
	gunNote,
	gunOf,
	gunRows,
	movePlace,
	moveSeat,
	noRoomForSeat,
	openPart,
	openSeat,
	prototype,
	removeGun,
	removeSeat,
	renameSeat,
	seatRows,
	seatSummary,
	setPose,
	shiftSeat,
	vehicle
} from './state';

interface PlaceRow {
	label: string;
	place: Place;
	seat?: boolean;
}

@Component({ components: { TakeFrom, ValueRow } })
export default class VehicleSeats extends Vue {
	prototype = prototype;
	pictures = posePictures();
	attention = attention;
	fitQuestion = fitQuestion;
	openSeat = openSeat;
	openPart = openPart;
	seatSummary = seatSummary;
	confirmSeat = confirmSeat;
	renameSeat = renameSeat;
	setPose = setPose;
	gunOf = gunOf;
	gunRows = gunRows;
	gunNote = gunNote;
	removeGun = removeGun;
	removeSeat = removeSeat;
	addSeat = addSeat;
	axes = [
		{ key: 'forward', label: 'Forward' },
		{ key: 'up', label: 'Up' },
		{ key: 'side', label: 'Left' }
	];

	allPoses = false;
	showMore = false;

	get vehicle() {
		return vehicle();
	}

	get seat() {
		return currentSeat();
	}

	get full() {
		return noRoomForSeat(this.seat!);
	}

	get index() {
		return vehicle().seats.indexOf(this.seat!);
	}

	get last() {
		return vehicle().seats.length - 1;
	}

	// One of each kind and the chosen one.
	get shownPoses() {
		if (this.allPoses) return poses;
		return poses.filter(
			(pose) =>
				pose.value === this.seat!.pose ||
				(pose.figure !== poses.find((item) => item.value === this.seat!.pose)!.figure &&
					poses.find((item) => item.figure === pose.figure) === pose)
		);
	}

	get rows() {
		return seatRows(this.seat!);
	}

	get ownWeapon() {
		return this.rows.find((row) => row.field.key === 'ownWeapon')!.target.value;
	}

	get placeRows(): PlaceRow[] {
		const seat = this.seat!;
		return [
			{ label: 'Soldier', place: seat.place, seat: true },
			{ label: 'View', place: seat.eye },
			...seat.guns.map((mounted) => ({ label: gunOf(mounted).name, place: mounted.place }))
		];
	}

	@Watch('seat.id')
	onSeat() {
		this.allPoses = false;
		this.showMore = false;
	}

	rowsOf(...keys: string[]) {
		return this.rows.filter((row) => keys.includes(row.field.key));
	}

	shift(by: number) {
		if (this.index + by >= 0 && this.index + by <= this.last) shiftSeat(this.seat!, by);
	}

	look() {
		prototype.view = prototype.view === 'seat' ? 'outside' : 'seat';
	}

	move(line: PlaceRow, axis: keyof Place, text: string) {
		const value = parseFloat(text);
		if (isNaN(value)) return;
		if (line.seat) moveSeat(this.seat!, { [axis]: value });
		else movePlace(line.label, line.place, { [axis]: value });
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.number {
	flex: 0 0 20px;
	color: #65b5ed;
}
.summary {
	flex: 1 1 auto;
	margin-left: 10px;
	text-align: right;
}
.gap {
	margin-left: 6px;
}
.poses {
	display: flex;
	flex-wrap: wrap;
	margin: 6px 0 2px;
}
.pose {
	width: 78px;
	margin: 0 6px 6px 0;
	padding: 3px;
	background-color: #22262a;
	border: 1px solid #15181b;
	border-radius: 3px;
	font-size: 11px;
	text-align: center;
	cursor: pointer;
}
.pose:hover,
.pose.on {
	border-color: #65b5ed;
}
.pose.on {
	background-color: #2f4b63;
}
.picture {
	display: flex;
	align-items: center;
	justify-content: center;
	height: 64px;
}
.picture img {
	width: 64px;
	height: 64px;
}
.gun {
	margin-bottom: 6px;
	padding: 2px 8px 4px;
	background-color: #22262a;
	border-radius: 3px;
}
.needs {
	margin-right: 10px;
	font-size: 11px;
}
.coordinate {
	flex: 1 1 0;
	min-width: 0;
	margin-right: 4px;
}
.remove {
	margin-top: 10px;
}
</style>
