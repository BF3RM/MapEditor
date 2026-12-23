<template>
	<div class="vehicle-details">
		<div v-if="error" class="error">{{ error }}</div>
		<div v-else-if="!vehicle" class="hint">Reading {{ asset.row.path }}...</div>
		<template v-else>
			<template v-for="block in shownBlocks">
				<div v-if="block.type === 'group'" :key="block.key" class="group-head" @click="toggle(block.group)">
					<span class="fx-caret" :class="{ open: !collapsed[block.group] }"></span>
					{{ block.text }}
				</div>
				<div v-else-if="block.type === 'sub'" :key="block.key" class="sub">
					<span class="sub-text" :title="block.title || ''">{{ block.text }}</span>
					<span v-for="action in block.actions" :key="action.label" class="action" @click="action.run">
						{{ action.label }}
					</span>
				</div>
				<div v-else-if="block.type === 'note'" :key="block.key" class="note" :class="{ warn: block.warn }">
					{{ block.text }}
				</div>
				<div
					v-else
					:key="block.key"
					class="field"
					:class="{ focused: block.key === focus, changed: state(block).changed }"
					:data-key="block.key"
				>
					<div class="label" :title="tooltip(block)">
						<span :class="{ explained: block.value.help }">{{ block.value.label }}</span>
					</div>
					<template v-if="block.editable">
						<div
							v-if="block.value.type === 'Boolean'"
							class="fx-checkbox"
							:class="{ checked: !!state(block).value }"
						>
							<span class="fx-checkbox-box" @click="commit(block, !state(block).value)">
								<span class="fx-check"></span>
							</span>
						</div>
						<input
							v-else
							class="value input"
							:value="block.key in drafts ? drafts[block.key] : displayValue(block)"
							@input="$set(drafts, block.key, $event.target.value)"
							@keydown.enter="commitText(block)"
							@blur="commitText(block)"
						/>
					</template>
					<div v-else class="value read-only" :title="block.reason">{{ display(block) }}</div>
					<div v-if="unlimited(block)" class="unit">Unlimited</div>
					<div v-else-if="enumName(block)" class="unit">{{ enumName(block) }}</div>
					<div v-if="state(block).changed" class="action" title="Reset to stock" @click="reset(block)">
						Reset
					</div>
					<div v-if="rowErrors[block.key]" class="row-error">{{ rowErrors[block.key] }}</div>
				</div>
			</template>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { Guid } from '@/script/types/Guid';
import Reference from '@/script/types/ebx/Reference';
import { editField, fieldKey, fieldState, openGameplay, resetField, usesOf } from '@/script/modules/Gameplay';
import type { GameplayAsset, GameplayLink, GameplayScope } from '@/script/modules/Gameplay';
import { fieldTarget, readSpawner, readVehicle } from '@/script/modules/VehicleData';
import type { VehicleDefinition, VehicleUnlock, VehicleValue, VehicleWeapon } from '@/script/modules/VehicleData';
import { partitionName } from '@/script/modules/MeshMaterials';
import type { Target } from '@/script/modules/MeshMaterials';
import { signals } from '@/script/modules/Signals';
import { errorText } from '@/script/modules/Utils';

interface Action {
	label: string;
	run: () => void;
}

interface Block {
	type: 'group' | 'sub' | 'note' | 'value';
	key: string;
	group: string;
	text?: string;
	title?: string;
	warn?: boolean;
	actions?: Action[];
	value?: VehicleValue;
	editable?: boolean;
	// Why a value is read-only, shown on hover.
	reason?: string;
	scope?: GameplayScope;
}

const NUMBER_TYPES = [
	'Float32',
	'Float64',
	'Int8',
	'Int16',
	'Int32',
	'Int64',
	'Uint8',
	'Uint16',
	'Uint32',
	'UInt8',
	'UInt16',
	'UInt32'
];

