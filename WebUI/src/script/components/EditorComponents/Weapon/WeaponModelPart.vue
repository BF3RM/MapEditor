<template>
	<div>
		<template v-for="item in uses">
			<div :key="item.use" class="row">
				<Picker
					class="grow"
					:label="item.label"
					:current="item.current"
					:value="item.value"
					:options="item.options"
					@open="readWeaponModels"
					@input="choose(item.use, $event)"
				/>
				<div
					v-if="item.changed"
					class="button"
					title="Go back to the original model"
					@click="choose(item.use, '')"
				>
					Restore
				</div>
			</div>
			<div v-if="item.model" :key="item.use + 'materials'" class="link" @click="editMaterials(item.model)">
				Edit materials
			</div>
			<div v-if="item.rigid" :key="item.use + 'rigid'" class="note">
				No part of this model is on a moving joint, so its parts stay still while the weapon fires and reloads.
			</div>
		</template>
		<div v-if="projectile" class="link" @click="document.part = 'ammunition'">Open Ammunition</div>
		<div v-if="document.model.attachments.some((item) => item.otherModel)" class="note">
			Some attachments have no place on this model yet, so they are off.
			<div class="button place" @click="document.part = 'attachments'">Place them</div>
		</div>

		<template v-if="document.model.parts.length">
			<div class="section">Parts of the game's model</div>
			<div
				v-for="part in document.model.parts"
				:key="part.object.instance.guid.toString()"
				class="check"
				:class="{ on: part.shown }"
				@click="showPart(document, part)"
			>
				<div class="box"></div>
				{{ part.label }}
			</div>
		</template>

		<template v-if="unused.length">
			<div class="section">Not used yet</div>
			<div v-for="model in unused" :key="model.id" class="line">
				<div class="label" :title="model.name">{{ model.name }}</div>
				<div v-if="model.use === 'Attachment'" class="grow muted">Pick it as the Model of an attachment</div>
				<SelectMenu
					v-else
					class="grow"
					placeholder="Use as..."
					:options="usesFor(model)"
					@input="chooseModel(document, $event, model.id)"
				/>
				<div class="button" @click="editMaterials(model)">Edit materials</div>
			</div>
		</template>
		<div v-if="!received.length" class="muted text">
			To use your own model, send it from the Weapon panel in Blender while this weapon is open.
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { RefValue } from '@/script/modules/WeaponData';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import Picker from './WeaponAmmunitionPicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import {
	chooseModel,
	importedModel,
	isModelChanged,
	latestModels,
	modelName,
	modelState,
	readWeaponModels,
	receivedModels,
	sameRecord,
	shortName,
	showPart,
	unusedModels,
	weaponModels
} from './WeaponModels';
import type { GameModel, ModelUse, ReceivedModel } from './WeaponModels';
import { editMaterials } from './WeaponMaterials';

const labels: Record<ModelUse, string> = {
	held: 'Held model',
	aiming: 'While aiming',
	otherPlayers: 'Seen by others',
	projectile: 'Projectile'
};

// The option that gives a use back what it has without a choice of its own.
const original = 'original';

// The joint that carries the whole weapon.
const weaponRoot = 'Wep_Root';

// Which model the weapon shows in each view, and the models from Blender that wait for a use.
@Component({ components: { Picker, SelectMenu } })
export default class WeaponModelPart extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	chooseModel = chooseModel;
	readWeaponModels = readWeaponModels;
	showPart = showPart;

	get projectile() {
		return this.document.model!.projectile;
	}

	get received() {
		return receivedModels(this.document);
	}

	get unused() {
		return unusedModels(this.document);
	}

	get uses() {
		return (Object.keys(labels) as ModelUse[])
			.filter((use) => use !== 'projectile' || this.projectile)
			.map((use) => {
				const state = modelState(this.document, use)!;
				const changed = isModelChanged(this.document, use);
				const follows = this.follows(use);
				return {
					use,
					label: labels[use],
					changed: changed && !follows,
					current: follows ? 'Same as held model' : modelName(state.value) || 'Original',
					value: follows || !changed ? original : state.value!.instance.toLowerCase(),
					options: this.optionsFor(use),
					model: follows ? undefined : this.received.find((model) => sameRecord(model, state.value)),
					rigid: use !== 'projectile' && !follows && this.isRigid(state.value)
				};
			});
	}

	mounted() {
		if (!weaponModels.imported) readWeaponModels();
	}

	// Aiming and other players show a new held model until the author chooses another.
	follows(use: ModelUse) {
		if (use !== 'aiming' && use !== 'otherPlayers') return false;
		const held = modelState(this.document, 'held')!;
		return isModelChanged(this.document, 'held') && sameRecord(modelState(this.document, use)!.value, held.value);
	}

	isRigid(mesh: RefValue | null) {
		const model = importedModel(mesh);
		return !!model && model.joints.every((joint) => joint === weaponRoot);
	}

	optionsFor(use: ModelUse): PickerOption[] | null {
		if (!weaponModels.imported) return null;
		const state = modelState(this.document, use)!;
		const usesHeld = (use === 'aiming' || use === 'otherPlayers') && isModelChanged(this.document, 'held');
		const first = usesHeld ? 'Same as held model' : (modelName(state.original) || 'Original') + ' (original)';
		const received = receivedModels(this.document);
		const own = latestModels(use === 'projectile' ? 'Projectile' : 'Held').map((model) => ({
			key: model.instance.toLowerCase(),
			label: model.name,
			detail: received.some((item) => item.id === model.id) ? 'From Blender' : 'From Blender, other weapon'
		}));
		// The files of a first person model are loaded only with its own weapon.
		const originals = (['held', 'aiming'] as ModelUse[]).map((item) => modelState(this.document, item)!.original);
		const fits = (model: GameModel) =>
			use === 'otherPlayers' ? model.fields.Mesh3p : originals.some((mesh) => sameRecord(model, mesh));
		const game = (use === 'projectile' ? [] : weaponModels.game)
			.filter((model) => fits(model) && (usesHeld || !sameRecord(model, state.original)))
			.map((model) => ({
				key: model.instance.toLowerCase(),
				label: shortName(model.name),
				title: model.name
			}));
		return [{ key: original, label: first }, ...own, ...game];
	}

	editMaterials(model: ReceivedModel) {
		editMaterials(this.document, model.id, model.key);
	}

	usesFor(model: { use: string }) {
		return (Object.keys(labels) as ModelUse[])
			.filter((use) => (use === 'projectile') === (model.use === 'Projectile'))
			.map((value) => ({ value, label: labels[value] }));
	}

	choose(use: ModelUse, key: string) {
		if (!key || key === original) {
			chooseModel(this.document, use);
			return;
		}
		const isIt = (model: { instance: string }) => model.instance.toLowerCase() === key;
		const { imported, game } = weaponModels;
		const model = imported!.find(isIt)?.id || game.find(isIt);
		chooseModel(
			this.document,
			use,
			typeof model === 'string' ? model : model && { partition: model.partition, instance: model.instance }
		);
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

.row,
.line {
	display: flex;
	align-items: flex-start;
}
.row .button {
	margin: 2px 0 0 6px;
}
.line {
	align-items: center;
	min-height: 28px;
}
.label {
	flex: 0 0 40%;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.section {
	margin: 8px 0 2px;
	font-weight: 700;
}
.check {
	display: flex;
	align-items: center;
	padding: 4px 0;
	cursor: pointer;
}
.box {
	width: 11px;
	height: 11px;
	margin-right: 10px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
@include link;
.place {
	margin-top: 6px;
}
.text {
	margin-top: 8px;
	line-height: 17px;
}
</style>
