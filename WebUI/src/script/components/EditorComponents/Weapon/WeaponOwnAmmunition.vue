<template>
	<div v-if="rows.length" class="note">
		<div>These attachments bring their own ammunition:</div>
		<div v-for="row in rows" :key="row.id">{{ row.label }}: {{ row.values }}</div>
		<div class="line">
			<div class="button" :class="{ off: busy }" @click="replace">Use the weapon's ammunition</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import { runOp, weaponArgs } from '@/script/modules/Gameplay';
import { isAuthored } from '@/script/modules/GameplayRecords';
import type { Attachment } from '@/script/modules/WeaponData';
import { attachmentId } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { isAmmunition, modifierOf, ownAmmunition } from './AttachmentChanges';
import { readAmmunition, roundOf } from '@/script/modules/Ammunition';

// The attachments with which players do not get the damage and launch speed of the weapon.
@Component
export default class WeaponOwnAmmunition extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;

	busy = false;

	get attachments() {
		return this.document.model!.attachments.filter(
			(item) =>
				item.allowed && !item.isAlwaysOn && !isAmmunition(item) && ownAmmunition(item) && this.isFromGame(item)
		);
	}

	// The server leaves the modifiers that the author changed.
	isFromGame(item: Attachment) {
		return ['WeaponProjectileModifier', 'WeaponShotModifier']
			.map((type) => modifierOf(item, type))
			.some((modifier) => modifier && !isAuthored(modifier));
	}

	get rows() {
		return this.attachments.map((item) => ({
			id: attachmentId(item),
			label: item.label,
			values: ownAmmunition(item)
		}));
	}

	// The damage here and beside it needs what the level says about a hit.
	@Watch('document.model.projectile', { immediate: true })
	projectileChanged() {
		const { projectile } = this.document.model!;
		if (projectile && !roundOf(projectile)) readAmmunition().catch(() => undefined);
	}

	async replace() {
		if (this.busy) return;
		this.busy = true;
		try {
			await runOp("Use the weapon's ammunition", 'useWeaponAmmunition', {
				...weaponArgs(this.document.asset.row),
				unlocks: this.rows.map(({ id }) => ({ instance: id }))
			});
		} catch {
			// The document shows it.
		} finally {
			this.busy = false;
		}
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.line {
	display: flex;
	margin-top: 6px;
}
</style>
