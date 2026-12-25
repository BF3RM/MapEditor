<template>
	<div v-if="!projectile" class="muted">The ammunition of this weapon is not loaded.</div>
	<div v-else>
		<template v-if="ownRound">
			<div class="line">
				<div class="label">Fires</div>
				<div class="grow">{{ roundName }}</div>
			</div>
			<div class="muted text">
				It comes from the {{ ownRound.label.toLowerCase() }}.
				<span class="link" @click="document.part = 'attachments'">Change it in Attachments</span>
			</div>
		</template>
		<Picker
			v-else
			label="Fires"
			:current="roundName"
			:value="roundKey"
			:options="roundOptions"
			@open="readAmmunition"
			@input="assign"
		/>
		<WeaponOwnAmmunition :document="document" />
		<div v-if="choices" class="muted text">{{ choices }}</div>
		<div v-if="previewed" class="muted text">{{ previewed }}</div>
		<div class="muted text">{{ sharing }}</div>

		<div v-if="!making && !ownRound" class="line">
			<div class="button" :class="{ off: !unlock }" @click="startMaking">New ammunition</div>
		</div>
		<div v-else-if="making" class="make">
			<div class="line">
				<div class="label">Name</div>
				<input
					ref="name"
					v-model="name"
					class="text-input grow"
					@keydown.enter="create"
					@keydown.esc.stop="making = false"
				/>
			</div>
			<div
				v-for="kind in kinds"
				:key="kind.id"
				class="kind"
				:class="{ on: kindId === kind.id }"
				@click="kindId = kind.id"
			>
				<strong>{{ kind.label }}</strong>
				<div class="muted">{{ kind.summary }}</div>
			</div>
			<div v-if="kindId !== 'copy'" class="muted text">
				The weapon gets the damage and flight of the new ammunition. To keep the present ones, choose the copy.
			</div>
			<div class="line">
				<div class="button" @click="making = false">Cancel</div>
				<div class="button primary" :class="{ off: !name.trim() || busy }" @click="create">Create and use</div>
			</div>
		</div>

		<template v-if="hasMesh">
			<Picker
				label="Model"
				:current="modelName"
				:value="keyOf('Mesh')"
				:options="modelOptions"
				note="To use your own model, send it from the Weapon panel in Blender while this weapon is open."
				@open="readModels"
				@input="setModel"
			/>
			<template v-if="type !== 'bullet' || hasModel">
				<div class="muted text">
					It hits where the centre of the model is. The size of the model does not count.
				</div>
				<div class="line">
					<div class="label">Model starts</div>
					<SelectMenu class="grow" :value="startsAtJoint" :options="startOptions" @input="setStart" />
				</div>
				<div v-if="startsAtJoint" class="muted text">
					The joint is Wep_Mag. A firing motion from Blender can move it, for example into the hand.
				</div>
				<WeaponFieldRow v-if="startsAtJoint && type === 'bullet'" :document="document" :field="convergeField" />
			</template>
		</template>

		<template v-for="group in groups">
			<div :key="group.title" class="section">{{ group.title }}</div>
			<WeaponFieldRow v-for="field in group.fields" :key="field.id" :document="document" :field="field" />
		</template>

		<template v-if="canExplode">
			<div class="section">Explosion</div>
			<Picker
				label="Explosion"
				:current="explosionName"
				:value="keyOf('Explosion')"
				:options="explosionOptions"
				@open="readAmmunition"
				@input="setReference('Explosion', $event)"
			/>
			<template v-if="document.model.explosion">
				<WeaponFieldRow v-for="field in explosionFields" :key="field.id" :document="document" :field="field" />
			</template>
		</template>

		<div v-for="warning in warnings" :key="warning" class="note">{{ warning }}</div>

		<div class="section link" @click="showMore = !showMore">
			{{ showMore ? 'Fewer settings' : 'More settings' }}
		</div>
		<template v-if="showMore">
			<WeaponFieldRow v-for="field in startFields" :key="field.id" :document="document" :field="field" />
			<WeaponDetails :asset="document.asset" :visible="visible" :focus="document.focus" part="ammunition" />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import WeaponDetails from '@/script/components/EditorComponents/WeaponDetails.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { noRecord, recordKey, recordOf, runOp, usesOf, weaponArgs } from '@/script/modules/Gameplay';
