<template>
	<div>
		<template v-if="making">
			<div class="section">New attachment</div>
			<div class="line">
				<div class="label">Name</div>
				<InputPlaceholder :value="making.name" text="Name of the new attachment">
					<input ref="name" v-model="making.name" class="text-input grow" @keydown.enter="create" />
				</InputPlaceholder>
			</div>
			<div
				v-for="slot in slots"
				:key="slotId(slot)"
				class="kind"
				:class="{ on: making.slot === slotId(slot) }"
				@click="pickSlot(slotId(slot))"
			>
				<strong>{{ slot.label }}</strong>
				<div class="muted">{{ slotSummaries[slot.label] }}</div>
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

		<template v-else-if="open">
			<div class="line">
				<div class="link" @click="close">All attachments</div>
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
				<div class="grow">{{ open.slot }}</div>
			</div>
			<div class="line">
				<div class="label">Model</div>
				<SelectMenu
					v-if="open.custom"
					class="grow"
					:value="openModel"
					:options="models"
					@input="run('Change model of ' + open.label, 'setAttachmentModel', { model: refOf($event) })"
				/>
				<div v-else class="grow">{{ open.objects.length ? open.label : 'None' }}</div>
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
				/>
			</template>
			<div v-else-if="open.objects.length" class="muted source">
				Its model follows the bones of the weapon, so it has no position of its own.
			</div>

			<div class="section">What it changes</div>
			<div v-for="text in fixed" :key="text" class="line">{{ text }}</div>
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
			<div v-if="open.custom" class="line buttons">
				<div class="button" @click="remove">Remove attachment</div>
			</div>
		</template>

		<template v-else>
			<div v-if="!attachments.length" class="muted">This weapon has no attachments.</div>
			<div v-if="unplaced" class="note">
				{{ unplaced === 1 ? '1 attachment is' : unplaced + ' attachments are' }} off because the weapon has
				another model. Open one to place it.
				<div class="line fix">
					<div class="button" @click="run('Leave attachments off', 'leaveAttachmentsOff')">
						Leave them off
					</div>
				</div>
			</div>
			<div v-for="item in attachments" :key="attachmentId(item)" class="attachment">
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
				<div class="button" :class="{ on: isPreviewed(item) }" @click="togglePreview(document, item)">
					Preview
				</div>
			</div>
			<div v-if="slots.length" class="line buttons">
				<div class="button" @click="start">Add attachment</div>
				<div
					v-if="attachments.some((item) => item.allowed)"
					class="button"
					:class="{ off: busy }"
					@click="run('Turn off all attachments', 'turnOffAttachments')"
				>
					Turn off all
				</div>
			</div>
			<div v-if="attachments.length" class="muted source">
				Players can pick the ticked attachments, one of each type. Preview only changes this view.
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { SelectOption } from '@/script/components/widgets/SelectMenu.vue';
import type { MoveHandle } from '@/script/components/EditorComponents/PreviewMoveHandle.vue';
import { runOp, showWaiting, weaponArgs } from '@/script/modules/Gameplay';
import type { OpReply, RecordRef } from '@/script/modules/Gameplay';
import { currentValue, firesBlueprint, targetOf } from '@/script/modules/WeaponData';
import type { Attachment, Owner, RefValue } from '@/script/modules/WeaponData';
import { attachmentId, refreshWeapon, togglePreview } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import {
	attachmentChanges,
	describeAttachment,
	fixedChanges,
	formatChange,
	modelKey,
	modifierOf,
	readChange
} from './AttachmentChanges';
import type { AttachmentChange } from './AttachmentChanges';
import { ammunition, readAmmunition } from './WeaponAmmunition';
import WeaponAmmunitionPicker from './WeaponAmmunitionPicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { dragged, movableObjects, moveObjects, placeHandle, placementOf } from './WeaponAttachments';
import type { Placement } from './WeaponAttachments';
import WeaponAttachmentValue from './WeaponAttachmentValue.vue';

const position = { step: 0.1, min: -150, max: 150, unit: 'cm' };
const angle = { step: 1, min: -180, max: 180, unit: 'deg' };

const slotSummaries: Record<string, string> = {
	Sight: 'Sits on top and changes the zoom.',
	Accessory: 'Such as a foregrip, a bipod or a laser.',
	Barrel: 'Fits on the muzzle, such as a suppressor.',
	Ammunition: 'Makes the weapon fire something else.',
	Camouflage: 'Changes how the weapon looks.'
};

