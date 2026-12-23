<template>
	<!-- Gameface port: element-ui menus, radio groups and selects never react to clicks in
	     Gameface, so the menubar, tool buttons and view-mode select are plain clickable divs. -->
	<div id="toolbar" class="me-toolbar">
		<span class="me-brand">VeniceEditor</span>
		<div class="fx-menubar">
			<div
				v-for="(item, index) in menus"
				:key="index"
				class="fx-menu"
				:class="{ open: openMenu === index }"
				@mouseenter="onMenuHover(index)"
			>
				<div class="fx-menu-title" @click.stop="toggleMenu(index)">{{ item.label }}</div>
				<div v-if="openMenu === index && item.children" class="fx-menu-dropdown">
					<template v-for="(subItem, subIndex) in item.children">
						<div
							v-if="subItem.type === 'separator'"
							:key="index + '-' + subIndex"
							class="fx-menu-separator"
						></div>
						<div
							v-else
							:key="index + '-' + subIndex"
							class="fx-menu-entry"
							:class="{ disabled: disabledReason(subItem) }"
							:title="disabledReason(subItem)"
							@click.stop="onMenuEntryClick(subItem)"
						>
							{{ subItem.label }}
						</div>
					</template>
				</div>
			</div>
		</div>
		<i class="me-vrule"></i>
		<div class="me-button" @click="$emit('assets')">Blender imports</div>
		<div v-if="nativeViews" class="me-button" :class="{ active: fourViews }" @click="$emit('four-views')">
			Four views
		</div>
		<i class="me-vrule"></i>
		<div id="tools" class="fx-tool-group">
			<div
				v-for="item in tools"
				:key="item"
				class="fx-tool-btn"
				:class="{ active: tool === item && !terrainActive }"
				:id="item"
				v-tooltip="getTooltipText(item)"
				@click="onToolClick(item)"
			>
				<img class="tool-icon" :src="iconFor(item)" alt="" />
			</div>
		</div>
		<div id="terrainTool" class="fx-tool-group">
			<div
				class="fx-tool-btn"
				:class="{ active: terrainActive }"
				id="terrain"
				v-tooltip="getTooltipText('terrain')"
				@click="onTerrainClick"
			>
				<img class="tool-icon" :src="iconFor('terrain')" alt="" />
			</div>
		</div>
		<div id="worldSpace" class="fx-tool-group">
			<div
				v-for="item in worldSpaces"
				:key="item"
				class="fx-tool-btn"
				:class="{ active: worldSpace === item }"
				:id="item"
				v-tooltip="getTooltipText(item)"
				@click="onWorldSpaceClick(item)"
			>
				<img class="tool-icon" :src="iconFor(item)" alt="" />
			</div>
		</div>
		<i class="me-grow"></i>
		<div v-if="testing" class="test">
			<span title="The objects of your project are back in the Outliner after Return to Editing."
				>Testing the build</span
			>
			<div class="me-button" @click="returnToEditing">Return to Editing</div>
		</div>
		<span v-else-if="changed" class="changed" :title="saved ? 'Saved ' + savedTime : ''">Unsaved changes</span>
		<span v-else-if="saved" :key="saved" class="saved">Saved {{ savedTime }}</span>
		<key-tip keys="F1" description="Game view" :needsCtrl="false" :needsShift="false" />
		<div class="fx-select" :class="{ open: viewMenuOpen }" v-tooltip="'View mode'">
			<div class="fx-select-value" @click.stop="toggleViewMenu">
				<span>{{ currentViewLabel }}</span>
				<span class="fx-select-caret"></span>
			</div>
			<div v-if="viewMenuOpen" class="fx-select-dropdown">
				<div
					v-for="item in worldViews"
					:key="item.value"
					class="fx-select-option"
					:class="{ active: worldView === item.value }"
					@click.stop="onViewOptionClick(item.value)"
				>
					{{ item.label }}
				</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Vue, Component, Prop } from 'vue-property-decorator';
