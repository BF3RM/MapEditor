<template>
	<div>
		<template v-if="making">
			<div class="line">
				<div class="link" @click="choose">Attachments of other weapons</div>
			</div>
			<div class="section">New attachment</div>
			<div class="line">
				<div class="label">Name</div>
				<InputPlaceholder :value="making.name" text="Name of the new attachment">
					<input ref="name" v-model="making.name" class="text-input grow" @keydown.enter="create" />
				</InputPlaceholder>
			</div>
			<div
				v-for="type in types"
				:key="type"
				class="kind"
				:class="{ on: making.type === type }"
				@click="pickType(type)"
			>
				<strong>{{ type }}</strong>
				<div class="muted">{{ typeSummaries[type] }}</div>
			</div>
			<div class="line">
				<div class="label">Start from</div>
				<SelectMenu class="grow" :value="making.copyOf" :options="starts" @input="making.copyOf = $event" />
			</div>
			<div v-if="!making.copyOf" class="line">
				<div class="label">Model</div>
				<SelectMenu class="grow" :value="making.model" :options="models" @input="making.model = $event" />
			</div>
			<div class="line buttons">
				<div class="button" @click="making = null">Cancel</div>
				<div class="button primary" :class="{ off: !making.name.trim() || busy }" @click="create">Create</div>
			</div>
		</template>

		<template v-else-if="choosing">
			<div class="line">
				<div class="link" @click="choosing = false">All attachments</div>
			</div>
			<div class="section">Add attachment</div>
			<div class="line buttons">
				<div class="button" @click="start">New attachment</div>
				<div class="muted">or one of another weapon:</div>
			</div>
			<WeaponAttachmentPicker :document="document" :busy="busy" @pick="take" />
		</template>

		<template v-else-if="open">
			<div class="line">
				<div class="link grow" @click="close">All attachments</div>
				<div
					v-if="!open.isAlwaysOn"
					class="button"
					:class="{ on: isPreviewed(open) }"
					@click="togglePreview(document, open)"
				>
					Preview
				</div>
			</div>
			<div class="line">
				<div class="label">Name</div>
				<input
					v-if="open.custom"
					ref="rename"
					class="text-input grow"
					:value="open.label"
					@keydown.enter="$event.target.blur()"
					@blur="rename"
				/>
				<div v-else class="grow">{{ open.label }}</div>
			</div>
			<div class="line">
				<div class="label">Type</div>
				<div class="grow">{{ open.isAlwaysOn ? 'Always on the weapon' : open.slot }}</div>
			</div>
			<div class="line">
				<div class="label">Model</div>
				<SelectMenu
					v-if="open.custom"
					class="grow"
					:value="openModel"
					:options="models"
					@input="run('Change model of ' + open.label, 'setAttachmentModel', { model: modelOf($event) })"
				/>
				<div v-else class="grow">{{ open.objects.length ? open.label : 'None' }}</div>
			</div>
			<div v-if="openImported" class="line">
				<div class="link" @click="editMaterials(document, openImported.id, openImported.key)">
					Edit materials
				</div>
			</div>
			<div v-if="open.otherModel" class="note">
				Off because it was placed for another model. Move it, or keep it where it is.
				<div class="line fix">
					<div class="button" @click="place([])">Keep it here</div>
				</div>
			</div>

			<template v-if="movable.length">
				<div class="section texts">
					<div>Position</div>
					<div class="muted hint">or drag it in the viewport</div>
				</div>
				<WeaponAttachmentValue
					v-for="field in placeFields"
					:key="field.key"
					:label="field.label"
					:unit="field.unit"
					:step="field.step"
					:min="field.min"
					:max="field.max"
					:value="placement[field.key]"
					@drag="drag({ [field.key]: $event })"
					@commit="drop({ [field.key]: $event })"
					@cancel="cancelDrag"
				/>
			</template>
			<div v-else-if="open.objects.length" class="muted source">
				Its model follows the bones of the weapon, so it has no position of its own.
			</div>

			<div v-if="refusal" class="note">{{ refusal }}</div>
			<WeaponSight
				v-if="open.slot === 'Sight' && open.objects.length && model.aiming"
				:key="openId"
				:document="document"
				:attachment="open"
			/>

			<div class="section">What it changes</div>
			<WeaponAttachmentOwn :document="document" :attachment="open" />
			<WeaponAmmunitionPicker
				v-if="round !== null"
				label="Ammunition"
				:current="roundName"
				:value="round"
				:options="rounds"
				@open="readAmmunition"
				@input="setRound"
			/>
			<WeaponAttachmentValue
				v-if="zoomLevel"
				label="Aimed view, world"
				unit="deg"
				:detail="magnification"
				:step="1"
				:min="1"
				:max="120"
				:value="fieldOfView"
				:was="ownFieldOfView === undefined ? undefined : Math.round(ownFieldOfView * 100) / 100 + ' deg'"
				@commit="setZoom"
				@restore="removeModifier('WeaponAimingSimulationModifier')"
			/>
			<WeaponAttachmentValue
				v-for="item in changes"
				:key="item.change.id"
				:label="item.change.label"
				:unit="item.change.unit"
				:step="item.change.step || 1"
				:min="item.change.min"
				:max="item.change.max"
				:integer="item.change.kind === 'int'"
				:flag="item.change.kind === 'bool'"
				:special="item.change.special"
				:value="shown(item.change, item.value)"
				:was="ownValue(item.change)"
				:note="item.mixed ? 'Different by stance. A new value sets all of them.' : ''"
				@commit="setChange(item.change, $event)"
				@restore="removeChange(item.change)"
			/>
			<SelectMenu
				v-if="addable.length"
				class="add"
				placeholder="Add a change..."
				:options="addable"
				@input="addChange"
			/>
			<template v-if="open.custom">
				<div class="section">In the deployment screen</div>
				<div class="line">
					<div class="label">Description</div>
					<TextInput
						class="text-input grow"
						:value="open.menu.description || ''"
						:placeholder="unset"
						@commit="setMenu({ description: $event })"
					/>
				</div>
				<FilePicker
					label="Picture"
					folder="images"
					:current="pictureName"
					:value="open.menu.image ? '' : open.menu.picture ? open.menu.picture.instance : 'source'"
					:before="[{ key: 'source', label: unset }]"
					:after="pictures"
					@input="setMenu({ picture: refOf($event), image: undefined })"
					@file="setMenu({ picture: undefined, image: $event })"
				/>
				<div v-if="open.menu.image" class="muted source">Only the built mod shows this file.</div>
				<div v-else-if="open.isBlank" class="muted source">
					The game shows it four times as wide as high, such as a PNG of 512 x 128.
				</div>
				<div class="line buttons">
					<div class="button" @click="remove">Remove attachment</div>
				</div>
			</template>
		</template>

		<template v-else>
			<template v-if="fixed">
				<div class="section">Always on this weapon</div>
				<div class="attachment">
					<div class="grow name" @click="openAttachment(fixed)">
						<div>{{ fixed.label }}</div>
						<div class="muted">{{ describeAttachment(fixed) }}</div>
					</div>
				</div>
				<div class="section">Players can choose</div>
			</template>
			<div v-if="!listed.length" class="muted">
				{{ fixed ? 'No other attachments.' : 'This weapon has no attachments.' }}
			</div>
			<div v-if="unplaced" class="note">
				{{ unplaced === 1 ? '1 attachment is' : unplaced + ' attachments are' }} off because the weapon has
				another model. Open one to place it.
				<div class="line fix">
					<div class="button" @click="run('Leave attachments off', 'leaveAttachmentsOff')">
						Leave them off
					</div>
				</div>
			</div>
			<div v-for="item in listed" :key="attachmentId(item)" class="attachment">
				<div class="check" :class="{ on: item.allowed }" @click="allow(item)">
					<div class="box"></div>
				</div>
				<div class="grow name" @click="openAttachment(item)">
					<div class="texts">
						<div>{{ item.label }}</div>
						<div class="muted hint">{{ item.slot }}</div>
					</div>
					<div class="muted">
						{{ item.otherModel ? 'Off: placed for another model' : describeAttachment(item) }}
					</div>
				</div>
				<div
					v-if="!item.isAlwaysOn"
					class="button"
					:class="{ on: isPreviewed(item) }"
					@click="togglePreview(document, item)"
				>
					Preview
				</div>
			</div>
			<div class="line buttons">
				<div class="button" @click="choose">Add attachment</div>
				<div
					v-if="listed.some((item) => item.allowed)"
					class="button"
					:class="{ off: busy }"
					@click="run('Turn off all attachments', 'turnOffAttachments')"
				>
					Turn off all
				</div>
			</div>
			<div v-if="listed.length" class="muted source">
				Players can pick the ticked attachments, one of each type. Preview only changes this view.
			</div>

			<template v-if="listed.length">
				<div class="section">What players start with</div>
				<div v-for="slot in chosenSlots" :key="slot.label" class="line">
					<div class="label">{{ slot.label }}</div>
					<SelectMenu
						class="grow"
						:value="slot.choices[0].instance"
						:options="slot.choices.map((choice) => ({ value: choice.instance, label: choice.label }))"
						@input="setFirst(slot, $event)"
					/>
				</div>
				<div v-if="chosenSlots.length" class="muted source">
					For players who never chose. They get the next one while they have not unlocked it. The game lets
					players choose attachments for the primary weapon only.
				</div>
				<div class="line">
					<div class="label">Always on the weapon</div>
					<SelectMenu
						class="grow"
						:value="alwaysOn ? attachmentId(alwaysOn) : ''"
						:options="extras"
						@input="setExtra"
					/>
				</div>
				<div class="muted source">
					Every player has it, also with a pistol or another weapon that is not the primary one.
				</div>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import TextInput from '@/script/components/widgets/TextInput.vue';
