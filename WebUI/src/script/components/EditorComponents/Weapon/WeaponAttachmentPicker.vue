<template>
	<div>
		<InputPlaceholder class="search" :value="search" text="Search by attachment or weapon">
			<input
				ref="search"
				v-model="search"
				class="text-input"
				@keydown.enter="found.length && $emit('pick', found[0])"
			/>
		</InputPlaceholder>
		<div v-if="error" class="note">{{ error }}</div>
		<div v-else-if="!rows" class="muted about">Reading the list...</div>
		<div v-else-if="!found.length" class="muted about">Nothing matches "{{ search }}".</div>
		<div
			v-for="row in found"
			:key="row.unlock.instance"
			class="choice"
			:class="{ off: busy }"
			:title="'On ' + row.weapons.map(({ name }) => name).join(', ')"
			@click="$emit('pick', row)"
		>
			<div class="grow">{{ row.label }}</div>
			<div class="muted">{{ row.type }}, {{ weaponText(row) }}</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import { request, weaponArgs } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { errorText, matcher } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import { attachmentLabel } from '@/script/modules/WeaponData';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';

// An attachment of another weapon of the level or the project.
export interface OtherAttachment {
	unlock: RecordRef;
	// The unlock of the weapon that has it.
	weapon: RecordRef;
	type: string;
	// Only an attachment of the project has a name.
	name?: string;
	asset?: string;
	label: string;
	// All weapons that have it.
	weapons: { name: string; assetName?: string }[];
}

const typeOrder = ['Sight', 'Accessory', 'Barrel', 'Ammunition', 'Camouflage'];

// The attachments of all other weapons, with a search.
@Component({ components: { InputPlaceholder } })
export default class WeaponAttachmentPicker extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) busy!: boolean;

	search = '';
	rows: readonly OtherAttachment[] | null = null;
	error = '';

	get found() {
		const matches = matcher(this.search);
		return (this.rows || []).filter((row) =>
			matches(
				[
					row.label,
					row.type,
					row.asset,
					...row.weapons.flatMap(({ name, assetName }) => [name, assetName])
				].join(' ')
			)
		);
	}

	weaponText({ weapons }: OtherAttachment) {
		return weapons[0].name + (weapons.length > 1 ? ` and ${weapons.length - 1} more` : '');
	}

	async mounted() {
		(this.$refs.search as HTMLInputElement).focus();
		try {
			const reply = await request<{ attachments: OtherAttachment[] }>(
				'otherAttachments',
				weaponArgs(this.document.asset.row)
			);
			const rows = asList<OtherAttachment>(reply.attachments).map((row) => ({
				...row,
				label: row.name || attachmentLabel(row.asset!)
			}));
			const rank = (row: OtherAttachment) => (row.name ? 0 : 10) + typeOrder.indexOf(row.type);
			this.rows = Object.freeze(rows.sort((a, b) => rank(a) - rank(b) || a.label.localeCompare(b.label)));
		} catch (error) {
			this.error = 'Could not read the attachments: ' + errorText(error);
		}
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.search.input-placeholder {
	flex: none;
}
.search .text-input {
	width: 100%;
	box-sizing: border-box;
}
.about {
	margin-top: 6px;
}
.choice {
	display: flex;
	align-items: center;
	min-height: 24px;
	padding: 0 6px;
	border-bottom: 1px solid #1e2125;
	cursor: pointer;
}
.choice:hover {
	background-color: #2d3339;
}
.choice .muted {
	padding-left: 10px;
	text-align: right;
}
</style>