import type { GameplayLink, GameplayRow, RecordRef } from '@/script/modules/Gameplay';
import { currentValue, fieldAt, referenceAt, targetOf } from '@/script/modules/GameplayRecords';
import type { RefValue } from '@/script/modules/GameplayRecords';
import { shortList } from '@/script/modules/Utils';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { readField } from '@/script/modules/WeaponFields';
import type { WeaponField } from '@/script/modules/WeaponFields';
import { isAmmunition, ownAmmunition } from './AttachmentChanges';
import {
	ammunition,
	ammunitionGroups,
	convergeField,
	explosionFields,
	launchDetailFields,
	launchVelocity,
	readAmmunition,
	roundOf,
	roundType,
	rowType
} from './WeaponAmmunition';
import Picker from './WeaponAmmunitionPicker.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import WeaponFieldRow from './WeaponFieldRow.vue';
import { chooseModel, importedModel, modelsFor, readWeaponModels, shortName, weaponModels } from './WeaponModels';
import WeaponOwnAmmunition from './WeaponOwnAmmunition.vue';

const typeNames = { bullet: 'Bullet', grenade: 'Grenade', missile: 'Thrown or rocket', other: 'Other' };

// Without the parts that only the player who holds the weapon sees.
function isWeaponPart(path: string) {
	return path.startsWith('weapons/') && !path.endsWith('_1p_mesh');
}

