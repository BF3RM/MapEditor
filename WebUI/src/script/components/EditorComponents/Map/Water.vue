<template>
	<div>
		<template v-if="state">
			<div v-if="levelWater.hasLevelWater" class="line">
				<div class="check" :class="{ on: state.level }" @click="keepLevelWater(!state.level)">
					<span class="box"></span>
					<span
						title="To change its height, turn this off and add a sea. This also removes puddles and fountains."
						>Water of this level</span
					>
				</div>
			</div>
			<div class="line buttons">
				<div class="button" title="Covers all ground below its height." @click="addSea">Add sea</div>
				<div class="button" :class="{ on: drawing }" @click="drawing = !drawing">
					{{ drawing ? 'Cancel' : 'Draw lake' }}
				</div>
			</div>
			<div v-if="drawing" class="hint">Click each corner on the ground. Press Enter to finish.</div>
			<div
				v-for="water in state.waters"
				:key="water.id"
				class="water"
				:class="{ active: water.id === selected }"
				@click="selected = water.id"
			>
				<div class="grow">{{ nameOf(water) }}</div>
				<div class="muted">{{ round(water.height) }} m</div>
			</div>
			<template v-if="current">
				<div class="line">
					<div class="label" title="Changing the look resets the color, clarity and waves.">Look</div>
					<SelectMenu class="grow" :value="current.look" :options="looks" @input="setLook" />
				</div>
				<div class="line">
					<div class="label">Height</div>
					<NumberInput
						class="grow"
						:value="current.height"
						:step="0.1"
						unit="m"
						@commit="edit('height', $event)"
					/>
				</div>
				<div class="line">
					<div class="label">Color</div>
					<ColorPicker :value="current.color || lookOf(current).color" @change="edit('color', $event)" />
				</div>
				<div v-if="clarity" class="line">
					<div class="label" title="How far down you can see the ground.">Clarity</div>
					<NumberInput
						class="grow"
						:value="current.clarity || clarity"
						:step="0.1"
						:min="0.1"
						:max="100"
						unit="m"
						@commit="edit('clarity', $event)"
					/>
				</div>
				<div class="line">
					<div class="label">Waves</div>
					<NumberInput
						class="grow"
						:value="waves"
						:min="0"
						:max="500"
						unit="%"
						@commit="edit('waves', $event / 100)"
					/>
				</div>
				<div class="line">
					<div class="button" @click="remove">Remove</div>
				</div>
			</template>
			<div v-if="levelWater.making" class="hint">Making the water...</div>
		</template>
		<div v-if="levelWater.error" class="note">{{ levelWater.error }}</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { signals } from '@/script/modules/Signals';
import { errorText } from '@/script/modules/Utils';
import {
	addWater,
	cornersOf,
	editWater,
	fittingHeight,
	keepLevelWater,
	levelWater,
	loadWater,
	pointsOf,
	removeWater
} from '@/script/modules/LevelWater';
import type { Water as WaterArea } from '@/script/modules/LevelWater';
import type { OutlinePoint } from '@/script/modules/OutlineEditor';

const color: [number, number, number] = [0.25, 0.65, 1];

// color is about that of the picture, for the color field until the author chooses one.
const looks = [
	{ value: 'sea', label: 'Sea', color: [0.03, 0.04, 0.05] },
	{ value: 'clear', label: 'Clear', color: [0.04, 0.08, 0.1] },
	{ value: 'lake', label: 'Bright', color: [0.4, 0.43, 0.46] },
	{ value: 'river', label: 'River', color: [0.06, 0.09, 0.11] },
	{ value: 'calm', label: 'Calm', color: [0.18, 0.17, 0.17] },
	{ value: 'muddy', label: 'Muddy', color: [0.35, 0.39, 0.41] },
	{ value: 'icy', label: 'Icy', color: [0.28, 0.33, 0.36] }
].map((look) => ({ ...look, picture: require(`@/icons/water/${look.value}.png`) }));

