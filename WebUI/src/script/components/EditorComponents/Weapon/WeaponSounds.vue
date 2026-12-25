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
		<Picker
			label="Sounds like"
			:current="baseName"
			:value="sound ? key(sound.base) : ''"
			:options="soundOptions"
			@open="readChoices"
			@input="useSound"
		/>
		<div v-if="sharing" class="muted text">{{ sharing }}</div>
		<div v-if="message" class="note">{{ message }}</div>
		<div v-if="isBuilding" class="muted text">Making the sound...</div>
		<div v-else-if="isReading" class="muted text">Reading the sound...</div>

		<template v-if="sound">
			<div class="line">
				<div class="label">Listen from</div>
				<SelectMenu class="grow" :value="distance" :options="distances" @input="distance = $event" />
			</div>

			<div class="section">Firing</div>
			<div class="line">
				<FilePicker
					v-if="shotParts.main"
					class="grow"
					label="Shot"
					folder="sounds"
					:current="shotText"
					:before="shotOptions"
					@input="setShot"
					@file="recordShot"
				/>
				<div v-else class="grow">Shot</div>
				<div class="button listen" @click="play(shot)">Listen</div>
			</div>
			<div v-if="canSplit(shotParts.all)" class="text">
				<span class="link" @click="changeHearers('the shot', shotParts.all)">
					{{ hearersText(shotParts.all) }}
				</span>
			</div>
			<div v-if="shotRecorded" class="muted text">
				Your recording is the close shot. The echo and the distant shot stay as they were.
			</div>
			<div class="link" @click="showParts = !showParts">
				{{ showParts ? 'Hide the parts of the shot' : `Show the ${shotParts.all.length} parts of the shot` }}
			</div>

			<template v-for="group in groups">
				<div v-if="group.title !== 'Firing'" :key="group.title" class="section">{{ group.title }}</div>
				<div v-for="row in group.rows" :key="row.layer.id" class="row">
					<div class="line">
						<FilePicker
							class="grow"
							folder="sounds"
							:label="row.label"
							:current="row.text"
							:before="layerOptions"
							:after="otherWeapons"
							@input="setLayer(row, $event)"
							@file="setLayers('Change ' + row.label, [fileChange(row.layer, $event)])"
						/>
						<div v-if="!row.isShot" class="button listen" @click="play(layerAction(row.layer))">Listen</div>
					</div>
					<div class="muted text">
						{{ row.detail }}
						<span
							v-if="!row.isShot && canSplit([row.layer])"
							class="link"
							@click="changeHearers(row.label, [row.layer])"
						>
							{{ hearersText([row.layer]) }}
						</span>
						<!-- The game knows only from then on that he holds the weapon himself. -->
						<span v-if="group.title === 'Handling' && isForOthers([row.layer])">
							You hear it too until your first shot or reload.
						</span>
					</div>
				</div>
			</template>

			<template v-if="document.model.projectile && flyBy !== undefined">
				<div class="section">Projectile</div>
				<Picker
					label="Passing by"
					:current="flyByName"
					:value="flyBy ? key(flyBy) : key(nothing)"
					:options="flyByOptions"
					@open="readChoices"
					@input="setFlyBy"
				/>
			</template>
		</template>
		<Marks :document="document" />
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { noRecord, recordKey, recordOf, showError } from '@/script/modules/Gameplay';
import { fieldAt, referenceAt } from '@/script/modules/GameplayRecords';
import { errorText, getFilename, shortList } from '@/script/modules/Utils';
import { attachmentLabel } from '@/script/modules/WeaponData';
import { editWeapon } from '@/script/modules/WeaponDocumentState';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';
import { fieldNumber } from '@/script/modules/WeaponFields';
import { fireModes } from '@/script/modules/WeaponTiming';
import FilePicker from './AuthorFilePicker.vue';
import Picker from './WeaponAmmunitionPicker.vue';
import Marks from './WeaponMarkSounds.vue';
import type { PickerOption } from './WeaponAmmunitionPicker.vue';
import { fireSources, shownSource, soundsAndEffects } from './WeaponEffects';
import {
	assignSound,
	changeSound,
	changeText,
	groupOf,
	inspectSound,
	isShot,
	isSilent,
	layerAction,
	layerDetail,
	layerLabel,
	listen,
	marksOf,
	readSoundChoices,
	sameLayer,
	shotAction,
	shotLayers,
	silence,
	sounds,
	takeChangedFiles,
	withChanges,
	without
} from './WeaponSounds';
import type { LayerChange, ListenAction, SoundChoice, SoundGroup, SoundLayer, WeaponSound } from './WeaponSounds';

interface Row {
	layer: SoundLayer;
	label: string;
	text: string;
	detail: string;
	isShot: boolean;
}

// The sounds of a weapon by action, what each plays, and the author's recordings in their place.
@Component({ components: { FilePicker, Marks, Picker, SelectMenu } })
export default class WeaponSounds extends Vue {
	@Prop({ required: true }) document!: WeaponDocumentState;
	@Prop({ default: false }) visible!: boolean;

