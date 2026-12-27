<template>
	<div
		v-if="field.name !== 'name'"
		class="row"
		:class="['row-' + rowKind, 'row-type-' + valueKind, { overridden: isOverridden, 'row-plain': plainLines }]"
	>
		<div
			class="is-family-code is-narrow field-name"
			:class="{ numbered: !isNaN(Number(field.name)) }"
			:title="help || titleName"
		>
			<div class="cut-name" :class="{ explained: help }">{{ shaderColorName || titleName }}</div>
		</div>
		<div class="field-value">
			<div class="field-spacer">
				<ColorPicker v-if="channels" :value="channels" :disabled="isReadOnly" @change="setColor" />
				<div v-if="plainLines" class="plain">
					<div v-for="line in plainLines" :key="line.label" class="plain-line">
						<span v-if="line.label" class="plain-label">{{ line.label }}</span>
						<span class="plain-text" :class="{ faint: line.faint }" :title="line.hint">{{
							line.text
						}}</span>
					</div>
				</div>
				<component
					v-else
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
					:reference="reference"
					:newRecord="newRecord"
					@open="isAdding = true"
					@close="isAdding = false"
					:overrides="getOverrides()"
					:enumType="enumType || undefined"
					:axes="channels ? ['R', 'G', 'B', 'A'] : undefined"
				></component>
			</div>
			<!-- An <img>, not a glyph: the revert arrow is in no font Gameface has. A plain element,
			     not a <button>: Gameface paints a native white button face over our colours. -->
			<span
				v-if="isOverridden && !isShared && isLeaf && !isReadOnly"
				class="field-revert"
				@click="revert"
				title="Restore the value of the blueprint"
				><img class="field-revert-icon" :src="revertIcon" alt=""
			/></span>
		</div>
	</div>
</template>

<script lang="ts">
import Vue, { PropType } from 'vue';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import { colorChannels } from '../filters';
import { Vec3 } from '@/script/types/primitives/Vec3';
import { Vec4 } from '@/script/types/primitives/Vec4';

import Partition from '../../../../types/ebx/Partition';
import Field from '../../../../types/ebx/Field';

import { Euler, MathUtils } from 'three';
import LinearTransformControl from '@/script/components/controls/LinearTransformControl.vue';
import StringControl from '@/script/components/controls/StringControl.vue';
import NumberControl from '@/script/components/controls/NumberControl.vue';
import BoolControl from '@/script/components/controls/BoolControl.vue';
import Vec2Control from '@/script/components/controls/Vec2Control.vue';
import Vec3Control from '@/script/components/controls/Vec3Control.vue';
import Vec4Control from '@/script/components/controls/Vec4Control.vue';
import GuidControl from '@/script/components/controls/GuidControl.vue';
import Instance from '@/script/types/ebx/Instance';
import Reference from '@/script/types/ebx/Reference';
import { isEmptyReference } from '@/script/modules/GameplayRecords';
import { NUMBER_TYPES } from '@/script/modules/ListValues';
import { propertyHelp } from '@/script/modules/PropertyHelp';
import {
	fieldStep,
	IEbxElement,
	IEbxRecordDraft,
	isNewRecord,
	isRecord,
	SharedValue,
	treeValue,
	withSteps
} from '@/script/modules/StructuralOverrides';

// Frostbite scalar type-names. The live VEXT serializer emits engine names
// (Uint32, Float32, Int64, CString, ...) while the old webx JSON used pipeline
// names (Single, Int32, UInt32, String). Handle BOTH so scalars never fall through
// to ObjectProperty (which would iterate a string's characters / render a number blank).
const STRING_TYPES = new Set(['String', 'CString']);
const BOOL_TYPES = new Set(['Boolean', 'Bool']);
// Fields Frostbite declares as a plain integer but which hold an enum. WebX types
// GameObjectData.isEventConnectionTarget as SByte, yet the engine (and the ext, see
// AssetFactory.lua) writes Realm values into it -- so show the Realm name, not "3.00".
const FIELD_ENUMS: { [field: string]: string } = {
	isEventConnectionTarget: 'Realm',
	isPropertyConnectionTarget: 'Realm'
};
// Realm by value, for a field above that has no enum name of its own.
const REALMS = ['Client', 'Server', 'Client and server', 'None'];
const REVERT_ICON = require('@/icons/editor/new/revert.svg');
// Single-line label|value row (primitives + guid + enum + bool).
const INLINE_TYPES = new Set([...NUMBER_TYPES, ...STRING_TYPES, ...BOOL_TYPES, 'Guid']);
// Full-width label-above-control row (grouped vector/transform editors).
const WIDE_TYPES = new Set(['Vec2', 'Vec3', 'Vec4', 'LinearTransform']);

// A new loader makes the control again, and the author loses the focus.
const loadArray = () => import('./ArrayProperty.vue');
const loadReference = () => import('./ReferenceProperty.vue');
const loadEnum = () => import('./EnumProperty.vue');
const loadObject = () => import('./ObjectProperty.vue');

