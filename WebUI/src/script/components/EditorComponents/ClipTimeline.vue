<template>
	<div class="clip-timeline">
		<div class="action" @click="togglePlay(animation)">{{ animation.playing ? 'Pause' : 'Play' }}</div>
		<div class="action" :class="{ on: animation.loop }" @click="animation.loop = !animation.loop">Loop</div>
		<div ref="track" class="track" @mousedown="scrub(animation, $event, $refs.track, clip.seconds)">
			<span class="cursor" :style="{ left: position + '%' }"></span>
		</div>
		<span class="time">{{ cursorTime.toFixed(2) }} / {{ clip.seconds.toFixed(2) }} s</span>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { holdAtEnd, scrub, togglePlay } from '@/script/modules/GameplayAnimationState';
import type { AssetAnimation } from '@/script/modules/GameplayAnimationState';

// Play, pause and loop for the clip of an AssetAnimation, and its timeline. The cursor follows the time the engine
// reports while the clip plays. Dragging it holds the frame under the pointer, and play resumes from there.
@Component
export default class ClipTimeline extends Vue {
	@Prop({ required: true }) animation!: AssetAnimation;

	togglePlay = togglePlay;
	scrub = scrub;

	get clip() {
		return this.animation.clip!;
	}

	get cursorTime() {
		return this.animation.playing ? this.animation.playedTime : this.animation.time;
	}

	get position() {
		return Math.min(100, (this.cursorTime / this.clip.seconds) * 100);
	}

	@Watch('animation.playedTime')
	played() {
		holdAtEnd(this.animation);
	}
}
</script>
<style lang="scss" scoped>
.clip-timeline {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	padding: 6px 10px;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 24px;
	margin-right: 6px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.action:hover,
.action.on {
	border-color: #65b5ed;
}
.track {
	position: relative;
	flex: 1;
	height: 24px;
	margin: 0 6px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	cursor: col-resize;
}
.cursor {
	position: absolute;
	top: 0;
	bottom: 0;
	width: 2px;
	margin-left: -1px;
	background-color: #fff;
	pointer-events: none;
}
.time {
	flex: 0 0 auto;
	min-width: 110px;
	text-align: right;
	color: #abb3bd;
	font-variant-numeric: tabular-nums;
}
</style>
