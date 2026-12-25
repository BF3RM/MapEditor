<template>
	<div v-if="!isSearch || hasMatch">
		<slot :hasShots="!!views.length" />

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
				:open="placed === row.field"
				@choose="choose(row, $event)"
				@play="play(row)"
				@restore="restore(row)"
				@remove="remove(view.id, row.index)"
				@edit="edit(row)"
				@move="place(row.field)"
			>
				<EffectPosition
					v-if="placed === row.field"
					:holder="holder"
					:owner="shot"
					:entry="row.entry"
					:visible="visible"
				/>
			</EffectRow>
			<div v-if="noShots && !view.rows.length" :key="view.id + 'none'" class="muted">{{ noShots }}</div>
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
				:movable="true"
				:editable="editable"
				:open="placed === heat.field"
				@choose="choose(heat, $event)"
				@play="play(heat)"
				@restore="restore(heat)"
				@edit="edit(heat)"
				@move="place(heat.field)"
			>
				<EffectPosition
					v-if="placed === heat.field"
					:holder="holder"
					:owner="heat.owner"
					entry="OverHeat.OverHeatEffect"
					:visible="visible"
					:overheats="true"
				/>
			</EffectRow>
		</template>

		<template v-if="projectileRows.length">
			<div class="group">Projectile</div>
			<EffectRow
				v-for="row in projectileRows"
				:key="row.field"
				v-bind="row.props"
				@choose="choose(row, $event)"
				:editable="editable"
				@play="playProjectile(row)"
				@restore="restore(row)"
				@edit="edit(row)"
			>
				<EffectPreview
					v-if="previewed === row.field && row.effect"
					ref="preview"
					:effect="row.effect"
					:play-key="row.key"
					:moving="row.field !== 'DetonationEffect'"
					:visible="visible"
				/>
			</EffectRow>
			<div v-if="tracer && !isSearch" class="muted text">{{ tracer }}</div>
		</template>

		<Impacts v-if="showsImpacts" :holder="holder" :projectile="projectile" :visible="visible" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { fieldState, recordOf } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { currentValue, fieldAt, referenceAt, targetOf, valueAt } from '@/script/modules/GameplayRecords';
import type { Owner, RefValue } from '@/script/modules/GameplayRecords';
import { matcher } from '@/script/modules/Utils';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import EffectPosition from './EffectPosition.vue';
import EffectPreview from './EffectPreview.vue';
import EffectRow from './EffectRow.vue';
import {
	addEffect,
	canEditEffects,
	effectOptions,
	entryTransform,
	fireLabel,
	fireLists,
	listLength,
	loadedEffects,
	openEffect,
	playEffect,
	removeEffect,
	restoreEffect
} from './Effects';
import type { EffectHolder, FireView, LoadedEffect } from './Effects';
import Impacts from './Impacts.vue';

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

const weaponViews: Record<FireView, string> = { first: 'What the player sees', third: 'What other players see' };

// The effects of a shot and of what it fires. Every choice is only for what has them.
@Component({ components: { EffectPosition, EffectPreview, EffectRow, Impacts, Picker } })
export default class ShotEffects extends Vue {
	@Prop({ required: true }) holder!: EffectHolder;
	// The record with the lists of a shot.
	@Prop({ required: true }) shot!: Owner;
	// Its FiringFunctionData.
	@Prop({ default: null }) primary!: Owner | null;
	@Prop({ default: null }) projectile!: Owner | null;
	@Prop({ default: null }) explosion!: Owner | null;
	@Prop({ default: () => weaponViews }) viewLabels!: Record<FireView, string>;
	// What happens without an effect in a list.
	@Prop({ default: '' }) noShots!: string;
	@Prop({ default: false }) visible!: boolean;
	// Shows only the effects with these words.
	@Prop({ default: '' }) search!: string;

