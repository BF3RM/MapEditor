<template>
	<div v-if="document.effective && owner && (!isSearch || hasMatch)">
		<div v-if="isSearch" class="section" @click="openPage">Effects</div>
		<div v-if="sources.length > 1 && views.length" class="line">
			<div class="label">Fired</div>
			<SelectMenu class="grow" :value="sourceIndex" :options="sourceOptions" @input="source = $event" />
		</div>

		<template v-for="view in views">
			<div :key="view.id" class="group">{{ view.label }}</div>
			<EffectRow
				v-for="row in view.rows"
				:key="view.id + row.index"
				:label="row.label"
				:effect="row.effect"
				:near="row.name"
				:play-key="row.key"
				:changed="row.changed"
				:removable="row.added"
				:movable="true"
				:editable="editable"
				:open="placed === row.key"
				@choose="choose(row, $event)"
				@play="play(row)"
				@restore="restore(row)"
				@remove="remove(view.id, row.index)"
				@edit="edit(row)"
				@move="placed = placed === row.key ? '' : row.key"
			>
				<EffectPosition
					v-if="placed === row.key"
					:document="document"
					:owner="owner"
					:entry="row.entry"
					:visible="visible"
				/>
			</EffectRow>
			<Picker
				v-if="!isSearch"
				:key="view.id + 'add'"
				class="add"
				label=""
				current="Add an effect..."
				:options="allEffects"
				@open="readEffects"
				@input="add(view.id, $event)"
			/>
		</template>

		<template v-if="heat">
			<div class="group">When it overheats</div>
			<EffectRow
				v-bind="heat.props"
				:editable="editable"
				@choose="choose(heat, $event)"
				@play="play(heat)"
				@restore="restore(heat)"
				@edit="edit(heat)"
			/>
		</template>

		<template v-if="projectileRows.length">
			<div class="group">Projectile</div>
			<EffectRow
				v-for="row in projectileRows"
				:key="row.key"
				v-bind="row.props"
				@choose="choose(row, $event)"
				:editable="editable"
				@play="playProjectile(row)"
				@restore="restore(row)"
				@edit="edit(row)"
			>
				<EffectPreview
					v-if="previewed === row.key && row.effect"
					ref="preview"
					:effect="row.effect"
					:play-key="row.key"
					:moving="row.field !== 'DetonationEffect'"
					:visible="visible"
				/>
			</EffectRow>
			<div v-if="tracer && !isSearch" class="muted text">{{ tracer }}</div>
		</template>

		<WeaponImpacts v-if="showsImpacts" :document="document" :projectile="projectile" :visible="visible" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { fieldState, recordOf } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { matcher } from '@/script/modules/Utils';
import { currentValue, fieldAt, referenceAt, targetOf, valueAt } from '@/script/modules/WeaponData';
import type { Owner, RefValue } from '@/script/modules/WeaponData';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { modifiersOf } from './AttachmentChanges';
import Picker from './WeaponAmmunitionPicker.vue';
import EffectPreview from './WeaponEffectPreview.vue';
import EffectPosition from './WeaponEffectPosition.vue';
import EffectRow from './WeaponEffectRow.vue';
import {
	addEffect,
	effectOptions,
	entryTransform,
	fireLabel,
	fireLists,
	listLength,
	loadedEffects,
	openEffect,
	playEffect,
	removeEffect,
	restoreEffect,
	soundsAndEffects
} from './WeaponEffects';
import type { FireView, LoadedEffect } from './WeaponEffects';
import WeaponImpacts from './WeaponImpacts.vue';

interface Row {
	key: string;
	owner: Owner;
	// The field that names the effect.
	field: string;
	label: string;
	effect: RefValue | null;
	// The name of the effect that the row had before the author changed it.
	name: string;
	changed: boolean;
}

interface FireRow extends Row {
	// The element of the list, such as FireEffects1p[0].
	entry: string;
	index: number;
	added: boolean;
}

const viewLabels: Record<FireView, string> = { first: 'What the player sees', third: 'What other players see' };

