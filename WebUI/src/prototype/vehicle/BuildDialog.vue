<template>
	<div class="backdrop" @mousedown.self="close">
		<div class="dialog" @keydown.esc.stop="close">
			<div class="title">Save and build a playable mod</div>
			<div v-if="stage === 'ask'">
				<div class="line">
					<strong class="cut">{{ vehicle.name }}</strong>
					<span class="muted from cut">{{
						vehicle.stock ? 'Changes the stock vehicle' : 'New vehicle'
					}}</span>
				</div>
				<div v-for="problem in problems" :key="problem.text" class="note">
					{{ problem.text }}
					<div class="line"><div class="button" @click="show(problem.part)">Show me</div></div>
				</div>
				<div v-if="!problems.length" class="muted small">Nothing needs a look.</div>
				<div v-if="stands" class="muted small">It stands at {{ stands }} on {{ levelName }}.</div>
			</div>
			<div v-else>
				<div class="line">{{ stage === 'done' ? 'Built.' : 'Building ...' }}</div>
				<div class="track"><div class="fill" :style="{ width: progress + '%' }"></div></div>
				<div v-if="stage === 'done'" class="small">
					Start a server with the mod and everybody who joins gets the vehicle. Nobody needs the editor for
					it.
				</div>
			</div>
			<div class="line footer">
				<div class="grow"></div>
				<div class="button" @click="close">{{ stage === 'done' ? 'Close' : 'Cancel' }}</div>
				<div v-if="stage === 'ask'" class="button primary" @click="build">
					{{ problems.length ? 'Build anyway' : 'Build' }}
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { levelName, partNames } from './data';
import type { Part } from './data';
import { attention, openAttention, places, prototype, vehicle } from './state';

// Stands in for File > Save and Build Playable Mod.
@Component
export default class BuildDialog extends Vue {
	levelName = levelName;
	stage: 'ask' | 'build' | 'done' = 'ask';
	progress = 0;
	private timer = 0;

	get vehicle() {
		return vehicle();
	}

	get problems() {
		return (Object.keys(partNames) as Part[])
			.map((part) => ({ part, text: attention(part) }))
			.filter((problem) => problem.text);
	}

	get stands() {
		return places()
			.map((item) => item.name)
			.join(' and ');
	}

	beforeDestroy() {
		window.clearInterval(this.timer);
	}

	build() {
		this.stage = 'build';
		this.timer = window.setInterval(() => {
			this.progress += 5;
			if (this.progress < 100) return;
			window.clearInterval(this.timer);
			this.stage = 'done';
		}, 80);
	}

	show(part: Part) {
		this.close();
		openAttention(part);
	}

	close() {
		prototype.building = false;
	}
}
</script>
<style lang="scss" scoped>
@import './details';

.backdrop {
	position: absolute;
	top: 0;
	left: 0;
	width: 100%;
	height: 100%;
	display: flex;
	align-items: center;
	justify-content: center;
	background-color: rgba(16, 18, 21, 0.6);
	z-index: 20;
}
.dialog {
	width: 460px;
	max-width: 94%;
	padding: 16px;
	box-sizing: border-box;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
}
.title {
	margin-bottom: 12px;
	font-size: 15px;
	font-weight: 700;
	color: #f2f6fb;
}
.from {
	margin-left: 8px;
}
.track {
	height: 6px;
	margin: 6px 0 10px;
	background-color: #1b1e22;
	border-radius: 3px;
}
.fill {
	height: 6px;
	background-color: #65b5ed;
	border-radius: 3px;
}
.footer {
	margin-top: 10px;
}
.footer .button {
	margin-left: 8px;
}
</style>
