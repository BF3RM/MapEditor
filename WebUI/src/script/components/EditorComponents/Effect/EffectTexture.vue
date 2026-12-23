<template>
	<Picker
		label="Picture"
		:current="current"
		:value="name.toLowerCase()"
		:options="options"
		@open="read"
		@input="choose"
	/>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import { editEffect } from '@/script/modules/EffectDocumentState';
import type { EffectDocumentState, Emitter, Processor } from '@/script/modules/EffectDocumentState';
import { request } from '@/script/modules/Gameplay';
import { asList } from '@/script/modules/VEXT';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';

interface ParticleTexture {
	TextureName: string;
	AnimationFrameCount: number;
}

// The picture of an emitter's particles, from the ones that the open level has.
@Component({ components: { Picker } })
export default class EffectTexture extends Vue {
	@Prop({ required: true }) document!: EffectDocumentState;
	@Prop({ required: true }) emitter!: Emitter;
	@Prop({ required: true }) processor!: Processor;

	textures: readonly ParticleTexture[] | null = null;

	get name(): string {
		return this.processor.values.TextureInfo1.TextureName;
	}

	get current() {
		return this.label(this.name) || 'None';
	}

	label(name: string) {
		return name.split('/').pop()!.replace(/_/g, ' ');
	}

	get options(): PickerOption[] | null {
		return (
			this.textures &&
			this.textures.map(({ TextureName: name, AnimationFrameCount: frames }) => ({
				key: name.toLowerCase(),
				label: this.label(name),
				detail: frames > 1 ? frames + ' pictures' : '',
				title: name
			}))
		);
	}

	async read() {
		const [{ textures }, level] = await Promise.all([
			request<{ textures: ParticleTexture[] }>('effectTextures'),
			window.vext.request<{ textures: Record<string, boolean> }>('EffectPreview', { textures: true })
		]);
		const inLevel = ({ TextureName }: ParticleTexture) => level.textures[TextureName.toLowerCase()];
		this.textures = Object.freeze(asList<ParticleTexture>(textures).filter(inLevel));
	}

	choose(key: string) {
		const value = this.textures!.find(({ TextureName }) => TextureName.toLowerCase() === key);
		const edit = { record: this.processor, field: 'TextureInfo1', value, template: this.emitter.template };
		editEffect(this.document, 'picture', [edit]);
	}
}
</script>
<style lang="scss" scoped>
.picker ::v-deep .label {
	flex-basis: 40%;
}
</style>
