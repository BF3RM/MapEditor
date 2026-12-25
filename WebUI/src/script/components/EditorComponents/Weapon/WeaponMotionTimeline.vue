<template>
	<Try v-if="animation.inputs" :document="document" />
	<div v-else class="timeline">
		<div v-if="!selected" class="head">
			<div class="button" :title="tryTitle" @click="tryWeapon">Try the weapon</div>
			<span class="muted">Or pick an action in Details to play its motion.</span>
		</div>
		<template v-else>
			<div class="head">
				<template v-if="!message">
					<div class="button" @click="togglePlay(animation)">{{ animation.playing ? 'Pause' : 'Play' }}</div>
					<div class="button" :class="{ on: animation.loop }" @click="animation.loop = !animation.loop">
						Loop
					</div>
				</template>
				<div
					v-for="(label, view) in viewLabels"
					:key="view"
					class="button"
					:class="{ on: animation.view === view }"
					@click="playMotion(document, selected.action, view)"
				>
					{{ label }}
				</div>
				<div
					v-if="animation.clip && animation.view === 'firstPerson'"
					class="button"
					:class="{ on: animation.eye }"
					title="Look through the soldier's camera, as the player sees it"
					@click="animation.eye = !animation.eye"
				>
					Player's view
				</div>
				<strong class="name" :title="title">{{ actionName(selected.action) }}</strong>
				<template v-if="byRound">
					<span class="muted" title="The rounds in the weapon when the reload starts">Loaded</span>
					<div class="button step" @click="selectRounds(document, Math.max(0, start - 1))">-</div>
					<span>{{ start }}</span>
					<div class="button step" @click="selectRounds(document, Math.min(capacity - 1, start + 1))">+</div>
				</template>
				<div class="grow"></div>
				<div class="button" :title="tryTitle" @click="tryWeapon">Try</div>
				<div
					v-if="motion"
					class="button"
					title="Show what plays this motion in the animation graph"
					@click="openGraph(document, motion, animation.view)"
				>
					Graph
				</div>
			</div>
			<div v-if="message" class="muted">{{ message }}</div>
			<template v-else>
				<Track
					ref="track"
					class="track"
					:span="span"
					:bars="bars"
					:markers="markers"
					:contacts="contacts"
					:cursor="time"
					@mousedown.native="scrub(animation, $event, $refs.track.$el, span)"
				/>
				<div class="foot">
					<div class="result" :class="{ apart: contact && contact.apart }">
						{{ contact ? contact.text : '' }}
					</div>
					<span class="time">{{ time.toFixed(2) }} / {{ seconds.toFixed(2) }} s</span>
				</div>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { assetAnimation, holdAtEnd, playClip, scrub, togglePlay } from '@/script/modules/GameplayAnimationState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { shortNumber } from '@/script/modules/GunFields';
import { fieldNumber } from '@/script/modules/WeaponFields';
import {
	gameMarkers,
	isContact,
	isReload,
	loadsByRound,
	markersOnMotion,
	motionBars,
	playedParts,
	timedAction
} from './WeaponMotionTimes';
import {
	actionName,
	motionName,
	openGraph,
	playMotion,
	selectedMotion,
	selectRounds,
	sequenceOf,
	shownReplacement,
	viewLabels
} from './WeaponMotions';
import Try from './WeaponTry.vue';
import Track from './WeaponTimelineTrack.vue';
import type { TimelineMarker } from './WeaponTimelineTrack.vue';

// Two times closer than this look the same.
const closeEnough = 0.02;
// A motion of one frame is a still pose.
const oneFrame = 0.034;

