<template>
	<div v-if="!owner">
		<div class="muted">This weapon has no sound of its own.</div>
		<Marks :document="document" />
	</div>
	<div v-else>
		<div v-if="sources.length > 1" class="line">
			<div class="label">Fired</div>
			<SelectMenu
				class="grow"
				:value="source.value"
				:options="sources"
				@input="soundsAndEffects.attachment = $event"
			/>
		</div>
		<SoundParts
			:row="document.asset.row"
			:owner="owner"
			:options="soundOptions"
			:nameOf="nameOf"
			:sharing="sharing"
			from="from this weapon"
			:shot="shot"
		>
			<template #hearers="{ layers, label, sound, apply }">
				<span v-if="canSplit(sound, layers)" class="link" @click="changeHearers(sound, apply, label, layers)">
					{{ isForOthers(sound, layers) ? 'Heard by other players' : 'Heard by everybody' }}
				</span>
				<!-- The game knows only from then on that he holds the weapon himself. -->
				<span v-if="groupOf(layers[0]) === 'Handling' && isForOthers(sound, layers)">
					You hear it too until your first shot or reload.
				</span>
			</template>
			<PassingSound
				v-if="document.model.projectile"
				:projectile="document.model.projectile"
				@choose="setPassingSound"
			/>
		</SoundParts>
		<Marks :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { recordKey } from '@/script/modules/Gameplay';
import type { RecordRef } from '@/script/modules/Gameplay';
import { referenceAt } from '@/script/modules/GameplayRecords';
import { shortList } from '@/script/modules/Utils';
import { attachmentLabel } from '@/script/modules/WeaponData';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { fieldNumber } from '@/script/modules/WeaponFields';
import { fireModes } from '@/script/modules/WeaponTiming';
import PassingSound from '../Gameplay/PassingSound.vue';
import SoundParts from '../Gameplay/SoundParts.vue';
import Marks from './WeaponMarkSounds.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { fireSources, shownSource, soundsAndEffects } from './WeaponEffects';
import { groupOf, marksOf, shotAction, sounds } from './WeaponSounds';
import type { SoundChoice, SoundLayer, WeaponSound } from './WeaponSounds';

// The sounds of a weapon by action, what each plays, and the author's recordings in their place.
@Component({ components: { Marks, PassingSound, SelectMenu, SoundParts } })
export default class WeaponSounds extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	groupOf = groupOf;
	soundsAndEffects = soundsAndEffects;

	// The records that name a sound: the weapon's, and those of attachments that replace it.
	get sources() {
		return fireSources(this.document, 'WeaponSoundModifier', this.document.model!.primary);
	}

	get source() {
		return shownSource(this.document, 'WeaponSoundModifier', this.sources);
	}

	get owner() {
		return this.source?.owner || null;
	}

	get current() {
		const sound = this.owner && referenceAt(this.owner, 'Sound');
		return sound ? recordKey(sound) : '';
	}

	get weapon() {
		return this.document.asset.row.sharedUnlock;
	}

	// The weapons and attachments with one sound share an entry.
	get choices() {
		const bySound = new Map<string, SoundChoice[]>();
		for (const choice of sounds.weapons || []) {
			const id = recordKey(choice.sound);
			bySound.set(id, (bySound.get(id) || []).concat(choice));
		}
		return bySound;
	}

	choiceName(users: SoundChoice[]) {
		const [first] = users;
		const names = Array.from(new Set(users.map(({ weapon }) => weapon.name)));
		const attachment = first.attachment && attachmentLabel(first.attachment);
		const more = names.length > 1 ? ` and ${names.length - 1} more` : '';
		if (first.silenced) return 'Quiet ' + names[0] + (attachment ? ` (${attachment})` : '') + more;
		return names[0] + (attachment ? ' with ' + attachment : '') + more;
	}

	get soundOptions(): PickerOption[] | null {
		if (!sounds.weapons) return null;
		const own = this.weapon?.instance.toLowerCase();
		return Array.from(this.choices, ([id, users]) => ({
			key: id,
			label: this.choiceName(users),
			detail: users.some(({ unlock }) => unlock?.toLowerCase() === own) ? 'this weapon' : '',
			title: users[0].name
		})).filter(({ title }) => !/^sound\/authored\//i.test(title));
	}

	nameOf(sound: string) {
		const others = (this.choices.get(sound) || []).filter((user) => !this.isOwn(user));
		const users = others.length ? others : this.choices.get(sound);
		return users ? this.choiceName(users) : '';
	}

	isOwn({ unlock }: SoundChoice) {
		return unlock?.toLowerCase() === this.weapon?.instance.toLowerCase();
	}

	get sharing() {
		if (!sounds.weapons || !this.current) return '';
		const users = (this.choices.get(this.current) || []).filter((user) => !this.isOwn(user));
		const names = Array.from(new Set(users.map(({ weapon }) => weapon.name)));
		if (!names.length) return 'Only this weapon uses these sounds.';
		return `Also used by ${shortList(names)}. Changes here affect only this weapon.`;
	}

	// The player who holds the weapon can hear marks in its motions in place of a layer, and the layer is then for the
	// other players alone. Some layers of the game are for one of the two already.
	canSplit(sound: WeaponSound, layers: SoundLayer[]) {
		const hasMarks = marksOf(this.document).length > 0 || sound.heardByOthers.length > 0;
		return hasMarks && layers.some((layer) => layer.firstPerson == null);
	}

	isForOthers({ heardByOthers }: WeaponSound, layers: SoundLayer[]) {
		return layers.every((layer) => heardByOthers.includes(layer.id));
	}

	changeHearers(sound: WeaponSound, apply: SoundParts['apply'], label: string, layers: SoundLayer[]) {
		const ids = layers.map(({ id }) => id);
		const others = sound.heardByOthers.filter((id) => !ids.includes(id));
		return apply(
			'Who hears ' + label,
			sound.changes,
			this.isForOthers(sound, layers) ? others : others.concat(ids)
		);
	}

	get shot() {
		const mode = fieldNumber(this.document, 'mode');
		return shotAction(mode === fireModes.automatic ? 60 / fieldNumber(this.document, 'rate') : 0);
	}

	setPassingSound(sound: RecordRef) {
		editWeapon(this.document, this.document.model!.projectile!, 'FlyBySound', sound, 'Passing by');
	}
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

.line {
	display: flex;
	align-items: flex-start;
	min-height: 28px;
}
.label {
	flex: 0 0 44%;
	color: #abb3bd;
	line-height: 24px;
}
@include text;
.section {
	margin: 12px 0 4px;
	font-weight: 700;
}
.link {
	color: #65b5ed;
	cursor: pointer;
}
@include link-hover;
</style>
