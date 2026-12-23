<template>
	<div class="weapon-details" :class="{ embedded: part || search }">
		<div v-if="error" class="error">{{ error }}</div>
		<div v-else-if="loading" class="hint">
			Reading {{ asset.row.kind === 'ammo' ? 'ammunition' : 'weapon' }} data...
		</div>
		<template v-else>
			<div v-for="group in shownGroups" :key="group.id" class="group">
				<div class="group-head" @click="toggle(group.id)">
					<span class="caret" :class="{ open: isOpen(group) }"></span>
					<span class="group-title">{{ group.title }}</span>
					<span v-if="group.note" class="group-note" :title="group.note">{{ group.note }}</span>
				</div>
				<div v-if="isOpen(group)" class="group-body">
					<div v-for="action in group.actions" :key="action.label" class="field">
						<div class="action" :title="action.hint" @click="action.run()">{{ action.label }}</div>
					</div>
					<div
						v-for="(row, r) in group.rows"
						:key="r"
						class="field"
						:class="{ focused: row.key === focus || row.key === selected, changed: state(row).changed }"
						:data-key="row.key"
						:title="tooltip(row)"
						@click="selected = row.key"
					>
						<div class="label">
							<span v-if="part || search" :class="{ explained: row.hint }"
								>{{ row.label }}{{ row.unit ? ' (' + row.unit + ')' : '' }}</span
							>
							<span v-else :class="{ explained: row.hint }"
								>{{ row.label }}<span v-if="row.unit" class="unit"> ({{ row.unit }})</span></span
							>
						</div>
						<div class="value">
							<template v-if="row.kind === 'ref'">
								<span class="ref-name">{{ refName(row) }}</span>
								<span v-if="refOf(row) && row.ammo" class="action small" @click.stop="openAmmo(row)"
									>Open</span
								>
								<span v-if="refOf(row) && !row.ammo" class="action small" @click.stop="revealRef(row)"
									>Reveal</span
								>
							</template>
							<SelectMenu
								v-else-if="row.kind === 'enum' && row.editable && enumOptions(row).length > 0"
								class="menu"
								:value="Number(state(row).value)"
								:options="enumOptions(row)"
								@input="commit(row, $event)"
							/>
							<div
								v-else-if="row.kind === 'bool' && row.editable"
								class="check"
								:class="{ on: !!state(row).value }"
								@click.stop="commit(row, !state(row).value)"
							>
								<div class="box"></div>
								{{ state(row).value ? 'Yes' : 'No' }}
							</div>
							<TextInput
								v-else-if="row.editable"
								class="input"
								:value="text(row)"
								@commit="submit(row, $event)"
							/>
							<span v-else class="read-only">{{ text(row) }}</span>
						</div>
						<div
							v-if="state(row).changed"
							class="reset"
							title="Go back to the original value"
							@click.stop="reset(row)"
						>
							Restore
						</div>
					</div>
					<div v-if="group.picker" class="field">
						<div class="label">Assign ammunition</div>
						<SelectMenu
							class="value"
							:value="null"
							:options="ammoOptions"
							:placeholder="
								ammoOptions.length ? 'Pick a loaded projectile' : 'No other loaded ammunition'
							"
							@input="assignAmmo(group.picker, $event)"
						/>
					</div>
					<div v-for="grid in group.grids" :key="grid.title" class="grid">
						<div class="grid-line">
							<div class="grid-label grid-title">{{ grid.title }}</div>
							<div
								v-for="column in grid.columns"
								:key="column"
								class="grid-cell grid-head"
								:title="column"
							>
								{{ column }}
							</div>
						</div>
						<div v-for="line in grid.lines" :key="line.label" class="grid-line">
							<div class="grid-label">{{ line.label }}</div>
							<div
								v-for="(cell, i) in line.cells"
								:key="i"
								class="grid-cell"
								:class="{
									focused: cell && (cell.key === focus || cell.key === selected),
									changed: cell && state(cell).changed
								}"
								:data-key="cell && cell.key"
								:title="cell ? tooltip(cell) : ''"
							>
								<TextInput
									v-if="cell"
									class="input"
									:value="text(cell)"
									@focus="selected = cell.key"
									@commit="submit(cell, $event)"
								/>
							</div>
						</div>
					</div>
					<div v-for="leaf in group.unknown" :key="leaf.label" class="field" :title="leaf.label">
						<div class="label">{{ leaf.label }}</div>
						<div class="value read-only">{{ format(leaf.value) }}, {{ unknownLabel }}</div>
					</div>
				</div>
			</div>
			<div v-if="(part || search) && !shownGroups.length" class="hint">
				{{ search ? 'Nothing else matches.' : 'No other settings.' }}
			</div>
			<div v-if="usesText" class="uses">{{ usesText }}</div>
			<div v-if="selectedRow && !part && !search" class="selection">
				<div>{{ selectedRow.label }}: {{ selectedRow.field }}</div>
				<div>
					Owner {{ selectedRow.owner.instance.typeName }} {{ selectedRow.target.instance.slice(0, 8) }} -
					stock {{ format(state(selectedRow).stock) }} - {{ scopeText(selectedRow) }}
				</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import TextInput from '@/script/components/widgets/TextInput.vue';
