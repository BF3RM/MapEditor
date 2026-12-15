<template>
	<div
		v-if="field.name !== 'name'"
		class="row"
		:class="['row-' + rowKind, 'row-type-' + valueKind, { overridden: isOverridden }]"
	>
		<div
			class="is-family-code is-narrow field-name"
			:class="{ numbered: !isNaN(Number(field.name)) }"
			:title="titleName"
		>
			{{ titleName }}
		</div>
		<div class="field-value">
			<div class="field-spacer">
				<label v-if="shaderColorName" class="shader-color">
					<span :style="{ backgroundColor: shaderHex }"></span>
					{{ shaderColorName }}
					<input
						aria-label="Color for selection"
						title="Apply an sRGB hex color to this selection. Alpha stays unchanged."
						maxlength="7"
						:value="shaderHex"
						@change="setShaderColor"
					/>
				</label>
				<component
					:type="field.type"
					:class="field.type"
					:autoOpen="autoOpen"
					:currentPath="currentPath"
					:is="propertyComponent"
					:partition="partition"
					:field="field"
					:value="getValue()"
					@input="onChangeValue(field.name, $event)"
					:instance="instance"
					:reference="field.value"
					:overrides="getOverrides()"
					:enumType="enumType || undefined"
				></component>
			</div>
			<!-- An <img>, not a glyph: the revert arrow is in no font Gameface has. A plain element,
			     not a <button>: Gameface paints a native white button face over our colours. -->
			<span
				v-if="isOverridden && isLeaf"
				class="field-revert"
				@click="revert"
				title="Revert this field to the blueprint value"
				><img class="field-revert-icon" :src="revertIcon" alt=""
			/></span>
		</div>
	</div>
</template>

<script lang="ts">
import Vue, { PropType } from 'vue';
import { Color } from 'three';
import { Vec4 } from '@/script/types/primitives/Vec4';

import Partition from '../../../../types/ebx/Partition';
import Field from '../../../../types/ebx/Field';