// The sea and the lakes of the map.
@Component({ components: { ColorPicker, NumberInput, SelectMenu } })
export default class Water extends Vue {
	@Prop({ default: false }) visible!: boolean;

	looks = looks;
	levelWater = levelWater;
	keepLevelWater = keepLevelWater;
	selected = 0;
	drawing = false;
	connection: { disconnect(): void } | null = null;

	mounted() {
		this.connection = signals.levelLoaded.connect(() => this.load());
	}

	beforeDestroy() {
		this.connection!.disconnect();
		window.editor.outlineEditor.hide(this);
	}

	get state() {
		return levelWater.state;
	}

	get current() {
		return this.state?.waters.find(({ id }) => id === this.selected);
	}

	// The look's own, in meters.
	get clarity() {
		return this.current && levelWater.clarity[this.current.look];
	}

	get waves() {
		return Math.round((this.current?.waves ?? 1) * 100);
	}

	@Watch('visible', { immediate: true })
	async load() {
		if (!this.visible) return;
		try {
			await loadWater();
			levelWater.error = '';
		} catch (error) {
			levelWater.error = errorText(error);
		}
	}

	@Watch('visible')
	@Watch('state')
	@Watch('selected')
	@Watch('drawing')
	// The server can refuse a dragged corner, which then goes back.
	@Watch('levelWater.error')
	showOutlines() {
		const { outlineEditor } = window.editor;
		if (!this.visible || !this.state) {
			this.drawing = false;
			outlineEditor.hide(this);
			return;
		}
		outlineEditor.show(this, {
			outlines: this.state.waters
				.filter(({ outline }) => outline)
				.map(({ id, outline, height }) => ({ id: String(id), points: pointsOf(outline!), color, height })),
			edited: this.current?.outline && String(this.selected),
			onChange: (id, points) =>
				editWater('Change the outline of water', Number(id), { outline: cornersOf(points) }),
			draw: this.drawing ? { color, onDone: this.addLake, onCancel: () => (this.drawing = false) } : undefined
		});
	}

	lookOf({ look }: WaterArea) {
		return looks.find(({ value }) => value === look)!;
	}

	nameOf(water: WaterArea) {
		return water.outline ? `Lake (${this.lookOf(water).label})` : 'Sea around the map';
	}

	round(height: number) {
		return Math.round(height * 100) / 100;
	}

	async addSea() {
		this.drawing = false;
		await this.add('Add sea', 'sea');
	}

	async addLake(points: OutlinePoint[]) {
		this.drawing = false;
		await this.add('Add lake', 'clear', cornersOf(points));
	}

	async add(name: string, look: string, outline?: [number, number][]) {
		try {
			this.selected = await addWater(name, { look, height: await fittingHeight(outline), outline });
		} catch (error) {
			levelWater.error = errorText(error);
		}
	}

	setLook(look: string) {
		editWater('Change the look of water', this.selected, {
			look,
			color: undefined,
			clarity: undefined,
			waves: undefined
		});
	}

	edit(field: 'height' | 'color' | 'clarity' | 'waves', value: number | number[]) {
		editWater(`Change the ${field} of water`, this.selected, { [field]: value });
	}

	remove() {
		removeWater(this.selected);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include line;
@include check;
@include check-on;
.box {
	width: 12px;
	height: 12px;
	margin-right: 8px;
	border: 1px solid #15181b;
	border-radius: 2px;
	background-color: #1e2125;
}
.buttons .button {
	margin-right: 8px;
}
.label {
	flex: 0 0 90px;
	color: #abb3bd;
}
.water {
	display: flex;
	padding: 5px 8px;
	cursor: pointer;
}
.water:hover {
	background-color: #33383f;
}
.water.active {
	background-color: #2c4a62;
}
.hint {
	padding: 4px 0;
	font-size: 12px;
	color: #abb3bd;
}
</style>