@Component
export default class VehicleDetails extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: true }) visible!: boolean;
	@Prop({ default: '' }) focus!: string;

	// Frozen, so Vue does not observe the partition instances.
	vehicle: Readonly<VehicleDefinition> | null = null;
	spawner: Readonly<{ owner: Target; values: VehicleValue[] }> | null = null;
	placements: GameplayLink[] | null = null;
	placementsError = '';
	error = '';
	collapsed: Record<string, boolean> = {};
	drafts: Record<string, string> = {};
	rowErrors: Record<string, string> = {};

	@Watch('asset', { immediate: true })
	async read() {
		const asset = this.asset;
		this.vehicle = null;
		this.spawner = null;
		this.placements = null;
		this.placementsError = '';
		this.error = '';
		this.drafts = {};
		this.rowErrors = {};
		try {
			const blueprint = window.editor.fbdMan.registerPartition(asset.row.path, new Guid(asset.row.partition));
			const vehicle = await readVehicle(blueprint);
			const spawner = asset.placement ? await readSpawner(asset.placement) : null;
			if (asset !== this.asset) return;
			this.vehicle = Object.freeze(vehicle);
			this.spawner = spawner && Object.freeze(spawner);
			this.$nextTick(this.showFocus);
		} catch (error) {
			if (asset === this.asset) this.error = 'Could not read the vehicle: ' + error;
			return;
		}
		if (asset.placement) return;
		try {
			const { uses } = await usesOf(asset.row.partition, asset.row.instance);
			if (asset === this.asset) this.placements = uses.filter((use) => use.role === 'Placement');
		} catch (error) {
			if (asset === this.asset) this.placementsError = errorText(error);
		}
	}

	get blocks(): Block[] {
		const vehicle = this.vehicle;
		if (!vehicle) return [];
		const blocks: Block[] = [];
		const keys = new Set<string>();
		// A record shared by two weapons of the vehicle shows twice. Only the first row keeps its field key for focus.
		const add = (block: Omit<Block, 'key'> & { key?: string }) => {
			const key = block.key && !keys.has(block.key) ? block.key : block.group + ':' + blocks.length;
			keys.add(key);
			blocks.push({ ...block, key } as Block);
		};

		add({ type: 'group', group: 'placement', text: 'Placement' });
		if (this.asset.placement) {
			if (!this.spawner) {
				add({
					type: 'note',
					group: 'placement',
					warn: true,
					text: 'The placed object has no spawner record in the loaded level data.'
				});
			} else {
				add({
					type: 'sub',
					group: 'placement',
					text: this.spawner.owner.instance.typeName,
					title: this.spawner.owner.partition.name + ' / ' + this.spawner.owner.instance.guid.toString(),
					actions: [{ label: 'Select in level', run: this.selectPlacement }]
				});
				add({
					type: 'note',
					group: 'placement',
					text: 'Team, timing and limits belong to this spawner, not to the vehicle definition. Edits are drafts for the next build, the running spawner keeps its data. Move it with the gizmo in the level viewport.'
				});
				this.addValues(add, 'placement', this.spawner.values, 'placement');
			}
		} else {
			add({
				type: 'note',
				group: 'placement',
				text: 'Opened from the catalog, so there is no placement. Pick a placed spawner below to see its team, timing and limits.'
			});
			if (this.placementsError) add({ type: 'note', group: 'placement', warn: true, text: this.placementsError });
			else if (!this.placements)
				add({ type: 'note', group: 'placement', text: 'Looking for placed spawners...' });
			else if (!this.placements.length)
				add({
					type: 'note',
					group: 'placement',
					text: 'No placed spawner in the loaded level uses this vehicle.'
				});
			for (const use of this.placements || []) {
				add({
					type: 'sub',
					group: 'placement',
					text: use.name,
					title: use.instance,
					actions: [{ label: 'Open', run: () => openGameplay('vehicle', this.asset.row.path, use.instance) }]
				});
			}
		}

		add({ type: 'group', group: 'definition', text: 'Definition' });
		add({
			type: 'note',
			group: 'definition',
			text: 'Shared by every spawner of this vehicle. Edits are drafts. Apply in Changes writes nested records for new spawns, values on the vehicle entity itself need a build. Vehicles already in the level keep their data.'
		});
		this.addValues(add, 'definition', vehicle.general);

		add({ type: 'group', group: 'seats', text: 'Seats (' + vehicle.seats.length + ')' });
		vehicle.seats.forEach((seat, index) => {
			const entry = seat.entry.instance;
			add({
				type: 'sub',
				group: 'seats',
				text: 'Seat ' + (index + 1) + (seat.antEntry ? ' - ' + seat.antEntry : ''),
				title: 'PlayerEntryComponentData ' + entry.guid.toString() + ', EntryOrderNumber ' + seat.order,
				actions: [{ label: 'Animation', run: () => this.openSeatAnimation(index) }]
			});
			this.addUnlocks(add, 'seats', seat.unlocks);
			this.addValues(add, 'seats', seat.turret);
			if (!seat.weapons.length) add({ type: 'note', group: 'seats', text: 'No weapon under this seat.' });
			for (const weapon of seat.weapons) this.addWeapon(add, 'seats', weapon);
		});
		for (const other of vehicle.otherEntries) {
			add({
				type: 'note',
				group: 'seats',
				text: other.entry.instance.typeName + ' (order ' + other.order + ') is not a selectable seat.'
			});
		}
		if (vehicle.unlockCount) {
			add({
				type: 'note',
				group: 'seats',
				text:
					vehicle.unlockCount +
					' unlock components. Branches under an unlock exist only for players who own it, so this list shows every possible weapon, not the active loadout.'
			});
		}

		if (vehicle.weapons.length) {
			add({ type: 'group', group: 'weapons', text: 'Weapons without a seat (' + vehicle.weapons.length + ')' });
			for (const weapon of vehicle.weapons) this.addWeapon(add, 'weapons', weapon);
		}

		add({ type: 'group', group: 'health', text: 'Health' });
		add({
			type: 'note',
			group: 'health',
			text: 'Health zones and thresholds are on the vehicle entity, independent of the state of each part.'
		});
		this.addValues(add, 'health', vehicle.health);

		add({ type: 'group', group: 'chassis', text: 'Chassis' });
		if (!vehicle.chassis.length)
			add({
				type: 'note',
				group: 'chassis',
				text: 'This vehicle has no ChassisComponentData with a vehicle config.'
			});
		this.addValues(add, 'chassis', vehicle.chassis);
		if (vehicle.gearbox.length) {
			add({ type: 'sub', group: 'chassis', text: 'Gearbox' });
			this.addValues(add, 'chassis', vehicle.gearbox);
		}

		add({ type: 'group', group: 'parts', text: 'Parts' });
		add({
			type: 'sub',
			group: 'parts',
			text: 'Extra components added to the chassis',
			actions: [{ label: 'Vehicle parts...', run: this.openParts }]
		});
		add({
			type: 'note',
			group: 'parts',
			text: 'Parts use their own copy of the chassis and respawn the placed vehicles after each change.'
		});
		return blocks;
	}

	get shownBlocks() {
		return this.blocks.filter((block) => block.type === 'group' || !this.collapsed[block.group]);
	}

	addValues(
		add: (block: Omit<Block, 'key'> & { key?: string }) => void,
		group: string,
		values: VehicleValue[],
		scope: GameplayScope = 'shared'
	) {
		for (const value of values) {
			const reason = this.readOnlyReason(value);
			add({ type: 'value', key: fieldKey(fieldTarget(value)), group, value, editable: !reason, reason, scope });
		}
	}

	addUnlocks(add: (block: Omit<Block, 'key'> & { key?: string }) => void, group: string, unlocks: VehicleUnlock[]) {
		for (const unlock of unlocks) {
			add({
				type: 'note',
				group,
				text: (unlock.inverted ? 'Removed when the player owns ' : 'Requires ') + unlock.asset
			});
		}
	}

	addWeapon(add: (block: Omit<Block, 'key'> & { key?: string }) => void, group: string, weapon: VehicleWeapon) {
		const actions: Action[] = [];
		const projectile = weapon.projectile;
		const ammoPath = projectile && this.projectilePath(weapon, projectile);
		if (ammoPath) actions.push({ label: 'Ammunition', run: () => openGameplay('ammo', ammoPath) });
		add({
			type: 'sub',
			group,
			text:
				'Weapon ' + (weapon.name || weapon.firingName || weapon.component.instance.guid.toString().slice(0, 8)),
			title:
				'WeaponComponentData ' +
				weapon.component.instance.guid.toString() +
				(weapon.firingName ? '\nFiring: ' + weapon.firingName : '') +
				(weapon.projectileName ? '\nProjectile: ' + weapon.projectileName : ''),
			actions
		});
		this.addUnlocks(add, group, weapon.unlocks);
		if (weapon.firing && weapon.firing.partition !== weapon.component.partition) {
			add({
				type: 'note',
				group,
				text: 'Firing values are in ' + weapon.firing.partition.name + ' and may be shared by other weapons.'
			});
		}
		if (!weapon.primaryFire) add({ type: 'note', group, warn: true, text: 'The firing data did not resolve.' });
		this.addValues(add, group, weapon.values);
	}

	projectilePath(weapon: VehicleWeapon, projectile: Reference) {
		if (projectile.partitionGuid.toString() !== Guid.EMPTY) return partitionName(projectile.partitionGuid);
		return weapon.primaryFire ? weapon.primaryFire.partition.name : '';
	}

	readOnlyReason(value: VehicleValue) {
		if (value.enumValue !== undefined) return '';
		if (value.type !== 'Boolean' && !NUMBER_TYPES.includes(value.type)) return value.type + ' is shown read-only';
		return '';
	}

	state(block: Block) {
		return fieldState(fieldTarget(block.value!), block.value!.value);
	}

	tooltip(block: Block) {
		const value = block.value!;
		const owner = value.owner.instance.typeName + '.' + value.path.join('.');
		const state = this.state(block);
		return (
			(value.help ? value.help + '\n' : '') +
			owner +
			(state.changed ? '\nStock: ' + this.format(state.stock) : '') +
			(block.reason ? '\n' + block.reason : '')
		);
	}

	display(block: Block) {
		return this.format(this.state(block).value);
	}

	// The enum name is known only for the loaded value.
	enumName(block: Block) {
		const value = block.value!;
		return value.enumValue !== undefined && this.state(block).value === value.value ? value.enumValue : '';
	}

	format(value: unknown) {
		if (typeof value === 'number') return String(Math.round(value * 10000) / 10000);
		return String(value);
	}

	unlimited(block: Block) {
		const field = block.value!.path[block.value!.path.length - 1];
		return (
			(field === 'MagazineCapacity' || field === 'NumberOfMagazines') && Number(this.state(block).value) === -1
		);
	}

	commitText(block: Block) {
		if (!(block.key in this.drafts)) return;
		const text = this.drafts[block.key].trim();
		const value = Number(text);
		if (text === '' || !isFinite(value)) {
			this.$set(this.rowErrors, block.key, 'Enter a number');
			return;
		}
		if (!block.value!.type.startsWith('Float') && !Number.isInteger(value)) {
			this.$set(this.rowErrors, block.key, 'Enter a whole number');
			return;
		}
		this.commit(block, value);
	}

	// The draft is dropped before the request, so Enter followed by blur sends one edit. A refusal restores it.
	async commit(block: Block, value: number | boolean) {
		const key = block.key;
		const draft = this.drafts[key];
		this.$delete(this.drafts, key);
		this.$delete(this.rowErrors, key);
		if (value === this.state(block).value) return;
		try {
			await editField(this.asset, fieldTarget(block.value!), value, block.scope);
		} catch (error) {
			if (draft !== undefined) this.$set(this.drafts, key, draft);
			this.$set(this.rowErrors, key, errorText(error));
		}
	}

	displayValue(block: Block) {
		const value = this.state(block).value;
		return typeof value === 'number' && block.value!.type.startsWith('Float')
			? Number(value.toPrecision(7))
			: value;
	}

	async reset(block: Block) {
		this.$delete(this.drafts, block.key);
		this.$delete(this.rowErrors, block.key);
		await resetField(fieldTarget(block.value!));
	}

	toggle(group: string) {
		this.$set(this.collapsed, group, !this.collapsed[group]);
	}

	@Watch('focus')
	showFocus() {
		const block = this.blocks.find((b) => b.key === this.focus);
		if (!block) return;
		this.$set(this.collapsed, block.group, false);
		this.$nextTick(() => {
			const row = this.$el.querySelector('[data-key="' + this.focus + '"]');
			const scroller = this.$el.parentElement;
			if (!row || !scroller) return;
			// Gameface has no scrollIntoView. The document body is the scrolling parent.
			const offset = row.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
			scroller.scrollTop += offset - scroller.clientHeight / 3;
		});
	}

	selectPlacement() {
		window.editor.Select(new Guid(this.asset.placement), false, true, true);
		window.editor.threeManager.focus();
	}

	openSeatAnimation(index: number) {
		signals.openGameplay.emit({
			kind: 'vehicle',
			path: this.asset.row.path,
			placement: this.asset.placement,
			section: 'animation',
			entry: index
		});
	}

	openParts() {
		signals.openVehicleParts.emit(this.asset.row.path);
	}
}
</script>
<style lang="scss" scoped>
.vehicle-details {
	padding: 2px 0 8px;
}
.group-head {
	display: flex;
	align-items: center;
	height: 26px;
	margin-top: 6px;
	color: #dfe4ea;
	border-bottom: 1px solid #15181b;
	cursor: pointer;
}
.sub {
	display: flex;
	align-items: center;
	min-height: 25px;
	margin-top: 6px;
	color: #dfe4ea;
}
.sub-text {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.field {
	display: flex;
	flex-direction: row;
	flex-wrap: wrap;
	align-items: center;
	min-height: 25px;
	margin: 2px 0;
	padding-left: 8px;
}
.field.focused {
	background-color: #1e2a36;
}
.field.changed > .label {
	color: #65b5ed;
}
.label {
	flex: 0 0 180px;
	color: #abb3bd;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.label > span {
	display: block;
	max-width: 100%;
	overflow: hidden;
	text-overflow: ellipsis;
}
.value {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}
.input {
	height: 22px;
	padding: 0 6px;
	color: #dfe4ea;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.input:focus {
	border-color: #65b5ed;
}
.read-only {
	color: #abb3bd;
}
.unit {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #abb3bd;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 22px;
	margin-left: 6px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.action:hover {
	border-color: #65b5ed;
}
.note {
	padding: 2px 8px;
	font-size: 12px;
	color: #abb3bd;
}
.note.warn {
	color: #ffd27a;
}
.row-error {
	flex: 0 0 100%;
	padding-left: 180px;
	font-size: 12px;
	color: #ffb3b3;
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