import { signals } from '@/script/modules/Signals';
import IMenuEntry from '@/script/interfaces/IMenuEntry';
import RecursiveMenubar from '@/script/components/widgets/RecursiveMenubar.vue';
import { SetViewModeMessage } from '@/script/messages/SetViewModeMessage';
import { GIZMO_MODE, WORLD_SPACE } from '@/script/types/Enums';
import KeyTip from '@/script/components/KeyTip.vue';
import { keyName } from '@/script/modules/Graph';
import { inEngine } from '@/script/modules/VEXT';
import { panels, Panel } from '@/script/modules/DockLayout';

function panelEntry(label: string, panel: Panel | 'reset' | 'new-details'): IMenuEntry {
	return { type: 'entry', label, children: [], callback: () => signals.openPanel.emit(panel) };
}

@Component({ components: { RecursiveMenubar, KeyTip } })
export default class EditorToolbar extends Vue {
	@Prop(Boolean) readonly fourViews!: boolean;
	nativeViews = inEngine;
	worldView = 0;
	tool = window.editor.threeManager.gizmoMode;
	worldSpace = window.editor.threeManager.worldSpace;
	worldSpaces = ['world', 'local'];
	tools = ['select', 'translate', 'rotate', 'scale'];
	terrainActive = window.editor.terrainBrush.active;

	// When the current project was last saved, in milliseconds.
	saved = 0;

	// The History changed after the save.
	changed = false;

	// A level with a build runs in place of the project (File > Test Build).
	testing = false;

	// Index of the currently open top-level menu (File=0/Edit=1...), or null.
	openMenu: number | null = null;
	// View-mode (worldView) dropdown open state.
	viewMenuOpen = false;

	windows = [];
	menuBar: IMenuEntry = {
		type: 'menu',
		entries: new Map<string, IMenuEntry>(),
		children: [],
		callback: undefined
	};

	windowMenu: IMenuEntry = {
		type: 'entry',
		label: 'Window',
		children: [
			...(Object.keys(panels) as Panel[])
				.filter((panel) => panels[panel].menu)
				.flatMap((panel) => {
					const entry = panelEntry(panels[panel].title, panel);
					return panel === 'details' ? [entry, panelEntry('New details', 'new-details')] : [entry];
				}),
			{ type: 'separator', label: '', children: [] },
			panelEntry('Reset layout', 'reset')
		]
	};

	worldViews = [
		{
			value: 0,
			label: 'Default'
		},
		{
			value: 1,
			label: 'Raw Linear'
		},
		{
			value: 2,
			label: 'Raw Linear Alpha'
		},
		{
			value: 3,
			label: 'Diffuse'
		},
		{
			value: 4,
			label: 'Specular'
		},
		{
			value: 5,
			label: 'Emissive'
		},
		{
			value: 6,
			label: 'Normal'
		},
		{
			value: 7,
			label: 'Smoothness'
		},
		{
			value: 8,
			label: 'Material'
		},
		{
			value: 9,
			label: 'Light'
		},
		{
			value: 10,
			label: 'Light Diffuse'
		},
		{
			value: 11,
			label: 'Light Specular'
		},
		{
			value: 12,
			label: 'Light Indirect'
		},
		{
			value: 13,
			label: 'Light Translucency'
		},
		{
			value: 14,
			label: 'Light Overdraw'
		},
		{
			value: 15,
			label: 'Sky Visibility'
		},
		{
			value: 16,
			label: 'Sky Visibility Raw'
		},
		{
			value: 17,
			label: 'Overdraw'
		},
		{
			value: 18,
			label: 'Dynamic AO'
		},
		{
			value: 19,
			label: 'Occluders'
		},
		{
			value: 20,
			label: 'Radiosity Light Maps'
		},
		{
			value: 21,
			label: 'Radiosity Diffuse Color'
		},
		{
			value: 22,
			label: 'Radiosity Target UV'
		},
		{
			value: 23,
			label: 'Velocity Vector'
		},
		{
			value: 24,
			label: 'Distortion Vector'
		}
	];

