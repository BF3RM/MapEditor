<template>
	<div class="value">
		<div @click="toggle" class="elements">
			<!-- CSS-triangle caret. This was element-ui's arrow icon (an <i> with an icon-font class), whose glyph
			     is `content: "\e6df"` in the icon font: Gameface prints a CSS escape in `content`
			     literally, so the header read "\e6df 2 elements". -->
			<span v-if="field.value.length" class="elements-caret" :class="{ open: visible }"></span>
			<span class="elements-count">{{ countLabel }}</span>
		</div>
		<div class="table-container" v-if="visible">
			<div class="table is-array-element">
				<div
					v-for="value in field.value"
					:key="value.name"
					class="array-row"
					:class="{ 'runtime-removed': isRemoved(value) }"
				>
					<!-- Component arrays get a per-element Remove (a structural override the ext
					     applies on this instance's clone). A removed element stays listed, struck
					     through, until the ext echoes the rebuilt object; Revert lives in Overrides. -->
					<!-- Gameface draws a native <button> with its own white face, ignoring our colours:
					     every inspector action is a plain element instead. -->
					<span
						v-if="isComponentArray && canChangeComponents && !isRemoved(value)"
						class="comp-remove"
						:title="
							'Remove this component from ' + (vehicle ? 'every vehicle of this kind' : 'this object')
						"
						@click.stop="onRemoveComponent(value)"
						><span class="comp-remove-bar"></span
					></span>
					<property
						:overrides="getOverrides(value.name)"
						class="arrayEntry"
						:autoOpen="autoOpen"
						:currentPath="currentPath"
						:partition="partition"
						:field="value"
						:instance="instance"
						@input="onInput($event, value)"
					></property>
				</div>
				<!-- They are not in the blueprint, so they have no fields here. -->
				<div v-for="{ type, guid } in added" :key="'add-' + guid" class="array-row runtime-added">
					<span
						v-if="vehicle && canChangeComponents"
						class="comp-remove"
						title="Remove this component from every vehicle of this kind"
						@click.stop="vehicle.remove([guid]).catch(() => undefined)"
						><span class="comp-remove-bar"></span
					></span>
					<span class="comp-badge">added</span>
					<span class="comp-type">{{ type }}</span>
					<span class="comp-key">{{ guid.slice(0, 8) }}</span>
				</div>
			</div>
			<AddType
				v-if="isComponentArray && canChangeComponents"
				:types="types"
				:label="vehicle ? 'Add component to every vehicle of this kind' : 'Add component'"
				:place="vehicle ? 'vehicles' : 'objects'"
				@add="onAddComponent"
			/>
			<div v-if="vehicle && vehicle.notice" class="comp-problem">{{ vehicle.notice }}</div>
		</div>
	</div>
</template>

<script lang="ts">
import Vue, { PropType } from 'vue';

import Partition from '../../../../types/ebx/Partition';
import Field from '../../../../types/ebx/Field';

import Property from './Property.vue';
import Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { addRecord, IEbxRecord, removeRecord } from '@/script/modules/StructuralOverrides';
import { GraphType, RecordValues, graphTypes, newElement } from '@/script/modules/GraphTypes';
import { isPartOpen, setPartOpen } from '@/script/modules/OpenParts';
import type { RecordSource } from '@/script/modules/RecordSource';
import AddType from '@/script/components/widgets/AddType.vue';

export default Vue.extend({
	name: 'ArrayProperty',
	// See Property.vue.
	inject: {
		propertyAccess: {
			default: () => ({ readOnly: false, ownOnly: false })
		},
		// Has the graph of the vehicle whose blueprint this shows.
		vehicleAccess: {
			default: () => ({ isVehicle: false, source: null })
		}
	},
	components: {
		AddType,
		Property
	},
	props: {
		partition: {
			type: Object as PropType<Partition>,
			required: true
		},
		instance: {
			type: Object as PropType<Instance>,
			required: true
		},
		field: {
			type: Object as PropType<Field<any>>,
			required: true
		},
		autoOpen: {
			type: Boolean,
			required: false
		},
		currentPath: {
			type: String,
			required: false
		},
		overrides: {
			type: Object,
			default() {
				return {};
			},
			required: false
		}
	},
	computed: {
		canChangeComponents(): boolean {
			const { propertyAccess, vehicleAccess } = this as any;
			const isLoading = vehicleAccess.isVehicle && !vehicleAccess.source;
			return !propertyAccess.readOnly && !propertyAccess.ownOnly && !isLoading;
		},
		countLabel(): string {
			const n = this.field.value.length;
			return n + (n === 1 ? ' element' : ' elements');
		},
		/** The `components` array of a GameObjectData (or any nested one): element refs to component data. */
		isComponentArray(): boolean {
			if (this.field.name !== 'components') {
				return false;
			}
			const first = (this.field.value as any[])[0];
			return first === undefined || (first && first.value instanceof Reference);
		},
		/** Add and remove records of this array (GameObject.EBXOverrides lists them under `__ops`). */
		runtimeOps(): IEbxRecord[] {
			const ops = this.overrides && (this.overrides as any).__ops;
			return Array.isArray(ops) ? ops : [];
		},
		vehicle(): RecordSource | null {
			return this.isComponentArray ? (this as any).vehicleAccess.source : null;
		},
		id(): string {
			return this.instance.guid.toString().toLowerCase();
		},
		types(): GraphType[] {
			return this.vehicle ? this.vehicle.typesBelow(this.id) : graphTypes('object');
		},
		added(): { type: string; guid: string }[] {
			if (this.vehicle) return this.vehicle.addedBelow(this.id);
			return this.runtimeOps.filter((op) => op.op === 'add').map((op) => op.element!);
		},
		removedGuids(): Set<string> {
			return new Set(
				this.runtimeOps
					.filter((op: IEbxRecord) => op.op === 'remove')
					.map((op: IEbxRecord) => String(op.key).toUpperCase())
			);
		}
	},
	methods: {
		toggle() {
			this.visible = !this.visible;
			setPartOpen(this, this.visible);
		},
		onInput(event: any) {
			this.$emit('input', event);
		},
		getOverrides(field: string): any {
			if (this.overrides) {
				return this.overrides[Number(field)];
			}
		},
		isRemoved(element: Field<any>): boolean {
			const ref = element && (element.value as any);
			if (!(ref instanceof Reference)) {
				return false;
			}
			const guid = ref.instanceGuid.toString();
			if (this.vehicle) return !this.vehicle.hasPart(guid.toLowerCase());
			return this.removedGuids.has(guid.toUpperCase());
		},
		// The records name this array with an empty path: the enclosing Property prepends its field.
		async onAddComponent(type: string, values: RecordValues) {
			if (this.vehicle) {
				this.vehicle.add(type, values, this.id).catch(() => undefined);
				return;
			}
			const { fields, guid } = await newElement(type, values);
			this.$emit('input', addRecord([], type, fields, guid));
		},
		onRemoveComponent(element: Field<any>) {
			const ref = element.value as any;
			if (!(ref instanceof Reference)) {
				return;
			}
			const guid = ref.instanceGuid.toString();
			if (this.vehicle) this.vehicle.remove([guid.toLowerCase()]).catch(() => undefined);
			else this.$emit('input', removeRecord([], guid));
		}
	},
	data() {
		return {
			visible: isPartOpen(
				this,
				this.field.value.length <= 10 &&
					['propertyConnections', 'linkConnections', 'eventConnections'].indexOf(this.field.name) < 0
			)
		};
	}
});
</script>

<style lang="scss" scoped>
/* Array field: a collapsible "N elements" header row, then an indented list of
   entries sharing the same left-guide nesting cue as structs/instances. */
.elements {
	display: flex;
	align-items: center;
	padding: 2px 6px;
	margin-bottom: 2px;
	font-size: 12px;
	color: #8da1b6;
	cursor: pointer;
	border-radius: 4px;
	user-select: none;

	&:hover {
		background-color: rgba(141, 161, 182, 0.07);
		color: #dfe4ea;
	}
}

/* Same CSS triangle as the inspector's other carets (InstanceProperty .type-caret). */
.elements-caret {
	flex: 0 0 auto;
	display: inline-block;
	width: 0;
	height: 0;
	margin-right: 6px;
	border-left: 5px solid #4ea3ff;
	border-top: 4px solid transparent;
	border-bottom: 4px solid transparent;

	&.open {
		transform: rotate(90deg);
	}
}

.value {
	vertical-align: text-top;

	::v-deep .el-select {
		width: 100%;
	}
}

.table-container {
	padding-left: 10px;
	margin-left: 1px;
	border-left: 1px solid rgba(141, 161, 182, 0.18);
}

/* Separate each array element a touch so lists of structs don't run together. */
.is-array-element > div + div {
	margin-top: 2px;
	padding-top: 2px;
	border-top: 1px solid rgba(255, 255, 255, 0.05);
}

/* Component add/remove (structural overrides). Flex, not grid: Gameface. */
.array-row {
	display: flex;
	flex-direction: row;
	align-items: flex-start;
	min-width: 0;

	> .arrayEntry {
		flex: 1 1 auto;
		min-width: 0;
	}

	&.runtime-removed {
		opacity: 0.45;
		text-decoration: line-through;
	}

	&.runtime-added {
		align-items: center;
		gap: 6px;
		padding: 3px 6px;
		font-size: 12px;
		color: #dfe4ea;
		background: rgba(224, 182, 78, 0.07);
		border-radius: 4px;
	}
}

.comp-remove {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	justify-content: center;
	width: 18px;
	height: 18px;
	margin: 5px 4px 0 0;
	box-sizing: border-box;
	background-color: #161924;
	border: 1px solid rgba(255, 255, 255, 0.15);
	border-radius: 4px;
	cursor: pointer;

	/* A drawn minus: the glyph is not in every font Gameface may fall back to. */
	.comp-remove-bar {
		width: 8px;
		height: 2px;
		background-color: #8da1b6;
		pointer-events: none;
	}

	&:hover {
		border-color: #ff6b6b;

		.comp-remove-bar {
			background-color: #ff6b6b;
		}
	}
}

.comp-badge {
	font-size: 10px;
	text-transform: uppercase;
	color: #e0b64e;
	font-weight: 700;
}

.comp-type {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
}

.comp-key {
	color: #8da1b6;
	font-family: monospace;
	font-size: 11px;
}

.comp-problem {
	margin: 4px 0 0 10px;
	font-size: 12px;
	color: #ff6b6b;
}
</style>