import {
	editField,
	fieldKey,
	fieldState,
	loadCatalog,
	readInstance,
	resetField,
	runOp,
	showError,
	showGameplay,
	unknownLabel,
	usesOf,
	weaponArgs
} from '@/script/modules/Gameplay';
import type { FieldTarget, GameplayAsset } from '@/script/modules/Gameplay';
import {
	AMMO_SECTIONS,
	EXPLOSION,
	MODIFIER_SPECS,
	SWAY_MODIFIER_GRID,
	WEAPON_SECTIONS,
	ZOOM_LEVEL,
	assetName,
	enumLabel,
	expandSpecs,
	fieldAt,
	gridSpecs,
	isEmptyReference,
	partitionOf,
	resolveAmmo,
	targetOf,
	unknownLeaves,
	valueAt
} from '@/script/modules/WeaponData';
import type { FieldSpec, Grid, Owner, RefValue, WeaponModel, WeaponOwner } from '@/script/modules/WeaponData';
import { enumMembers } from '@/script/modules/GameEnums';
import { referenceEdits, refreshWeapon, weaponDocument } from '@/script/modules/WeaponDocumentState';
import type { WeaponPartId } from '@/script/modules/WeaponDocumentState';
import { parseNumber, partOf, weaponFields } from '@/script/modules/WeaponFields';
import { signals } from '@/script/modules/Signals';
import { errorText, getFilename, matcher, plural } from '@/script/modules/Utils';

interface Row {
	key: string;
	label: string;
	unit: string;
	hint: string;
	field: string;
	kind: string;
	enumType: string;
	unlimited: boolean;
	editable: boolean;
	// The ammunition reference of a shot or projectile modifier: opens in the Ammunition editor.
	ammo: boolean;
	owner: Owner;
	target: FieldTarget;
	loaded: unknown;
}

interface GridView {
	title: string;
	columns: string[];
	lines: { label: string; cells: (Row | null)[] }[];
}

interface Group {
	id: string;
	title: string;
	note: string;
	rows: Row[];
	grids: GridView[];
	unknown: { label: string; value: unknown; part?: WeaponPartId }[];
	actions: { label: string; hint: string; run: () => void }[];
	// The shot whose ammunition reference the picker assigns.
	picker: Row | null;
}

const EDITABLE_KINDS = ['float', 'int', 'bool', 'enum'];

function collapsedGroups() {
	const closed: Record<string, boolean> = { advanced: true };
	for (const section of [...WEAPON_SECTIONS, ...AMMO_SECTIONS]) {
		if (section.collapsed) closed[section.title.toLowerCase()] = true;
	}
	return closed;
}

