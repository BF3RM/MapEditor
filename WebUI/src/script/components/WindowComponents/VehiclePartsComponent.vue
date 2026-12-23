<template>
	<WindowComponent :visible="state.visible" :title="title" :isDestructible="true" @update:visible="Close">
		<div class="container">
			<div class="row">
				<label>Vehicle</label>
				<SelectMenu v-model="target" :options="vehicles" @input="DescribeTarget" />
			</div>
			<div class="alert">
				Parts belong to the vehicle blueprint: every vehicle spawned from it carries them, and the
				editor's placed instances are respawned after each change. Offsets are in vehicle-local metres.
				A mesh part has no collision.
			</div>

			<div class="section-title">Parts on {{ shortName(target) || '(no vehicle)' }}</div>
			<ul class="part-list">
				<li v-if="parts.length === 0" class="empty">No parts. Add one below.</li>
				<li v-for="part in parts" :key="part.key" :class="{ selected: selectedKey === part.key }">
					<div class="p-head" @click="SelectPart(part)">
						<span class="p-name">{{ part.label || part.typeName || 'part' }}</span>
						<span class="p-meta">{{ partType(part) }}</span>
						<span class="p-meta">{{ (part.edits || []).length }} edit(s)</span>
					</div>
					<div class="p-body" v-if="selectedKey === part.key">
						<div class="row">
							<label>Offset</label>
							<input type="number" step="0.05" v-model.number="offset.x" />
							<input type="number" step="0.05" v-model.number="offset.y" />
							<input type="number" step="0.05" v-model.number="offset.z" />
							<button class="btn btn-sm btn-dark" @click="SetOffset(part)">Set</button>
						</div>
						<div class="row">
							<label>Field</label>
							<InputPlaceholder :value="fieldPath" text="config.lift">
								<input v-model="fieldPath" />
							</InputPlaceholder>
							<SelectMenu v-model="fieldType" :options="fieldTypes" />
							<InputPlaceholder :value="fieldValue" text="value">
								<input v-model="fieldValue" />
							</InputPlaceholder>
							<button class="btn btn-sm btn-dark" @click="EditField(part)">Edit</button>
						</div>
						<div class="row">
							<button class="btn btn-sm btn-danger" @click="Remove(part)">Remove part</button>
						</div>
					</div>
				</li>
			</ul>

			<div class="section-title">Add a part</div>
			<div class="row">
				<label>Copy from</label>
				<SelectMenu v-model="source" :options="vehicles" @input="DescribeSource" />
				<InputPlaceholder :value="filter" text="filter (Wing, Mesh, Engine...)">
					<input v-model="filter" />
				</InputPlaceholder>
			</div>
			<ul class="component-list">
				<li
					v-for="c in filteredComponents"
					:key="c.guid"
					@click="pick = c"
					:class="{ selected: pick && pick.guid === c.guid }"
					:style="{ paddingLeft: 6 + 10 * c.depth + 'px' }"
				>
					<span class="p-name">{{ c.type }}</span>
					<span class="p-meta">{{ String(c.guid).slice(0, 8) }}</span>
				</li>
			</ul>
			<div class="row">
				<label>or new</label>
				<InputPlaceholder :value="newType" text="type, e.g. WingComponentData">
					<input v-model="newType" />
				</InputPlaceholder>
				<InputPlaceholder :value="newLabel" text="label">
					<input v-model="newLabel" />
				</InputPlaceholder>
			</div>
			<div class="alert alert-success" v-if="hint">{{ hint }}</div>
		</div>
		<div class="footer">
			<button @click="Close" class="btn btn-lg btn-dark">Close</button>
			<button
				@click="ClearAll"
				class="btn btn-lg btn-danger"
				:disabled="parts.length === 0"
				:class="{ disabled: parts.length === 0 }"
			>
				{{ confirmClear ? 'Really remove all?' : 'Remove all parts' }}
			</button>
			<button @click="Add" class="btn btn-lg btn-success" :disabled="!canAdd" :class="{ disabled: !canAdd }">
				Add part
			</button>
		</div>
	</WindowComponent>
</template>
<script lang="ts">
import { defineComponent } from '@vue/composition-api';
import WindowComponent from './WindowComponent.vue';
import { IVehiclePart, IVehiclePartOp, VehiclePartDescribeMessage, VehiclePartEditMessage } from '@/script/messages/MessagesIndex';
import { signals } from '@/script/modules/Signals';
import { SignalConnection } from 'typed-signals';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';