	// The field of the row whose position is open. The first change of a stock vehicle gives it new records.
	placed = '';
	// The field of the row whose preview is open.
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
		const owner = this.shot;
		const list = fireLists[view];
		const { stock } = fieldState(targetOf(owner, list), valueAt(owner.instance, list));
		const shipped = Array.isArray(stock) ? stock.length : 0;
		return Array.from({ length: listLength(owner, list) }, (_, index) => {
			const entry = `${list}[${index}]`;
			const added = index >= shipped;
			const row = this.row(owner, entry + '.Effect', '');
			const effect = row.effect && this.names.get(row.effect.instance);
			return {
				...row,
				label: added && shipped ? 'Added effect' : fireLabel(row.name || effect || ''),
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
				label: this.viewLabels[id],
				rows: this.fireRows(id).filter((row) => this.matches(this.viewLabels[id], row))
			}))
			.filter(({ rows }) => !this.isSearch || rows.length);
	}

	withProps(row: Row) {
		const { label, effect, name, changed } = row;
		return { ...row, props: { label, effect, near: name, playKey: row.key, changed } };
	}

	get heat() {
		const { primary } = this;
		if (!primary || !currentValue(primary, 'OverHeat.HeatPerBullet')) return null;
		const row = this.row(primary, 'OverHeat.OverHeatEffect.Effect', 'Steam');
		return this.matches('When it overheats', row) ? this.withProps(row) : null;
	}

	get showsImpacts() {
		return !!this.projectile && this.hasWords('Where it hits, impact effect and sound on every surface');
	}

	get projectileRows() {
		const { projectile, explosion } = this;
		const rows: Row[] = [];
		if (projectile && fieldAt(projectile.instance, 'TrailEffect'))
			rows.push(this.row(projectile, 'TrailEffect', 'Trail'));
		if (projectile && fieldAt(projectile.instance, 'EngineEffect'))
			rows.push(this.row(projectile, 'EngineEffect', 'Engine'));
		if (explosion) rows.push(this.row(explosion, 'DetonationEffect', 'Explosion'));
		return rows.filter((row) => this.matches('Projectile', row)).map(this.withProps);
	}

	// Only some bullets of a magazine have a trail.
	get tracer() {
		const { primary, projectile } = this;
		if (!primary || projectile?.instance.typeName !== 'BulletEntityData' || !referenceAt(projectile, 'TrailEffect'))
			return '';
		const every = Number(currentValue(primary, 'Ammo.TraceFrequency'));
		if (!every)
			return `No bullet of this ${this.holder.row.kind === 'vehicle' ? 'gun' : 'weapon'} shows its trail.`;
		return every === 1 ? 'Every bullet shows its trail.' : `One in ${every} bullets shows its trail.`;
	}

	get editable() {
		return canEditEffects(this.holder.row);
	}

	// The open position takes its handle away before the next one shows its own.
	async place(field: string) {
		const next = this.placed === field ? '' : field;
		this.placed = '';
		await this.$nextTick();
		this.placed = next;
	}

	edit(row: Row) {
		const { partition, instance } = targetOf(row.owner, row.field);
		const place = { target: { partition, instance }, field: row.field };
		const label = row.field.startsWith(fireLists.third) ? row.label + ' for others' : row.label;
		openEffect(this.holder, label, row.effect!, place);
	}

	choose(row: Row, effect: RecordRef) {
		return this.holder.edit(row.owner, row.field, effect);
	}

	restore(row: Row) {
		return restoreEffect(this.holder, row.owner, row.field);
	}

	add(view: FireView, choice: string) {
		addEffect(this.holder, this.shot, fireLists[view], recordOf(choice)).catch(() => undefined);
	}

	remove(view: FireView, index: number) {
		this.placed = '';
		removeEffect(this.holder, this.shot, fireLists[view], index).catch(() => undefined);
	}

	play(row: Row) {
		const { partition, instance } = this.holder.row;
		playEffect(row.key, {
			effect: row.effect!,
			where: 'weapon',
			asset: { partition, instance },
			transform: entryTransform(this.holder, row.owner, row.field.replace(/\.Effect$/, ''))
		});
	}

	// An explosion stays where it is. The others follow the projectile.
	playProjectile(row: Row) {
		if (this.previewed === row.field) (this.$refs.preview as EffectPreview[])[0].play();
		else this.previewed = row.field;
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.group {
	margin: 10px 0 2px;
	color: #8d96a0;
}
.add ::v-deep .label {
	flex-basis: 0;
}
@include text;
</style>