const CONTROLS: Record<string, typeof Vue> = {
	Vec2: Vec2Control,
	Vec3: Vec3Control,
	Vec4: Vec4Control,
	LinearTransform: LinearTransformControl,
	Guid: GuidControl
};

// The server left the value unread on purpose (see Field.parseValue, $unread).
const UnreadField = Vue.extend({
	render(h) {
		const title = 'Not shown, because reading it can crash the server';
		return h('span', { class: 'unread-field', attrs: { title } }, 'not read');
	}
});

// A value shown as text. The label tells the lines of a transform apart.
interface PlainLine {
	label?: string;
	text: string;
	hint?: string;
	faint?: boolean;
}

function numberText(value: number): string {
	return String(Math.round(value * 1000) / 1000);
}

function vectorText(value: any): string {
	return ['x', 'y', 'z', 'w']
		.filter((axis) => typeof value[axis] === 'number')
		.map((axis) => numberText(value[axis]))
		.join(', ');
}

function transformLines(transform: any): PlainLine[] {
	const euler = new Euler().setFromQuaternion(transform.rotation);
	const degrees = {
		x: euler.x * MathUtils.RAD2DEG,
		y: euler.y * MathUtils.RAD2DEG,
		z: euler.z * MathUtils.RAD2DEG
	};
	return [
		{ label: 'Position', text: vectorText(transform.position) },
		{ label: 'Rotation', text: vectorText(degrees) },
		{ label: 'Scale', text: vectorText(transform.scale) }
	];
}

