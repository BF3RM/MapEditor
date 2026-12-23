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
						v-if="isComponentArray && canChangeComponents && !networked && !isRemoved(value)"
						class="comp-remove"
						title="Remove this component from this instance (recorded as an override; revert from the Overrides panel)"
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
				<!-- Components this instance added at runtime (structural overrides). They are not in
				     the base partition, so they cannot render as fields; list them so the add is visible. -->
				<div v-for="op in runtimeAdds" :key="'add-' + op.element.guid" class="array-row runtime-added">
					<span class="comp-badge">runtime</span>
					<span class="comp-type">{{ op.element.type }}</span>
					<span class="comp-key">{{ op.element.guid.slice(0, 8) }}</span>
				</div>
			</div>
			<div v-if="isComponentArray && canChangeComponents" class="comp-add">
				<!-- A vehicle (networked blueprint) cannot build a runtime component on either realm, and
				     the ext refuses the op (GameObject:SetOverrides) -- so offer nothing to click. -->
				<span
					v-if="networked"
					class="comp-add-none comp-add-networked"
					title="A networked blueprint (vehicle) cannot build or drop components at runtime; the realms refuse the edit"
				>
					Components cannot be added or removed on a vehicle
				</span>
				<template v-else-if="allowedTypes.length > 0 || unrestricted">
					<!-- Gameface port: no native <select>; the allowlisted types are chips, like variations. -->
					<div v-if="!unrestricted" class="comp-add-types">
						<span
							v-for="t in allowedTypes"
							:key="t"
							class="comp-add-chip"
							:class="{ active: addType === t }"
							@click.stop="addType = t"
							>{{ t }}</span
						>
					</div>
					<InputPlaceholder v-else :value="addType" text="Type name (unrestricted dev instance)">
						<input v-model="addType" class="comp-add-type" />
					</InputPlaceholder>
					<span
						class="comp-add-btn"
						:class="{ disabled: !addType }"
						title="Append a new component of this type to this instance. Only types the ext allowlists (ME_CONFIG.COMPONENT_ADD_ALLOWED) are offered; anything else is refused by the realm."
						@click.stop="onAddComponent"
					>
						+ Add component
					</span>
				</template>
				<span v-else class="comp-add-none" title="ME_CONFIG.COMPONENT_ADD_ALLOWED is empty or not received yet">
					Add component: no type allowlisted
				</span>
			</div>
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
import { IEditorConfig, signals } from '@/script/modules/Signals';
import { isPartOpen, setPartOpen } from '@/script/modules/OpenParts';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

export default Vue.extend({
	name: 'ArrayProperty',
	// See Property.vue.
	inject: {
		propertyAccess: {
			default: () => ({ readOnly: false, ownOnly: false })
		}
	},
	components: {
		InputPlaceholder,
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
			const access = (this as any).propertyAccess;
			return !access.readOnly && !access.ownOnly;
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
		/**
		 * Is this array on a NETWORKED blueprint (a vehicle)? The partition being inspected is the
		 * blueprint's, so its primary instance names the type; the selected object's blueprint ref
		 * is the fallback while the partition is still loading.
		 */
		networked(): boolean {
			const p: any = this.partition;
			const primary = p && p.primaryInstance;
			if (primary && primary.typeName) {
				return primary.typeName === 'VehicleBlueprint';
			}
			const e: any = (window as any).editor;
			const sel = e && e.selectionGroup ? e.selectionGroup.selectedGameObjects : [];
			return sel.some(
				(go: any) => go && go.blueprintCtrRef && go.blueprintCtrRef.typeName === 'VehicleBlueprint'
			);
		},
		runtimeAdds(): IEbxRecord[] {
			return this.runtimeOps.filter((op: IEbxRecord) => op.op === 'add');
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
			return this.removedGuids.has(ref.instanceGuid.toString().toUpperCase());
		},
		// The records name this array with an empty path: the enclosing Property prepends its field.
		onAddComponent() {
			if (!this.addType) {
				return;
			}
			const realm = { value: window.editor.config.componentRealm(this.addType) };
			this.$emit('input', addRecord([], this.addType, { realm }));
		},
		onRemoveComponent(element: Field<any>) {
			const ref = element.value as any;
			if (!(ref instanceof Reference)) {
				return;
			}
			this.$emit('input', removeRecord([], ref.instanceGuid.toString()));
		}
	},
	data() {
		// The allowlist the ext pushed (SetEditorConfig). Kept in data, not read off editor.config
		// in a computed: editor.config is a plain object, so a computed would freeze on whatever it
		// held when this array first rendered -- empty, when the inspector opened before the push.
		const cfg = (window as any).editor && (window as any).editor.config;
		const allowed: string[] = cfg && Array.isArray(cfg.componentAddAllowed) ? cfg.componentAddAllowed.slice() : [];
		return {
			allowedTypes: allowed,
			unrestricted: !!(cfg && cfg.componentAddUnrestricted),
			addType: allowed.length > 0 ? allowed[0] : '',
			visible: isPartOpen(
				this,
				this.field.value.length <= 10 &&
					['propertyConnections', 'linkConnections', 'eventConnections'].indexOf(this.field.name) < 0
			)
		};
	},
	mounted() {
		const onConfig = (config: IEditorConfig) => {
			this.allowedTypes = (config.componentAddAllowed || []).slice();
			this.unrestricted = !!config.componentAddUnrestricted;
			if (!this.addType || (!this.unrestricted && this.allowedTypes.indexOf(this.addType) < 0)) {
				this.addType = this.allowedTypes.length > 0 ? this.allowedTypes[0] : '';
			}
		};
		(this as any).configConnection = signals.setEditorConfig.connect(onConfig);
	},
	beforeDestroy() {
		const c = (this as any).configConnection;
		if (c) {
			c.disconnect();
		}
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

.comp-add {
	display: flex;
	flex-direction: row;
	align-items: center;
	gap: 6px;
	margin: 6px 0 2px 10px;
	font-size: 12px;

	.comp-add-types {
		flex: 1 1 auto;
		min-width: 0;
		display: flex;
		flex-direction: row;
		flex-wrap: wrap;
		gap: 4px;
	}

	.comp-add-chip {
		padding: 2px 8px;
		color: #8da1b6;
		background: #161924;
		border: 1px solid rgba(255, 255, 255, 0.15);
		border-radius: 10px;
		cursor: pointer;
		white-space: nowrap;

		&.active {
			color: #037fff;
			border-color: #037fff;
			background: #313848;
		}
	}

	.comp-add-type {
		flex: 1 1 auto;
		min-width: 0;
		height: 24px;
		color: #dfe4ea;
		background: #161924;
		border: 1px solid rgba(255, 255, 255, 0.15);
		border-radius: 4px;
		padding: 0 6px;
	}

	.comp-add-btn {
		flex: 0 0 auto;
		display: flex;
		align-items: center;
		height: 24px;
		box-sizing: border-box;
		padding: 0 10px;
		color: #dfe4ea;
		background-color: #313848;
		border: 1px solid rgba(255, 255, 255, 0.15);
		border-radius: 4px;
		cursor: pointer;
		white-space: nowrap;

		&:hover {
			color: #037fff;
			border-color: #037fff;
		}

		&.disabled {
			opacity: 0.5;
			cursor: default;
		}
	}

	.comp-add-none {
		color: #7a8797;
	}
}
</style>
