<template>
	<ShotEffects
		v-if="source"
		:holder="holder"
		:shot="source.owner"
		:primary="records.primary.owner"
		:projectile="projectile"
		:explosion="projectile === document.model.projectile ? document.model.explosion : null"
		:noShots="source.value && 'Without an effect here the weapon\'s own effects play.'"
		:visible="visible"
		:search="search"
	>
		<template #default="{ hasShots }">
			<div v-if="search.trim()" class="section" @click="openPage">Effects</div>
			<div v-if="sources.length > 1 && hasShots" class="line">
				<div class="label">Fired</div>
				<SelectMenu
					class="grow"
					:value="source.value"
					:options="sources"
					@input="soundsAndEffects.attachment = $event"
				/>
			</div>
		</template>
	</ShotEffects>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import type { Owner } from '@/script/modules/GameplayRecords';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import type { EffectHolder } from '../Gameplay/Effects';
import ShotEffects from '../Gameplay/ShotEffects.vue';
import { placeHandle } from './WeaponAttachments';
import { fireSources, shownSource, soundsAndEffects } from './WeaponEffects';

// The effects of a weapon, or those of an attachment that replace them.
@Component({ components: { SelectMenu, ShotEffects } })
export default class WeaponEffects extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;
	// Shows only the effects with these words.
	@Prop({ default: '' }) search!: string;

	soundsAndEffects = soundsAndEffects;

	get holder(): EffectHolder {
		const { document } = this;
		return {
			row: document.asset.row,
			edit: (owner, field, value) => editWeapon(document, owner, field, value),
			showHandle: (handle) => placeHandle(document, handle)
		};
	}

	openPage() {
		soundsAndEffects.page = 'effects';
		this.document.part = 'sounds';
		this.document.search = '';
	}

	get records() {
		return this.document.effective!.records;
	}

	get projectile(): Owner | null {
		return this.records.projectile.owner;
	}

	// The records with the lists of a shot: the weapon's, and those of attachments that replace them.
	get sources() {
		if (!this.document.effective) return [];
		return fireSources(this.document, 'WeaponFiringEffectsModifier', this.records.primary.owner);
	}

	get source() {
		return shownSource(this.document, 'WeaponFiringEffectsModifier', this.sources);
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.section {
	margin: 10px 0 4px;
	color: #65b5ed;
	font-weight: 700;
	cursor: pointer;
}
@include line;
@include label;
</style>