// Which ammunition the weapon fires, new ammunition, and its settings.
@Component({ components: { Picker, SelectMenu, WeaponDetails, WeaponFieldRow, WeaponOwnAmmunition } })
export default class WeaponAmmunition extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	readAmmunition = readAmmunition;
	convergeField = convergeField;
	explosionFields = explosionFields;
	startOptions = [
		{ value: 0, label: 'Where the shot starts' },
		{ value: 1, label: 'At the magazine' }
	];
	showMore = false;
	making = false;
	busy = false;
	name = '';
	kindId = 'copy';
	uses: readonly GameplayLink[] | null = null;

	get projectile() {
		return this.document.model!.projectile;
	}

	get type() {
		return roundType(this.projectile!);
	}

	get unlock() {
		return this.document.asset.row.unlock;
	}

	get round() {
		return roundOf(this.projectile!);
	}

	get roundName() {
		if (!this.round) return ammunition.rounds ? 'Not in the list' : '...';
		return this.round.name;
	}

	// The weapon has its own changed copy of the round.
	get isOwnCopy() {
		return (this.round!.data || this.round!.instance).toLowerCase() !== recordOf(this.usedRecord).instance;
	}

	get roundKey() {
		return this.round ? recordKey(this.round) : '';
	}

	get roundOptions(): PickerOption[] | null {
		return (
			ammunition.rounds &&
			ammunition.rounds.map((row: GameplayRow) => ({
				key: recordKey(row),
				label: row.name,
				detail: typeNames[rowType(row)],
				title: row.path
			}))
		);
	}

	get kinds() {
		return [
			{
				id: 'copy',
				label: 'Copy of ' + (this.round ? this.round.name : 'this ammunition'),
				summary: 'To change some of its settings.'
			},
			{
				id: 'bullet',
				label: 'Bullet',
				summary: 'For what hits once, also when it is thrown.'
			},
			{ id: 'grenade', label: 'Grenade', summary: 'For what bounces until its fuse ends.' },
			{
				id: 'missile',
				label: 'Thrown or rocket',
				summary: 'For what explodes at its hit or has an engine.'
			}
		];
	}

	// The attachment that the weapon always has and that replaces only the round.
	get ownRound() {
		return this.document.model!.attachments.find(
			(item) => item.isAlwaysOn && item.projectile && !isAmmunition(item)
		);
	}

	get choices() {
		const choices = this.document.model!.attachments.filter(
			(item) => item.allowed && !item.isAlwaysOn && isAmmunition(item)
		);
		if (!choices.length) return '';
		const list = choices.map((item) => [item.label, ownAmmunition(item)].filter(Boolean).join(', ')).join(' / ');
		return `Players can also choose: ${list}. Change them or switch them off in Attachments.`;
	}

	get previewed() {
		const supplier = this.document.effective?.records.projectile.attachment;
		if (!supplier || supplier.isAlwaysOn) return '';
		return `${supplier.label} is previewed, so the chart shows its ammunition.`;
	}

	get sharing() {
		if (!this.uses) return '';
		const own = this.document.asset.row;
		const others = this.uses.filter((use) => use.kind === 'weapon' && use.path !== own.path).map((use) => use.name);
		const { round } = this;
		if (round && this.isOwnCopy) return `${round.name}, changed for this weapon only.`;
		if (!others.length)
			return (round?.source ? `Started from ${round.source.name}. ` : '') + 'Only this weapon uses it.';
		return (
			'Also used by ' +
			shortList(others) +
			'. ' +
			(own.origin === 'project' ? 'Changes here affect only ' + own.name + '.' : 'Changes here affect them too.')
		);
	}

	get usedRecord() {
		return recordKey(targetOf(this.projectile!, ''));
	}

	@Watch('usedRecord', { immediate: true })
	async readUses() {
		const record = this.usedRecord;
		this.uses = null;
		if (!this.round || this.isOwnCopy) readAmmunition().catch(() => undefined);
		const { partition, instance } = recordOf(record);
		const { uses } = await usesOf(partition, instance);
		if (record === this.usedRecord) this.uses = Object.freeze(uses);
	}

	shown(fields: WeaponField[]) {
		return fields.filter((field) => readField(this.document, field));
	}

	get groups() {
		return ammunitionGroups
			.map((group) => ({ title: group.title, fields: this.shown(group.fields) }))
			.filter((group) => group.fields.length);
	}

	get hasMesh() {
		return !!fieldAt(this.projectile!.instance, 'Mesh');
	}

	get hasModel() {
		return !!referenceAt(this.projectile!, 'Mesh');
	}

	get canExplode() {
		return this.type !== 'bullet' || !!this.document.model!.explosion;
	}

	keyOf(field: string) {
		return recordKey(referenceAt(this.projectile!, field) || noRecord);
	}

	nameOf(field: string, records: readonly ({ name: string } & RecordRef)[] | null) {
		const reference = referenceAt(this.projectile!, field);
		if (!reference) return 'None';
		const record = records?.find((item) => item.instance === reference.instance);
		return record ? shortName(record.name) : '...';
	}

	readModels() {
		readAmmunition().catch(() => undefined);
		readWeaponModels().catch(() => undefined);
	}

	get modelName() {
		const own = importedModel(currentValue(this.projectile!, 'Mesh') as RefValue | null);
		return own ? own.name : this.nameOf('Mesh', ammunition.models);
	}

	get explosionName() {
		return this.nameOf('Explosion', ammunition.explosions);
	}

	optionsOf(records: readonly ({ name: string } & RecordRef)[] | null): PickerOption[] | null {
		return (
			records &&
			[{ key: recordKey(noRecord), label: 'None' }].concat(
				records.map((record) => ({ key: recordKey(record), label: shortName(record.name), title: record.name }))
			)
		);
	}

	// The levels load all weapons, but other models only where they stand. Those would be missing on the next map.
	get modelOptions() {
		const game = this.optionsOf(ammunition.models && ammunition.models.filter((model) => isWeaponPart(model.name)));
		if (!game || !weaponModels.imported) return null;
		const [none, ...rest] = game;
		const own = modelsFor(this.document, 'Projectile').map((model) => ({
			key: recordKey(model),
			label: model.name,
			detail: model.from ? 'From Blender, ' + model.from : 'From Blender'
		}));
		return [none, ...own, ...rest];
	}

	setModel(value: string) {
		const own = weaponModels.imported!.find((model) => recordKey(model) === value);
		if (own) chooseModel(this.document, 'projectile', own.id);
		else this.setReference('Mesh', value);
	}

	get explosionOptions() {
		return this.optionsOf(ammunition.explosions);
	}

	get startsAtJoint() {
		const primary = this.document.model!.primary!;
		const starts = ['Shot.SpawnVisualAtWeaponBone', 'Shot.ForceSpawnToCamera'].every((field) =>
			currentValue(primary, field)
		);
		return starts ? 1 : 0;
	}

	// The offset of the shot does nothing for a round that starts at the joint.
	get startFields() {
		return launchDetailFields.filter(
			(field) => !this.startsAtJoint || !field.field.startsWith('Shot.InitialPosition')
		);
	}

	setStart(value: number) {
		if (value === this.startsAtJoint) return;
		runOp('Model starts', 'startAmmunition', {
			...weaponArgs(this.document.asset.row),
			shot: targetOf(this.document.model!.primary!, ''),
			atJoint: !!value
		}).catch(() => undefined);
	}

	setReference(field: string, value: string) {
		const name = field === 'Mesh' ? 'Model' : field;
		if (value !== this.keyOf(field)) editWeapon(this.document, this.projectile!, field, recordOf(value), name);
	}

	get warnings() {
		const projectile = this.projectile!;
		if (this.type !== 'missile') return [];
		const warnings: string[] = [];
		const velocity = launchVelocity((field) => currentValue(this.document.model!.primary!, field));
		const speed = Math.sqrt(velocity.forward ** 2 + velocity.up ** 2 + velocity.side ** 2);
		const maxSpeed = Number(currentValue(projectile, 'MaxSpeed'));
		if (speed > maxSpeed) {
			warnings.push(
				`The weapon launches it at ${Math.round(speed)} m/s, but its highest speed is ${maxSpeed} m/s.`
			);
		}
		if (!currentValue(projectile, 'ApplyGravityWhenGuided'))
			warnings.push('It does not fall until its engine stops. Change that under More settings.');
		if (!referenceAt(projectile, 'Mesh')) warnings.push('It has no model, so players cannot see it.');
		return warnings;
	}

	assign(value: string) {
		if (value === this.roundKey && !this.isOwnCopy) return;
		const row = ammunition.rounds!.find((item) => recordKey(item) === value)!;
		runOp('Fire ' + row.name, 'assignAmmunition', {
			...weaponArgs(this.document.asset.row),
			shot: targetOf(this.document.model!.primary!, ''),
			round: recordOf(value)
		}).catch(() => undefined);
	}

	startMaking() {
		if (!this.unlock) return;
		this.making = true;
		this.name = '';
		this.$nextTick(() => (this.$refs.name as HTMLInputElement).focus());
	}

	async create() {
		const name = this.name.trim();
		if (!name || this.busy) return;
		this.busy = true;
		try {
			await runOp('Create ' + name, 'createAmmunition', {
				...weaponArgs(this.document.asset.row),
				name,
				type: this.kindId,
				shot: targetOf(this.document.model!.primary!, '')
			});
			this.making = false;
		} catch {
			// The document shows it.
		} finally {
			this.busy = false;
		}
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.line {
	display: flex;
	align-items: center;
	min-height: 28px;
	margin: 4px 0;
}
.line .button {
	margin-right: 6px;
}
@include label;
@include text;
.section {
	margin: 10px 0 4px;
	font-weight: 700;
}
@include link;
@include link-hover;
.make {
	margin: 6px 0;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
}
.kind {
	margin-top: 6px;
	padding: 6px 8px;
	border: 1px solid #3b4148;
	border-radius: 3px;
	line-height: 17px;
	cursor: pointer;
}
.kind:hover,
.kind.on {
	border-color: #65b5ed;
}
.kind.on {
	background-color: #29394a;
}
</style>
