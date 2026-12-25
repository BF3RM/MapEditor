<template>
	<SettingRow
		v-if="reading"
		v-bind="field"
		:value="reading.own"
		:was="reading.inherited"
		:changed="reading.changed"
		:focused="focused"
		:read-only="supplied ? reading.value : undefined"
		:tooltip="tooltip"
		@commit="commit"
		@restore="restore"
	>
		<template v-if="supplied" v-slot:source>
			<div class="origin stacked">
				<div class="supplier">From {{ supplierName }}</div>
				<div>This weapon: {{ format(reading.own) }}</div>
			</div>
		</template>
		<div v-if="reason" class="origin">{{ reason }}</div>
		<div v-if="reading.scaler" class="origin">
			{{ format(reading.value) }} with the {{ reading.scaler.label.toLowerCase() }}
		</div>
		<div v-if="reach" class="origin">{{ reach }}</div>
		<div v-if="note" class="origin">{{ note }}</div>
		<div v-if="pending" class="origin">
			<span v-if="pending === 'equip'" class="restore" @click="reequip">Re-equip to see it</span>
			<span v-else>{{ appliesLabels[pending] }} to see it</span>
		</div>
	</SettingRow>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { fieldKey } from '@/script/modules/Gameplay';
import { restoreField, targetOf } from '@/script/modules/GameplayRecords';
import { formatSetting } from '@/script/modules/Settings';
import { nameList } from '@/script/modules/Utils';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { alsoChangedBy, isUsed, readField } from '@/script/modules/WeaponFields';
import { appliesLabels, isPlaying, pendingAction, reequip } from '@/script/modules/WeaponPlay';
import type { WeaponField } from '@/script/modules/WeaponFields';
import SettingRow from '../Gameplay/SettingRow.vue';

// One setting of a weapon. One edit is one History entry.
@Component({ components: { SettingRow } })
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
		return targetOf(this.reading!.owner, this.reading!.field);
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

	// Where this setting differs from what the top of the document says about the other variants.
	get reach() {
		if (this.supplied) return '';
		const changed = alsoChangedBy(this.document, this.field);
		const { alsoChanged } = this.document;
		const less = alsoChanged.filter((name) => !changed.includes(name));
		const more = changed.filter((name) => !alsoChanged.includes(name));
		return [less.length && `Not for ${nameList(less)}`, more.length && `Also for ${nameList(more)}`]
			.filter(Boolean)
			.join('. ');
	}

	get note() {
		return this.field.note ? this.field.note(this.reading!.owner, this.document) : '';
	}

	get tooltip() {
		return [this.field.hint, this.reading!.owner.instance.typeName + '.' + this.reading!.field]
			.filter(Boolean)
			.join('\n');
	}

	format(value: unknown) {
		return formatSetting(this.field, value);
	}

	commit(value: unknown) {
		const { owner, field } = this.reading!;
		return editWeapon(this.document, owner, field, value, this.field.label);
	}

	restore() {
		restoreField(this.reading!.owner, this.reading!.field, this.field.label);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;

@include origin;
.supplier {
	color: #f2b354;
}
</style>
