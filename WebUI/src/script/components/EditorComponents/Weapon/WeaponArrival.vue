<template>
	<ArrivalBar
		v-if="arrival"
		noun="weapon"
		:building="arrival.building"
		:text="text"
		:hint="names"
		:errors="arrival.errors"
		:remarks="arrival.remarks"
		:command="arrival.command"
		@close="close"
	>
		<div v-if="unusedPart" class="button" @click="document.part = unusedPart">Choose a use</div>
	</ArrivalBar>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import OpenInBlender from '@/script/modules/OpenInBlender';
import { shortList } from '@/script/modules/Utils';
import type { Attachment } from '@/script/modules/WeaponData';
import { attachmentId, togglePreview } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import ArrivalBar from '../Gameplay/ArrivalBar.vue';
import { arrivals, readWeaponModels, unlockGuid, unusedModels, weaponModels } from './WeaponModels';
import { unusedMotions } from './WeaponMotions';

const openInBlender = new OpenInBlender('openWeapon', 'weapon');

// Says what arrived from Blender for this weapon, and tells the server which weapon the author works on.
@Component({ components: { ArrivalBar } })
export default class WeaponArrival extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;
	@Prop({ default: false }) focused!: boolean;

	get arrival() {
		const { latest } = arrivals;
		return latest && latest.weapon === unlockGuid(this.document) ? latest : null;
	}

	// The author can give these a use after they arrived.
	get unused() {
		const { unusedModels: models, unusedMotions: motions } = this.arrival!;
		const names = [...unusedModels(this.document), ...unusedMotions(this.document)].map(({ name }) => name);
		return [...models, ...motions].filter((name) => names.includes(name));
	}

	get used() {
		const { used, unusedModels: models, unusedMotions: motions } = this.arrival!;
		return [...used, ...[...models, ...motions].filter((name) => !this.unused.includes(name))];
	}

	get text() {
		const { again, deleted, command } = this.arrival!;
		if (!command) return '';
		const parts = [again ? 'Updated from Blender.' : 'Arrived from Blender.'];
		if (this.used.length) parts.push('In use: ' + shortList(this.used) + '.');
		if (this.unused.length) parts.push('Not used yet: ' + shortList(this.unused) + '.');
		if (deleted.length) parts.push('Deleted in Blender and removed here: ' + shortList(deleted) + '.');
		return parts.join(' ');
	}

	get names() {
		return [...this.used, ...this.unused, ...this.arrival!.deleted].join('\n');
	}

	// The part where the author gives the new items a use.
	get unusedPart() {
		if (!this.unused.length) return '';
		return this.arrival!.unusedModels.some((name) => this.unused.includes(name)) ? 'model' : 'motions';
	}

	get weapon() {
		return this.document.asset.row.sharedUnlock;
	}

	@Watch('weapon', { immediate: true })
	@Watch('visible')
	@Watch('focused')
	markOpen() {
		openInBlender.mark(this, this.weapon || null, this.visible, this.focused);
	}

	// A new attachment is in the model once its records are read.
	get arrivedAttachments() {
		const guids = this.arrival?.attachments || [];
		return (this.document.model?.attachments || []).filter((item) => guids.includes(attachmentId(item)));
	}

	@Watch('arrivedAttachments')
	previewArrived(attachments: Attachment[]) {
		if (!attachments.length) return;
		const guids = attachments.map(attachmentId);
		this.arrival!.attachments = this.arrival!.attachments.filter((guid) => !guids.includes(guid));
		for (const item of attachments) {
			if (!item.isAlwaysOn && !this.document.previewed.includes(attachmentId(item)))
				togglePreview(this.document, item);
		}
	}

	mounted() {
		// The parts list shows the names of the models.
		if (!weaponModels.imported) readWeaponModels();
	}

	beforeDestroy() {
		openInBlender.leave(this);
	}

	close() {
		arrivals.latest = null;
	}
}
</script>
<style lang="scss" scoped>
@import '../controls';

.button {
	margin-left: 6px;
}
</style>