interface IComponentRow {
	type: string;
	guid: string;
	partitionGuid: string;
	depth: number;
}

/**
 * "Add part" for vehicles (ext/Server/VehiclePartManager.lua): copy any component of any loaded vehicle
 * (a wing, an engine, a mesh, a weapon...) onto another vehicle's chassis, or add a new container of a
 * type, then offset it and edit its fields. Every change is one server-side layer version; the server
 * applies it, every client applies and acknowledges, and the editor's instances respawn.
 */
export default defineComponent({
	name: 'VehiclePartsComponent',
	components: { InputPlaceholder, SelectMenu, WindowComponent },
	data() {
		return {
			title: 'Vehicle parts',
			connections: [] as SignalConnection[],
			vehicles: [] as string[],
			target: '',
			source: '',
			parts: [] as IVehiclePart[],
			components: [] as IComponentRow[],
			pending: '' as '' | 'target' | 'source',
			filter: 'Component',
			pick: null as IComponentRow | null,
			newType: '',
			newLabel: '',
			selectedKey: '',
			offset: { x: 0, y: 0, z: 0 },
			fieldPath: 'config.lift',
			fieldType: 'Float32',
			fieldTypes: ['Float32', 'Int32', 'UInt32', 'Boolean', 'CString'],
			fieldValue: '',
			hint: '',
			confirmClear: false,
			state: { visible: false }
		};
	},
	computed: {
		filteredComponents(): IComponentRow[] {
			const f = this.filter.trim().toLowerCase();
			return this.components.filter((c: IComponentRow) => !f || c.type.toLowerCase().includes(f)).slice(0, 300);
		},
		canAdd(): boolean {
			return this.target !== '' && (this.pick !== null || this.newType.trim() !== '');
		}
	},
	mounted() {
		this.connections = [
			signals.openVehicleParts.connect((path) => this.Open(path)),
			signals.vehiclePartResult.connect(this.onResult.bind(this))
		];
		signals.menuRegistered.emit(['Gameplay', 'Vehicle parts...'], () => {
			this.Open();
		});
	},
	beforeDestroy() {
		this.connections.forEach((connection: SignalConnection) => connection.disconnect());
	},
	methods: {
		Open(path = '') {
			this.vehicles = this.loadedVehicles();
			const selected = path
				? this.vehicles.find((name) => name.toLowerCase() === path.toLowerCase())
				: this.selectedVehicle();
			this.target = selected || (path ? path : this.target) || this.vehicles[0] || '';
			this.source = this.source || this.vehicles[0] || '';
			this.hint = '';
			this.confirmClear = false;
			this.state.visible = true;
			this.DescribeTarget();
		},
		Close() {
			this.state.visible = false;
		},
		loadedVehicles(): string[] {
			return window.editor.blueprintManager.byType('VehicleBlueprint').map((bp) => String(bp.name)).sort();
		},
		selectedVehicle(): string {
			const group = window.editor.selectionGroup;
			const go = group && group.selectedGameObjects.length > 0 ? group.selectedGameObjects[0] : undefined;
			return go && go.blueprintCtrRef && go.blueprintCtrRef.typeName === 'VehicleBlueprint'
				? String(go.blueprintCtrRef.name)
				: '';
		},
		shortName(name: string): string {
			return name ? name.split('/').pop() || name : '';
		},
		partType(part: IVehiclePart): string {
			if (part.typeName) {
				return part.typeName;
			}
			return part.source ? 'copy ' + String(part.source.instanceGuid).slice(0, 8) : '';
		},
		DescribeTarget() {
			if (!this.target) {
				return;
			}
			this.pending = 'target';
			window.vext.SendMessage(new VehiclePartDescribeMessage(this.target));
		},
		DescribeSource() {
			if (!this.source) {
				return;
			}
			this.pending = 'source';
			this.pick = null;
			window.vext.SendMessage(new VehiclePartDescribeMessage(this.source));
		},
		send(ops: IVehiclePartOp[], what: string) {
			window.vext.SendMessage(new VehiclePartEditMessage(this.target, ops));
			this.hint = what + '...';
		},
		Add() {
			if (!this.canAdd) {
				return;
			}
			const part: IVehiclePart = { transform: { trans: { x: 0, y: 1, z: 0 } } };
			if (this.pick) {
				part.source = { partitionGuid: this.pick.partitionGuid, instanceGuid: this.pick.guid };
				part.label = this.newLabel.trim() || this.pick.type + ' from ' + this.shortName(this.source);
			} else {
				part.typeName = this.newType.trim();
				part.label = this.newLabel.trim() || part.typeName;
			}
			this.send([{ op: 'add', part }], 'Adding ' + part.label);
		},
		SelectPart(part: IVehiclePart) {
			this.selectedKey = this.selectedKey === part.key ? '' : String(part.key);
			const t = part.transform && part.transform.trans;
			this.offset = { x: t ? Number(t.x) : 0, y: t ? Number(t.y) : 0, z: t ? Number(t.z) : 0 };
		},
		SetOffset(part: IVehiclePart) {
			this.send(
				[{ op: 'set', key: part.key, transform: { trans: { ...this.offset } } }],
				'Moving ' + (part.label || part.key)
			);
		},
		EditField(part: IVehiclePart) {
			const path = this.fieldPath.trim().split('.').filter((s) => s.length > 0);
			if (path.length === 0) {
				return;
			}
			let value: any = this.fieldValue;
			if (this.fieldType === 'Boolean') {
				value = value === 'true' || value === '1';
			} else if (this.fieldType !== 'CString') {
				value = Number(value);
			}
			// The chain the server's ApplyEdit walks: intermediate nodes carry only the field name.
			let chain: any = { field: path[path.length - 1], type: this.fieldType, value };
			for (let i = path.length - 2; i >= 0; i--) {
				chain = { field: path[i], value: chain };
			}
			this.send([{ op: 'edit', key: part.key, chain }], 'Editing ' + this.fieldPath);
		},
		Remove(part: IVehiclePart) {
			this.send([{ op: 'remove', key: part.key }], 'Removing ' + (part.label || part.key));
		},
		ClearAll() {
			if (!this.confirmClear) {
				this.confirmClear = true;
				return;
			}
			this.confirmClear = false;
			this.send([{ op: 'clear' }], 'Removing all parts');
		},
		onResult(result: any) {
			if (result && result.describe) {
				const d = result.describe;
				const list = (v: any) => (Array.isArray(v) ? v : Object.values(v || {}));
				if (this.pending === 'source' || (this.pending === '' && d.name === this.source && d.name !== this.target)) {
					this.components = list(d.components) as IComponentRow[];
				} else {
					this.parts = list(d.parts && d.parts.parts) as IVehiclePart[];
					if (this.components.length === 0 && this.source === d.name) {
						this.components = list(d.components) as IComponentRow[];
					}
				}
				if (this.pending === 'target' && this.components.length === 0 && this.source) {
					this.DescribeSource();
					return;
				}
				this.pending = '';
				return;
			}
			if (result && result.ok === false) {
				this.hint = 'Refused: ' + String(result.error);
				return;
			}
			const entry = result && result.entry;
			const n = entry && entry.parts ? (Array.isArray(entry.parts) ? entry.parts.length : Object.keys(entry.parts).length) : 0;
			this.hint = 'Done: v' + (entry ? entry.version : '?') + ', ' + n + ' part(s)';
			this.DescribeTarget();
		}
	}
});
</script>
<style lang="scss" scoped>
.container {
	display: flex;
	flex-direction: column;
	gap: 6px;
	min-width: 560px;
	max-height: 70vh;
	overflow-y: auto;
	padding: 8px;
	color: #dfe4ea;
}
.row {
	display: flex;
	gap: 6px;
	align-items: center;
	label {
		min-width: 70px;
	}
	input,
	.select-menu {
		flex: 1 1 0px;
		min-width: 0;
	}
}
.section-title {
	font-weight: bold;
	margin-top: 6px;
}
.part-list,
.component-list {
	list-style: none;
	margin: 0;
	padding: 0;
	border: 1px solid #333;
	max-height: 200px;
	overflow-y: auto;
	li {
		padding: 3px 6px;
		cursor: pointer;
		&.selected {
			background: #2a4a6a;
		}
		&.empty {
			opacity: 0.6;
			cursor: default;
		}
	}
}
.p-head {
	display: flex;
	gap: 10px;
}
.p-meta {
	opacity: 0.7;
}
.p-body {
	padding: 4px 0 4px 10px;
	display: flex;
	flex-direction: column;
	gap: 4px;
}
.footer {
	display: flex;
	gap: 6px;
	justify-content: flex-end;
	padding: 8px;
}
</style>
