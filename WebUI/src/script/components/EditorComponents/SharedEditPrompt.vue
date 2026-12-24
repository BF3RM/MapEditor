<template>
	<div v-if="prompt" class="prompt" :style="area">
		<div class="prompt-box">
			<div class="prompt-title">Edit a shared record</div>
			<div>
				{{ prompt.name }} belongs to a record used by {{ prompt.uses.length
				}}{{ prompt.complete ? '' : ' or more' }} {{ prompt.uses.length === 1 ? 'asset' : 'assets' }}. The edit
				changes all of them.
			</div>
			<div class="uses">
				<div
					v-for="use in prompt.uses"
					:key="use.partition + use.instance + (use.variant || '')"
					:title="use.path"
				>
					{{ use.name }} <span class="role">{{ use.role }}</span>
				</div>
			</div>
			<div v-if="!prompt.complete" class="role">Partial list. {{ prompt.coverage }}</div>
			<div class="buttons">
				<div class="button" @click="prompt.resolve(false)">Cancel</div>
				<div class="button primary" @click="prompt.resolve(true)">Edit shared record</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { desktopBounds } from '@/script/modules/DesktopWindows';
import { gameplay } from '@/script/modules/Gameplay';

// Asks before an edit of a record that others use. It covers the desktop window where the author last clicked.
@Component
export default class SharedEditPrompt extends Vue {
	clicked = { x: 0, y: 0 };

	get prompt() {
		return gameplay.prompt;
	}

	get area() {
		const { x, y, width, height } = desktopBounds(this.clicked.x, this.clicked.y);
		return { left: x + 'px', top: y + 'px', width: width + 'px', height: height + 'px' };
	}

	mouseDown(event: MouseEvent) {
		if (!this.prompt) this.clicked = { x: event.clientX, y: event.clientY };
	}

	mounted() {
		window.addEventListener('mousedown', this.mouseDown, true);
	}

	beforeDestroy() {
		window.removeEventListener('mousedown', this.mouseDown, true);
	}
}
</script>
<style lang="scss" scoped>
@import './Weapon/controls';

.prompt {
	position: fixed;
	display: flex;
	align-items: center;
	justify-content: center;
	background: rgba(13, 15, 22, 0.78);
	color: #d4d8dd;
	font-size: 13px;
	line-height: 18px;
	pointer-events: auto;
	z-index: 1100;
}
.prompt-box {
	width: 80%;
	max-width: 420px;
	padding: 10px 12px;
	background: #292d32;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.prompt-title {
	margin-bottom: 6px;
	font-weight: bold;
}
.uses {
	max-height: 160px;
	margin: 6px 0;
	overflow-y: auto;
	color: #e4e9ef;
}
.role {
	color: #8d96a0;
}
.buttons {
	display: flex;
	justify-content: flex-end;
	margin-top: 10px;
}
.buttons .button {
	margin-left: 8px;
}
</style>
