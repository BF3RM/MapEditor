<template>
	<div>
		<div class="group">Where it hits</div>
		<div v-if="message" class="note">{{ message }}</div>
		<div v-else-if="!surfaces" class="muted text">Reading the surfaces of this level...</div>
		<div v-else-if="!surfaces.length" class="muted text">This projectile shows nothing where it hits.</div>
		<template v-else>
			<div class="line">
				<div class="label">Surface</div>
				<SelectMenu class="grow" :value="chosen" :options="options" @input="chosen = $event" />
			</div>
			<EffectRow
				:key="chosen"
				label="Effect"
				:effect="mixed ? null : effect"
				:no-effect-label="mixed ? 'Different effects' : 'None'"
				:near="near"
				:play-key="playKey"
				:changed="edited.some((surface) => surface.changed)"
				:editable="editable"
				@edit="edit"
				@choose="set($event)"
				@play="play"
				@restore="set(null)"
			>
				<EffectPreview
					v-if="previewed && effect && !mixed"
					ref="preview"
					:effect="effect"
					:play-key="playKey"
					:surface="chosen"
					:visible="visible"
				/>
			</EffectRow>
			<div v-if="extra" class="muted text">{{ extra }}</div>
			<SoundFiles
				:key="'sound' + chosen"
				label="Sound"
				:files="files"
				:sound="mixedSounds || !sound ? null : sound.sound"
				:event="hitBase.event"
				:none="mixedSounds ? 'Different sounds' : soundName(sound)"
				:options="soundOptions"
				:detail="isBuilding ? 'Making the sound...' : ''"
				@input="setSound($event === 'silent' ? [] : null)"
				@files="setSound($event)"
			/>
			<div v-if="mixed || mixedSounds" class="muted text">A choice here changes every surface.</div>
			<div v-for="[changes, group] in changed" :key="changes" class="line">
				<div class="label link" @click="chosen = group[0].index">{{ surfaceNames(group) }}</div>
				<div class="grow">{{ changes }}</div>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { changeFor, request, showError } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { errorText } from '@/script/modules/Utils';
import { asList } from '@/script/modules/VEXT';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import EffectPreview from './WeaponEffectPreview.vue';
import EffectRow from './WeaponEffectRow.vue';
import { effectName, openEffect, setImpacts } from './WeaponEffects';
import type { ImpactSurface, LoadedEffect } from './WeaponEffects';
import SoundFiles from './WeaponSoundFiles.vue';
import { buildRecordings, changeText, hitBase, sounds, whileBuilding } from './WeaponSounds';
import type { SoundFile, SoundRecipe } from './WeaponSounds';

// EffectView looks for any surface with it.
const everySurface = -1;