	mounted() {
		signals.gizmoModeChanged.connect(this.onGizmoModeUpdated.bind(this));
		signals.worldSpaceChanged.connect(this.onWorldSpaceUpdated.bind(this));
		signals.menuRegistered.connect(this.onMenuRegistered.bind(this));
		signals.terrainBrushChanged.connect(() => {
			this.terrainActive = window.editor.terrainBrush.active;
		});
		signals.historyChanged.connect(() => (this.changed = true));
		signals.setCurrentProjectHeader.connect((header) => {
			const saved = Number(header.timeStamp) || 0;
			if (saved !== this.saved) this.changed = false;
			this.saved = saved;
		});
		signals.setProjectTest.connect(({ status, canReturn }) => {
			this.testing = Boolean(canReturn) && status !== 'starting';
		});
		// Close any open menu when clicking elsewhere (the title/entry handlers use
		// @click.stop so they don't trigger this).
		document.addEventListener('click', this.closeMenus);
		document.addEventListener('keydown', this.onKey);
	}

	beforeDestroy() {
		document.removeEventListener('click', this.closeMenus);
		document.removeEventListener('keydown', this.onKey);
	}

	returnToEditing() {
		window.vext.SendEvent('TestBuild', 'return');
	}

	closeMenus() {
		this.openMenu = null;
		this.viewMenuOpen = false;
	}

	onKey(event: KeyboardEvent) {
		if (keyName(event) === 'escape') this.closeMenus();
	}

	get menus(): IMenuEntry[] {
		const order = ['File', 'Edit', 'Assets', 'Gameplay', 'Prefabs'];
		const fileOrder = ['New Map', 'Open Project', 'Save', 'Save as'];
		const sorted = (entries: IMenuEntry[], labels: string[]) => {
			const rank = (label = '') => (labels.includes(label) ? labels.indexOf(label) : labels.length);
			return [...entries].sort((a, b) => rank(a.label) - rank(b.label));
		};
		const menus = this.menuBar.children.map((menu) =>
			menu.label === 'File' ? { ...menu, children: sorted(menu.children!, fileOrder) } : menu
		);
		return sorted(menus, order).concat(this.windowMenu);
	}

	get savedTime(): string {
		const date = new Date(this.saved);
		return date.toDateString() === new Date().toDateString()
			? date.toTimeString().slice(0, 8)
			: date.toDateString();
	}

	get currentViewLabel(): string {
		const v = this.worldViews.find((w) => w.value === this.worldView);
		return v ? v.label : 'Default';
	}

	toggleViewMenu() {
		this.viewMenuOpen = !this.viewMenuOpen;
		this.openMenu = null;
	}

	onViewOptionClick(value: number) {
		this.viewMenuOpen = false;
		this.worldView = value;
		this.onViewModeChange(value);
	}

	toggleMenu(index: number) {
		this.openMenu = this.openMenu === index ? null : index;
	}

	// Once a menu is open, hovering another top-level entry switches to it (classic
	// menubar behaviour).
	onMenuHover(index: number) {
		if (this.openMenu !== null && this.openMenu !== index) {
			this.openMenu = index;
		}
	}

	disabledReason(entry: IMenuEntry) {
		return entry.disabled ? entry.disabled() : '';
	}

	onMenuEntryClick(subItem: IMenuEntry) {
		if (this.disabledReason(subItem)) {
			return;
		}
		this.openMenu = null;
		if (subItem && subItem.callback) {
			subItem.callback();
		}
	}

	onSelectMenu(key: string, keyPath: string[]) {
		if (keyPath[1] === undefined) {
			return;
		}
		const paths = keyPath[keyPath.length - 1].split('-');
		let lastPath = this.menuBar;
		for (const k of paths) {
			if (lastPath.children[Number(k)] !== undefined) {
				lastPath = lastPath.children[Number(k)];
			}
		}
		if (lastPath !== undefined && lastPath.callback !== undefined) {
			lastPath.callback();
		}
	}

	onViewModeChange(newView: number) {
		window.vext.SendMessage(new SetViewModeMessage(newView));
	}

	getTooltipText(text: string) {
		switch (text) {
			case 'select':
				return 'Select';
			case 'translate':
				return 'Move';
			case 'rotate':
				return 'Rotate';
			case 'scale':
				return 'Scale';
			case 'terrain':
				return 'Terrain (T): raise, lower, flatten or smooth the ground';
			case 'world':
				return 'World space';
			case 'local':
				return 'Local space';
			default:
				return '';
		}
	}