	sounds = sounds;
	nothing = noRecord;
	key = recordKey;
	layerAction = layerAction;
	soundsAndEffects = soundsAndEffects;
	distance = 0;
	distances = [
		{ value: 0, label: 'The shooter' },
		{ value: 30, label: '30 m away' },
		{ value: 100, label: '100 m away' },
		{ value: 250, label: '250 m away' }
	];

	showParts = false;
	message = '';
	// The one before, while isReading is true. Without it the page would lose its scroll position.
	sound: Readonly<WeaponSound> | null = null;
	isReading = false;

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

	get isBuilding() {
		return sounds.building.includes(this.document.asset.row.path);
	}

	showError(error: unknown) {
		showError(error, this.document.asset.row.path);
	}

	@Watch('current', { immediate: true })
	async read() {
		const current = this.current;
		this.message = '';
		this.isReading = !!current;
		if (!sounds.weapons) this.readChoices();
		if (!current) {
			this.sound = null;
			this.message = 'No sound is set.';
			return;
		}
		try {
			const sound = await inspectSound(recordOf(current));
			if (current !== this.current) return;
			this.sound = Object.freeze(sound);
		} catch (error) {
			if (current !== this.current) return;
			this.sound = null;
			this.message = errorText(error);
		}
		this.isReading = false;
	}

