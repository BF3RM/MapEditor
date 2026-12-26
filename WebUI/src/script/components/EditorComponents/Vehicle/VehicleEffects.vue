<template>
	<div>
		<div class="section">Effects</div>
		<EffectRow
			v-for="row in rows"
			:key="row.key"
			:label="row.label"
			:effect="row.effect"
			:near="row.near"
			:play-key="row.key"
			:changed="row.changed"
			:removable="row.isPart"
			:movable="row.isPart"
			:editable="editable"
			:open="placed === row.key"
			@choose="holder.edit(row.owner, row.field, $event)"
			@play="play(row)"
			@restore="restore(row)"
			@remove="remove(row.owner, 'Remove the exhaust')"
			@edit="edit(row)"
			@move="place(row.key)"
		>
			<VehiclePosition
				v-if="placed === row.key"
				:key="row.key"
				:document="document"
				:part="row.owner"
				:visible="visible"
			/>
			<EffectPreview
				v-if="previewed === row.key && row.effect"
				ref="preview"
				:effect="row.effect"
				:play-key="row.key"
				:visible="visible"
			/>
		</EffectRow>
		<Picker
			v-if="hasEngine"
			class="add"
			label=""
			current="Add an exhaust..."
			:options="allEffects"
			@open="readEffects"
			@input="addExhaust"
		/>

		<div class="section">Lights</div>
		<div v-for="(light, i) in lights" :key="i" class="light">
			<strong>{{ light.label }}</strong>
			<div class="line">
				<div class="label">Is on</div>
				<SelectMenu
					class="grow"
					:value="light.isAlwaysOn"
					:options="lightTimes"
					@input="setLightOn(light, $event)"
				/>
			</div>
			<div class="line">
				<div class="label">Color</div>
				<ColorPicker :value="light.colour" @change="setColour(light, $event)" />
				<span
					v-if="light.isRecoloured"
					class="link recoloured"
					@click="restore({ owner: light.light, field: 'Color' })"
				>
					Restore
				</span>
			</div>
			<VehicleSettingRow
				v-for="setting in light.settings"
				:key="setting.label"
				:document="document"
				:setting="setting"
			/>
			<div class="line">
				<span class="link" @click="remove(light.part, 'Remove the light')">Remove</span>
				<span class="link" @click="place('light ' + i)">
					{{ placed === 'light ' + i ? 'Close position' : 'Position' }}
				</span>
			</div>
			<VehiclePosition
				v-if="placed === 'light ' + i"
				:document="document"
				:part="light.part"
				:is-turned="true"
				:visible="visible"
			/>
		</div>
		<div class="line">
			<div class="button" title="A cone that lights the ground ahead" @click="addLight('headlight')">
				Add a headlight
			</div>
			<div class="button" title="A light that shines in all directions" @click="addLight('lamp')">Add a lamp</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { fieldState, itemArgs, recordOf, runOp } from '@/script/modules/Gameplay';