	// Gameface port: toolbar gizmo icons are <img> (SVG-in-CSS / -webkit-mask do
	// not render in Gameface; only <img> and <img>-loaded PNGs do).
	public iconFor(item: string): string {
		const map: { [k: string]: string } = {
			select: 'cursor-default-outline',
			translate: 'cursor-move',
			rotate: 'rotate-3d',
			scale: 'arrow-expand',
			local: 'cube-outline',
			terrain: 'terrain',
			world: 'earth'
		};
		const name = map[item];
		if (!name) {
			return '';
		}
		// eslint-disable-next-line @typescript-eslint/no-var-requires
		return require(`@/icons/editor/${name}.png`);
	}

	private onMenuRegistered(path: string[], entryCallback?: any, disabled?: () => string) {
		let lastEntry = this.menuBar;

		for (let i = 0; i < path.length; i++) {
			const currentEntry = path[i];
			if (currentEntry === '') {
				lastEntry.children.push({
					type: 'separator',
					label: ''
				} as IMenuEntry);
				break;
			}
			if (lastEntry.entries!.get(currentEntry) === undefined) {
				lastEntry.entries!.set(currentEntry, {
					type: 'entry',
					label: currentEntry,
					entries: new Map<string, IMenuEntry>(),
					children: [],
					callback: entryCallback,
					disabled
				} as IMenuEntry);
				if (i === 0) {
					this.menuBar.children.push(lastEntry.entries!.get(currentEntry) as IMenuEntry);
				} else {
					lastEntry.children.push(lastEntry.entries!.get(currentEntry) as IMenuEntry);
				}
			}
			if (i !== path.length - 1 && lastEntry.entries!.get(currentEntry)!.children === null) {
				lastEntry.entries!.get(currentEntry)!.children = [];
				lastEntry.entries!.get(currentEntry)!.children.push(lastEntry.entries!.get(currentEntry) as IMenuEntry);
			}
			lastEntry = lastEntry.entries!.get(currentEntry) as IMenuEntry;
		}
	}

	private onWorldSpaceUpdated(mode: WORLD_SPACE) {
		console.log('world space changed');
		this.worldSpace = mode;
	}

	private onGizmoModeUpdated(mode: GIZMO_MODE) {
		this.tool = mode;
	}

	onWorldSpaceChange(mode: string) {
		if (this.worldSpaces.indexOf(mode) !== -1) {
			window.editor.threeManager.setWorldSpace(mode.toLowerCase() as WORLD_SPACE);
		} else {
			console.error('Attempted to select a world space that does not exist: ' + mode);
		}
	}

	onToolChange(newTool: string) {
		if (this.tools.indexOf(newTool) !== -1) {
			window.editor.threeManager.setGizmoMode(newTool.toLowerCase() as GIZMO_MODE);
		} else {
			console.error('Attempted to select a tool that does not exist: ' + newTool);
		}
	}

	// Gameface port: element-ui's el-radio-group @change does NOT fire in Gameface
	// (same reason the el-menu dropdowns don't open), so wire the native click on
	// each button directly to the same setGizmoMode / setWorldSpace path.
	onToolClick(item: string) {
		window.editor.terrainBrush.setActive(false);
		this.tool = item as GIZMO_MODE;
		this.onToolChange(item);
	}

	onTerrainClick() {
		window.editor.terrainBrush.toggle();
	}

	onWorldSpaceClick(item: string) {
		this.worldSpace = item as WORLD_SPACE;
		this.onWorldSpaceChange(item);
	}
}
</script>
<style lang="scss" scoped>
#toolbar.me-toolbar {
	display: flex;
	flex-direction: row;
	align-items: center;
	justify-content: flex-start;
	box-sizing: border-box;
	padding: 0 8px;
	background-color: #292d32;
	border-bottom: 1px solid #15181b;
	color: #dfe4ea;
	font-family: Roboto, sans-serif;
	font-size: 13px;
	white-space: nowrap;
}

