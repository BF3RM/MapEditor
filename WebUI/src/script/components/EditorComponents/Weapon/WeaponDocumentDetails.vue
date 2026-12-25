<template>
	<div class="weapon-part">
		<div class="head">
			<strong class="title">{{ part.id === 'weapon' ? asset.row.name : part.label }}</strong>
			<Search v-model="document.search" class="search" title="Search all settings of this weapon" />
		</div>
		<div v-if="document.error" class="note">Could not read this weapon: {{ document.error }}</div>
		<div v-else-if="!document.model" class="muted">Reading weapon data...</div>
		<template v-else-if="document.search.trim()">
			<div v-for="group in found" :key="group.part.id">
				<div class="section" @click="open(group.part.id)">{{ group.part.label }}</div>
				<WeaponFieldRow v-for="field in group.fields" :key="field.id" :document="document" :field="field" />
			</div>
			<WeaponEffects :document="document" :visible="visible" :search="document.search" />
			<WeaponDetails :asset="asset" :visible="visible" :search="document.search" :hidden="hidden" />
		</template>
		<template v-else>
			<component
				:is="details"
				v-for="(details, i) in part.details"
				:key="part.id + i + '-' + document.visits"
				:document="document"
				:visible="visible"
			/>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import type { GameplayAsset } from '@/script/modules/Gameplay';
import { referenceEdits } from '@/script/modules/GameplayRecords';
import { refreshWeapon, weaponDocument } from '@/script/modules/WeaponDocumentState';
import Search from '@/script/components/widgets/Search.vue';
import WeaponDetails from '../WeaponDetails.vue';
import { namedKeys, searchFields } from '@/script/modules/WeaponFields';
import type { WeaponPartId } from '@/script/modules/WeaponDocumentState';
import WeaponEffects from './WeaponEffects.vue';
import WeaponFieldRow from './WeaponFieldRow.vue';
import { weaponParts } from './WeaponParts';

// Details of the weapon document's selected part.
@Component({ components: { Search, WeaponDetails, WeaponEffects, WeaponFieldRow } })
export default class WeaponDocumentDetails extends Vue {
	@Prop({ required: true }) asset!: GameplayAsset;
	@Prop({ default: false }) visible!: boolean;

	get document() {
		return weaponDocument(this.asset);
	}

	get part() {
		return weaponParts.find((part) => part.id === this.document.part)!;
	}

	get found() {
		const fields = searchFields(this.document, this.document.search);
		return weaponParts
			.map((part) => ({ part, fields: fields.filter((field) => field.part === part.id) }))
			.filter((group) => group.fields.length);
	}

	get hidden() {
		return namedKeys(this.document);
	}

	open(part: WeaponPartId) {
		this.document.search = '';
		this.document.part = part;
	}

	get references() {
		return referenceEdits();
	}

	@Watch('document', { immediate: true })
	@Watch('references')
	refresh() {
		refreshWeapon(this.document);
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.weapon-part {
	flex: 1 1 auto;
	min-height: 0;
	padding: 8px 10px;
	overflow-y: auto;
	font-size: 13px;
	color: #d4d8dd;
}
.head {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
	color: #f2f6fb;
	font-size: 14px;
}
.title {
	flex: 1 1 auto;
	min-width: 0;
	margin-right: 10px;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.search {
	flex: 0 0 180px;
}
.section {
	margin: 10px 0 4px;
	color: #65b5ed;
	font-weight: 700;
	cursor: pointer;
}
</style>
