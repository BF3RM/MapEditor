<template>
	<!-- select-dropdown: a click on the menu is no click in the level. -->
	<div v-if="entries.length" ref="menu" v-over-level class="object-menu select-dropdown" :style="place">
		<div v-for="entry in entries" :key="entry.label" class="object-menu-entry" @click="pick(entry)">
			<span>{{ entry.label }}</span>
			<span class="object-menu-keys">{{ entry.keys }}</span>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';
import { openingOf } from '@/script/modules/OpenObject';
import { keyName } from '@/script/modules/Graph';
import { desktopBounds } from '@/script/modules/DesktopWindows';
import { GameObject } from '@/script/types/GameObject';
import { canBecomeSpawn, turnIntoSpawn } from '@/script/modules/VehicleSpawns';

interface Entry {
	label: string;
	keys: string;
	run: () => void;
}

const width = 190;
const entryHeight = 24;

/** The commands for the selected objects, at the mouse. */
@Component
export default class ObjectMenu extends Vue {
	entries: Entry[] = [];
	place: Record<string, string> = {};

	private connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.objectMenuRequested.connect(this.show.bind(this));
		document.addEventListener('mousedown', this.onMouseDown, true);
		document.addEventListener('keydown', this.onKey, true);
	}

	beforeDestroy() {
		this.connection?.disconnect();
		document.removeEventListener('mousedown', this.onMouseDown, true);
		document.removeEventListener('keydown', this.onKey, true);
	}

	show(x: number, y: number) {
		const { editor } = window;
		const { selectedGameObjects } = editor.selectionGroup;
		const single = selectedGameObjects.length === 1 ? selectedGameObjects[0] : null;
		const hasParent = single?.parent instanceof GameObject;

		const opening = selectedGameObjects.length === 1 && openingOf(selectedGameObjects[0]);

		this.entries = [
			...(opening ? [{ label: opening.label, keys: '', run: opening.open }] : []),
			{ label: 'Focus', keys: 'F', run: () => editor.threeManager.focus() },
			...(hasParent
				? [{ label: 'Select parent', keys: 'P', run: () => editor.selectionGroup.selectParent() }]
				: []),
			{ label: 'Cut', keys: 'Ctrl+X', run: () => editor.Cut() },
			{ label: 'Copy', keys: 'Ctrl+C', run: () => editor.Copy() },
			...(editor.copy.length ? [{ label: 'Paste', keys: 'Ctrl+V', run: () => editor.Paste() }] : []),
			{ label: 'Duplicate', keys: 'Ctrl+D', run: () => editor.Duplicate() },
			{ label: 'Duplicate in a Row', keys: '', run: () => signals.duplicateInRowRequested.emit() },
			...(single && !hasParent && canBecomeSpawn(single)
				? [{ label: 'Turn into vehicle spawn', keys: '', run: () => turnIntoSpawn(single) }]
				: []),
			{
				label: 'Paint with This',
				keys: '',
				run: () => {
					if (editor.objectPainter.active) editor.objectPainter.addSelected();
					else editor.objectPainter.setActive(true);
				}
			},
			{ label: 'Delete', keys: 'Delete', run: () => editor.DeleteSelected() }
		];

		const area = desktopBounds(x, y);
		const height = this.entries.length * entryHeight + 10;
		this.place = {
			left: Math.min(x, area.x + area.width - width) + 'px',
			top: Math.min(y, area.y + area.height - height) + 'px',
			width: width + 'px'
		};
	}

	pick(entry: Entry) {
		this.entries = [];
		entry.run();
	}

	private onMouseDown(e: MouseEvent) {
		const menu = this.$refs.menu as HTMLElement | undefined;
		if (menu && !menu.contains(e.target as Node)) this.entries = [];
	}

	// Esc closes only the menu and keeps the selection.
	private onKey(e: KeyboardEvent) {
		if (keyName(e) !== 'escape' || !this.entries.length) return;

		this.entries = [];
		e.stopPropagation();
	}
}
</script>

<style lang="scss" scoped>
.object-menu {
	position: fixed;
	padding: 4px;
	box-sizing: border-box;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 5px 18px rgba(0, 0, 0, 0.45);
	color: #dfe4ea;
	font-size: 13px;
	z-index: 1000;
}

.object-menu-entry {
	display: flex;
	justify-content: space-between;
	height: 24px;
	line-height: 24px;
	padding: 0 10px;
	border-radius: 2px;
	cursor: pointer;
	user-select: none;

	&:hover {
		background-color: #65b5ed;
		color: #1b1e22;
	}
}

.object-menu-keys {
	opacity: 0.7;
}
</style>