// The attachments a weapon offers, and one of them opened for editing.
@Component({ components: { InputPlaceholder, SelectMenu, WeaponAmmunitionPicker, WeaponAttachmentValue } })
export default class WeaponAttachments extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	attachmentId = attachmentId;
	describeAttachment = describeAttachment;
	readAmmunition = readAmmunition;
	slotSummaries = slotSummaries;
	togglePreview = togglePreview;

	openId = '';
	making: { name: string; slot: string; copyOf: string; model: string } | null = null;
	busy = false;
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

	get slots() {
		return this.model.slots;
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
			own.map((item) => ({ value: attachmentId(item), label: item.label }))
		);
	}

	get unplaced() {
		return this.attachments.filter((item) => item.otherModel).length;
	}

	get openModel() {
		const key = modelKey(this.open!);
		const same = this.attachments.find((item) => key && modelKey(item) === key);
		return same ? attachmentId(same) : '';
	}

	get starts(): SelectOption[] {
		const same = this.attachments.filter((item) => this.slotId(item) === this.making!.slot);
		return [{ value: '', label: 'Nothing' }].concat(
			same.map((item) => ({ value: attachmentId(item), label: item.label }))
		);
	}

	get movable() {
		return movableObjects(this.open!);
	}

	get placement() {
		return placementOf(this.movable);
	}

	get fixed() {
		return fixedChanges(this.open!);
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
		return this.document.previewed.includes(attachmentId(item));
	}

	refOf(id: string): RecordRef | undefined {
		const item = this.attachments.find((other) => attachmentId(other) === id);
		return item && this.unlockOf(item);
	}

	unlockOf(item: Attachment): RecordRef {
		return { partition: item.unlock.partition, instance: attachmentId(item) };
	}

	// Runs an op on the open attachment, or on the one in args. The document shows a refusal.
	async run(name: string, op: string, args: Record<string, unknown> = {}) {
		const { row } = this.document.asset;
		const unlock = this.open && this.unlockOf(this.open);
		this.busy = true;
		try {
			return await runOp<OpReply & { unlock?: RecordRef }>(name, op, { ...weaponArgs(row), unlock, ...args });
		} catch {
			return null;
		} finally {
			this.busy = false;
		}
	}

	allow(item: Attachment) {
		const name = (item.allowed ? 'Turn off ' : 'Turn on ') + item.label;
		this.run(name, 'allowAttachment', { unlock: this.unlockOf(item), allowed: !item.allowed });
	}

	openAttachment(item: Attachment) {
		this.openId = attachmentId(item);
		this.added = [];
		if (!this.isPreviewed(item)) togglePreview(this.document, item);
	}

	close() {
		this.openId = '';
	}

	start() {
		this.making = { name: '', slot: this.slotId(this.slots[0]), copyOf: '', model: '' };
		this.$nextTick(() => (this.$refs.name as HTMLInputElement)?.focus());
	}

	// Two slots of a weapon can have the same label.
	slotId({ part }: { part: Owner }) {
		return part.instance.guid.toString();
	}

	pickSlot(slot: string) {
		this.making!.slot = slot;
		this.making!.copyOf = '';
	}

	async create() {
		const { name, slot, copyOf, model } = this.making!;
		if (!name.trim() || this.busy) return;
		const { part } = this.slots.find((item) => this.slotId(item) === slot)!;
		const reply = await this.run('Create ' + name.trim(), 'createAttachment', {
			name: name.trim(),
			part: { partition: part.partition, instance: targetOf(part, '').instance },
			copyOf: this.refOf(copyOf),
			model: copyOf ? undefined : this.refOf(model)
		});
		if (!reply?.unlock) return;
		this.making = null;
		this.openId = reply.unlock.instance;
	}

	// The new attachment is in the model once its records are read.
	@Watch('open')
	opened(item: Attachment | undefined) {
		if (item?.custom && !this.isPreviewed(item)) togglePreview(this.document, item);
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

	// The handle calls back with the position it was given, so a rotation in Details stays.
	get handle(): MoveHandle | null {
		if (!this.visible || !this.open || !this.movable.length) return null;
		const { forward, up, right } = this.placement;
		return { forward, up, right, drag: this.drag, drop: this.drop };
	}

	@Watch('handle', { immediate: true })
	showHandle(handle: MoveHandle | null) {
		placeHandle(this.document, handle);
	}

	drag(position: Partial<Placement>) {
		const moved = moveObjects(this.movable, { ...this.placement, ...position });
		dragged.transforms = Object.fromEntries(moved.map(({ object, transform }) => [object.instance, transform]));
	}

	drop(position: Partial<Placement>) {
		const objects = moveObjects(this.movable, { ...this.placement, ...position });
		this.place(objects);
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
		if (change.unchanged === undefined || !others) return this.removeModifier(change.modifier);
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
		dragged.transforms = {};
		this.showHandle(null);
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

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
