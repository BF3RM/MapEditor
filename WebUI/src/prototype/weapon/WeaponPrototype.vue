<template>
	<div class="document">
		<div v-if="!weapon" class="empty">
			<div>No weapon open.</div>
			<div class="button primary" @click="prototype.creating = true">New weapon</div>
		</div>
		<template v-else>
			<div class="toolbar">
				<strong class="name">{{ weapon.name }}</strong>
				<span class="muted">from {{ weapon.source.name }}</span>
				<div class="grow"></div>
				<div
					v-for="item in views"
					:key="item.value"
					class="button view"
					:class="{ on: prototype.view === item.value }"
					@click="prototype.view = item.value"
				>
					{{ item.label }}
				</div>
				<div class="button gap" @click="prototype.creating = true">New weapon</div>
				<div class="button primary gap" title="Alt+P" @click="play">Play</div>
			</div>
			<div v-if="prototype.arrival" class="arrival">
				<div class="grow">
					<strong>{{ prototype.arrival.file }}</strong> {{ arrivalText }}
				</div>
				<div v-if="arrivalPart" class="button" @click="showArrival">Choose a use</div>
				<div class="button" @click="undoReceive">Undo</div>
				<div class="button" @click="prototype.arrival = null">Close</div>
			</div>
			<div class="body">
				<div class="parts">
					<div
						v-for="part in parts"
						:key="part"
						class="part"
						:class="{ on: prototype.part === part, top: part === 'weapon' }"
						@click="openPart(part)"
					>
						<span class="dot" :class="{ on: part !== 'weapon' && partChanged(part) }"></span>
						<span class="part-name">{{ part === 'weapon' ? weapon.name : partNames[part] }}</span>
						<span v-if="needsAttention(part)" class="attention" title="Something here needs a look">!</span>
						<span class="part-value">{{ rowSummary(part) }}</span>
					</div>
				</div>
				<div class="middle">
					<div ref="stage" class="viewport">
						<WeaponStage />
						<div v-if="equipped.length" class="chips">
							<div v-for="item in equipped" :key="item.id" class="chip" @click="openAttachment(item.id)">
								{{ item.name }} previewed
								<span class="cross" @click.stop="toggleLoadout(item)">x</span>
							</div>
						</div>
						<div v-if="showsCount" class="loaded">
							<div class="button step" @click="prototype.loaded = Math.max(0, prototype.loaded - 1)">
								-
							</div>
							{{ prototype.loaded }} of {{ capacity }} loaded
							<div
								class="button step"
								@click="prototype.loaded = Math.min(capacity, prototype.loaded + 1)"
							>
								+
							</div>
						</div>
						<div v-else-if="othersShowRounds" class="loaded">Other players always see {{ capacity }}</div>
					</div>
					<div v-if="lower" class="lower">
						<FlightChart v-if="lower === 'flight'" />
						<WeaponTimeline v-else :key="lower" :kind="lower" />
					</div>
				</div>
			</div>
		</template>
		<CreateWeapon v-if="prototype.creating" />
		<PlayView v-if="prototype.play && weapon" />
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import CreateWeapon from './CreateWeapon.vue';
import FlightChart from './FlightChart.vue';
import PlayView from './PlayView.vue';
import WeaponStage from './WeaponStage.vue';
import WeaponTimeline from './WeaponTimeline.vue';
import type { Part } from './data';
import { partNames } from './parts';
import {
	equipped,
	get,
	modelFor,
	needsAttention,
	num,
	openAttachment,
	openPart,
	partChanged,
	prototype,
	rowSummary,
	startPlay,
	toggleLoadout,
	undoReceive,
	unusedClips,
	unusedModels
} from './state';

// A clickable prototype of the weapon editor with sample data. It runs in the browser build only.
@Component({ components: { CreateWeapon, FlightChart, PlayView, WeaponStage, WeaponTimeline } })
export default class WeaponPrototype extends Vue {
	prototype = prototype;
	partNames = partNames;
	parts = Object.keys(partNames) as Part[];
	partChanged = partChanged;
	rowSummary = rowSummary;
	toggleLoadout = toggleLoadout;
	undoReceive = undoReceive;
	needsAttention = needsAttention;
	openPart = openPart;
	openAttachment = openAttachment;

	get views() {
		const views = [
			{ value: 'orbit', label: 'Model' },
			{ value: 'first', label: 'First person' }
		];
		if (get('aim')) views.push({ value: 'aim', label: 'Aiming' });
		return views.concat({ value: 'third', label: 'Third person' });
	}

	get weapon() {
		return prototype.weapon;
	}

	get equipped() {
		return equipped();
	}

	get capacity() {
		return num('capacity');
	}

	get showsCount() {
		return !!modelFor('held')!.showsRounds && prototype.view !== 'third';
	}