// Plays the selected motion in the preview, and shows it against the times of the weapon and the markers of its Blender
// Action.
@Component({ components: { Track, Try } })
export default class WeaponMotionTimeline extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	viewLabels = viewLabels;
	actionName = actionName;
	openGraph = openGraph;
	playMotion = playMotion;
	selectRounds = selectRounds;
	togglePlay = togglePlay;
	scrub = scrub;
	tryTitle = 'Aim, move, fire and reload. The game chooses the motions, as in Play.';

	get animation() {
		return assetAnimation(this.document.asset);
	}

	get selected() {
		return selectedMotion(this.document);
	}

	get motion() {
		return this.selected?.motion;
	}

	get received() {
		return this.motion && shownReplacement(this.document, this.motion.controller);
	}

	get title() {
		if (this.received) return motionName(this.received);
		return this.motion ? "In the game's files: " + this.motion.name : '';
	}

	get seconds() {
		return this.received?.seconds || this.motion!.seconds;
	}

	get message() {
		if (!this.motion) {
			return 'This action has no motion in ' + viewLabels[this.animation.view].toLowerCase() + '.';
		}
		if (!this.animation.clip) return 'This motion cannot play by itself. Play the weapon to see it.';
		return this.seconds < oneFrame ? 'This motion is a still pose.' : '';
	}

	get timedAction() {
		return timedAction(this.selected!.action);
	}

	get capacity() {
		return fieldNumber(this.document, 'capacity');
	}

	get byRound() {
		return !this.message && isReload(this.timedAction) && loadsByRound(this.document) && this.capacity > 1;
	}

	get start() {
		if (this.timedAction === 'reloadEmpty') return 0;
		return Math.min(this.selected!.rounds ?? this.received?.rounds ?? 1, this.capacity - 1);
	}

	get gameMarkers() {
		return gameMarkers(this.document, this.timedAction, this.start, this.animation.view);
	}

	get parts() {
		const ends = this.gameMarkers.map(({ time }) => time);
		const sequence = sequenceOf(this.document, this.motion!, this.animation.view);
		return playedParts(sequence, this.start, this.byRound ? Math.max(0, ...ends) : 0);
	}

	get bars() {
		return motionBars(this.parts, this.seconds);
	}

	get markers() {
		return markersOnMotion(this.gameMarkers, this.parts);
	}

	get contacts(): TimelineMarker[] {
		const { received } = this;
		if (!received || !Array.isArray(received.markers)) return [];
		return received.markers.map(({ name, time }) => ({ time, label: name })).sort((a, b) => a.time - b.time);
	}

	get span() {
		const ends = [...this.bars.map(({ to }) => to), ...this.markers.map(({ time }) => time)];
		return Math.max(this.seconds, ...ends) * 1.05;
	}

	// How far the closest Blender marker is from the first moment that counts in the game.
	get contact() {
		const [moment] = markersOnMotion(this.gameMarkers.slice(0, 1), this.parts);
		const contacts = this.contacts.filter(({ label }) => isContact(label, this.timedAction, this.animation.view));
		if (!moment || !contacts.length) return null;
		const distance = (marker: TimelineMarker) => Math.abs(marker.time - moment.time);
		const marker = contacts.reduce((best, item) => (distance(item) < distance(best) ? item : best));
		const apart = distance(marker) > closeEnough;
		const place = marker.time < moment.time ? ' s before "' : ' s after "';
		const text = apart
			? 'is ' + shortNumber(distance(marker)) + place + moment.label + '" in the game.'
			: 'and "' + moment.label + '" in the game are at the same time.';
		return { apart, text: 'The Blender marker "' + marker.label + '" ' + text };
	}

	get time() {
		return this.animation.playing ? this.animation.playedTime : this.animation.time;
	}

	tryWeapon() {
		this.animation.inputs = { aiming: false, stance: 'stand', move: 'none' };
		this.animation.eye = true;
	}

	get receivedId() {
		return this.received?.id;
	}

	mounted() {
		if (!this.selected) playClip(this.animation, null);
		else if (this.animation.clip?.controller !== this.motion?.controller) this.replay();
	}

	replay() {
		if (this.selected)
			playMotion(this.document, this.selected.action, this.animation.view, this.motion?.controller);
	}

	@Watch('receivedId')
	motionChanged() {
		// Another view has another motion, and the author can change the view while he tries the weapon.
		if (!this.animation.inputs) this.replay();
	}

	@Watch('animation.inputs')
	stopped() {
		if (!this.animation.inputs && this.animation.clip?.controller !== this.motion?.controller) this.replay();
	}

	@Watch('animation.playedTime')
	played() {
		holdAtEnd(this.animation);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.timeline {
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
.head > * {
	flex: 0 0 auto;
}
.head .button {
	margin-right: 6px;
}
.head .name {
	flex: 0 1 auto;
	min-width: 0;
	margin: 0 16px 0 10px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.head .grow {
	flex: 1 1 0;
}
.head .step {
	height: 20px;
	margin: 0 6px;
	padding: 0 7px;
}
.time {
	flex: 0 0 auto;
	margin-left: 12px;
	line-height: 18px;
	color: #abb3bd;
}
.track {
	flex: 1 1 auto;
	cursor: col-resize;
}
.foot {
	flex: 0 0 18px;
	display: flex;
}
.result {
	flex: 1 1 0;
	min-width: 0;
	line-height: 18px;
	color: #7fc98b;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.result.apart {
	color: #f2b354;
}
</style>