import type { MoveHandle, Placement } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import type { EditMerge } from '@/script/commands/ServerEditCommand';
import { runOp, showWaiting, weaponArgs } from '@/script/modules/Gameplay';
import type { OpReply, RecordRef } from '@/script/modules/Gameplay';
import { currentValue, referenceTo } from '@/script/modules/GameplayRecords';
import type { RefValue } from '@/script/modules/GameplayRecords';
import { firesBlueprint } from '@/script/modules/WeaponData';
import type { Attachment, AttachmentMenu, AttachmentSlot } from '@/script/modules/WeaponData';
import { signals } from '@/script/modules/Signals';
import { attachmentId, refreshWeapon, togglePreview } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import {
	attachmentChanges,
	describeAttachment,
	formatChange,
	modelKey,
	modifierOf,
	readChange
} from './AttachmentChanges';
import type { AttachmentChange } from './AttachmentChanges';
import FilePicker from './AuthorFilePicker.vue';
import { ammunition, readAmmunition } from '@/script/modules/Ammunition';
import WeaponAmmunitionPicker from './WeaponAmmunitionPicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { dragged, movableObjects, moveObjects, placeHandle, placementOf, storedPlacementOf } from './WeaponAttachments';
import WeaponAttachmentOwn from './WeaponAttachmentOwn.vue';
import WeaponAttachmentPicker from './WeaponAttachmentPicker.vue';
import type { OtherAttachment } from './WeaponAttachmentPicker.vue';
import WeaponAttachmentValue from './WeaponAttachmentValue.vue';
import { editMaterials } from './WeaponMaterials';
import { importedModel, modelsFor } from './WeaponModels';
import { aimAt, eyeOf, magnificationOf, reticleOf, sightHeight } from './WeaponSight';
import type { Look } from './WeaponSight';
import WeaponSight from './WeaponSight.vue';

