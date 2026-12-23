<template>
	<div class="effect-document">
		<div class="toolbar">
			<strong class="name" :title="effect ? effect.name : ''">{{ name }}</strong>
			<SelectMenu
				v-if="target.use"
				class="scope"
				:value="document.everywhere"
				:options="scopeOptions"
				@input="document.everywhere = $event"
			/>
			<span v-else-if="effect && !effect.isNew" class="stock">Changes every use of this effect</span>
			<div class="grow"></div>
			<template v-if="effect">
				<div
					v-if="surface === undefined"
					class="button"
					:class="{ on: moving }"
					title="Move the effect while it plays"
					@click="moving = !moving"
				>
					Moving
				</div>
				<div class="button" @click="play">{{ isPlaying ? 'Replay' : 'Play' }}</div>
				<div class="button" :class="{ off: !isPlaying }" @click="stop">Stop</div>
				<InputPlaceholder v-if="naming" class="new-name" :value="newName" text="Name of the new effect">
					<input
						ref="name"
						v-model="newName"
						class="text-input"
						@keydown.enter="save"
						@keydown.esc.stop="naming = false"
					/>
				</InputPlaceholder>
				<div v-if="naming" class="button primary" @click="save">Save</div>
				<div
					v-else
					class="button"
					title="Keep it as an effect to choose for other weapons"
					@click="startNaming"
				>
					Save as new effect
				</div>
			</template>
		</div>
		<div v-if="document.error" class="note">{{ document.error }}</div>
		<div v-if="problem" class="note">{{ problem }}</div>
		<div v-for="note in playNotes(playKey)" :key="note" class="note">{{ note }}</div>
		<template v-if="effect">
			<EffectView ref="view" class="view" :effect="effect.effect" :surface="surface" :visible="visible" />
			<EffectTimeline class="lower" :document="document" />
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { effectDocument, refreshEffect, saveEffect } from '@/script/modules/EffectDocumentState';
import { effectRows } from '@/script/modules/EffectRows';
import { errorOf, gameplay } from '@/script/modules/Gameplay';
import type { GameplayTarget } from '@/script/modules/Gameplay';
import { effectName, playEffect, playing, playNotes, stopEffect } from '../Weapon/WeaponEffects';
import EffectTimeline from './EffectTimeline.vue';
import EffectView from './EffectView.vue';

// An effect with its own preview and a timeline of its parts. The selected part opens in Details.
@Component({ components: { EffectTimeline, EffectView, InputPlaceholder, SelectMenu } })
export default class EffectDocument extends Vue {
	@Prop({ required: true }) target!: GameplayTarget;
	@Prop({ default: false }) visible!: boolean;

	gameplay = gameplay;
	playNotes = playNotes;
	stop = stopEffect;
	moving = false;
	naming = false;
	newName = '';

	get document() {
		return effectDocument(this.target);
	}

	get problem() {
		const { use, path } = this.document.target;
		return errorOf(use ? use.path : path);
	}

	get effect() {
		return this.document.effect;
	}

	@Watch('document', { immediate: true })
	@Watch('gameplay.changes')
	@Watch('visible')
	refresh() {
		if (this.visible) refreshEffect(this.document);
	}

	@Watch('effect')
	selectFirst() {
		const { document, effect } = this;
		if (!effect) return;
		const rows = effectRows(effect);
		if (rows.length && !rows.some(({ key }) => key === document.selected)) document.selected = rows[0].key;
	}

	get name() {
		const { use, path } = this.target;
		const name = this.effect?.title || effectName(this.effect?.name || path);
		return use ? `${use.label}: ${name}` : name;
	}

	get scopeOptions() {
		return [
			{ value: false, label: 'Only ' + this.target.use!.weaponName },
			{ value: true, label: 'Every use of this effect' }
		];
	}

	// The surface of the hit that the effect was opened from.
	get surface() {
		const place = this.target.use?.place;
		return place && 'surfaces' in place ? place.surfaces[0] : undefined;
	}

	get playKey() {
		return 'document' + this.target.instance + (this.target.placement || '');
	}

	get isPlaying() {
		return playing.key === this.playKey;
	}

	play() {
		playEffect(this.playKey, {
			effect: this.effect!.effect,
			where: 'room',
			view: (this.$refs.view as EffectView).id,
			moving: this.moving
		});
	}

	// An edit for one weapon can have made a copy, which plays in place of the first one.
	@Watch('effect.effect.instance')
	effectChanged() {
		if (this.isPlaying) this.play();
	}

	startNaming() {
		this.naming = true;
		this.$nextTick(() => (this.$refs.name as HTMLInputElement).focus());
	}

	save() {
		saveEffect(this.document, this.newName).then(
			() => {
				this.naming = false;
				this.newName = '';
			},
			() => undefined
		);
	}
}
</script>
<style lang="scss" scoped>
@import '../Weapon/controls';

.effect-document {
	display: flex;
	flex-direction: column;
	background-color: #292d32;
	color: #e4e9ef;
}
.toolbar {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
	flex: 0 0 auto;
	min-height: 36px;
	padding: 0 10px;
}
.toolbar .button,
.toolbar .new-name {
	margin-left: 6px;
}
.toolbar .new-name {
	flex: 0 0 auto;
	width: 170px;
}
.new-name .text-input {
	width: 100%;
}
.name {
	white-space: nowrap;
	overflow: hidden;
	text-overflow: ellipsis;
}
.scope {
	width: 240px;
	margin-left: 12px;
}
.stock {
	margin-left: 12px;
	color: #f2b354;
}
.view {
	flex: 1 1 auto;
	min-height: 0;
}
.lower {
	flex: 0 0 38%;
	min-height: 0;
}
</style>
