<template>
	<div v-if="reading" class="row" :class="{ own: reading.changed, supplied, focused }" :title="tooltip">
		<div class="line">
			<div class="label">
				<span :class="{ explained: field.hint }">{{ field.label }}</span>
			</div>
			<div class="value">
				<span v-if="supplied" class="read-only">{{ format(reading.value) }}</span>
				<SelectMenu
					v-else-if="field.options"
					class="grow"
					:value="Number(reading.value)"
					:options="field.options"
					@input="commit"
				/>
				<div
					v-else-if="field.kind === 'bool'"
					class="check"
					:class="{ on: reading.value }"
					@click="commit(!reading.value)"
				>
					<div class="box"></div>
					{{ reading.value ? 'Yes' : 'No' }}
				</div>
				<WeaponNumberInput
					v-else
					:value="Number(reading.value)"
					:step="field.step"
					:min="field.min"
					:max="field.max"
					:unit="field.unit"
					:integer="field.kind === 'int'"
					:special="field.special"
					:changed="reading.changed"
					@commit="commit"
				/>
				<span v-if="field.unit && supplied" class="unit">{{ field.unit }}</span>
			</div>
		</div>
		<div v-if="supplied" class="origin stacked">
			<div class="supplier">From {{ supplierName }}</div>
			<div>This weapon: {{ format(reading.base) }}</div>
		</div>
		<div v-if="reading.changed" class="origin stacked">
			<span>Was {{ format(reading.inherited) }}</span>
			<span class="restore" @click="restore">Restore</span>
		</div>
		<div v-if="reason" class="origin">{{ reason }}</div>
		<div v-if="note" class="origin">{{ note }}</div>
		<div v-if="pending" class="origin">
			<span v-if="pending === 'equip'" class="restore" @click="reequip">Re-equip to see it</span>
			<span v-else>{{ appliesLabels[pending] }} to see it</span>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { fieldKey } from '@/script/modules/Gameplay';
import { targetOf } from '@/script/modules/WeaponData';
import { editWeapon, restoreField } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { isUsed, readField } from '@/script/modules/WeaponFields';
import { appliesLabels, isPlaying, pendingAction, reequip } from '@/script/modules/WeaponPlay';
import type { WeaponField } from '@/script/modules/WeaponFields';
import WeaponNumberInput from './WeaponNumberInput.vue';

// One setting of a weapon. One edit is one History entry.
@Component({ components: { SelectMenu, WeaponNumberInput } })
export default class WeaponFieldRow extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) field!: WeaponField;

	appliesLabels = appliesLabels;
	reequip = reequip;

	get reading() {
		return readField(this.document, this.field);
	}

	get supplied() {
		return !!this.reading?.supplier;
	}

	get supplierName() {
		return this.reading!.supplier!.label;
	}

	get target() {
		return targetOf(this.reading!.owner, this.field.field);
	}

	get focused() {
		return this.document.focus === fieldKey(this.target);
	}

	// What makes the weapon in the player's hands use the edit.
	get pending() {
		return isPlaying(this.document) ? pendingAction(this.target) : null;
	}

	get reason() {
		return isUsed(this.document, this.field) ? '' : this.field.unused;
	}

	get note() {
		return this.field.note ? this.field.note(this.reading!.owner, this.document) : '';
	}

	get tooltip() {
		return [this.field.hint, this.reading!.owner.instance.typeName + '.' + this.field.field]
			.filter(Boolean)
			.join('\n');
	}

	isSpecial(value: unknown) {
		return !!this.field.special && value === this.field.special.value;
	}

	format(value: unknown): string {
		if (this.isSpecial(value)) return this.field.special!.label;
		const option = this.field.options?.find((item) => item.value === Number(value));
		if (option) return option.label;
		if (typeof value === 'boolean') return value ? 'Yes' : 'No';
		return typeof value === 'number' ? String(Math.round(value * 10000) / 10000) : String(value);
	}

	commit(value: unknown) {
		if (value === this.reading!.value) return;
		return editWeapon(this.document, this.reading!.owner, this.field.field, value, this.field.label);
	}

	restore() {
		restoreField(this.reading!.owner, this.field.field, this.field.label);
	}
}
</script>
<style lang="scss" scoped>
@use './rows' as *;

.row {
	padding: 1px 0;
}
.row.focused {
	background-color: #2f4b63;
}
.line {
	display: flex;
	align-items: center;
	min-height: 26px;
}
.label {
	flex: 0 0 44%;
	min-width: 0;
	padding-right: 6px;
	color: #abb3bd;
	line-height: 16px;
}
.value {
	flex: 1 1 0;
	display: flex;
	align-items: center;
	min-width: 0;
}
.grow {
	flex: 1 1 auto;
	min-width: 0;
}
.value {
	color: #e4e9ef;
}
.own .value {
	color: #65b5ed;
}
.supplied .read-only {
	color: #f2b354;
}
.unit {
	margin-left: 6px;
	color: #8d96a0;
	white-space: nowrap;
}
.origin {
	display: flex;
	margin-left: 44%;
	padding-bottom: 3px;
	color: #8d96a0;
	font-size: 12px;
	line-height: 16px;
}
.stacked {
	flex-direction: column;
	align-items: flex-start;
}
.supplier {
	color: #f2b354;
}
.restore {
	color: #65b5ed;
	cursor: pointer;
}
.restore:hover {
	text-decoration: underline;
}
@include check;
.box {
	width: 10px;
	height: 10px;
	margin-right: 6px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
@include check-on;
</style>