const position = { step: 0.1, min: -150, max: 150, unit: 'cm' };
const angle = { step: 1, min: -180, max: 180, unit: 'deg' };

const typeSummaries: Record<string, string> = {
	Sight: 'Sits on top and changes the zoom.',
	Accessory: 'Such as a foregrip, a bipod or a laser.',
	Barrel: 'Fits on the muzzle, such as a suppressor.',
	Ammunition: 'Makes the weapon fire something else.',
	Camouflage: 'Changes how the weapon looks.'
};

const optionOf = (item: Attachment) => ({ value: attachmentId(item), label: item.label });

// The attachments a weapon offers, and one of them opened for editing.
@Component({
	components: {
		FilePicker,
		InputPlaceholder,
		SelectMenu,
		TextInput,
		WeaponAmmunitionPicker,
		WeaponAttachmentOwn,
		WeaponAttachmentPicker,
		WeaponAttachmentValue,
		WeaponSight
	}
})
export default class WeaponAttachments extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	attachmentId = attachmentId;
	describeAttachment = describeAttachment;
	editMaterials = editMaterials;
	readAmmunition = readAmmunition;
	togglePreview = togglePreview;
	typeSummaries = typeSummaries;

	choosing = false;
	making: { name: string; type: string; copyOf: string; model: string } | null = null;
	busy = false;
	// The open sight is a new one of another weapon that still needs its aim, how the soldier will look through it, and why
	// he cannot.
	needsAim = false;
	newLook: Partial<Look> | null = null;
	refusal = '';
	// Changes that the author added and that have the weapon's own value.
	added: string[] = [];

	placeFields: { key: keyof Placement; label: string; unit: string; step: number; min: number; max: number }[] = [
		{ ...position, key: 'forward', label: 'Forward' },
		{ ...position, key: 'up', label: 'Up' },
		{ ...position, key: 'right', label: 'Right' },
		{ ...angle, key: 'turn', label: 'Turn' },
		{ ...angle, key: 'tilt', label: 'Tilt' },
		{ ...angle, key: 'roll', label: 'Roll' }
	];

	get model() {
		return this.document.model!;
	}

	get attachments() {
		return this.model.attachments;
	}

	get openId() {
		return this.document.openAttachment;
	}

	set openId(id: string) {
		this.document.openAttachment = id;
	}

	created() {
		this.openId = '';
	}

	// The author's own come first.
	get listed() {
		const listed = this.attachments.filter((item) => item.part);
		return listed.filter((item) => item.custom).concat(listed.filter((item) => !item.custom));
	}

	get alwaysOn() {
		return this.attachments.find((item) => item.isAlwaysOn);
	}

	// The one that comes with the weapon and that players cannot choose, such as the suppressor of the M9 SUPP.
	get fixed() {
		return this.attachments.find((item) => !item.part);
	}

	// The types the weapon can have. A weapon without a list for one gets it with the first attachment.
	get types() {
		const labels = this.model.slots.map((slot) => slot.label);
		const barrels = labels.includes('Ammunition') ? 'Ammunition' : 'Barrel';
		return ['Sight', 'Accessory', barrels].concat(labels.includes('Camouflage') ? 'Camouflage' : []);
	}

	get chosenSlots() {
		return this.model.slots.filter((slot) => slot.choices.length > 1);
	}

	get extras(): SelectOption[] {
		return [{ value: '', label: 'Nothing' }].concat(this.attachments.map(optionOf));
	}

	get open() {
		return this.attachments.find((item) => attachmentId(item) === this.openId);
	}

	// One entry for each model that an attachment of the weapon has.
	get models(): SelectOption[] {
		const seen = new Set<string>();
		const own = this.attachments.filter((item) => {
			const key = modelKey(item);
			if (!key || seen.has(key)) return false;
			seen.add(key);
			return true;
		});
		return [{ value: '', label: 'None' }].concat(
			this.imported.map((model) => ({
				value: model.instance,
				label: `${model.name} (Blender${model.from && ', ' + model.from})`
			})),
			own.map(optionOf)
		);
	}

	get imported() {
		return modelsFor(this.document, 'Attachment');
	}

	// The model from Blender that the open attachment shows.
	get openImported() {
		const object = this.open!.objects[0];
		return object && importedModel(currentValue(object, 'Asset1p') as RefValue | null);
	}

	get pictures(): PickerOption[] {
		return this.attachments
			.filter((item) => !item.custom)
			.map((item) => ({ key: attachmentId(item), label: item.label }));
	}

	get pictureName() {
		const { picture, image } = this.open!.menu;
		if (image) return typeof image === 'string' ? image : image.name;
		return this.pictures.find((item) => item.key === picture?.instance)?.label || this.unset;
	}

	// What the deployment screen shows without a description or a picture.
	get unset() {
		return this.open!.isBlank ? 'None' : 'Same as the original';
	}

	get unplaced() {
		return this.attachments.filter((item) => item.otherModel).length;
	}

	get openModel() {
		const imported = this.openImported;
		if (imported) {
			const versions = this.imported.filter((model) => model.key === imported.key);
			return (versions.find((model) => model.id === imported.id) || versions[0])?.instance || '';
		}
		const key = modelKey(this.open!);
		const same = this.attachments.find((item) => key && modelKey(item) === key);
		return same ? attachmentId(same) : '';
	}

	get starts(): SelectOption[] {
		const same = this.attachments.filter((item) => item.slot === this.making!.type);
		return [{ value: '', label: 'Nothing' }].concat(same.map(optionOf));
	}

	get movable() {
		return movableObjects(this.open!);
	}

	get placement() {
		return placementOf(this.movable);
	}

	get changes() {
		return attachmentChanges.flatMap((change) => {
			const reading = readChange(this.open!, change);
			if (reading) return [{ change, ...reading }];
			return this.added.includes(change.id) ? [{ change, value: change.unchanged!, mixed: false }] : [];
		});
	}

	// The projectile a round attachment fires, '' for none of its own. null when the weapon ignores a replacement:
	// its shot names a projectile blueprint, or the attachment brings its own firing settings.
	get round() {
		const { primary } = this.model;
		if (modifierOf(this.open!, 'WeaponFiringDataModifier') || !primary || firesBlueprint(primary)) return null;
		const modifier = modifierOf(this.open!, 'WeaponProjectileModifier');
		if (!modifier) return this.added.includes('round') ? '' : null;
		return (currentValue(modifier, 'ProjectileData') as RefValue).instance.toLowerCase();
	}

	get rounds(): PickerOption[] | null {
		return (
			ammunition.rounds &&
			ammunition.rounds.map((row) => ({
				key: (row.data || row.instance).toLowerCase(),
				label: row.name,
				title: row.path
			}))
		);
	}

	get roundName() {
		if (!this.round) return "The weapon's own";
		return this.rounds?.find((option) => option.key === this.round)?.label || 'Its own ammunition';
	}

	get zoomLevel() {
		return this.open?.zoomLevel || null;
	}

	get fieldOfView() {
		return currentValue(this.zoomLevel!, 'FieldOfView') as number;
	}

	get ownFieldOfView() {
		const level = this.model.zoomLevels[this.model.zoomLevels.length - 1];
		return level && (currentValue(level, 'FieldOfView') as number);
	}

	// Nothing for a sight that does not magnify.
	get magnification() {
		const { fieldOfView, ownFieldOfView } = this;
		if (ownFieldOfView === undefined || fieldOfView >= ownFieldOfView) return '';
		return Math.round(magnificationOf(fieldOfView) * 10) / 10 + 'x';
	}

	get addable(): SelectOption[] {
		const used = this.changes.map((item) => item.change);
		const options = attachmentChanges
			.filter((change) => !used.includes(change) && !(change.kind === 'bool' && change.base(this.model)))
			.map((change) => ({ value: change.id, label: change.label }));
		if (!this.zoomLevel && this.model.aiming) options.unshift({ value: 'zoom', label: 'Aimed view, world' });
		const firing = modifierOf(this.open!, 'WeaponFiringDataModifier');
		if (this.round === null && !firing) options.push({ value: 'round', label: 'Ammunition' });
		return options;
	}

	isPreviewed(item: Attachment) {
		return item.isAlwaysOn || this.document.previewed.includes(attachmentId(item));
	}

	refOf(id: string): RecordRef | undefined {
		const item = this.attachments.find((other) => attachmentId(other) === id);
		return item && referenceTo(item.unlock);
	}

	// What the server takes for an entry of models.
	modelOf(id: string) {
		const imported = this.imported.find((model) => model.instance === id);
		return imported ? { imported: imported.id } : this.refOf(id);
	}

	// Runs an op on the open attachment, or on the one in args. The document shows a refusal.
	async run(name: string, op: string, args: Record<string, unknown> = {}, merge?: EditMerge) {
		const { row } = this.document.asset;
		const unlock = this.open && referenceTo(this.open.unlock);
		this.busy = true;
		try {
			const opArgs = { ...weaponArgs(row), unlock, ...args };
			return await runOp<OpReply & { unlock?: RecordRef }>(name, op, opArgs, undefined, merge);
		} catch {
			return null;
		} finally {
			this.busy = false;
		}
	}

	allow(item: Attachment) {
		const name = (item.allowed ? 'Turn off ' : 'Turn on ') + item.label;
		this.run(name, 'allowAttachment', { unlock: referenceTo(item.unlock), allowed: !item.allowed });
	}

	openAttachment(item: Attachment) {
		this.openId = attachmentId(item);
		this.needsAim = false;
		this.refusal = '';
		this.added = [];
		if (!this.isPreviewed(item)) togglePreview(this.document, item);
	}

	close() {
		this.openId = '';
	}

	choose() {
		this.making = null;
		this.choosing = true;
	}

	start() {
		this.making = { name: '', type: this.types[0], copyOf: '', model: '' };
		this.$nextTick(() => (this.$refs.name as HTMLInputElement)?.focus());
	}

	pickType(type: string) {
		this.making!.type = type;
		this.making!.copyOf = '';
	}

	async create() {
		const { name, type, copyOf, model } = this.making!;
		if (!name.trim() || this.busy) return;
		await this.add(name.trim(), {
			type,
			copyOf: this.refOf(copyOf),
			model: copyOf ? undefined : this.modelOf(model)
		});
	}

	take(row: OtherAttachment) {
		if (this.busy) return;
		const names = this.attachments.map((item) => item.label.toLowerCase());
		let name = row.label;
		for (let i = 2; names.includes(name.toLowerCase()); i++) name = `${row.label} ${i}`;
		return this.add(name, { type: row.type, copyOf: row.unlock, from: row.weapon });
	}

	// The aim of a new sight is in the History entry that adds it.
	addKey(name: string) {
		return 'add ' + this.document.asset.row.path + '/' + name;
	}

	async add(name: string, args: Record<string, unknown>) {
		const merge = { key: this.addKey(name) };
		const reply = await this.run('Add ' + name, 'createAttachment', { name, ...args }, merge);
		if (!reply?.unlock) return;
		this.making = null;
		this.choosing = false;
		this.openId = reply.unlock.instance;
		this.refusal = '';
		this.newLook = null;
		this.needsAim = !!args.from && args.type === 'Sight';
	}

	setFirst(slot: AttachmentSlot, instance: string) {
		const choice = slot.choices.find((item) => item.instance === instance)!;
		return this.run('Start with ' + choice.label, 'firstAttachment', {
			unlock: { partition: choice.partition, instance }
		});
	}

	setExtra(instance: string) {
		const { label } = this.extras.find((option) => option.value === instance)!;
		const weapon = this.document.asset.row.unlock;
		return this.run('Always have ' + label, 'extraAttachment', { weapon, unlock: this.refOf(instance) });
	}

	setMenu(text: AttachmentMenu) {
		return this.run('Edit the menu text of ' + this.open!.label, 'attachmentMenu', { ...this.open!.menu, ...text });
	}

	// The new attachment is in the model once its records are read.
	@Watch('open')
	opened(item: Attachment | undefined) {
		if (item?.custom && !this.isPreviewed(item)) togglePreview(this.document, item);
	}

	// On a weapon with other sights a new one comes with its aim. An own reticle is still on the eye line of the other
	// weapon then.
	get unaimed() {
		if (!this.open || !this.needsAim) return null;
		return !this.hasAim(this.open) || reticleOf(this.document, this.open) ? this.open : null;
	}

	hasAim(item: Attachment) {
		return !!modifierOf(item, 'WeaponAnimationConfigurationModifier');
	}

	@Watch('unaimed')
	async showAim(sight: Attachment | null) {
		if (!sight) return;
		signals.showAiming.emit(this.document);
		if (this.hasAim(sight)) {
			this.newLook = {};
			return;
		}
		const up = await sightHeight(sight);
		if (up !== null) this.newLook = { up };
	}

	// The new sight, once the preview has sent where the aiming soldier's eye is.
	get aimable() {
		return this.newLook && eyeOf(this.document) ? this.unaimed : null;
	}

	@Watch('aimable')
	async aim(sight: Attachment | null) {
		if (!sight) return;
		this.needsAim = false;
		const merge = { key: this.addKey(sight.label), late: true };
		this.refusal = await aimAt(this.document, sight, this.newLook!, merge);
	}

	async rename() {
		const input = this.$refs.rename as HTMLInputElement;
		const name = input.value.trim();
		if (!this.open || name === this.open.label) return;
		if (name) await this.run('Rename ' + this.open.label, 'renameAttachment', { name });
		if (this.open) input.value = this.open.label;
	}

	async remove() {
		const id = this.openId;
		if (!(await this.run('Remove ' + this.open!.label, 'removeAttachment'))) return;
		this.document.previewed = this.document.previewed.filter((other) => other !== id);
		this.close();
	}

	get handle(): MoveHandle | null {
		if (!this.visible || !this.open || !this.movable.length) return null;
		return { placement: this.placement, drag: this.drag, drop: this.drop, cancel: this.cancelDrag };
	}

	@Watch('handle', { immediate: true })
	showHandle(handle: MoveHandle | null) {
		placeHandle(this.document, handle);
	}

	drag(change: Partial<Placement>) {
		const moved = moveObjects(this.movable, { ...storedPlacementOf(this.movable), ...change });
		dragged.transforms = Object.fromEntries(moved.map(({ object, transform }) => [object.instance, transform]));
	}

	drop(change: Partial<Placement>) {
		const objects = moveObjects(this.movable, { ...storedPlacementOf(this.movable), ...change });
		this.place(objects);
		this.cancelDrag();
	}

	cancelDrag() {
		dragged.transforms = {};
	}

	place(objects: ReturnType<typeof moveObjects>) {
		const edits = objects.map(({ object, transform }) => ({
			...object,
			field: 'Transform',
			value: transform,
			scope: 'weapon' as const
		}));
		return showWaiting(edits, async () => {
			const reply = await this.run('Place ' + this.open!.label, 'placeAttachment', { objects });
			if (reply?.copied) await refreshWeapon(this.document);
		});
	}

	shown(change: AttachmentChange, value: number | boolean) {
		return change.kind === 'factor' ? Number(value) * 100 : value;
	}

	// A factor has no value of the weapon beside it.
	ownValue(change: AttachmentChange) {
		return change.kind === 'factor' ? undefined : formatChange(change, change.base(this.model));
	}

	// start holds the fields that only a new modifier gets.
	change(modifier: string, values?: Record<string, unknown>, start?: Record<string, unknown>) {
		return this.run('Change ' + this.open!.label, 'changeAttachment', { modifier, values, start });
	}

	setChange(change: AttachmentChange, shown: number | boolean) {
		const value = change.kind === 'factor' ? Number(shown) / 100 : shown;
		return this.change(change.modifier, { [change.field]: value }, change.start(this.model));
	}

	addChange(id: string) {
		if (id === 'zoom') return this.setZoom(this.ownFieldOfView);
		if (id === 'round') return this.added.push('round');
		const change = attachmentChanges.find((item) => item.id === id)!;
		if (change.kind === 'factor') return this.added.push(id);
		if (!modifierOf(this.open!, change.modifier)) return this.change(change.modifier, change.start(this.model));
		return this.change(change.modifier, {
			[change.field]: change.kind === 'bool' ? true : change.base(this.model)
		});
	}

	// A modifier leaves when nothing it can set is left in it.
	removeChange(change: AttachmentChange) {
		this.added = this.added.filter((id) => id !== change.id);
		const reading = readChange(this.open!, change);
		if (!reading) return;
		const others = this.changes.some((item) => item.change !== change && item.change.modifier === change.modifier);
		if (change.unchanged === undefined || (!others && !change.keepsModifier))
			return this.removeModifier(change.modifier);
		return this.change(change.modifier, { [change.field]: change.kind === 'bool' ? false : change.unchanged });
	}

	removeModifier(modifier: string) {
		return this.change(modifier);
	}

	setZoom(fieldOfView: number) {
		return this.run('Change ' + this.open!.label, 'zoomAttachment', { fieldOfView });
	}

	setRound(instance: string) {
		const row = ammunition.rounds!.find((item) => (item.data || item.instance).toLowerCase() === instance)!;
		return this.change('WeaponProjectileModifier', {
			ProjectileData: { partition: row.dataPartition || row.partition, instance: row.data || row.instance }
		});
	}

	mounted() {
		readAmmunition().catch(() => undefined);
	}

	beforeDestroy() {
		this.cancelDrag();
		this.showHandle(null);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.section {
	margin: 10px 0 2px;
	font-weight: 700;
}
.texts {
	display: flex;
	flex-wrap: wrap;
}
.hint {
	margin-left: 8px;
	font-weight: 400;
}
@include link;
@include link-hover;
@include line;
@include label;
.buttons {
	margin: 6px 0;
}
.buttons .button {
	margin-right: 6px;
}
.fix {
	margin-top: 4px;
}
.add {
	margin-top: 4px;
}
.kind {
	margin: 4px 0;
	padding: 6px 8px;
	border: 1px solid #15181b;
	border-radius: 3px;
	line-height: 17px;
	cursor: pointer;
}
.kind:hover,
.kind.on {
	border-color: #65b5ed;
}
.kind.on {
	background-color: #2f4b63;
}
.attachment {
	display: flex;
	align-items: center;
	padding: 5px 0;
	border-bottom: 1px solid #1e2125;
	line-height: 17px;
}
.name {
	cursor: pointer;
}
.name:hover {
	color: #fff;
}
.check {
	flex: 0 0 auto;
	padding: 4px 10px 4px 0;
	cursor: pointer;
}
.box {
	width: 11px;
	height: 11px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
.source {
	margin: 6px 0;
	line-height: 17px;
}
</style>
