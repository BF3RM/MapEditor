<template>
	<!-- Gameface port: element-ui's el-select never opens in Gameface (see EditorToolbar), so an
	     enum was a dead box. The current value shows by NAME; clicking lists the enum's values as
	     plain rows, the same pattern as the inspector's Variations list. -->
	<div class="EnumProperty">
		<div class="enum-current" :class="{ open: open }" :title="enumTypeName" @click.stop="toggle">
			<span class="enum-name">{{ currentName }}</span>
			<span class="enum-caret"></span>
		</div>
		<div v-if="open" class="enum-options" @click.stop>
			<div v-if="loading" class="enum-hint">Loading values...</div>
			<div v-else-if="options.length === 0" class="enum-hint">No value list for {{ enumTypeName }}</div>
			<div
				v-for="option in options"
				:key="option.value"
				class="enum-option"
				:class="{ active: option.value === currentValue }"
				@click="pick(option.value)"
			>
				{{ option.name }}
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import Vue, { PropType } from 'vue';

import Field from '../../../../types/ebx/Field';
import YAML from 'yaml';
import axios from 'axios';

export interface IEnumOption {
	name: string;
	value: number;
}

// Enums the inspector needs offline. The VU-Docs fetch below needs the internet, which a game
// client may not have; these cover the fields every GameObjectData carries.
const BUILTIN_ENUMS: { [type: string]: IEnumOption[] } = {
	Realm: [
		{ name: 'Client', value: 0 },
		{ name: 'Server', value: 1 },
		{ name: 'ClientAndServer', value: 2 },
		{ name: 'None', value: 3 },
		{ name: 'Pipeline', value: 4 }
	],
	StreamRealm: [
		{ name: 'None', value: 0 },
		{ name: 'Client', value: 1 },
		{ name: 'Both', value: 2 }
	]
};

// One request per enum type, however many fields of it are on screen.
const enumCache: { [type: string]: Promise<IEnumOption[]> } = {};

function loadEnum(type: string): Promise<IEnumOption[]> {
	if (BUILTIN_ENUMS[type]) {
		return Promise.resolve(BUILTIN_ENUMS[type]);
	}
	if (!enumCache[type]) {
		enumCache[type] = axios
			.get('https://raw.githubusercontent.com/EmulatorNexus/VU-Docs/master/types/fb/' + type + '.yaml')
			.then((res: any) => {
				const values = (YAML.parse(res.data) || {}).values || {};
				return Object.keys(values)
					.map((key) => ({ name: key.replace(type + '_', ''), value: Number(values[key].value) }))
					.sort((a, b) => a.value - b.value);
			})
			.catch(() => {
				delete enumCache[type];
				return [];
			});
	}
	return enumCache[type];
}

export default Vue.extend({
	name: 'EnumProperty',
	props: {
		field: {
			type: Object as PropType<Field<any>>,
			required: true
		},
		value: {
			required: false,
			default: undefined
		},
		// A field whose EBX type is a plain integer but whose meaning is an enum
		// (GameObjectData.isEventConnectionTarget is a Realm stored as SByte). See Property.vue.
		enumType: {
			type: String,
			required: false,
			default: ''
		}
	},
	data() {
		return {
			open: false,
			loading: false,
			options: [] as IEnumOption[]
		};
	},
	computed: {
		enumTypeName(): string {
			return this.enumType || this.field.type;
		},
		currentValue(): number {
			const v = this.value !== undefined && this.value !== null ? this.value : this.field.value;
			return Number(v);
		},
		currentName(): string {
			const known = (this.options as IEnumOption[]).find((o) => o.value === this.currentValue);
			if (known) {
				return known.name;
			}
			const builtin = BUILTIN_ENUMS[this.enumTypeName];
			const fromBuiltin = builtin && builtin.find((o) => o.value === this.currentValue);
			if (fromBuiltin) {
				return fromBuiltin.name;
			}
			// The live serializer names the value ($enumValue) when VEXT exposes the enum table;
			// for the others and for an override (a bare number), created() looks the names up.
			if (this.field.enumValue && Number(this.field.value) === this.currentValue) {
				return this.field.enumValue.replace(this.enumTypeName + '_', '');
			}
			return String(this.currentValue);
		}
	},
	watch: {
		currentName: 'loadMissingName'
	},
	created() {
		this.loadMissingName();
	},
	methods: {
		loadMissingName() {
			if (this.currentName === String(this.currentValue)) {
				this.loadOptions();
			}
		},
		loadOptions() {
			if (this.loading || this.options.length !== 0) {
				return;
			}
			this.loading = true;
			loadEnum(this.enumTypeName).then((options) => {
				this.options = options;
				this.loading = false;
			});
		},
		toggle() {
			this.open = !this.open;
			if (this.open) {
				this.loadOptions();
			}
		},
		pick(value: number) {
			this.open = false;
			if (value !== this.currentValue) {
				this.$emit('input', value);
			}
		}
	}
});
</script>

<style lang="scss" scoped>
.EnumProperty {
	width: 100%;
	min-width: 0;
}

.enum-current {
	display: flex;
	align-items: center;
	height: 24px;
	padding: 0 8px;
	box-sizing: border-box;
	background-color: #161924;
	border: 1px solid #161924;
	border-radius: 6px;
	cursor: pointer;

	&:hover,
	&.open {
		border-color: #037fff;
	}
}

.enum-name {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	white-space: nowrap;
	text-overflow: ellipsis;
	font-size: 12px;
	color: #dfe4ea;
}

/* CSS triangle, pointing down: glyph arrows are not in the packaged font. */
.enum-caret {
	flex: 0 0 auto;
	width: 0;
	height: 0;
	margin-left: 6px;
	border-top: 5px solid #8da1b6;
	border-left: 4px solid transparent;
	border-right: 4px solid transparent;
}

.enum-options {
	margin-top: 2px;
	max-height: 160px;
	overflow-y: auto;
	background-color: #161924;
	border: 1px solid rgba(255, 255, 255, 0.12);
	border-radius: 4px;
}

.enum-option {
	padding: 3px 8px;
	font-size: 12px;
	color: #dfe4ea;
	cursor: pointer;
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;

	&:hover {
		background-color: #2a3242;
	}

	&.active {
		background-color: #037fff;
		color: #fff;
	}
}

.enum-hint {
	padding: 3px 8px;
	font-size: 11px;
	color: #7a8797;
}
</style>
