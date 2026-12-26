<template>
	<div class="vehicle-document">
		<div class="toolbar">
			<div class="button" title="All vehicles" @click="openGameplay('vehicle')">All</div>
			<strong class="name" :title="row.name">{{ row.name }}</strong>
			<span v-if="row.source" class="link" @click="openSource">from {{ row.source.name }}</span>
			<template v-else>
				<SelectMenu
					class="reach"
					value="stock"
					:options="reaches"
					title="Which vehicles a change is for"
					@input="narrow"
				/>
				<div
					class="button"
					title="Make a new vehicle from this one and leave this one as it is"
					@click="duplicate"
				>
					Duplicate
				</div>
			</template>
			<div class="grow"></div>
			<WaitingText :text="waits" />
			<div class="button" title="The objects of this vehicle and their wires" @click="openGraph">Graph</div>
			<div class="button" title="Every value of this vehicle" @click="openRecords">All records</div>
			<VehiclePlay :document="document" :visible="visible" />
		</div>
		<VehicleArrival :document="document" :visible="visible" :focused="focused" />
		<div v-if="document.error" class="note">Could not read this vehicle: {{ document.error }}</div>
		<div class="body">
			<div class="left">
				<PartsList class="list" :parts="rows" :current="current" @open="open" />
				<div v-if="count" class="muted count" title="The game allows no more in one vehicle">{{ count }}</div>
			</div>
			<div class="middle">
				<GameplayPreview
					ref="preview"
					class="preview"
					:asset="asset"
					:visible="visible"
					:meshes="meshes"
					:people="people"
					:shows-people="document.page === 'seats'"
					:looks="looks"
					:markers="markers"
					:handle="handle"
					@mark="pick"
					@look="document.look = $event"
				/>
				<div v-if="lower && document.model" class="lower">
					<component :is="lower" :key="document.page + document.seat" :document="document" />
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { GameplayAsset } from '@/script/modules/Gameplay';
import { gameplay, openGameplay, recordKey, rowTarget, showError, showGameplay } from '@/script/modules/Gameplay';
import { guidOf, referenceEdits } from '@/script/modules/GameplayRecords';
import { refreshSeatPoses, seatPoseOf } from '@/script/modules/SeatPoses';
import { signals } from '@/script/modules/Signals';
import { openVehiclePage, refreshVehicle, vehicleDocument, vehicleWaits } from '@/script/modules/VehicleDocumentState';
import type { VehiclePageId } from '@/script/modules/VehicleDocumentState';
import { refreshHandling } from '@/script/modules/VehicleHandling';
import { isAdded } from '@/script/modules/VehicleModel';
import { narrowVehicle, placesOf, refreshPlaces, vehiclePlaces } from '@/script/modules/VehiclePlaces';
import type { VehiclePlace } from '@/script/modules/VehiclePlaces';
import { vehicleHandle, vehicleMarkers } from '@/script/modules/VehicleMoves';
import { pickPart } from '@/script/modules/VehicleOpenings';
import { looksOf, meshesOf } from '@/script/modules/VehicleShape';
import type { PreviewPerson } from '../EnginePreview';
import GameplayPreview from '../GameplayPreview.vue';
import PartsList from '../Gameplay/PartsList.vue';
import type { PartRow } from '../Gameplay/PartsList.vue';
import WaitingText from '../Gameplay/WaitingText.vue';
import VehicleArrival from './VehicleArrival.vue';
import { vehicleChanges } from './VehicleChanges';
import VehicleGunLower from './VehicleGunLower.vue';
import VehicleHitSteps from './VehicleHitSteps.vue';
import { pageLabels, pagesOf, pageSummary, seatSummary } from './VehiclePages';
import { isUnused, ownModel, refreshModel } from './VehicleModels';
import VehiclePlay from './VehiclePlay.vue';
import VehicleTestDrive from './VehicleTestDrive.vue';

// From this many parts on the author sees how many the game allows.
const nearLimit = 200;