@Component({ components: { SelectMenu, TextInput } })
export default class WeaponDetails extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: true }) visible!: boolean;
	@Prop({ default: '' }) focus!: string;
	// Shows only the fields of one part of the weapon document.
	@Prop({ default: '' }) part!: WeaponPartId | '';
	// Shows only the fields whose label or engine name has every word.
	@Prop({ default: '' }) search!: string;
	// Field keys that are shown elsewhere.
	@Prop({ default: () => [] }) hidden!: string[];

	// Frozen, so Vue does not observe the partition instances.
	groups: readonly Group[] = [];
	model: WeaponModel | null = null;
	loading = false;
	error = '';
	closed: Record<string, boolean> = collapsedGroups();
	selected = '';
	names: Record<string, string> = {};
	usesText = '';
	ammoOptions: { value: RefValue; label: string }[] = [];
	enums: Record<string, { value: number; label: string }[]> = {};
	unknownLabel = unknownLabel;
	private loadedFor: GameplayAsset | null = null;

	get rows(): Row[] {
		const rows: Row[] = [];
		for (const group of this.groups) {
			rows.push(...group.rows);
			for (const grid of group.grids) {
				for (const line of grid.lines) rows.push(...(line.cells.filter(Boolean) as Row[]));
			}
		}
		return rows;
	}

	get shownGroups(): readonly Group[] {
		if (this.search) return this.foundGroups;
		return this.part && this.model ? this.partGroups(this.model) : this.groups;
	}

	partGroups(model: WeaponModel) {
		const shows = (row: Row | null) => !!row && partOf(model, row.target.instance, row.target.field) === this.part;
		return this.groups
			.map((group) => ({
				...group,
				rows: group.rows.filter((row) => shows(row) && !this.hidden.includes(row.key)),
				grids: group.grids.filter((grid) => grid.lines.some((line) => line.cells.some(shows))),
				unknown: group.unknown.filter((leaf) => leaf.part === this.part),
				actions: [],
				picker: null
			}))
			.filter((group) => group.rows.length || group.grids.length || group.unknown.length);
	}

	get foundGroups() {
		const has = matcher(this.search);
		return this.groups
			.map((group) => {
				const cells = group.grids.flatMap((grid) =>
					grid.lines.flatMap((line) =>
						(line.cells.filter(Boolean) as Row[]).map((cell) => ({
							...cell,
							label: grid.title + ', ' + cell.label
						}))
					)
				);
				return {
					...group,
					rows: group.rows
						.concat(cells)
						.filter((row) => has(row.label + ' ' + row.field) && !this.hidden.includes(row.key)),
					grids: [],
					unknown: group.unknown.filter((leaf) => has(leaf.label)),
					actions: [],
					picker: null
				};
			})
			.filter((group) => group.rows.length || group.unknown.length);
	}

	isOpen(group: Group) {
		return !!this.search || !this.closed[group.id];
	}

	toggle(id: string) {
		Vue.set(this.closed, id, !this.closed[id]);
	}

	get selectedRow() {
		return this.rows.find((row) => row.key === this.selected) || null;
	}

	@Watch('asset', { immediate: true })
	@Watch('visible')
	onAsset() {
		if (this.visible && this.asset && this.asset !== this.loadedFor) this.load();
	}

	@Watch('focus')
	onFocus() {
		if (!this.focus) return;
		const holds = (group: Group) =>
			group.rows.some((row) => row.key === this.focus) ||
			group.grids.some((grid) => grid.lines.some((line) => line.cells.some((cell) => cell?.key === this.focus)));
		const group = this.groups.find(holds);
		if (group) Vue.set(this.closed, group.id, false);
		this.$nextTick(() => {
			const element = this.$el.querySelector(`[data-key="${this.focus}"]`);
			if (element) element.scrollIntoView({ block: 'center' });
		});
	}

	// The records the reference rows point at now, project edits included.
	get referenced() {
		return this.rows
			.filter((row) => row.kind === 'ref')
			.map((row) => this.refOf(row)?.instance || '')
			.join(',');
	}

	@Watch('referenced')
	onReferenced() {
		this.nameReferences();
	}

	get referenceEdits() {
		return this.asset.row.kind === 'weapon' ? referenceEdits() : '';
	}

	// An edit for this weapon only can move its values to a private copy of a shared record.
	@Watch('referenceEdits')
	onReferenceEdits() {
		if (this.visible) this.load();
		else this.loadedFor = null;
	}

	async load() {
		const asset = this.asset;
		if (this.loadedFor !== asset) {
			this.loading = true;
			this.groups = [];
			this.usesText = '';
			this.names = {};
		}
		this.loadedFor = asset;
		this.error = '';
		try {
			const groups = asset.row.kind === 'ammo' ? await this.ammoGroups(asset) : await this.weaponGroups(asset);
			if (asset !== this.asset) return;
			this.groups = Object.freeze(groups);
			this.loading = false;
			this.onFocus();
		} catch (error) {
			if (asset !== this.asset) return;
			this.loading = false;
			this.error = 'Could not read this asset: ' + errorText(error);
		}
	}

	makeRow(owner: Owner, spec: FieldSpec, label = spec.label): Row {
		const target = targetOf(owner, spec.field);
		const kind = spec.kind || 'float';
		const enumType = spec.enumType || '';
		const ammo = kind === 'ref' && /(^|\.)ProjectileData$/.test(spec.field);
		if (kind === 'enum') this.loadEnum(enumType);
		return {
			key: fieldKey(target),
			label,
			unit: spec.unit || '',
			hint: spec.hint || '',
			field: spec.field,
			kind,
			enumType,
			unlimited: !!spec.unlimited,
			editable: !spec.readOnly && EDITABLE_KINDS.includes(kind),
			ammo,
			owner,
			target,
			loaded: valueAt(owner.instance, spec.field)
		};
	}

	group(id: string, title: string, owner: Owner | null, specs: FieldSpec[]): Group {
		const rows = owner ? expandSpecs(owner, specs).map((spec) => this.makeRow(owner, spec)) : [];
		return { id, title, note: '', rows, grids: [], unknown: [], actions: [], picker: null };
	}

	gridView(owner: Owner, grid: Grid): GridView {
		const lines = grid.rows.map((line) => ({
			label: line.label,
			cells: grid.columns.map((column) => {
				const field = line.path + '.' + column.field;
				if (valueAt(owner.instance, field) === undefined) return null;
				return this.makeRow(owner, {
					label: line.label + ', ' + column.label,
					field,
					unit: column.unit,
					hint: column.hint
				});
			})
		}));
		return {
			title: grid.title,
			columns: grid.columns.map((column) => column.label + (column.unit ? ' (' + column.unit + ')' : '')),
			lines: lines.filter((line) => line.cells.some(Boolean))
		};
	}

	async weaponGroups(asset: GameplayAsset): Promise<Group[]> {
		const document = weaponDocument(asset);
		await refreshWeapon(document);
		if (document.error) throw new Error(document.error);
		const model = document.model!;
		this.model = model;
		const owners: Record<WeaponOwner, Owner | null> = {
			data: model.data,
			firing: model.firing,
			primary: model.primary,
			projectile: model.projectile,
			sway: model.sway,
			aiming: model.aiming
		};
		const groups: Group[] = [];

		for (const section of WEAPON_SECTIONS) {
			const owner = owners[section.owner];
			const group = this.group(section.title.toLowerCase(), section.title, owner, section.specs);
			if (section.title === 'Projectile' && model.primary) this.projectileExtras(group, model, asset);
			if (section.grids && owner) {
				group.grids = section.grids
					.map((grid) => this.gridView(owner, grid))
					.filter((grid) => grid.lines.length);
			}
			if (group.rows.length || group.grids.length) groups.push(group);
		}

		model.zoomLevels.forEach((level, i) => {
			// The Aiming part names the values of the second level, which the weapon aims with.
			const aimed = (spec: FieldSpec) =>
				weaponFields.find((field) => i === 1 && field.owner === 'aimed' && field.field === spec.field);
			const specs = ZOOM_LEVEL.map((spec) => ({ ...spec, label: aimed(spec)?.label || spec.label }));
			groups.push(this.group('zoom' + i, 'Zoom level ' + (i + 1), level, specs));
		});

		groups.push(...this.attachmentGroups(model));
		groups.push(this.presentationGroup(asset));

		const advanced = this.group('advanced', 'Advanced', null, []);
		advanced.note = 'Fields without a confirmed meaning. Read-only.';
		for (const key of Object.keys(owners) as WeaponOwner[]) {
			const owner = owners[key];
			if (!owner) continue;
			const specs = WEAPON_SECTIONS.filter((section) => section.owner === key).flatMap((section) => [
				...section.specs,
				...(section.grids || []).flatMap(gridSpecs)
			]);
			// The projectile is the ammunition record: its Open link shows the fields the Ammunition editor labels.
			if (key === 'projectile') specs.push(...AMMO_SECTIONS.flatMap((section) => section.specs));
			for (const leaf of unknownLeaves(owner, specs)) {
				advanced.unknown.push({
					label: owner.instance.typeName + '.' + leaf.label,
					value: leaf.value,
					part: partOf(model, owner.instance.guid.toString(), leaf.label)
				});
			}
		}
		groups.push(advanced);
		return groups;
	}

	projectileExtras(group: Group, model: WeaponModel, asset: GameplayAsset) {
		const shot = group.rows.find((row) => row.field === 'Shot.ProjectileData');
		if (!shot) return;
		if (asset.row.unlock) group.picker = shot;
		group.note =
			'Launch velocity belongs to this firing function. Projectile speed and damage belong to the ammunition.';
		if (!model.projectile || !asset.row.unlock) return;
		group.actions.push({
			label: 'Make private ammunition for this weapon',
			hint: 'Copies the ammunition that this weapon fires. Only this weapon fires the copy.',
			run: () => this.duplicateAmmo(shot)
		});
	}

	attachmentGroups(model: WeaponModel): Group[] {
		return model.attachments.map((attachment, a) => {
			const group = this.group('attachment' + a, attachment.slot + ': ' + getFilename(attachment.name), null, []);
			group.note =
				attachment.modifiers.length || attachment.sway.length ? '' : 'No weapon modifier for this unlock';
			for (const entry of attachment.modifiers) {
				for (const modifier of entry.owners) {
					const type = modifier.instance.typeName;
					const specs = MODIFIER_SPECS[type] || [];
					group.rows.push(
						...expandSpecs(modifier, specs).map((spec) =>
							this.makeRow(modifier, spec, this.typeName(type) + ': ' + spec.label)
						)
					);
					group.unknown.push(
						...unknownLeaves(modifier, specs).map((leaf) => ({
							label: type + '.' + leaf.label,
							value: leaf.value
						}))
					);
				}
			}
			for (const sway of attachment.sway) group.grids.push(this.gridView(sway, SWAY_MODIFIER_GRID));
			return group;
		});
	}

	presentationGroup(asset: GameplayAsset): Group {
		const group = this.group('presentation', 'Presentation', null, []);
		group.actions.push({
			label: 'Open in Animation editor',
			hint: 'Shows the clips and gameplay markers of this weapon.',
			run: () =>
				showGameplay({
					kind: 'weapon',
					path: asset.row.path,
					partition: asset.row.partition,
					instance: asset.row.instance,
					section: 'animation'
				})
		});
		for (const link of asset.links.filter((l) => /mesh|Animation/.test(l.role))) {
			group.actions.push({
				label: link.role + ': ' + getFilename(link.name || link.path),
				hint: link.path,
				run: () => this.reveal(link.path)
			});
		}
		return group;
	}

	async ammoGroups(asset: GameplayAsset): Promise<Group[]> {
		const model = await resolveAmmo(asset);
		const owners = { data: model.data, explosion: model.explosion, dud: model.dud };
		const groups: Group[] = [];

		for (const section of AMMO_SECTIONS) {
			const group = this.group(section.title.toLowerCase(), section.title, owners[section.owner], section.specs);
			if (group.rows.length) groups.push(group);
		}
		if (model.explosion) groups.push(this.group('explosion', 'Explosion', model.explosion, EXPLOSION));
		if (model.dud) groups.push(this.group('dud', 'Dud explosion', model.dud, EXPLOSION));

		const advanced = this.group('advanced', 'Advanced', null, []);
		advanced.note = 'Fields without a confirmed meaning. Read-only.';
		advanced.unknown = unknownLeaves(
			model.data,
			AMMO_SECTIONS.flatMap((s) => s.specs)
		);
		groups.push(advanced);

		this.readUses(asset, model.data);
		return groups;
	}

	async readUses(asset: GameplayAsset, data: Owner) {
		try {
			const { uses, coverage } = await usesOf(data.partition, data.instance.guid.toString().toLowerCase());
			if (asset !== this.asset) return;
			const weapons = uses.filter((use) => use.kind === 'weapon').length;
			const vehicles = uses.filter((use) => use.kind === 'vehicle').length;
			const parts = [plural(weapons, 'weapon')];
			if (vehicles) parts.push(plural(vehicles, 'vehicle'));
			this.usesText =
				'Changes ' +
				parts.join(' and ') +
				' among the indexed sources. ' +
				(coverage || 'The index covers only loaded assets.');
		} catch (error) {
			if (asset === this.asset) this.usesText = 'Used by is unavailable: ' + errorText(error);
		}
	}

	// Names each referenced record once, from its asset name or the document's related links.
	async nameReferences() {
		const asset = this.asset;
		const unnamed: RefValue[] = [];
		for (const row of this.rows.filter((r) => r.kind === 'ref')) {
			for (const ref of [this.refOf(row), this.refOf(row, this.state(row).stock as RefValue | null)]) {
				if (!ref || this.names[ref.instance] !== undefined) continue;
				const link = asset.links.find((l) => l.instance.toLowerCase() === ref.instance);
				Vue.set(this.names, ref.instance, link ? link.name || link.path : '');
				if (!link) unnamed.push(ref);
			}
		}
		const readName = async (ref: RefValue) => {
			const instance = await readInstance(ref.partition, ref.instance);
			if (asset !== this.asset) return;
			const owner = instance ? { partition: ref.partition, instance } : null;
			Vue.set(this.names, ref.instance, owner ? assetName(owner) || instance!.typeName : 'Not loaded');
		};
		await Promise.all(unnamed.map(readName));
	}

	state(row: Row) {
		return fieldState(row.target, row.loaded);
	}

	// The current target of a reference row, with the partition an internal reference resolves to.
	refOf(row: Row, value = this.state(row).value as RefValue | null): RefValue | null {
		return isEmptyReference(value) ? null : { partition: partitionOf(value, row.owner), instance: value.instance };
	}

	refName(row: Row, value?: RefValue | null) {
		const ref = this.refOf(row, value);
		if (!ref) return 'None';
		const name = this.names[ref.instance];
		return name ? getFilename(name) : ref.instance.slice(0, 8);
	}

	loadEnum(type: string) {
		if (this.enums[type]) return;
		enumMembers(type).then((members) => {
			const options = members.map((member) => ({ value: member.value, label: enumLabel(member.name) }));
			this.$set(this.enums, type, options);
		});
	}

	enumOptions(row: Row) {
		return this.enums[row.enumType] || [];
	}

	text(row: Row) {
		const value = this.state(row).value;
		if (row.kind === 'enum') {
			const option = this.enumOptions(row).find((o) => o.value === Number(value));
			if (option) return option.label;
			// The serializer names the stored value.
			const enumValue = fieldAt(row.owner.instance, row.field)?.enumValue;
			return enumValue ? enumLabel(enumValue) : String(value);
		}
		if (row.unlimited && value === -1) return 'Unlimited (-1)';
		return this.format(value);
	}

	format(value: unknown): string {
		if (value === null || value === undefined) return 'None';
		if (typeof value === 'number') return String(Math.round(value * 10000) / 10000);
		if (typeof value === 'boolean') return value ? 'Yes' : 'No';
		if (Array.isArray(value)) return value.map((v) => this.format(v)).join(', ');
		return String(value);
	}

	tooltip(row: Row) {
		const stock = this.state(row).stock;
		const stockText = row.kind === 'ref' ? this.refName(row, stock as RefValue | null) : this.format(stock);
		const lines = ['Stock: ' + stockText, row.owner.instance.typeName + '.' + row.field];
		if (row.hint) lines.unshift(row.hint);
		if (!row.editable && row.kind !== 'ref') lines.push('Read-only in this editor.');
		return lines.join('\n');
	}

	scopeText(row: Row) {
		if (this.asset.row.kind === 'weapon') return 'Edits change this weapon only';
		const change = this.state(row).change;
		if (change)
			return (
				(change.scope === 'private' ? 'Private copy' : 'Shared record') + (change.live ? ', live' : ', draft')
			);
		return 'Edits change the shared record';
	}

	typeName(type: string) {
		return type
			.replace(/^Weapon/, '')
			.replace(/Modifier$/, '')
			.replace(/([a-z])([A-Z])/g, '$1 $2');
	}

	submit(row: Row, text: string) {
		if (!text) return;
		const value = /^unlimited/i.test(text) && row.unlimited ? -1 : parseNumber(text);
		if (!isFinite(value) || (row.kind === 'int' && !Number.isInteger(value))) {
			showError(`${row.label} needs ${row.kind === 'int' ? 'a whole number' : 'a number'}.`, this.asset.row.path);
			return;
		}
		this.commit(row, value);
	}

	commit(row: Row, value: unknown) {
		if (value === this.state(row).value) return;
		const scope = this.asset.row.kind === 'weapon' ? 'weapon' : 'shared';
		// editField shows a refusal in the document.
		editField(this.asset, row.target, value, scope, row.label, () => this.load()).catch(() => undefined);
	}

	reset(row: Row) {
		resetField(row.target, row.label);
	}

	reveal(path: string) {
		signals.reveal.emit(path);
	}

	revealRef(row: Row) {
		const ref = this.refOf(row);
		const name = ref && this.names[ref.instance];
		if (name && name.includes('/')) this.reveal(name);
		else showError('This record has no asset path to reveal.', this.asset.row.path);
	}

	async openAmmo(row: Row) {
		const ref = this.refOf(row)!;
		// The links of the document do not have a round that it got since it was opened.
		const { rows } = await loadCatalog('ammo');
		const round = rows.find((item) => (item.data || item.instance).toLowerCase() === ref.instance);
		showGameplay({
			kind: 'ammo',
			path: round ? round.path : this.refName(row),
			partition: ref.partition,
			instance: ref.instance,
			launcher: this.asset.links.find((l) => l.role === 'Primary fire')
		});
	}

	@Watch('groups')
	async loadAmmoOptions() {
		// These forms have no picker.
		if (this.part || this.search) return;
		if (!this.groups.some((group) => group.picker)) return;
		try {
			const { rows } = await loadCatalog('ammo');
			this.ammoOptions = rows
				.filter((row) => row.data)
				.map((row) => ({
					value: { partition: row.partition, instance: row.instance },
					label: row.name + (row.category ? ' (' + row.category + ')' : '')
				}));
		} catch (error) {
			this.ammoOptions = [];
		}
	}

	// A shot names its ammunition's blueprint and data, so an op of the server writes both.
	ammunitionArgs(shot: Row) {
		return {
			...weaponArgs(this.asset.row),
			shot: { partition: shot.target.partition, instance: shot.target.instance }
		};
	}

	assignAmmo(shot: Row, round: RefValue) {
		runOp('Assign ammunition', 'assignAmmunition', { ...this.ammunitionArgs(shot), round }).catch(() => undefined);
	}

	duplicateAmmo(shot: Row) {
		const name = this.asset.row.name + ' ammunition';
		const args = { ...this.ammunitionArgs(shot), name, type: 'copy' };
		runOp('Create ' + name, 'createAmmunition', args).catch(() => undefined);
	}
}
</script>
<style lang="scss" scoped>
.weapon-details {
	padding-bottom: 6px;
}
.group {
	border-bottom: 1px solid #15181b;
}
.group-head {
	display: flex;
	align-items: center;
	height: 24px;
	cursor: pointer;
	color: #e4e9ef;
}
.group-title {
	font-weight: bold;
}
.group-note {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	margin-left: 8px;
	color: #8d96a0;
	font-size: 11px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
/* CSS triangle: glyph arrows are not in the packaged font. */
.caret {
	width: 0;
	height: 0;
	margin: 0 6px 0 2px;
	border-left: 5px solid #8da1b6;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;
}
.caret.open {
	border-top: 5px solid #8da1b6;
	border-left: 4px solid transparent;
	border-right: 4px solid transparent;
	border-bottom: 0;
}
.group-body {
	padding: 0 0 6px 12px;
}
.field {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-height: 24px;
	min-width: 0;
	margin: 1px 0;
}
.field.focused {
	background: #2f4b63;
}
.label {
	flex: 0 0 45%;
	min-width: 0;
	padding-right: 6px;
	color: #abb3bd;
	line-height: 16px;
}
.unit {
	color: #6b737c;
}
.value {
	flex: 1 1 0;
	display: flex;
	align-items: center;
	min-width: 0;
}
.menu {
	flex: 1 1 auto;
	min-width: 0;
}
.changed .input,
.changed .ref-name,
.changed .check {
	color: #65b5ed;
}
.input {
	width: 100%;
	min-width: 0;
	height: 22px;
	padding: 0 6px;
	box-sizing: border-box;
	background: #1e2125;
	border: 1px solid #15181b;
	color: #e4e9ef;
}
.input:focus {
	border-color: #65b5ed;
}
.read-only {
	display: block;
	color: #8d96a0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.ref-name {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.reset {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #abb3bd;
	cursor: pointer;
	font-size: 11px;
}
.reset:hover {
	color: #fff;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 22px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.action.small {
	margin-left: 6px;
	padding: 0 6px;
}
.action:hover {
	border-color: #65b5ed;
}
.check {
	display: flex;
	align-items: center;
	color: #abb3bd;
	cursor: pointer;
}
.box {
	width: 10px;
	height: 10px;
	margin-right: 5px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.check.on .box {
	background: #65b5ed;
	border-color: #65b5ed;
}
.grid {
	margin: 4px 0;
}
.grid-line {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-height: 24px;
}
.grid-label {
	flex: 0 0 90px;
	color: #abb3bd;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}
.grid-title {
	color: #e4e9ef;
}
.grid-cell {
	flex: 1 1 0;
	min-width: 0;
	padding: 1px 2px;
}
.grid-cell.focused {
	background: #2f4b63;
}
.grid-head {
	color: #8d96a0;
	font-size: 11px;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}
.embedded .label {
	flex-basis: 44%;
}
.embedded .input {
	border-radius: 3px;
	font-size: 13px;
}
.embedded .group-title {
	color: #abb3bd;
}
.uses,
.selection {
	color: #8d96a0;
	font-size: 11px;
}
.uses {
	padding: 6px 0;
	color: #ffd27a;
}
.selection {
	padding: 4px 0;
	border-top: 1px solid #15181b;
}
.hint {
	padding: 10px;
	font-size: 12px;
	color: #abb3bd;
}
.error {
	padding: 6px 10px;
	font-size: 12px;
	color: #ffb3b3;
}
</style>
