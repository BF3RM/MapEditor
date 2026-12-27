<template>
	<div class="effect-details">
		<div v-if="document.error" class="note">{{ document.error }}</div>
		<div v-if="problem" class="note">{{ problem }}</div>
		<div v-if="!document.effect" class="muted">{{ document.error ? '' : 'Reading the effect...' }}</div>
		<div v-else-if="!row" class="muted">Choose a row of the timeline to change it.</div>
		<template v-else>
			<div class="title">{{ row.label }}</div>
			<template v-if="row.key === componentKey">
				<div class="line">
					<div class="label">Starts after</div>
					<NumberInput
						:value="row.component.values.StartDelay || 0"
						:step="0.05"
						:min="0"
						unit="s"
						@commit="set('start', row.component, 'StartDelay', $event)"
					/>
				</div>
				<div v-if="!row.emitter" class="muted">You can change its other values in the blueprint graph.</div>
			</template>

			<template v-if="row.light">
				<div class="line">
					<div class="label">Color</div>
					<ColorPicker
						:value="[light.PointLightColor.x, light.PointLightColor.y, light.PointLightColor.z]"
						@change="setColour"
					/>
				</div>
				<div class="line">
					<div class="label">Reach</div>
					<NumberInput
						:value="light.PointLightRadius"
						:step="0.5"
						:min="0"
						unit="m"
						@commit="set('light reach', template, 'PointLightRadius', $event)"
					/>
				</div>
				<div class="line range">
					<div class="label">Flicker</div>
					<NumberInput
						:value="light.PointLightRandomIntensityMin"
						:step="0.05"
						:min="0"
						@commit="set('light flicker', template, 'PointLightRandomIntensityMin', $event)"
					/>
					<span class="muted to">to</span>
					<NumberInput
						:value="light.PointLightRandomIntensityMax"
						:step="0.05"
						:min="0"
						@commit="set('light flicker', template, 'PointLightRandomIntensityMax', $event)"
					/>
				</div>
				<div class="muted">
					{{ light.Lifetime ? 'Brightness while the emitter runs' : 'Brightness while it plays' }}
				</div>
				<EffectCurve
					v-if="light.Lifetime"
					:value="light.PointLightIntensity"
					:low="light.PointLightMinClamp"
					:high="light.PointLightMaxClamp"
					@commit="set('light brightness', template, 'PointLightIntensity', $event)"
				/>
			</template>

			<template v-if="row.sends">
				<div class="line">
					<div class="label">{{ row.light ? 'Shines for' : 'Sends for' }}</div>
					<NumberInput
						:value="template.values.Lifetime"
						:step="0.05"
						:min="0"
						:special="{ value: 0, label: 'Until the effect stops' }"
						unit="s"
						@commit="set('length', template, 'Lifetime', $event)"
					/>
				</div>
				<div class="line">
					<div class="label">Then</div>
					<SelectMenu
						:value="row.repeats"
						:options="repeatOptions"
						@input="set('repeat', template, 'RepeatParticleSpawning', $event)"
					/>
				</div>
				<div v-if="row.frames" class="muted">It stops after {{ row.frames }} frames.</div>
				<div v-if="!row.light" class="line">
					<div class="label">Most at once</div>
					<NumberInput
						:value="template.values.MaxCount"
						:step="1"
						:min="1"
						:integer="true"
						@commit="setCount"
					/>
				</div>
				<div class="line" title="The timeline includes this speed. The values here don't.">
					<div class="label"><span class="explained">Plays at</span></div>
					<NumberInput
						:value="template.values.TimeScale"
						:step="0.05"
						:min="0.05"
						unit="times speed"
						@commit="set('speed', template, 'TimeScale', $event)"
					/>
				</div>

				<div v-for="group in groups" :key="group.label">
					<div class="group">{{ group.label }}</div>
					<EffectTexture
						v-if="group.texture"
						:document="document"
						:emitter="row.emitter"
						:processor="group.texture"
					/>
					<EffectValue
						v-for="found in group.fields"
						:key="fieldKey(found)"
						:document="document"
						:found="found"
					/>
				</div>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { editEffect, effectDocument, refreshEffect } from '@/script/modules/EffectDocumentState';
import type { EffectRecord } from '@/script/modules/EffectDocumentState';
import { emitterGroups, fieldsOf } from '@/script/modules/EffectFields';
import type { FoundField } from '@/script/modules/EffectFields';
import { effectRows, processorOf } from '@/script/modules/EffectRows';
import { errorOf, gameplay } from '@/script/modules/Gameplay';
import type { GameplayTarget } from '@/script/modules/Gameplay';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import EffectCurve from './EffectCurve.vue';
import EffectTexture from './EffectTexture.vue';
import EffectValue from './EffectValue.vue';

// Details of the row that is selected in an effect's timeline.
@Component({ components: { ColorPicker, EffectCurve, EffectTexture, EffectValue, NumberInput, SelectMenu } })
export default class EffectDetails extends Vue {
	@Prop({ required: true }) target!: GameplayTarget;

	gameplay = gameplay;
	repeatOptions = [
		{ value: false, label: 'Ends' },
		{ value: true, label: 'Starts again' }
	];

	get document() {
		return effectDocument(this.target);
	}

	get problem() {
		const { use, path } = this.document.target;
		return errorOf(use ? use.item.path : path);
	}

	@Watch('document', { immediate: true })
	@Watch('gameplay.changes')
	refresh() {
		refreshEffect(this.document);
	}

	get row() {
		const { effect, selected } = this.document;
		return (effect && effectRows(effect).find(({ key }) => key === selected)) || null;
	}

	// The key of the row's component, which has the delay.
	get componentKey() {
		return this.row!.key.split('.')[0];
	}

	get template() {
		return this.row!.emitter!.template;
	}

	get light() {
		return this.template.values;
	}

	get groups() {
		const { emitter, light } = this.row!;
		if (!emitter || light) return [];
		return emitterGroups
			.map((group) => ({
				label: group.label,
				fields: fieldsOf(emitter, group),
				texture: group.label === 'Appearance' ? processorOf(emitter, 'UpdateTextureCoordsData') : undefined
			}))
			.filter(({ fields, texture }) => fields.length || texture);
	}

	// By place, so that an input keeps its text when the weapon gets its own records.
	fieldKey({ processor, info }: FoundField) {
		return [this.row!.key, this.row!.emitter!.processors.indexOf(processor), info.field].join();
	}

	set(label: string, record: EffectRecord, field: string, value: unknown) {
		editEffect(this.document, label, [{ record, field, value }]);
	}

	setColour([x, y, z]: number[]) {
		this.set('light color', this.template, 'PointLightColor', { x, y, z });
	}

	// The game reserves room for the particles when it builds the template.
	setCount(value: number) {
		const { template } = this;
		editEffect(this.document, 'particle count', [{ record: template, field: 'MaxCount', value, template }]);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.effect-details {
	padding: 10px 12px;
	overflow-y: auto;
	box-sizing: border-box;
	background-color: #292d32;
	color: #e4e9ef;
}
.title {
	margin-bottom: 8px;
	font-weight: 700;
}
.group {
	margin: 14px 0 2px;
	color: #8d96a0;
}
@include line;
.label {
	flex: 0 0 auto;
	// Gameface keeps a flex-basis in percent when the panel gets narrower.
	width: 40%;
	color: #abb3bd;
}
.range ::v-deep .input {
	width: 58px;
	box-sizing: border-box;
}
.to {
	margin: 0 5px;
}
</style>