// The effects and sounds of a projectile on the surfaces of the open level.
@Component({ components: { EffectPreview, EffectRow, SelectMenu, SoundFiles } })
export default class WeaponImpacts extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ required: true }) projectile!: Owner;
	@Prop({ default: false }) visible!: boolean;

	hitBase = hitBase;
	soundOptions = [
		{ key: 'game', label: 'Game sound' },
		{ key: 'silent', label: 'Silent' }
	];

	surfaces: readonly ImpactSurface[] | null = null;
	message = '';
	chosen = everySurface;
	previewed = false;

	// The surfaces of the projectile change with the author's choices for it.
	get choices() {
		const target = targetOf(this.projectile, '@impacts');
		return target.instance + JSON.stringify(changeFor(target)?.value);
	}

	@Watch('choices', { immediate: true })
	async read() {
		const { choices } = this;
		const { partition, instance } = targetOf(this.projectile, '');
		try {
			const reply = await request('impacts', { projectile: { partition, instance } });
			if (choices !== this.choices) return;
			const surfaces = asList<ImpactSurface>(reply.surfaces).map((surface) => ({
				...surface,
				effects: asList<LoadedEffect>(surface.effects)
			}));
			this.surfaces = Object.freeze(
				surfaces.sort((a, b) => (this.surfaceName(a) < this.surfaceName(b) ? -1 : 1))
			);
			this.message = '';
			if (!surfaces.some(({ index }) => index === this.chosen)) this.chosen = everySurface;
		} catch (error) {
			if (choices === this.choices) this.message = errorText(error);
		}
	}

	surfaceName({ name }: ImpactSurface) {
		return name.replace(/_/g, ' ');
	}

	get options() {
		const surfaces = this.surfaces!.map((surface) => ({ value: surface.index, label: this.surfaceName(surface) }));
		return [{ value: everySurface, label: 'Every surface' }, ...surfaces];
	}

	get edited() {
		return this.surfaces!.filter(({ index }) => this.chosen === everySurface || index === this.chosen);
	}

	get effects() {
		return new Set(this.edited.map(({ effects }) => effects[0]?.instance));
	}

	get mixed() {
		return this.effects.size > 1;
	}

	get effect(): RecordRef | null {
		return this.edited[0].effects[0] || null;
	}

	get sound() {
		return this.edited[0].sound || null;
	}

	get mixedSounds() {
		return new Set(this.edited.map(({ sound }) => sound?.sound.instance)).size > 1;
	}

	get files() {
		return (!this.mixedSounds && this.sound?.layers[0].files) || [];
	}

	soundName(sound: SoundRecipe | null) {
		return sound ? changeText(sound.layers[0]) : 'Game sound';
	}

	get isBuilding() {
		return sounds.building.includes(this.document.asset.row.path);
	}

	get near() {
		return this.edited[0].effects[0]?.name || 'fx/impacts/concrete/x';
	}

	// The game can show several effects for one hit.
	get extra() {
		const names =
			this.edited.length === 1 ? this.edited[0].effects.slice(1).map(({ name }) => effectName(name)) : [];
		return names.length ? 'Also shows ' + names.join(', ') + '. A choice here takes their place.' : '';
	}

	// The other surfaces with a choice of the author, by what they have.
	get changed() {
		const groups = new Map<string, ImpactSurface[]>();
		for (const surface of this.surfaces!) {
			const changes = surface.index === this.chosen ? '' : this.changesOf(surface);
			if (changes) groups.set(changes, [...(groups.get(changes) || []), surface]);
		}
		return groups;
	}

	surfaceNames(surfaces: ImpactSurface[]) {
		return surfaces.length > 3 ? surfaces.length + ' other surfaces' : surfaces.map(this.surfaceName).join(', ');
	}

	// Without a choice that every surface has, which the pickers show then.
	changesOf({ changed, effects, sound }: ImpactSurface) {
		const isOne = this.chosen !== everySurface;
		const names: string[] = [];
		if (changed && (isOne || this.mixed)) names.push(effects.length ? effectName(effects[0].name) : 'None');
		if (sound && (isOne || this.mixedSounds)) names.push(this.soundName(sound));
		return names.join(', ');
	}

	get playKey() {
		return 'impact' + this.chosen;
	}

	// A stock weapon has no records of its own.
	get editable() {
		return this.document.asset.row.origin === 'project';
	}

	edit() {
		const { partition, instance } = targetOf(this.projectile, '');
		const label = this.edited.length === 1 ? 'Hit on ' + this.surfaceName(this.edited[0]) : 'Every hit';
		openEffect(this.document, label, this.effect!, {
			projectile: { partition, instance },
			surfaces: this.edited.map(({ index }) => index)
		});
	}

	set(effect: RecordRef | null) {
		const surfaces = effect ? this.edited : this.edited.filter((surface) => surface.changed);
		setImpacts(this.document, this.projectile, surfaces, 'effect', effect).catch(() => undefined);
	}

	// No files for silence, null for the game's sound.
	async setSound(files: SoundFile[] | null) {
		const { document, projectile } = this;
		const { row } = document.asset;
		const surfaces = files ? this.edited : this.edited.filter(({ sound }) => sound);
		if (this.isBuilding || !surfaces.length) return;
		try {
			await whileBuilding(row, async () =>
				setImpacts(document, projectile, surfaces, 'sound', files && (await buildRecordings(hitBase, files)))
			);
		} catch (error) {
			showError(error, row.path);
		}
	}

	play() {
		if (this.previewed) (this.$refs.preview as EffectPreview).play();
		else this.previewed = true;
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.group {
	margin: 10px 0 2px;
	color: #8d96a0;
}
@include line;
@include label;
.label.link {
	color: #65b5ed;
	cursor: pointer;
}
@include text;
</style>
