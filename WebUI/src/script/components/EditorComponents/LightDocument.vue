<template>
	<div class="light-document" :class="{ testing }">
		<div v-if="testing" class="hint">Choose Return to Editing to change the light.</div>
		<div v-if="!fields" class="hint">{{ problem }}</div>
		<template v-else>
			<template v-if="names.length > 1">
				<div class="line" title="This level has several lights. You start with the one that you see.">
					<div class="label"><span class="explained">Light</span></div>
					<SelectMenu class="grow" :value="name" :options="options" @input="show" />
				</div>
			</template>
			<div v-for="section in sections" :key="section.title">
				<div class="section-title">
					<span class="explained" :title="section.hint">{{ section.title }}</span>
				</div>
				<div v-for="row in section.rows" :key="row.label" class="line">
					<div class="label">{{ row.label }}</div>
					<Slider v-bind="row" @input="row.set" />
					<NumberInput
						class="value"
						v-bind="row"
						@drag="row.set"
						@commit="$event !== row.value && row.set($event)"
					/>
				</div>
				<div v-if="section.colour" class="line">
					<div class="label">Color</div>
					<ColorPicker :value="section.colour" @change="setSun($event, sunStrength)" />
				</div>
			</div>
			<div class="button" :class="{ off: !changed.length }" @click="reset">Reset the light</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import Slider from '@/script/components/widgets/Slider.vue';
import SetEBXFieldCommand, { dropEdit, recordEdit } from '@/script/commands/SetEBXFieldCommand';
import { ownedInstances, readBlueprint } from '@/script/modules/BlueprintConnections';
import { signals } from '@/script/modules/Signals';
import { IEbxRecordDraft, recordId } from '@/script/modules/StructuralOverrides';
import type { IVec3 } from '@/script/types/primitives/Vec3';
import NumberInput from '@/script/components/widgets/NumberInput.vue';

const components: Record<string, string[]> = {
	OutdoorLightComponentData: ['sunRotationX', 'sunRotationY', 'sunColor', 'skyColor', 'groundColor'],
	SkyComponentData: ['panoramicRotation']
};

const newMapLight = 'Levels/EditorMap/Lighting/VE_EditorMap';
// The sky light of a new map (create_level in Rime). A map from before it has black.
const skyLight: Record<string, number[]> = { skyColor: [0.095, 0.095, 0.11], groundColor: [0.105, 0.08, 0.06] };

const vector = ([x, y, z]: number[], scale = 1): IVec3 => ({ x: x * scale, y: y * scale, z: z * scale });
const strength = ({ x, y, z }: IVec3) => Math.max(x, y, z);
const turned = (angle: number, turn: number) => ((angle % turn) + turn) % turn;

function lightObject(name: string) {
	return window.editor.gameObjects.values().find((object) => object.blueprintCtrRef.name === name);
}

// The sun and the sky light of a map. Each change is a record on a visual environment of the map.
@Component({ components: { ColorPicker, NumberInput, SelectMenu, Slider } })
export default class LightDocument extends Vue {
	@Prop({ default: false }) visible!: boolean;

	// The stock values as set records, by field name.
	fields: Record<string, IEbxRecordDraft> | null = null;
	values: Record<string, any> = {};
	problem = '';
	names: string[] = [];
	name = '';
	testing = false;
	connections: { disconnect(): void }[] = [];

	mounted() {
		this.testing = window.editor.terrainBrush.testing;
		this.connections = [
			signals.setProjectTest.connect(({ canReturn }) => (this.testing = canReturn === true)),
			signals.setEBXField.connect(this.refresh.bind(this)),
			signals.historyChanged.connect(this.refresh.bind(this)),
			signals.commandRefused.connect(this.refresh.bind(this)),
			signals.levelLoaded.connect(this.reload.bind(this))
		];
	}

	beforeDestroy() {
		this.connections.forEach((connection) => connection.disconnect());
	}

	reload() {
		this.fields = null;
		this.read();
	}

	@Watch('visible', { immediate: true })
	async read() {
		if (!this.visible) return;
		this.problem = 'Reading the light...';
		const { names, shown } = await window.vext.request<{ names: string[]; shown?: string }>('Lights');
		this.names = names.filter(lightObject);
		if (this.names.length) {
			await this.show(shown && this.names.includes(shown) ? shown : this.names[0]);
		} else {
			this.problem = "The light of this level can't be changed.";
		}
	}