// The effects of a weapon and of what it fires. Every choice is for this weapon only.
@Component({ components: { EffectPosition, EffectPreview, EffectRow, Picker, SelectMenu, WeaponImpacts } })
export default class WeaponEffects extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;
	// Shows only the effects with these words.
	@Prop({ default: '' }) search!: string;

	// Which record of sources is shown. The previewed attachments decide until the author picks one.
	source: number | null = null;
	// The key of the row whose position is open.
	placed = '';
	// The key of the row whose preview is open.
	previewed = '';
	effects: readonly LoadedEffect[] = Object.freeze(loadedEffects());

	readEffects() {
		this.effects = Object.freeze(loadedEffects());
	}

	get isSearch() {
		return !!this.search.trim();
	}

	get hasWords() {
		return matcher(this.search);
	}

	matches(group: string, { label, effect }: Row) {
		const name = (effect && this.names.get(effect.instance)) || '';
		return this.hasWords([group, label, 'effect', name].join(' '));
	}

	get hasMatch() {
		return !!(this.views.length || this.heat || this.projectileRows.length || this.showsImpacts);
	}

	openPage() {
		soundsAndEffects.page = 'effects';
		this.document.part = 'sounds';
		this.document.search = '';
	}

	// The records with the lists: the weapon's, and those of attachments that replace them.
	get sources() {
		const { primary } = this.document.effective!.records;
		const replacing = modifiersOf(this.document.model!, 'WeaponFiringEffectsModifier').filter(({ owner }) =>
			Object.values(fireLists).some((field) => listLength(owner, field))
		);
		return primary.owner ? [{ label: 'Without attachments', owner: primary.owner }, ...replacing] : replacing;
	}

	get sourceOptions() {
		return this.sources.map(({ label }, value) => ({ label, value }));
	}

	get sourceIndex() {
		if (this.source !== null && this.sources[this.source]) return this.source;
		const used = this.document.effective!.modifiers.WeaponFiringEffectsModifier?.owner;
		return Math.max(
			0,
			this.sources.findIndex(({ owner }) => owner === used)
		);
	}

	get owner(): Owner | null {
		return this.sources[this.sourceIndex]?.owner || null;
	}

	get names() {
		return new Map(this.effects.map((effect) => [effect.instance, effect.name]));
	}

	get allEffects() {
		return effectOptions([...this.effects], 'fx/weapons/muzzleflashes/generic/x');
	}

	row(owner: Owner, field: string, label: string): Row {
		const state = fieldState(targetOf(owner, field), valueAt(owner.instance, field));
		const stock = state.stock as RefValue | null | undefined;
		return {
			key: targetOf(owner, field).instance + field,
			owner,
			field,
			label,
			effect: referenceAt(owner, field),
			name: (stock && this.names.get(stock.instance)) || '',
			changed: state.changed
		};
	}

	fireRows(view: FireView): FireRow[] {
		const owner = this.owner!;
		const list = fireLists[view];
		const shipped = fieldState(targetOf(owner, list), valueAt(owner.instance, list)).stock;
		return Array.from({ length: listLength(owner, list) }, (_, index) => {
			const entry = `${list}[${index}]`;
			const added = index >= (Array.isArray(shipped) ? shipped.length : 0);
			const row = this.row(owner, entry + '.Effect', '');
			const effect = row.effect && this.names.get(row.effect.instance);
			return {
				...row,
				label: added ? 'Added effect' : fireLabel(row.name || effect || ''),
				changed: row.changed && !added,
				entry,
				index,
				added
			};
		});
	}

	get views() {
		return (Object.keys(fireLists) as FireView[])
			.map((id) => ({
				id,
				label: viewLabels[id],
				rows: this.fireRows(id).filter((row) => this.matches(viewLabels[id], row))
			}))
			.filter(({ rows }) => !this.isSearch || rows.length);
	}

	withProps(row: Row) {
		const { label, effect, name, changed } = row;
		return { ...row, props: { label, effect, near: name, playKey: row.key, changed } };
	}

	get heat() {
		const { owner } = this.document.effective!.records.primary;
		if (!owner || !currentValue(owner, 'OverHeat.HeatPerBullet')) return null;
		const row = this.row(owner, 'OverHeat.OverHeatEffect.Effect', 'Steam');
		return this.matches('When it overheats', row) ? this.withProps(row) : null;
	}

	get projectile() {
		return this.document.effective!.records.projectile.owner;
	}

	get showsImpacts() {
		return !!this.projectile && this.hasWords('Where it hits, impact effect and sound on every surface');
	}

	get projectileRows() {
		const { projectile } = this;
		const { explosion } = this.document.model!;
		const rows: Row[] = [];
		if (projectile && fieldAt(projectile.instance, 'TrailEffect'))
			rows.push(this.row(projectile, 'TrailEffect', 'Trail'));
		if (projectile && fieldAt(projectile.instance, 'EngineEffect'))
			rows.push(this.row(projectile, 'EngineEffect', 'Engine'));
		if (projectile === this.document.model!.projectile && explosion)
			rows.push(this.row(explosion, 'DetonationEffect', 'Explosion'));
		return rows.filter((row) => this.matches('Projectile', row)).map(this.withProps);
	}

	// Only some bullets of a magazine have a trail.
	get tracer() {
		const { owner } = this.document.effective!.records.primary;
		const { projectile } = this;
		if (!owner || projectile?.instance.typeName !== 'BulletEntityData' || !referenceAt(projectile, 'TrailEffect'))
			return '';
		const every = Number(currentValue(owner, 'Ammo.TraceFrequency'));
		if (!every) return 'No bullet of this weapon shows its trail.';
		return every === 1 ? 'Every bullet shows its trail.' : `One in ${every} bullets shows its trail.`;
	}

	// A stock weapon has no records of its own.
	get editable() {
		return this.document.asset.row.origin === 'project';
	}

	edit(row: Row) {
		const { partition, instance } = targetOf(row.owner, row.field);
		const place = { target: { partition, instance }, field: row.field };
		const label = row.field.startsWith(fireLists.third) ? row.label + ' for others' : row.label;
		openEffect(this.document, label, row.effect!, place);
	}

	choose(row: Row, effect: RecordRef) {
		return editWeapon(this.document, row.owner, row.field, effect);
	}

	restore(row: Row) {
		return restoreEffect(this.document, row.owner, row.field);
	}

	add(view: FireView, choice: string) {
		addEffect(this.document, this.owner!, fireLists[view], recordOf(choice)).catch(() => undefined);
	}

	remove(view: FireView, index: number) {
		this.placed = '';
		removeEffect(this.document, this.owner!, fireLists[view], index).catch(() => undefined);
	}

	play(row: Row) {
		const { partition, instance } = this.document.asset.row;
		playEffect(row.key, {
			effect: row.effect!,
			where: 'weapon',
			asset: { partition, instance },
			transform: entryTransform(row.owner, row.field.replace(/\.Effect$/, ''))
		});
	}

	// An explosion stays where it is. The others follow the projectile.
	playProjectile(row: Row) {
		if (this.previewed === row.key) (this.$refs.preview as EffectPreview[])[0].play();
		else this.previewed = row.key;
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;
@import './controls';

.section {
	margin: 10px 0 4px;
	color: #65b5ed;
	font-weight: 700;
	cursor: pointer;
}
.group {
	margin: 10px 0 2px;
	color: #8d96a0;
}
@include line;
@include label;
.add ::v-deep .label {
	flex-basis: 0;
}
@include text;
</style>