	get othersShowRounds() {
		return !!modelFor('others')!.showsRounds && prototype.view === 'third';
	}

	get arrivalText() {
		const { again, placed } = prototype.arrival!;
		const unused = [...this.newUnused(unusedModels()), ...this.newUnused(unusedClips())];
		let text = again ? 'was updated.' : 'arrived from Blender.';
		if (placed.length) text += ' In use: ' + placed.join(', ') + '.';
		if (unused.length) text += ' Not used yet: ' + unused.join(', ') + '.';
		return text;
	}

	get arrivalPart(): Part | '' {
		if (this.newUnused(unusedModels()).length) return 'model';
		return this.newUnused(unusedClips()).length ? 'motions' : '';
	}

	newUnused(items: { id: string; name: string }[]) {
		return items.filter((item) => prototype.arrival!.added.includes(item.id)).map((item) => item.name);
	}

	showArrival() {
		openPart(this.arrivalPart as Part);
	}

	get lower() {
		const panels: Partial<Record<Part, string>> = {
			weapon: 'fire',
			firing: 'fire',
			ammo: 'flight',
			reload: 'reload',
			motions: 'motion'
		};
		return panels[prototype.part] || '';
	}

	mounted() {
		if (!prototype.weapon) prototype.creating = true;
		window.addEventListener('keydown', this.key, true);
	}

	beforeDestroy() {
		window.removeEventListener('keydown', this.key, true);
	}

	key(event: KeyboardEvent) {
		if (!event.altKey || event.code !== 'KeyP' || !prototype.weapon || prototype.play) return;
		event.preventDefault();
		event.stopImmediatePropagation();
		this.play();
	}

	play() {
		startPlay();
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.document {
	position: relative;
	display: flex;
	flex-direction: column;
	width: 100%;
	height: 100%;
	background-color: #292d32;
	color: #d4d8dd;
	font-size: 13px;
	user-select: none;
}
.empty {
	display: flex;
	flex-direction: column;
	align-items: center;
	justify-content: center;
	height: 100%;
}
.empty .button {
	margin-top: 10px;
}
.toolbar {
	flex: 0 0 36px;
	display: flex;
	align-items: center;
	padding: 0 8px;
	border-bottom: 1px solid #15181b;
}
.name {
	margin-right: 8px;
	font-size: 14px;
	color: #f2f6fb;
}
.view {
	margin-left: 2px;
}
.gap {
	margin-left: 12px;
}
.arrival {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	padding: 5px 8px;
	border-bottom: 1px solid #15181b;
	background-color: #22303c;
	line-height: 17px;
}
.arrival .button {
	margin-left: 6px;
}
.body {
	flex: 1 1 auto;
	display: flex;
	min-height: 0;
}
.parts {
	flex: 0 0 250px;
	padding: 4px 0;
	border-right: 1px solid #15181b;
	overflow-y: auto;
}
.part {
	display: flex;
	align-items: center;
	height: 28px;
	padding: 0 10px 0 6px;
	cursor: pointer;
}
.part:hover {
	background-color: #30353b;
}
.part.on {
	background-color: #2f4b63;
}
.part.top {
	margin-bottom: 4px;
	font-weight: 700;
	color: #f2f6fb;
}
.dot {
	flex: 0 0 6px;
	height: 6px;
	margin-right: 8px;
	border-radius: 3px;
}
.dot.on {
	background-color: #65b5ed;
}
.part-name {
	flex: 0 0 auto;
	white-space: nowrap;
}
.attention {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #f2b354;
	font-weight: 700;
}
.part-value {
	flex: 1 1 auto;
	min-width: 0;
	margin-left: 10px;
	color: #8d96a0;
	text-align: right;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.middle {
	flex: 1 1 auto;
	display: flex;
	flex-direction: column;
	min-width: 0;
}
.viewport {
	position: relative;
	flex: 1 1 auto;
	min-height: 0;
}
.lower {
	flex: 0 0 196px;
	border-top: 1px solid #15181b;
}
.chips {
	position: absolute;
	top: 8px;
	left: 8px;
	display: flex;
}
.chip {
	margin-right: 6px;
	padding: 4px 8px;
	background-color: #332f27;
	border-radius: 3px;
	color: #f2b354;
	cursor: pointer;
}
.cross {
	margin-left: 4px;
	color: #d4d8dd;
}
.loaded {
	position: absolute;
	bottom: 8px;
	left: 50%;
	display: flex;
	align-items: center;
	transform: translateX(-50%);
	padding: 4px 8px;
	background-color: rgba(30, 33, 37, 0.85);
	border-radius: 3px;
}
.step {
	height: 20px;
	margin: 0 8px;
	padding: 0 7px;
}
</style>
