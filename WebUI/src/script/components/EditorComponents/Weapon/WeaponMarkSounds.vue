<template>
	<div v-if="marks.length">
		<div class="section">Marks in motions</div>
		<SoundFiles
			v-for="mark in marks"
			:key="mark.event"
			:label="mark.name"
			:files="mark.files"
			:sound="mark.sound"
			:event="markBase.event"
			none="No sound"
			:options="noSound"
			:detail="detail(mark)"
			@input="setFiles(mark, [])"
			@files="setFiles(mark, $event)"
		/>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { showError } from '@/script/modules/Gameplay';
import { shortList } from '@/script/modules/Utils';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { readReceivedMotions } from './WeaponMotions';
import SoundFiles from './WeaponSoundFiles.vue';
import { changeMark, markBase, marksOf, sounds } from './WeaponSounds';
import type { SoundFile, WeaponMark } from './WeaponSounds';

// The marks in the motions of a weapon, and the recordings that they play.
@Component({ components: { SoundFiles } })
export default class WeaponMarkSounds extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;

	markBase = markBase;
	noSound = [{ key: 'none', label: 'No sound' }];

	get marks() {
		return marksOf(this.document);
	}

	created() {
		readReceivedMotions().catch(() => undefined);
	}

	detail(mark: WeaponMark) {
		return 'In ' + shortList(mark.motions) + '.';
	}

	setFiles(mark: WeaponMark, files: SoundFile[]) {
		const { path } = this.document.asset.row;
		if (sounds.building.includes(path) || (!files.length && !mark.files.length)) return;
		changeMark(this.document, mark, files).catch((error) => showError(error, path));
	}
}
</script>
<style lang="scss" scoped>
.section {
	margin: 12px 0 4px;
	font-weight: 700;
}
</style>