export default Vue.extend({
	name: 'Property',
	// readOnly shows values as text instead of controls. ownOnly keeps the data behind references and components as
	// they are. Absent where every field can change.
	inject: {
		propertyAccess: {
			default: () => ({ readOnly: false, ownOnly: false })
		}
	},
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
		readOnly: {
			type: Boolean,
			default: false
		},
		overrides: {
			type: undefined,
			default() {
				return null;
			},
			required: false
		}
	},
	data() {
		return {
			isAdding: false
		};
	},
	methods: {
		valueLines(value: any): PlainLine[] {
			if (this.field.isEnum()) {
				const name = value === this.field.value ? this.field.enumValue! : String(value);
				return [{ text: name.replace(this.field.type + '_', ''), hint: this.field.type }];
			}
			if (this.enumType) {
				return [{ text: REALMS[value] || String(value), hint: this.enumType }];
			}
			if (typeof value === 'boolean') {
				return [{ text: value ? 'True' : 'False', faint: !value }];
			}
			if (typeof value === 'number') {
				return [{ text: numberText(value), hint: this.field.type }];
			}
			if (this.field.type === 'LinearTransform') {
				return transformLines(value);
			}
			if (WIDE_TYPES.has(this.field.type)) {
				return [{ text: vectorText(value), hint: this.field.type }];
			}
			const text = String(value === undefined ? '' : value);
			return [{ text: text || 'Empty', hint: text, faint: !text }];
		},
		setColor([r, g, b, a]: number[]) {
			const value = this.field.type === 'Vec3' ? new Vec3(r, g, b) : new Vec4(r, g, b, a);
			this.onChangeValue(this.field.name, value);
		},
		// A child emits a record below this field. A value control emits the new value.
		onChangeValue(field: string, newValue: any) {
			const value = this.field.value;
			const step = fieldStep(field, value instanceof Reference ? value.instanceGuid.toString() : undefined);
			const draft: IEbxRecordDraft = isRecord(newValue)
				? newValue
				: { op: 'set', path: [], type: this.field.type, value: newValue, stock: value };
			this.$emit('input', withSteps([step], draft));
		},
		getValue() {
			return this.isOverridden ? treeValue(this.overrides) : this.field.value;
		},
		getOverrides() {
			if (this.overrides) {
				return treeValue(this.overrides);
			}
		},
		// Revert an overridden field back to the blueprint's value (this.field.value is the base
		// partition value; getValue() only shows the override on top). Round-trips through the
		// normal edit path so the ext writes the base value back onto this instance's clone.
		revert() {
			const { name, type, value } = this.field;
			this.onChangeValue(name, { op: 'set', path: [], type, value, stock: value, restores: true });
		}
	},
	computed: {
		isReadOnly(): boolean {
			return this.readOnly || (this as any).propertyAccess.readOnly;
		},
		// The reference a set record put here, or the loaded one.
		reference(): Reference | null {
			const value: any = this.field.value;
			const set: any = this.overrides;
			if (this.newRecord) return null;
			if (!set || !set.instance) return value;
			return isEmptyReference(set) ? null : new Reference(set.partition, set.instance);
		},
		/** What the author made for this reference field. */
		newRecord(): IEbxElement | null {
			const values: any[] = [this.overrides, this.field.value];
			return values.find(isNewRecord) || null;
		},
		holdsReference(): boolean {
			const { value, type } = this.field;
			return value instanceof Reference || isNewRecord(value) || (value === null && type !== 'LinearTransform');
		},
		// Nothing to show, and nothing to add here.
		isEmpty(): boolean {
			const value: any = this.field.value;
			if (Array.isArray(value)) return !value.length && !this.overrides && this.isReadOnly;
			return this.holdsReference && !this.reference && !this.newRecord;
		},
		// Text in place of a control: a value nobody can edit here, or nothing to show.
		plainLines(): PlainLine[] | null {
			const value: any = this.field.value;
			const type = this.field.type;
			if (this.isEmpty && this.isReadOnly) {
				return [
					Array.isArray(value)
						? { text: 'Empty', hint: type + '[]', faint: true }
						: { text: 'None', hint: type, faint: true }
				];
			}
			if (!this.isReadOnly || value === null || this.rowKind === 'container' || this.channels) {
				return null;
			}
			return this.valueLines(this.getValue());
		},
		channels(): number[] | null {
			return colorChannels(this.shaderColorName ? 'color' : this.field.name, this.field.type, this.getValue());
		},
		// An override exists for THIS field (getOverrides fanned a value down to us). Also true
		// for the container rows on the path to a leaf override, which get the highlight but no
		// revert button (revert is per-value, shown only on leaves).
		isOverridden(): boolean {
			return this.overrides !== null && this.overrides !== undefined;
		},
		// The value of the blueprint after "Apply to Blueprint". This object has no change to restore.
		isShared(): boolean {
			return (this.overrides as any) instanceof SharedValue;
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
			if (this.field.type === 'LinearTransform' && !Array.isArray(this.field.value)) {
				return 'transform';
			}
			return 'other';
		},
		// Layout hint for styling only (does NOT affect which control renders):
		//   inline    -> label | value on one line (primitives, enums, bools)
		//   wide      -> label above a full-width control (Vec3 / LinearTransform)
		//   container -> label above an indented, nested block (arrays, refs, structs)
		rowKind(): string {
			if (this.isEmpty && !this.isAdding) {
				return 'inline';
			}
			if (Array.isArray(this.field.value) || this.holdsReference) {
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
		propertyComponent(): any {
			const { type, value } = this.field;
			if (Array.isArray(value)) return loadArray;
			if (this.holdsReference) return loadReference;
			// Enums first: their type is the enum's own name, so it must not be taken for an unknown struct.
			if (this.field.isEnum() || this.enumType) return loadEnum;
			if (type === 'LinearTransform' && !value) return UnreadField;
			if (type in CONTROLS) return CONTROLS[type];
			if (STRING_TYPES.has(type)) return StringControl;
			if (BOOL_TYPES.has(type)) return BoolControl;
			if (NUMBER_TYPES.has(type)) return NumberControl;
			// A struct: its fields below its name.
			return loadObject;
		},
		help(): string {
			return propertyHelp(this.field.name, this.field.declaringType);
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
		ColorPicker,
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
		// Gameface keeps a flex-basis in percent when the panel gets narrower.
		flex: 0 0 auto;
		width: 52%;
		display: flex;
		align-items: center;
		justify-content: flex-end;
	}

	&.row-type-number > .field-value {
		flex: 0 0 100px;
	}

	/* The spacer's width:100% inside an auto-sized column made Gameface give the checkbox the
	   whole row, squeezing the label to nothing (a bare checkbox with no name). */
	&.row-type-bool > .field-value {
		flex: 0 0 auto;
		width: auto;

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

/* --- plain: a value as text, next to its label --- */
.row-inline.row-plain,
.row-wide.row-plain {
	flex-direction: row;
	align-items: flex-start;
	min-height: 22px;
	padding: 3px 6px;
	box-sizing: border-box;

	> .field-name {
		flex: 1 1 0px;
		margin: 0 8px 0 0;
		padding: 0;
		font-weight: 400;
		line-height: 16px;
	}

	> .field-value {
		flex: 0 1 auto;
		width: auto;
		max-width: 65%;

		> .field-spacer {
			width: auto;
		}
	}
}

/* A transform has three labelled lines, so it takes the full width under its name. */
.row-type-transform.row-plain {
	flex-direction: column;

	> .field-name {
		flex: 0 0 auto;
	}

	> .field-value {
		width: 100%;
		max-width: 100%;

		> .field-spacer {
			width: 100%;
		}
	}
}

.plain-line {
	display: flex;
	flex-direction: row;
	font-size: 12px;
	line-height: 16px;
}

.plain-label {
	flex: 1 1 auto;
	color: #8da1b6;
}

.plain-text {
	min-width: 0;
	color: #dfe4ea;
	text-align: right;
	word-wrap: break-word;
	user-select: text;
	-webkit-user-select: text;
}

.plain-text.faint {
	color: #7a8797;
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
