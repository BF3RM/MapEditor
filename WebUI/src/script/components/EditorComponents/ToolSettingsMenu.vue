<template>
	<span class="overlay-menu">
		<span class="viewport-button" :class="{ open }" @click="open = !open">Tools<span class="caret"></span></span>
		<span v-if="open" class="overlay-popover">
			<span v-for="step in steps" :key="step.key" class="step-setting">
				<span class="step-label">{{ step.label }}</span>
				<span class="step-choices">
					<span
						v-for="choice in step.choices"
						:key="choice"
						class="step-choice"
						:class="{ active: settings[step.key] === choice }"
						@click="set(step.key, choice)"
						>{{ choice }}</span
					>
				</span>
			</span>
			<span class="sep" />
			<span class="row" @click="set('throughInvisible', !settings.throughInvisible)">
				<span class="box" :class="{ checked: settings.throughInvisible }"><span class="tick" /></span>
				<span class="label">Click through invisible walls</span>
			</span>
		</span>
	</span>
</template>

<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { keyName } from '@/script/modules/Graph';
import { saveToolSettings, toolSettings } from '@/script/modules/ToolSettings';

// The settings of the tools. The look of the menu is that of the overlays next to it (ViewportComponent).
@Component
export default class ToolSettingsMenu extends Vue {
	open = false;
	settings = toolSettings;
	readonly steps = [
		{ key: 'moveStep', label: 'Ctrl while moving, metres', choices: [0.1, 0.25, 0.5, 1, 2, 5] },
		{ key: 'angleStep', label: 'Ctrl while turning, degrees', choices: [1, 5, 10, 15, 45, 90] },
		{ key: 'turnStep', label: 'Turn with [ and ], degrees', choices: [5, 15, 30, 45, 90, 180] }
	];

	mounted() {
		document.addEventListener('mousedown', this.onMouseDown, true);
		document.addEventListener('keydown', this.onKey, true);
	}

	beforeDestroy() {
		document.removeEventListener('mousedown', this.onMouseDown, true);
		document.removeEventListener('keydown', this.onKey, true);
	}

	set(key: string, value: number | boolean) {
		(this.settings as any)[key] = value;
		saveToolSettings();
	}

	onMouseDown(e: MouseEvent) {
		if (!this.$el.contains(e.target as Node)) this.open = false;
	}

	// Esc closes only the menu and keeps the selection.
	onKey(e: KeyboardEvent) {
		if (keyName(e) !== 'escape' || !this.open) return;

		this.open = false;
		e.stopPropagation();
	}
}
</script>

<style lang="scss" scoped>
.step-setting {
	display: flex;
	flex-direction: column;
	padding: 4px 10px;
}
.step-choices {
	display: flex;
	margin-top: 3px;
}
.step-choice {
	flex: 1 1 0;
	padding: 2px 0;
	background: #1e2125;
	text-align: center;
	cursor: pointer;
}
.step-choice:hover {
	background: #33383f;
}
.step-choice.active {
	background: #65b5ed;
	color: #1b1e22;
}
</style>
