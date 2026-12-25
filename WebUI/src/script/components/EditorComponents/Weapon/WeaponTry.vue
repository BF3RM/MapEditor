<template>
	<div class="try">
		<div class="head">
			<div class="button" title="Go back to the motions" @click="stop">Stop trying</div>
			<div class="button" :class="{ off: !canFire }" @click="fire">Fire</div>
			<div class="button" :class="{ off: !canReload }" :title="reloadTitle" @click="reload">Reload</div>
			<div
				v-for="(label, view) in viewLabels"
				:key="view"
				class="button"
				:class="{ on: animation.view === view }"
				@click="animation.view = view"
			>
				{{ label }}
			</div>
			<div
				v-if="animation.view === 'firstPerson'"
				class="button"
				:class="{ on: animation.eye }"
				title="Look through the soldier's camera, as the player sees it"
				@click="animation.eye = !animation.eye"
			>
				Player's view
			</div>
			<div class="grow"></div>
			<span v-if="run" class="muted">{{ time.toFixed(2) }} / {{ run.seconds.toFixed(2) }} s</span>
		</div>
		<div class="head">
			<div v-if="canAim" class="button" :class="{ on: inputs.aiming }" @click="inputs.aiming = !inputs.aiming">
				Aim
			</div>
			<SelectMenu v-model="inputs.stance" class="select" :options="stances" />
			<SelectMenu v-model="inputs.move" class="select" :options="moves" />
			<template v-if="capacity > 0">
				<span class="muted" title="The rounds in the weapon">Loaded</span>
				<div class="button step" @click="load(loaded - 1)">-</div>
				<span>{{ loaded }}</span>
				<div class="button step" @click="load(loaded + 1)">+</div>
				<span class="muted">of {{ capacity }}</span>
			</template>
		</div>
		<div v-if="!run" class="muted">Fire or reload to see when the game does what.</div>
		<Track v-else class="track" :span="run.seconds * 1.1" :bars="bars" :markers="markers" :cursor="time" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { assetAnimation } from '@/script/modules/GameplayAnimationState';
import type { WeaponRun } from '@/script/modules/GameplayAnimationState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { reloadSettings } from '@/script/modules/GunFields';
import { fieldNumber, weaponValues, zoomLevelCount } from '@/script/modules/WeaponFields';
import { fireModes, reloadCycles } from '@/script/modules/WeaponTiming';
import { stanceLabels, viewLabels } from './WeaponMotions';
import { fireRun, gameMarkers, reloadRun } from './WeaponMotionTimes';
import Track from './WeaponTimelineTrack.vue';
import type { TimelineBar, TimelineMarker } from './WeaponTimelineTrack.vue';

// The author aims, moves, fires and reloads with the soldier in the preview, and the game chooses the motions.
@Component({ components: { SelectMenu, Track } })
export default class WeaponTry extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;

	viewLabels = viewLabels;
	stances = ['stand', 'crouch', 'prone'].map((value) => ({ value, label: stanceLabels[value] }));
	moves = [
		{ value: 'none', label: 'Standing still' },
		{ value: 'walk', label: 'Moving' },
		{ value: 'sprint', label: 'Sprinting' }
	];
	// The action that runs, and the rounds in the weapon when it started.
	started = { action: '', loaded: 0 };

	get animation() {
		return assetAnimation(this.document.asset);
	}

	get inputs() {
		return this.animation.inputs!;
	}

	get run() {
		return this.inputs.run;
	}

	get time() {
		return Math.min(this.animation.playedTime, this.run!.seconds);
	}

	// Below 0 the magazine never empties.
	get capacity() {
		return fieldNumber(this.document, 'capacity');
	}

	get loaded() {
		return this.inputs.rounds ?? this.capacity;
	}

	get canAim() {
		return zoomLevelCount(this.document) > 1;
	}

	get canFire() {
		return this.loaded !== 0 && fieldNumber(this.document, 'mode') !== fireModes.detonated;
	}

	get canReload() {
		return reloadCycles(reloadSettings(weaponValues(this.document), this.loaded)).length > 0;
	}

	get reloadTitle() {
		if (this.canReload) return '';
		return this.loaded < this.capacity ? 'The soldier has no more magazines' : 'The weapon is full';
	}

	get markers(): TimelineMarker[] {
		return gameMarkers(this.document, this.started.action, this.started.loaded, this.animation.view);
	}

	get bars(): TimelineBar[] {
		const label = this.run!.reload ? 'Reload' : 'Fire';
		return [{ from: 0, to: this.run!.seconds, label, type: 'action' }];
	}

	start(run: WeaponRun, action: string) {
		this.started = { action, loaded: this.loaded };
		this.animation.playedTime = 0;
		this.$set(this.inputs, 'run', run);
	}

	fire() {
		if (this.canFire) this.start(fireRun(this.document, this.loaded, this.animation.view), 'fire');
	}

	reload() {
		if (this.canReload) this.start(reloadRun(this.document, this.loaded), 'reload');
	}

	load(rounds: number) {
		this.$set(this.inputs, 'run', undefined);
		this.$set(this.inputs, 'rounds', Math.max(0, Math.min(rounds, this.capacity)));
	}

	@Watch('animation.playedTime')
	played(time: number) {
		if (!this.run || time < this.run.seconds) return;
		const rounds = this.run.events.map((event) => event.rounds).filter((value) => value !== undefined);
		if (rounds.length) this.$set(this.inputs, 'rounds', rounds[rounds.length - 1]);
	}

	stop() {
		this.animation.inputs = null;
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.try {
	height: 100%;
	display: flex;
	flex-direction: column;
	padding: 6px 12px;
	box-sizing: border-box;
}
.head {
	flex: 0 0 24px;
	display: flex;
	align-items: center;
	margin-bottom: 4px;
}
.head .button {
	margin-right: 6px;
}
.select {
	flex: 0 0 140px;
	margin-right: 6px;
}
.head .step {
	height: 20px;
	margin: 0 6px;
	padding: 0 7px;
}
.track {
	flex: 1 1 auto;
}
</style>
