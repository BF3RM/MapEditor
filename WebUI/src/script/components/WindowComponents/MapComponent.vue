<template>
	<WindowComponent
		class="compact"
		:title="isNew ? 'New map' : 'Settings of ' + map.title"
		:visible="visible"
		:isDestructible="true"
		@update:visible="close"
	>
		<div class="dialog" @keydown.esc.stop="close">
			<div class="line">
				<div class="label">Name</div>
				<input ref="name" v-model="name" class="text-input grow" :disabled="busy" @keydown.enter="submit" />
			</div>
			<div class="line" title="Letters, digits and _. Servers use this name in their map list.">
				<div class="label"><span class="explained">File name</span></div>
				<input
					class="text-input grow"
					:value="level"
					:disabled="busy"
					@input="ownLevel = $event.target.value"
					@keydown.enter="submit"
				/>
			</div>
			<div class="line">
				<div class="label">Size</div>
				<input
					v-model="width"
					type="number"
					class="text-input size"
					:min="minSize"
					:max="maxSize"
					:disabled="busy"
				/>
				<div class="unit">wide</div>
				<input
					v-model="length"
					type="number"
					class="text-input size"
					:min="minSize"
					:max="maxSize"
					:disabled="busy"
				/>
				<div class="unit">long, in meters</div>
			</div>
			<div class="line sizes">
				<div
					v-for="size in sizes"
					:key="size"
					class="choice"
					:class="{ on: +width === size && +length === size }"
					@click="setSize(size)"
				>
					{{ size }}
				</div>
			</div>
			<div class="hint" :class="sizeProblem ? 'wrong' : 'muted'">{{ sizeProblem || sizeHint }}</div>
			<div class="line top">
				<div class="label">
					<span class="explained" title="Each game mode starts with its standard spawns.">Game modes</span>
				</div>
				<div class="grow modes">
					<div
						v-for="mode in offered"
						:key="mode.name"
						class="choice"
						:class="{ on: modes.includes(mode.name) }"
						@click="toggle(mode.name)"
					>
						<strong>{{ mode.label }}</strong>
					</div>
				</div>
			</div>
			<div v-if="modes.length > 1" class="line">
				<div class="label">Edit in</div>
				<SelectMenu class="grow" :value="editIn" :options="chosen" @input="editIn = $event" />
			</div>
			<div v-if="error" class="note">{{ error }}</div>
			<div v-if="busy" class="note busy">{{ progress }}</div>
			<div class="line footer">
				<div class="muted grow">
					{{ isNew ? 'This closes the open level. Save it first.' : 'This saves the project.' }}
				</div>
				<div class="button" @click="close">{{ busy ? 'Close' : 'Cancel' }}</div>
				<div class="button primary" :class="{ off: !ready }" @click="submit">
					{{ isNew ? 'Create' : 'Save and load' }}
				</div>
			</div>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import WindowComponent from './WindowComponent.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { asList, inEngine, on } from '@/script/modules/VEXT';
import { settleGameplayEdits } from '@/script/modules/Gameplay';
import { settleLevelConnections } from '@/script/modules/LevelConnections';
import { MapStatus, signals } from '@/script/modules/Signals';
import { afterLayout, errorText } from '@/script/modules/Utils';

interface GameMode {
	name: string;
	label: string;
}

interface ProjectMap {
	level: string;
	title: string;
	width: number;
	length: number;
	modes: string[];
}

interface MapUpdate {
	map: ProjectMap | false;
	offered: GameMode[];
	minSize: number;
	maxSize: number;
}

// Makes a new map, or changes the settings of the project's map. ext/Server/MapProject.lua does the work.
@Component({ components: { WindowComponent, SelectMenu } })
export default class MapComponent extends Vue {
	minSize = 0;
	maxSize = 0;
	visible = false;
	isNew = true;
	map: ProjectMap | null = null;
	offered: GameMode[] = [];
	name = '';
	// The file name that the author typed, else it comes from the name.
	ownLevel: string | null = null;
	width: number | string = 512;
	length: number | string = 512;
	modes: string[] = [];
	editIn = '';
	currentMode = '';
	status: MapStatus['status'] | '' = '';
	error = '';

	get level() {
		return this.ownLevel ?? this.name.replace(/[^A-Za-z0-9]+/g, '_').replace(/^[^A-Za-z]+|_+$/g, '');
	}

	get sizes() {
		return [256, 512, 1024, 2048, 4096, 8192, 16384, 32768].filter(
			(size) => size >= this.minSize && size <= this.maxSize
		);
	}

	get sizeProblem() {
		const fits = [this.width, this.length].every(
			(size) => Number.isInteger(+size) && +size >= this.minSize && +size <= this.maxSize
		);
		return fits ? '' : `Width and length must be whole numbers from ${this.minSize} to ${this.maxSize}.`;
	}

	get sizeHint() {
		const limits = `From ${this.minSize} to ${this.maxSize} meters. The ground continues flat past the border.`;
		return this.isNew ? limits : `${limits} Objects stay in place, even outside a smaller map.`;
	}

	get chosen() {
		return this.offered
			.filter((mode) => this.modes.includes(mode.name))
			.map((mode) => ({ value: mode.name, label: mode.label }));
	}

	get busy() {
		return this.status === 'making' || this.status === 'loading';
	}