import type { OpReply, RecordRef } from '@/script/modules/Gameplay';
import { currentValue, guidOf, referenceAt, referenceTo, targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { editVehicle, refreshVehicle } from '@/script/modules/VehicleDocumentState';
import type { VehicleDocumentState } from '@/script/modules/VehicleDocumentState';
import { recordsOf } from '@/script/modules/VehicleModel';
import EffectPreview from '../Gameplay/EffectPreview.vue';
import EffectRow from '../Gameplay/EffectRow.vue';
import {
	canEditEffects,
	effectOptions,
	loadedEffects,
	nameOf,
	openEffect,
	playEffect,
	restoreEffect
} from '../Gameplay/Effects';
import type { EffectHolder, LoadedEffect } from '../Gameplay/Effects';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import { fromMatrix, matrixOf } from '../Weapon/WeaponAttachments';
import { engineEffects, explosionEffect, lightSettings, lightsOf, placeOf, turnedRound } from './VehicleEffects';
import type { VehicleEffect, VehicleLight } from './VehicleEffects';
import VehiclePosition from './VehiclePosition.vue';
import VehicleSettingRow from './VehicleSettingRow.vue';

interface Row extends VehicleEffect {
	key: string;
	effect: RefValue | null;
	near: string;
	changed: boolean;
}

// Where a new part is until the author moves it.
const straight = { right: 0, turn: 0, tilt: 0, roll: 0 };
const places = {
	exhaust: { ...straight, forward: -250, up: 60 },
	headlight: { ...straight, forward: 250, up: 100 },
	lamp: { ...straight, forward: 0, up: 250 }
};

// The exhausts, the explosion and the lights of a vehicle.
@Component({
	components: { ColorPicker, EffectPreview, EffectRow, Picker, SelectMenu, VehiclePosition, VehicleSettingRow }
})
export default class VehicleEffects extends Vue {
	@Prop({ required: true }) document!: VehicleDocumentState;
	@Prop({ default: false }) visible!: boolean;

	lightTimes = [
		{ value: false, label: 'With a driver' },
		{ value: true, label: 'Always' }
	];
	// The key of the row whose position is open.
	placed = '';
	// The key of the row whose preview is open.
	previewed = '';
	effects: readonly LoadedEffect[] = Object.freeze(loadedEffects());

	readEffects() {
		this.effects = Object.freeze(loadedEffects());
	}

	get holder(): EffectHolder {
		const { document } = this;
		return {
			row: document.asset.row,
			edit: (owner, field, value) => editVehicle(document, [{ owner, field, value }], 'an effect'),
			showHandle: (handle) => (document.handle = handle)
		};
	}

	get model() {
		return this.document.model!;
	}

	get hasEngine() {
		return recordsOf(this.model.records, 'EngineComponentData').length > 0;
	}

	get rows(): Row[] {
		const explosion = explosionEffect(this.model);
		return [...engineEffects(this.model), ...(explosion ? [explosion] : [])].map((row, i) => {
			const { owner, field } = row;
			const { stock, changed } = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
			const near = stock ? nameOf(this.effects, stock as RefValue) : '';
			return { ...row, key: 'effect ' + i, effect: referenceAt(owner, field), near, changed };
		});
	}

	get allEffects() {
		return effectOptions([...this.effects], this.rows[0]?.near || '');
	}

	get lights() {
		return lightsOf(this.model).map((light) => {
			const { x, y, z } = currentValue(light.light, 'Color') as { x: number; y: number; z: number };
			const { changed } = fieldState(targetOf(light.light, 'Color'), valueAt(light.light.instance, 'Color'));
			return { ...light, colour: [x, y, z], isRecoloured: changed, settings: lightSettings(light) };
		});
	}

	get editable() {
		return canEditEffects(this.document.asset.row);
	}

	// The old position takes its handle away, so it goes first.
	async place(key: string) {
		const next = this.placed === key ? '' : key;
		this.placed = '';
		await this.$nextTick();
		this.placed = next;
	}

	play(row: Row) {
		if (row.isPart) {
			const { partition, instance } = this.document.asset.row;
			const asset = { partition, instance };
			playEffect(row.key, { effect: row.effect!, where: 'weapon', asset, transform: placeOf(row.owner) });
		} else if (this.previewed === row.key) (this.$refs.preview as EffectPreview[])[0].play();
		else this.previewed = row.key;
	}

	restore({ owner, field }: Pick<Row, 'owner' | 'field'>) {
		return restoreEffect(this.holder, owner, field);
	}

	edit({ owner, field, label, effect }: Row) {
		openEffect(this.holder, label, effect!, { target: referenceTo(owner), field });
	}

	async run(name: string, op: string, args: Record<string, unknown>) {
		try {
			const reply = await runOp<OpReply & { part?: RecordRef }>(name, op, {
				...itemArgs(this.document.asset.row),
				...args
			});
			await refreshVehicle(this.document);
			return reply.part;
		} catch {
			// The document shows the refusal.
			return undefined;
		}
	}

	async addExhaust(choice: string) {
		const transform = fromMatrix(matrixOf(places.exhaust));
		const part = await this.run('Add an exhaust', 'addExhaust', { effect: recordOf(choice), transform });
		if (part) this.place(this.rows.find(({ owner }) => guidOf(owner) === part.instance)!.key);
	}

	async addLight(lightKind: 'headlight' | 'lamp') {
		const transform = turnedRound(fromMatrix(matrixOf(places[lightKind])));
		const part = await this.run('Add a ' + lightKind, 'addLight', { lightKind, transform });
		if (part) this.place('light ' + this.lights.findIndex((light) => guidOf(light.part) === part.instance));
	}

	remove(part: Owner, name: string) {
		this.placed = '';
		return this.run(name, 'removeVehicleEffect', { part: referenceTo(part) });
	}

	setLightOn({ light }: VehicleLight, isOn: boolean) {
		return this.run('Change when the light is on', 'setLightOn', { light: referenceTo(light), isOn });
	}

	setColour({ light }: VehicleLight, [x, y, z]: number[]) {
		return editVehicle(this.document, [{ owner: light, field: 'Color', value: { x, y, z } }], 'the color');
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import './details';

@include label;
.add ::v-deep .label {
	flex-basis: 0;
}
.light {
	margin-bottom: 10px;
}
.link {
	margin-right: 12px;
}
.recoloured {
	margin-left: 12px;
}
.button {
	margin-right: 6px;
}
</style>