@Component({ components: { GameplayPreview, PartsList, SelectMenu, VehicleArrival, VehiclePlay, WaitingText } })
export default class VehicleDocument extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;

	openGameplay = openGameplay;

	get document() {
		return vehicleDocument(this.asset);
	}

	get row() {
		return this.asset.row;
	}

	get waits() {
		return vehicleWaits.text;
	}

	get changes() {
		return this.document.model ? vehicleChanges(this.document) : [];
	}

	get rows(): PartRow[] {
		const { model } = this.document;
		const hasChange = (page: string, seat = -1) =>
			this.changes.some((change) => change.page === page && (seat < 0 || change.seat === seat));
		const seats = (model?.seats || []).map((seat) => ({
			id: 'seat ' + seat.index,
			label: seat.name,
			value: seat.needsUpgrade ? 'with upgrade' : seatSummary(model!, seat),
			changed: hasChange('seats', seat.index) || isAdded(seat.record),
			number: seat.index + 1
		}));
		const pages = pagesOf(this.document).flatMap((page): PartRow[] => {
			const row = {
				id: page,
				label: pageLabels[page],
				value: pageSummary(this.document, page),
				changed: hasChange(page) || (page === 'spawning' && this.isMoved),
				attention: this.attentionOf(page)
			};
			return page === 'seats' ? [row, ...seats] : [row];
		});
		return [{ id: 'vehicle', label: this.row.name, value: '', changed: false, isTop: true }, ...pages];
	}

	attentionOf(page: VehiclePageId) {
		if (page === 'spawning' && this.isNowhere) return 'Nobody gets this vehicle yet';
		if (page === 'model' && ownModel(this.row)?.model?.items.some(isUnused)) return 'Some objects are not used yet';
		return '';
	}

	get current() {
		const { page, seat } = this.document;
		return page === 'seats' && seat >= 0 ? 'seat ' + seat : page;
	}

	get places() {
		return placesOf(this.row);
	}

	// A place has it now and had another one, or had it and has another one, or the author made the place.
	get isMoved() {
		const isMoved = ({ vehicle, stock }: VehiclePlace) => recordKey(vehicle) !== recordKey(stock);
		const isOwn = ({ stock }: VehiclePlace) => recordKey(stock) === recordKey(this.row);
		return (vehiclePlaces.places || []).some((place) => {
			const isHere = this.places.includes(place);
			return place.isAdded ? isHere : isMoved(place) && (isOwn(place) || isHere);
		});
	}

	get isNowhere() {
		return !!vehiclePlaces.places?.length && !this.places.length;
	}

	// The place of the vehicle in the level that the document was opened from.
	get opened() {
		const { placement } = this.asset;
		const object = placement && window.editor.getGameObjectByGuidStr(placement);
		if (!object) return undefined;
		const { x, y, z } = object.transform.trans;
		return this.places.find((place) => place.at.some((at) => Math.hypot(at[0] - x, at[1] - y, at[2] - z) < 1));
	}

	get reaches() {
		const { opened, places } = this;
		return [
			{ value: 'stock', label: 'Changes the stock vehicle' },
			...(opened && places.length > 1 ? [{ value: places.indexOf(opened), label: 'Change only this one' }] : []),
			...(this.places.length ? [{ value: 'map', label: 'Change it only on this map' }] : []),
			...(this.places.length > 1
				? places
						.map((place, value) => ({ value, label: 'Change only the one at ' + place.label }))
						.filter(({ value }) => places[value] !== opened)
				: [])
		];
	}

	get count() {
		const { model } = this.document;
		return model && model.count >= nearLimit ? `${model.count} of ${model.limit} parts` : '';
	}

	get meshes() {
		return this.document.model ? meshesOf(this.document.model) : [];
	}

	// Nobody is in the way when the author looks from a seat.
	get people(): PreviewPerson[] {
		if (this.document.look === 'seat') return [];
		return (this.document.model?.seats || []).flatMap(({ index, record: { owner } }) => {
			const pose = seatPoseOf({ partition: owner.partition, instance: guidOf(owner) });
			return pose?.clip ? [{ id: index, stand: pose.stand, clip: pose.clip }] : [];
		});
	}

	// The open seat, else the first one, which drives.
	get looks() {
		const { model, seat } = this.document;
		const shown = model?.seats[Math.max(seat, 0)];
		return shown ? looksOf(model!, shown) : [];
	}

	get markers() {
		return vehicleMarkers(this.document);
	}

	get handle() {
		return this.document.handle || vehicleHandle(this.document);
	}

	get lower() {
		const { page, model, seat } = this.document;
		if (page === 'damage') return VehicleHitSteps;
		if (page === 'seats' && model?.seats[seat]?.guns.length) return VehicleGunLower;
		return page === 'handling' || (page === 'vehicle' && model?.kind !== 'fixed') ? VehicleTestDrive : null;
	}

	get references() {
		return referenceEdits();
	}

	get allChanges() {
		return gameplay.changes;
	}

	@Watch('document', { immediate: true })
	@Watch('references')
	refresh() {
		refreshVehicle(this.document);
	}

	@Watch('row.instance', { immediate: true })
	@Watch('allChanges')
	readNumbers() {
		refreshHandling(this.row);
		refreshModel(this.row);
		refreshPlaces();
		refreshSeatPoses(this.row);
	}

	@Watch('document.look')
	lookChanged(look: string) {
		(this.$refs.preview as GameplayPreview).showLook(look);
	}

	// A marker of a seat, of a place where people get out or of a part that opens.
	pick(id: string) {
		if (id.startsWith('exit ')) this.document.exit = id.slice(5);
		else if (id.startsWith('part ')) pickPart(this.document, id.slice(5));
		else this.open(id);
	}

	open(id: string) {
		const seat = /^seat (\d+)$/.exec(id);
		if (seat) openVehiclePage(this.document, 'seats', Number(seat[1]));
		else openVehiclePage(this.document, id as VehiclePageId);
		this.$emit('inspect');
	}

	openGraph() {
		signals.openVehicleGraph.emit(rowTarget(this.row));
	}

	openRecords() {
		this.document.records = true;
		this.document.search = '';
		this.$emit('inspect');
	}

	openSource() {
		const { path, partition, instance } = this.row.source!;
		showGameplay({ kind: 'vehicle', path, partition, instance });
	}

	duplicate() {
		signals.createItem.emit('vehicle', this.row);
	}

	// The changes so far go to an own vehicle that stands only there.
	narrow(reach: 'stock' | 'map' | number) {
		if (reach === 'stock') return;
		const { name, path } = this.row;
		const place = typeof reach === 'number' ? this.places[reach] : null;
		const where = place ? place.label.replace(name + ', ', '') : 'on this map';
		narrowVehicle(this.row, `${name} (${where})`, place ? [place] : undefined).catch((error) =>
			showError(error, path)
		);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.vehicle-document {
	position: relative;
	display: flex;
	flex-direction: column;
	flex: 1 1 auto;
	min-height: 0;
	color: #d4d8dd;
}
.toolbar {
	flex: 0 0 36px;
	display: flex;
	align-items: center;
	padding: 0 8px;
	border-bottom: 1px solid #15181b;
}
.toolbar > .button {
	margin-right: 4px;
}
.name {
	flex: 0 1 auto;
	min-width: 0;
	margin: 0 8px 0 6px;
	font-size: 14px;
	color: #f2f6fb;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.link {
	color: #8d96a0;
	cursor: pointer;
}
.link:hover {
	color: #65b5ed;
}
.reach {
	flex: 0 1 220px;
	min-width: 120px;
	margin-right: 6px;
	color: #f2b354;
}
.body {
	flex: 1 1 auto;
	display: flex;
	min-height: 0;
}
.left {
	flex: 0 0 250px;
	display: flex;
	flex-direction: column;
	min-height: 0;
	border-right: 1px solid #15181b;
}
.list {
	flex: 1 1 auto;
	min-height: 0;
	border-right: 0;
}
.count {
	flex: 0 0 auto;
	padding: 6px 10px;
	font-size: 12px;
}
.middle {
	flex: 1 1 auto;
	display: flex;
	flex-direction: column;
	min-width: 0;
}
.preview {
	flex: 1 1 auto;
	padding: 0 8px;
}
.lower {
	flex: 0 0 216px;
	border-top: 1px solid #15181b;
	overflow: hidden;
}
</style>