	get progress() {
		return this.status === 'making'
			? 'Making the map. This takes about half a minute.'
			: 'Loading the map. The editor closes and opens again for everyone.';
	}

	get ready() {
		if (!inEngine || this.busy || this.sizeProblem || !this.modes.length) return false;
		return !!this.name.trim() && !!this.level;
	}

	mounted() {
		signals.menuRegistered.emit(['File', 'New Map'], this.openNew);
		signals.menuRegistered.emit(['File', 'Map Settings'], this.openSettings, () =>
			this.map ? '' : 'Only maps made with New Map have settings.'
		);
		signals.newMapRequested.connect(this.openNew);
		signals.mapSettingsRequested.connect(this.openSettings);
		signals.setCurrentProjectHeader.connect((header) => (this.currentMode = header.gameModeName || ''));

		on('ProjectMap', ({ map, offered, minSize, maxSize }: MapUpdate) => {
			this.map = map ? { ...map, modes: asList(map.modes) } : null;
			this.offered = asList(offered);
			this.minSize = minSize;
			this.maxSize = maxSize;
		});

		on('NewMap', (map: Pick<ProjectMap, 'width' | 'length' | 'modes'> & { name: string }) => {
			this.openNew();
			this.name = map.name;
			this.width = map.width;
			this.length = map.length;
			this.modes = asList(map.modes);
			this.editIn = this.modes[0];
			this.submit();
		});

		signals.setMapStatus.connect(({ status, message }) => {
			if (status === 'loaded' && this.busy) this.close();
			this.status = status;
			this.error = status === 'error' ? message : '';
		});
	}

	openNew() {
		this.isNew = true;
		this.name = '';
		this.ownLevel = null;
		this.setSize(512);
		this.open(['TeamDeathMatch0']);
		// Gameface ignores focus on an input until a frame has shown its window.
		afterLayout(() => (this.$refs.name as HTMLInputElement)?.focus());
	}

	openSettings() {
		this.isNew = false;
		this.name = this.map!.title;
		this.ownLevel = this.map!.level;
		this.width = this.map!.width;
		this.length = this.map!.length;
		this.open(this.map!.modes);
	}

	open(modes: string[]) {
		this.modes = [...modes];
		this.editIn = modes.includes(this.currentMode) ? this.currentMode : modes[0];
		if (!this.busy) this.error = '';
		this.visible = true;
	}

	close() {
		this.visible = false;
	}

	setSize(size: number) {
		if (this.busy) return;
		this.width = this.length = size;
	}

	toggle(mode: string) {
		if (this.busy) return;
		this.modes = this.modes.includes(mode) ? this.modes.filter((other) => other !== mode) : [...this.modes, mode];
		if (!this.modes.includes(this.editIn)) this.editIn = this.modes[0] || '';
	}

	async submit() {
		if (!this.ready) return;
		const { editIn } = this;
		const map = {
			name: this.name.trim(),
			level: this.level,
			width: +this.width,
			length: +this.length,
			// The map starts in the first mode.
			modes: [editIn, ...this.modes.filter((mode) => mode !== editIn)]
		};
		this.status = 'making';
		this.error = '';

		if (this.isNew) {
			window.vext.SendEvent('NewMap', map);
			return;
		}

		try {
			await Promise.all([settleLevelConnections(), settleGameplayEdits()]);
			window.vext.SendEvent('ChangeMap', { ...map, gameMode: editIn });
		} catch (error) {
			this.status = 'error';
			this.error = errorText(error) + ' Nothing was saved.';
		}
	}
}
</script>
<style lang="scss" scoped>
@import '../EditorComponents/controls';

.dialog {
	color: #d4d8dd;
	font-size: 13px;
}
.line {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
}
.line.top {
	align-items: flex-start;
}
.line.top .grow {
	flex: 0 0 384px;
}
.label {
	flex: 0 0 92px;
	color: #abb3bd;
}
.line.top .label {
	padding-top: 6px;
}
.hint {
	margin: 0 0 12px 92px;
	line-height: 17px;
}
.hint.wrong {
	color: #e8a33d;
}
.size {
	flex: 0 0 70px;
}
.unit {
	margin: 0 12px 0 6px;
	color: #abb3bd;
}
.sizes {
	margin-left: 92px;
}
.sizes .choice {
	flex: 1;
	justify-content: center;
	margin-right: 6px;
	padding: 5px 0;
}
.sizes .choice:last-child {
	margin-right: 0;
}
.modes {
	display: flex;
	flex-wrap: wrap;
}
.modes .choice {
	width: 189px;
	box-sizing: border-box;
}
.modes .choice:nth-child(odd) {
	margin-right: 6px;
}
.choice {
	display: flex;
	justify-content: space-between;
	margin-bottom: 4px;
	padding: 5px 10px;
	background-color: #22262a;
	border: 1px solid #15181b;
	border-radius: 3px;
	line-height: 18px;
	cursor: pointer;
}
.choice:hover,
.choice.on {
	border-color: #65b5ed;
}
.choice.on {
	background-color: #2f4b63;
}
.note.busy {
	border-left-color: #65b5ed;
	background-color: #24313d;
	color: #d4d8dd;
}
.footer {
	margin: 0;
}
.footer .button {
	margin-left: 8px;
}
</style>