	async show(name: string) {
		const ebx = await readBlueprint(lightObject(name)!);
		const owned = ownedInstances(ebx);
		const fields: Record<string, IEbxRecordDraft> = {};
		for (const instance of ebx.instances) {
			const owner = owned.get(instance.guid.toString().toLowerCase());
			if (!owner) continue;
			for (const field of components[instance.typeName] || []) {
				const { type, value } = instance.fields[field];
				const stock = type === 'Vec3' ? { x: value.x, y: value.y, z: value.z } : value;
				fields[field] = { op: 'set', path: [...owner.path, field], type, value: stock, stock };
			}
		}
		this.fields = fields;
		this.name = name;
		this.refresh();
	}

	refresh() {
		const object = this.fields && lightObject(this.name);
		if (!object) return;
		const values: Record<string, any> = {};
		for (const [name, field] of Object.entries(this.fields!)) {
			values[name] = (object.overrides[recordId(field)] || field).value;
		}
		this.values = values;
	}

	get sunStrength() {
		return strength(this.values.sunColor);
	}

	get sections() {
		const { sunRotationX, sunRotationY, sunColor, skyColor } = this.values;
		const { x, y, z } = sunColor;
		const colour = [x, y, z].map((c) => (this.sunStrength ? c / this.sunStrength : 1));
		const sections = [
			{
				title: 'Sun',
				hint: 'Direction and height in degrees, same as the compass in the game. The clouds turn with the sun.',
				rows: [
					{ label: 'Direction', value: turned(-sunRotationX, 360), max: 359, set: this.setDirection },
					{ label: 'Height', value: sunRotationY, min: 0, max: 90, set: this.setHeight },
					{
						label: 'Strength',
						value: this.sunStrength,
						// At 0 the colour is lost.
						min: 0.05,
						max: 10,
						step: 0.05,
						set: this.setSun.bind(this, colour)
					}
				],
				colour
			}
		];
		// A stock map takes the light in the shade from Enlighten.
		if (this.name !== newMapLight) return sections;
		return [
			...sections,
			{
				title: 'Sky light',
				hint: 'The light in the shade. New maps have 1.',
				rows: [
					{
						label: 'Strength',
						value: strength(skyColor) / Math.max(...skyLight.skyColor),
						min: 0,
						max: 5,
						step: 0.05,
						set: this.setSky
					}
				]
			}
		];
	}

	get options() {
		return this.names.map((name) => ({ value: name, label: name.split('/').pop() }));
	}

	get changed() {
		return Object.keys(this.values).filter((name) => this.values[name] !== this.fields![name].stock);
	}

	setDirection(heading: number) {
		const { sunRotationX, panoramicRotation } = this.fields!;
		const angle = turned(-heading, 360);
		const values: Record<string, number> = { sunRotationX: angle };
		if (panoramicRotation) {
			values.panoramicRotation = turned(panoramicRotation.stock + (angle - sunRotationX.stock) / 360, 1);
		}
		this.set('sun direction', values);
	}

	setHeight(height: number) {
		this.set('sun height', { sunRotationY: height });
	}

	setSun(colour: number[], scale: number) {
		this.set('sun light', { sunColor: vector(colour, scale) });
	}

	setSky(scale: number) {
		this.set('sky light', {
			skyColor: vector(skyLight.skyColor, scale),
			groundColor: vector(skyLight.groundColor, scale)
		});
	}

	set(name: string, values: Record<string, any>) {
		const object = lightObject(this.name)!;
		const edits = Object.keys(values).map((field) =>
			recordEdit(object, { ...this.fields![field], value: values[field] })
		);
		window.editor.execute(new SetEBXFieldCommand(object.guid, edits, 'Change the ' + name));
	}

	reset() {
		const object = lightObject(this.name)!;
		const edits = this.changed.map((name) => dropEdit(object, recordId(this.fields![name])));
		window.editor.execute(new SetEBXFieldCommand(object.guid, edits, 'Reset the light'));
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

@include line;
.light-document {
	height: 100%;
	overflow-y: auto;
	box-sizing: border-box;
	padding: 2px 10px 8px;
	user-select: none;
}
.testing {
	.line,
	.button {
		opacity: 0.5;
		pointer-events: none;
	}
}
.section-title {
	margin: 10px 0 4px;
	color: #abb3bd;
	text-transform: uppercase;
	font-size: 11px;
	font-weight: 700;
}
.label {
	flex: 0 0 90px;
	color: #abb3bd;
}
.value {
	flex: 0 0 80px;
	width: 80px;
	margin-left: 14px;
}
.hint {
	padding: 4px 0;
	font-size: 12px;
	color: #abb3bd;
}
.button {
	width: 120px;
	margin-top: 10px;
	justify-content: center;
}
</style>