	readChoices() {
		readSoundChoices().catch(() => undefined);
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

	get baseName() {
		if (!this.sound) return '...';
		const base = recordKey(this.sound.base);
		const others = (this.choices.get(base) || []).filter((user) => !this.isOwn(user));
		const users = others.length ? others : this.choices.get(base);
		const name = users ? this.choiceName(users) : 'Game sound';
		const { changes, heardByOthers } = this.sound;
		return changes.length || heardByOthers.length ? name + ', changed' : name;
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

	changeOf(layer: SoundLayer) {
		return this.sound!.changes.find((change) => change.layer === layer.id);
	}

	get shotParts() {
		return shotLayers(this.sound!.layers);
	}

	get shotRecorded() {
		const change = this.changeOf(this.shotParts.main);
		return !!change && !!change.files;
	}

	get shotSilent() {
		return this.shotParts.all.every((layer) => {
			const change = this.changeOf(layer);
			return !!change && isSilent(change);
		});
	}

	get shotText() {
		if (this.shotSilent) return 'No sound';
		const change = this.changeOf(this.shotParts.main);
		if (change) return changeText(change);
		return this.shotParts.all.some((layer) => this.changeOf(layer)) ? 'Changed' : 'Game recordings';
	}

	// Labels of the layers that play a recording, by its partition.
	get waveUsers() {
		const users = new Map<string, string[]>();
		for (const layer of this.sound!.layers) {
			if (this.changeOf(layer)) continue;
			for (const wave of layer.waves)
				users.set(wave.partition, (users.get(wave.partition) || []).concat(layerLabel(layer)));
		}
		return users;
	}

	get groups() {
		const order: SoundGroup[] = ['Firing', 'Reload', 'Handling'];
		return order
			.map((title) => ({
				title,
				rows: this.sound!.layers.filter((layer) => groupOf(layer) === title)
					.filter((layer) => this.showParts || !isShot(layer))
					.map((layer) => this.row(layer))
			}))
			.filter(({ rows }) => rows.length);
	}

	row(layer: SoundLayer): Row {
		const change = this.changeOf(layer);
		const label = layerLabel(layer);
		const sharing = (this.waveUsers.get(layer.waves[0].partition) || []).filter((other) => other !== label);
		const shared = sharing.length && !change ? '. The same recording as ' + sharing.join(', ') : '';
		return {
			layer,
			label,
			text: change ? changeText(change) : 'Game recording',
			detail: change ? 'In place of ' + layerDetail(layer) : layerDetail(layer) + shared,
			isShot: isShot(layer)
		};
	}

	shotOptions: PickerOption[] = [
		{ key: 'game', label: 'Game recordings' },
		{ key: 'silent', label: 'No sound' }
	];

	layerOptions: PickerOption[] = [
		{ key: 'game', label: 'Game recording' },
		{ key: 'silent', label: 'Silent' }
	];

	get otherWeapons() {
		const base = recordKey(this.sound!.base);
		return (this.soundOptions || [])
			.filter((option) => option.key !== base)
			.map((option) => ({ ...option, detail: 'from this weapon' }));
	}

	fileChange(layer: SoundLayer, file: string): LayerChange {
		return { layer: layer.id, name: file, files: [{ name: file }] };
	}

	async setLayer(row: Row, choice: string) {
		if (choice === 'game') return this.apply('Restore ' + row.label, without(this.sound!.changes, [row.layer]));
		if (choice === 'silent') return this.setLayers('Silence ' + row.label, [silence(row.layer)]);
		try {
			const other = await inspectSound(recordOf(choice));
			const layer = sameLayer(row.layer, other.layers);
			const weapon = this.soundOptions!.find((option) => option.key === choice)!.label;
			if (!layer) {
				this.showError(`${weapon} has no sound for ${row.label}.`);
				return;
			}
			const wave = layer.waves[0].partition;
			await this.setLayers('Change ' + row.label, [{ layer: row.layer.id, name: 'From ' + weapon, wave }]);
		} catch (error) {
			this.showError(error);
		}
	}

	setLayers(name: string, changes: LayerChange[]) {
		return this.apply(name, withChanges(this.sound!.changes, ...changes));
	}

	recordShot(file: string) {
		const { main, blast, covered } = this.shotParts;
		const recorded = [main, ...blast].map((layer) => this.fileChange(layer, file));
		const changes = [...recorded, ...covered.map(silence)];
		// The echo and the distant shot of a silent shot come back.
		const before = this.shotSilent ? without(this.sound!.changes, this.shotParts.all) : this.sound!.changes;
		return this.apply('Use ' + file + ' for the shot', withChanges(before, ...changes));
	}

	setShot(choice: string) {
		const { all } = this.shotParts;
		if (choice === 'silent') return this.setLayers('Silence the shot', all.map(silence));
		return this.apply('Restore the shot', without(this.sound!.changes, all));
	}

	// The player who holds the weapon can hear marks in its motions in place of a layer, and the layer is then for the
	// other players alone. Some layers of the game are for one of the two already.
	canSplit(layers: SoundLayer[]) {
		const hasMarks = marksOf(this.document).length > 0 || this.sound!.heardByOthers.length > 0;
		return hasMarks && layers.some((layer) => layer.firstPerson == null);
	}

	isForOthers(layers: SoundLayer[]) {
		return layers.every((layer) => this.sound!.heardByOthers.includes(layer.id));
	}

	hearersText(layers: SoundLayer[]) {
		return this.isForOthers(layers) ? 'Heard by other players' : 'Heard by everybody';
	}

	changeHearers(label: string, layers: SoundLayer[]) {
		const ids = layers.map(({ id }) => id);
		const others = this.sound!.heardByOthers.filter((id) => !ids.includes(id));
		const heardByOthers = this.isForOthers(layers) ? others : others.concat(ids);
		return this.apply('Who hears ' + label, this.sound!.changes, heardByOthers);
	}

	async apply(name: string, changes: LayerChange[], heardByOthers = this.sound!.heardByOthers) {
		if (!this.weapon || this.isBuilding || this.isReading) return;
		const sound = { base: this.sound!.base, changes, heardByOthers };
		try {
			await changeSound(this.document.asset.row, this.owner!, sound, name);
		} catch (error) {
			this.showError(error);
		}
	}

	useSound(choice: string) {
		if (!this.weapon || choice === this.current) return;
		const name = this.soundOptions!.find((option) => option.key === choice)!.label;
		assignSound(this.document.asset.row, this.owner!, recordOf(choice), 'Sound like ' + name).catch(
			() => undefined
		);
	}

	get shot() {
		const mode = fieldNumber(this.document, 'mode');
		return shotAction(mode === fireModes.automatic ? 60 / fieldNumber(this.document, 'rate') : 0);
	}

	async play(action: ListenAction) {
		try {
			await takeChangedFiles();
			await this.$nextTick();
			await listen(recordOf(this.current), action, this.distance);
		} catch (error) {
			this.showError(error);
		}
	}

	// The sound of the round that passes a player. undefined for a round that cannot have one.
	get flyBy() {
		const projectile = this.document.model!.projectile!;
		if (!fieldAt(projectile.instance, 'FlyBySound')) return undefined;
		return referenceAt(projectile, 'FlyBySound');
	}

	get flyByChoices() {
		const byKey = new Map<string, SoundChoice>();
		(sounds.rounds || []).forEach((choice) => byKey.set(recordKey(choice.sound), choice));
		return byKey;
	}

	get flyByName() {
		if (!this.flyBy) return 'None';
		const choice = this.flyByChoices.get(recordKey(this.flyBy));
		return choice ? getFilename(choice.name) : '...';
	}

	get flyByOptions(): PickerOption[] | null {
		if (!sounds.rounds) return null;
		const choices = Array.from(this.flyByChoices, ([id, choice]) => ({
			key: id,
			label: getFilename(choice.name),
			title: choice.name
		}));
		return [{ key: recordKey(noRecord), label: 'None' }, ...choices];
	}

	setFlyBy(choice: string) {
		const { projectile } = this.document.model!;
		editWeapon(this.document, projectile!, 'FlyBySound', recordOf(choice), 'Passing by');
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
.listen {
	margin-left: 8px;
	font-weight: 400;
}
.link {
	margin: 2px 0 6px;
	color: #65b5ed;
	cursor: pointer;
}
@include link-hover;
</style>