import LinearTransformControl from '@/script/components/controls/LinearTransformControl.vue';
import StringControl from '@/script/components/controls/StringControl.vue';
import NumberControl from '@/script/components/controls/NumberControl.vue';
import BoolControl from '@/script/components/controls/BoolControl.vue';
import Vec2Control from '@/script/components/controls/Vec2Control.vue';
import Vec3Control from '@/script/components/controls/Vec3Control.vue';
import Vec4Control from '@/script/components/controls/Vec4Control.vue';
import GuidControl from '@/script/components/controls/GuidControl.vue';
import Instance from '@/script/types/ebx/Instance';
import { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';
import { CtrRef } from '@/script/types/CtrRef';

// Frostbite scalar type-names. The live VEXT serializer emits engine names
// (Uint32, Float32, Int64, CString, ...) while the old webx JSON used pipeline
// names (Single, Int32, UInt32, String). Handle BOTH so scalars never fall through
// to ObjectProperty (which would iterate a string's characters / render a number blank).
const NUMBER_TYPES = new Set([
	'Single',
	'Double',
	'Float8',
	'Float16',
	'Float32',
	'Float64',
	'Int8',
	'Int16',
	'Int32',
	'Int64',
	'Uint8',
	'Uint16',
	'Uint32',
	'Uint64',
	'UInt16',
	'UInt32',
	'UInt64',
	'SByte',
	'Byte'
]);
const STRING_TYPES = new Set(['String', 'CString']);
const BOOL_TYPES = new Set(['Boolean', 'Bool']);
// Fields Frostbite declares as a plain integer but which hold an enum. WebX types
// GameObjectData.isEventConnectionTarget as SByte, yet the engine (and the ext, see
// AssetFactory.lua) writes Realm values into it -- so show the Realm name, not "3.00".
const FIELD_ENUMS: { [field: string]: string } = {
	isEventConnectionTarget: 'Realm',
	isPropertyConnectionTarget: 'Realm'
};
const REVERT_ICON = require('@/icons/editor/new/revert.svg');
// Single-line label|value row (primitives + guid + enum + bool).
const INLINE_TYPES = new Set([...NUMBER_TYPES, ...STRING_TYPES, ...BOOL_TYPES, 'Guid']);
// Full-width label-above-control row (grouped vector/transform editors).
const WIDE_TYPES = new Set(['Vec2', 'Vec3', 'Vec4', 'LinearTransform']);

export default Vue.extend({
	name: 'Property',
	props: {
		shaderColorName: {
			type: String,
			default: ''
		},
		partition: {
			type: Object as PropType<Partition>,
			required: true
		},
		field: {
			type: Object as PropType<Field<Instance>>,
			required: true
		},
		instance: {
			type: Object as PropType<Instance>,
			required: true
		},
		currentPath: {
			type: String,
			required: true
		},
		autoOpen: {
			type: Boolean,
			required: false
		},
		overrides: {
			type: undefined,
			default() {
				return null;
			},
			required: false
		}
	},
	methods: {
		setShaderColor(event: Event) {
			const input = event.target as HTMLInputElement;
			const hex = input.value.trim().replace(/^#/, '');
			if (!/^[a-f0-9]{6}$/i.test(hex)) {
				input.value = this.shaderHex;
				return;
			}
			const color = new Color().setHex(parseInt(hex, 16), 'srgb-linear').convertSRGBToLinear();
			const value = new Vec4(color.r, color.g, color.b, this.shaderColor.w);
			this.onChangeValue(this.field.name, value);
		},
		onChangeValue(field: string, newValue: any) {
			// A reference pick (ReferenceProperty) is not a value edit. The ext's edit grammar
			// recurses on field names until the type is printable and then assigns a scalar, so
			// "point this field at that instance" needs its own terminal: a `ref: true` node whose
			// value is {partitionGuid, instanceGuid}. Mark it here, where the field NAME is known —
			// the picker itself only knows the target.
			// A STRUCTURAL op from ArrayProperty (add/remove a component) is already terminal: it
			// names no value, so it must not be wrapped in one. Attach the field name and the
			// instance it lives on, and pass it up as the chain's end (StructuralOverrides.ts).
			if (newValue && (newValue.op === 'add' || newValue.op === 'remove') && newValue.field === undefined) {
				const opOut: any = {
					...newValue,
					reference: new CtrRef(undefined, undefined, this.partition.guid, this.instance.guid),
					field: field
				};
				this.$emit('input', opOut);
				return;
			}
			if (newValue && newValue.__ref === true) {
				const refOut: any = {
					reference: new CtrRef(undefined, undefined, this.partition.guid, this.instance.guid),
					field: field,
					type: this.field.type,
					ref: true,
					value: {
						partitionGuid: newValue.partitionGuid,
						instanceGuid: newValue.instanceGuid
					},
					oldValue: newValue.__refOld
				};
				this.$emit('input', refOut);
				return;
			}
			const out: IEBXFieldData = {
				reference: new CtrRef(undefined, undefined, this.partition.guid, this.instance.guid),
				field: field,
				type: this.field.type,
				value: newValue,
				oldValue: this.field.value
			};
			this.$emit('input', out);
		},
		getValue() {
			if (this.overrides) {
				return this.overrides;
			}
			return this.field.value;
		},
		getOverrides() {
			if (this.overrides) {
				return this.overrides;
			}
		},
		// Revert an overridden field back to the blueprint's value (this.field.value is the base
		// partition value; getValue() only shows the override on top). Round-trips through the
		// normal edit path so the ext writes the base value back onto this instance's clone.
		revert() {
			this.onChangeValue(this.field.name, this.field.value);
		}
	},
	computed: {
		shaderColor(): Vec4 {
			return this.getValue() as unknown as Vec4;
		},
		shaderHex(): string {
			const value = this.shaderColor;
			const color = new Color(value.x, value.y, value.z).convertLinearToSRGB();
			const hex = color.toArray().map((channel) => {
				const byte = Math.round(Math.max(0, Math.min(1, channel)) * 255);
				return byte.toString(16).padStart(2, '0');
			});
			return '#' + hex.join('');
		},
		// An override exists for THIS field (getOverrides fanned a value down to us). Also true
		// for the container rows on the path to a leaf override, which get the highlight but no
		// revert button (revert is per-value, shown only on leaves).
		isOverridden(): boolean {
			return this.overrides !== null && this.overrides !== undefined;
		},
		// A concrete value row (scalar / enum / vector), not a container (array/reference/struct).
		isLeaf(): boolean {
			return this.rowKind !== 'container';
		},
		revertIcon(): string {
			return REVERT_ICON;
		},
		// The enum a field holds, when its EBX type is not itself the enum (see FIELD_ENUMS).
		enumType(): string {
			const mapped = FIELD_ENUMS[this.field.name];
			return mapped && typeof this.field.value === 'number' ? mapped : '';
		},
		// What the value control is, for sizing the value column (styling only).
		valueKind(): string {
			if (this.field.isEnum() || this.enumType) {
				return 'enum';
			}
			if (BOOL_TYPES.has(this.field.type)) {
				return 'bool';
			}
			if (NUMBER_TYPES.has(this.field.type)) {
				return 'number';
			}
			if (STRING_TYPES.has(this.field.type) || this.field.type === 'Guid') {
				return 'text';
			}
			return 'other';
		},
		// Layout hint for styling only (does NOT affect which control renders):
		//   inline    -> label | value on one line (primitives, enums, bools)
		//   wide      -> label above a full-width control (Vec3 / LinearTransform)
		//   container -> label above an indented, nested block (arrays, refs, structs)
		rowKind(): string {
			if (Array.isArray(this.field.value)) {
				return 'container';
			}
			if (this.field.isReference()) {
				return 'container';
			}
			if (this.field.isEnum()) {
				return 'inline';
			}
			if (WIDE_TYPES.has(this.field.type)) {
				return 'wide';
			}
			if (INLINE_TYPES.has(this.field.type)) {
				return 'inline';
			}
			return 'container';
		},
		propertyComponent() {
			if (Array.isArray(this.field.value)) {
				return () => import('./ArrayProperty.vue');
			} else if (this.field.isReference()) {
				return () => import('./ReferenceProperty.vue');
			}

			const type: any = async () => {
				// Enums first: their $type is the enum's own name, so it must not be
				// mistaken for an unknown struct and fall through to ObjectProperty.
				if (this.field.isEnum() || this.enumType) {
					return import('./EnumProperty.vue');
				}
				switch (this.field.type) {
					case 'Vec2':
						return Vec2Control;
					case 'Vec3':
						return Vec3Control;
					case 'Vec4':
						return Vec4Control;
					case 'LinearTransform':
						// null = the server left it unread on purpose (see Field.parseValue, $unread).
						if (this.field.value == null) {
							return {
								render(h: any) {
									return h(
										'span',
										{
											class: 'unread-field',
											attrs: { title: 'Not read: reading transforms off EBX crashes the server' }
										},
										'not read'
									);
								}
							};
						}
						return LinearTransformControl;
					case 'Boolean':
					case 'Bool':
						return BoolControl;
					case 'Guid':
						return GuidControl;
				}
				if (STRING_TYPES.has(this.field.type)) {
					return StringControl;
				}
				if (NUMBER_TYPES.has(this.field.type)) {
					return NumberControl;
				}
				// Unknown / composite type -> generic nested key/value renderer.
				return import('./ObjectProperty.vue');
			};

			return type;
		},
		titleName() {
			if (!isNaN(Number(this.field.name))) {
				return '[' + this.field.name + ']';
			}
			return (this.field.name[0].toUpperCase() + this.field.name.substring(1)).replace(
				/([a-z0-9])([A-Z])/g,
				'$1 $2'
			); // Make first character uppercase and make it Title Case
		}
	},
	components: {
		StringControl,
		NumberControl,
		BoolControl
	}
});
</script>
<style lang="scss" scoped>
/* Inspector field row — name -> value, aligned like a game-engine inspector.
   Palette reused from the editor theme (style.scss / EditorComponent.vue):
     muted label  #8da1b6   value text #dfe4ea   accent #037fff
     deep field bg #161924  hairline rgba(255,255,255,.15) */

.shader-color {
	display: flex;
	align-items: center;
	color: #dfe4ea;
	margin-bottom: 4px;

	span {
		width: 15px;
		height: 15px;
		margin-right: 6px;
		border: 1px solid #161924;
	}

	input {
		width: 76px;
		margin-left: auto;
		font-family: monospace;
	}
}

.row {
	border-radius: 4px;
	/* Gameface (Cohtml) has no CSS Grid -> flexbox everywhere. */
	display: flex;
	min-width: 0;
}

.field-name {
	/* Readable muted label instead of the raw monospace it used before. */
	font-family: 'Roboto', sans-serif;
	font-size: 12px;
	color: #8da1b6;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
	min-width: 0;
}

.field-name.numbered {
	display: none;
}

.field-value {
	min-width: 0;
}

/* Overridden field: amber label + faint wash so it stands out from base values, plus a small
   revert button to the right of the input. Highlight also lands on the container rows on the
   path to the override (Unity-style); the revert button only renders on leaf value rows. */
.row.overridden {
	background-color: rgba(224, 182, 78, 0.07);
}
.row.overridden > .field-name {
	color: #e0b64e;
	font-weight: 500;
}
.field-revert {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	justify-content: center;
	margin-left: 6px;
	box-sizing: border-box;
	width: 20px;
	height: 20px;
	padding: 2px;
	background-color: rgba(255, 255, 255, 0.06);
	border: 1px solid rgba(255, 255, 255, 0.15);
	border-radius: 4px;
	cursor: pointer;
}
.field-revert:hover {
	background-color: rgba(224, 82, 82, 0.2);
	border-color: #e05252;
}
/* Gameface does not reliably bubble a click from a child <img> to its parent's handler. */
.field-revert-icon {
	width: 100%;
	height: 100%;
	pointer-events: none;
}

/* --- inline: single-line label | value (strings, numbers, bools, enums) --- */
/* The label takes what the value leaves and WRAPS rather than truncating: "Is Event Connection
   Target" used to read "Is Event Connect...", and a label you cannot read is not a label. The
   value column is sized by what it holds (row-type-*), so a checkbox does not reserve the width of
   a text box. Margins, not `gap`: the layout must not depend on gap support in Gameface. */
.row-inline {
	flex-direction: row;
	flex-wrap: nowrap;
	align-items: center;
	padding: 2px 6px;
	min-height: 26px;

	> .field-name {
		flex-grow: 1;
		flex-shrink: 1;
		flex-basis: 0px;
		margin-right: 8px;
		white-space: normal;
		line-height: 1.25;
		word-wrap: break-word;
	}

	> .field-value {
		flex: 0 0 52%;
		display: flex;
		align-items: center;
		justify-content: flex-end;
	}

	&.row-type-number > .field-value {
		flex: 0 0 88px;
	}

	/* The spacer's width:100% inside an auto-sized column made Gameface give the checkbox the
	   whole row, squeezing the label to nothing (a bare checkbox with no name). */
	&.row-type-bool > .field-value {
		flex: 0 0 auto;

		> .field-spacer {
			width: auto;
		}
	}

	/* An open enum list grows the value downwards; keep the label on the first line. */
	&.row-type-enum {
		align-items: flex-start;

		> .field-name {
			padding-top: 4px;
		}
	}

	&:hover {
		background-color: rgba(141, 161, 182, 0.07);
	}
}

/* --- wide: label above a full-width control (Vec3 / LinearTransform) --- */
.row-wide {
	flex-direction: column;
	flex-wrap: nowrap;
	padding: 4px 6px;

	> .field-name {
		flex: 0 0 auto;
		margin-bottom: 4px;
		font-weight: 500;
		letter-spacing: 0.2px;
	}

	/* Explicit: Gameface does not stretch a column item to the row, so without a width the
	   vector boxes shrank to their content ("0.0(" in 29px) with the rest of the row empty. */
	> .field-value {
		width: 100%;
	}

	&:hover {
		background-color: rgba(141, 161, 182, 0.05);
	}
}

/* --- container: label header above an indented nested block --- */
.row-container {
	flex-direction: column;
	flex-wrap: nowrap;
	padding: 4px 6px;

	> .field-name {
		flex: 0 0 auto;
		margin-bottom: 4px;
		font-weight: 500;
		letter-spacing: 0.2px;
		color: #9fb2c6;
	}

	/* Numbered array entries ([0], [1]…) hide their label — reclaim the top gap. */
	&.row-inline > .field-name.numbered,
	> .field-name.numbered {
		display: none;
	}
}

.field-spacer {
	min-width: 0;
	width: 100%;
}

/* ---- per-type control polish (child controls live in scoped children, reach
        them with ::v-deep) ------------------------------------------------- */

/* Compact, right-aligned number boxes. */
.field-value ::v-deep .NumberControl {
	width: 100%;

	input {
		text-align: right;
		font-variant-numeric: tabular-nums;
	}
}

.field-value ::v-deep .StringControl {
	width: 100%;

	input {
		width: 100%;
	}
}

/* Vec3 / transform: drop the empty inner label slot (the row already names it)
   and let the X/Y/Z boxes fill the width with their coloured axis letters. */
.field-value ::v-deep .Vec3Control > .label:empty {
	display: none;
}

.field-value ::v-deep .transformControls {
	display: flex;
	flex-direction: column;
}

.field-value ::v-deep .BoolControl {
	display: flex;
	align-items: center;
}
</style>