.me-brand {
	margin: 0 12px 0 2px;
	color: #fff;
	font-weight: 700;
	font-size: 14px;
}

.me-vrule {
	width: 1px;
	height: 18px;
	margin: 0 8px;
	background-color: #15181b;
}

.me-grow {
	flex: 1 1 auto;
	min-width: 8px;
}

.test {
	display: flex;
	align-items: center;
	margin-right: 14px;
	color: #e0b050;

	.me-button {
		height: 22px;
		line-height: 22px;
		margin-left: 10px;
		background-color: #3a4047;
	}
}

.saved,
.changed {
	margin-right: 14px;
}

.changed {
	color: #e0b050;
}

.saved {
	color: #8d96a0;
	animation: saved 4s;
}

@keyframes saved {
	0%,
	60% {
		color: #7fd18a;
	}
	100% {
		color: #8d96a0;
	}
}

.me-button,
.fx-menu-title {
	height: 26px;
	line-height: 26px;
	padding: 0 9px;
	margin-right: 2px;
	border-radius: 3px;
	color: #dfe4ea;
	cursor: pointer;
	user-select: none;
}

.me-button:hover,
.fx-menu-title:hover,
.fx-menu.open .fx-menu-title {
	background-color: #1e2125;
	color: #fff;
}

.me-button.active {
	background-color: #1e2125;
	color: #65b5ed;
}

.fx-menubar {
	display: flex;
	flex-direction: row;
	align-items: center;
}

.fx-menu {
	position: relative;
}

.fx-menu-dropdown,
.fx-select-dropdown {
	position: absolute;
	top: 30px;
	padding: 4px;
	background-color: #292d32;
	border: 1px solid #15181b;
	border-radius: 4px;
	box-shadow: 0 5px 18px rgba(0, 0, 0, 0.45);
	z-index: 1000;
}

.fx-menu-dropdown {
	left: 0;
	min-width: 200px;
}

.fx-menu-entry,
.fx-select-option {
	height: 24px;
	line-height: 24px;
	padding: 0 10px;
	border-radius: 2px;
	color: #dfe4ea;
	cursor: pointer;
	user-select: none;
}

.fx-menu-entry:hover,
.fx-select-option:hover {
	background-color: #65b5ed;
	color: #1b1e22;
}

.fx-menu-entry.disabled,
.fx-menu-entry.disabled:hover {
	background-color: transparent;
	color: #6c757f;
	cursor: default;
}

.fx-menu-separator {
	height: 1px;
	margin: 3px;
	background-color: #15181b;
}

.fx-tool-group {
	display: flex;
	flex-direction: row;
	margin-right: 6px;
	border: 1px solid #15181b;
	border-radius: 3px;
	overflow: hidden;
}

.fx-tool-btn {
	width: 30px;
	height: 26px;
	display: flex;
	align-items: center;
	justify-content: center;
	background-color: #1e2125;
	cursor: pointer;
}

.fx-tool-btn:hover {
	background-color: #33383f;
}

.fx-tool-btn.active {
	background-color: #2c4a62;
	border-bottom: 2px solid #65b5ed;
}

.tool-icon {
	width: 17px;
	height: 17px;
	pointer-events: none;
}

.key-tip {
	margin-right: 10px;
	color: #abb3bd;
	font-size: 12px;

	::v-deep .key-outline {
		font-size: 12px;
		height: 22px;
		margin-right: 6px !important;
	}
}

.fx-select {
	position: relative;
	width: 170px;
}

.fx-select-value {
	height: 26px;
	padding: 0 8px;
	display: flex;
	align-items: center;
	justify-content: space-between;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	user-select: none;
}

/* CSS triangle: glyph arrows are not in the packaged font. */
.fx-select-caret {
	flex: 0 0 auto;
	width: 0;
	height: 0;
	margin-left: 8px;
	border-top: 5px solid #abb3bd;
	border-left: 4px solid transparent;
	border-right: 4px solid transparent;
}

.fx-select-dropdown {
	left: 0;
	right: 0;
	max-height: 70vh;
	overflow-y: auto;
}

.fx-select-option.active {
	color: #65b5ed;
}
</style>
