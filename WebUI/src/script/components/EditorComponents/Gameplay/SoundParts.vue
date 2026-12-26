<template>
	<div>
		<Picker
			label="Sounds like"
			:current="baseName"
			:value="sound ? key(sound.base) : ''"
			:options="options"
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
			<div v-if="actions.length" class="line">
				<div class="label">Listen</div>
				<div v-for="{ label, action } in actions" :key="label" class="button action" @click="play(action)">
					{{ label }}
				</div>
			</div>

			<template v-if="shot">
				<div class="section">
					<span :class="{ explained: shotHint }" :title="shotHint">{{ shotTitle }}</span>
				</div>
				<div class="line">
					<SoundFiles
						v-if="shotParts.main"
						class="grow"
						:label="shotLabel"
						:files="shotFiles"
						:none="shotText"
						:options="shotOptions"
						@input="setShot"
						@files="setShotFiles"
					/>
					<div v-else class="grow">{{ shotLabel }}</div>
					<div class="button listen" @click="play(shot)">Listen</div>
				</div>
				<div class="text">
					<slot name="hearers" :layers="shotParts.all" label="the shot" :sound="sound" :apply="apply"></slot>
				</div>
				<div class="link" @click="showParts = !showParts">{{ partsText }}</div>
			</template>

			<template v-for="group in groups">
				<div v-if="!shot || group.title !== 'Firing'" :key="group.title" class="section">{{ group.title }}</div>
				<div v-for="row in group.rows" :key="row.layer.id" class="row">
					<div class="line">
						<SoundFiles
							class="grow"
							:label="row.label"
							:files="row.files"
							:none="row.text"
							:options="layerOptions"
							:after="others"
							@input="setLayer(row, $event)"
							@files="setLayerFiles(row, $event)"
						/>
						<div v-if="row.canListen" class="button listen" @click="play(layerAction(row.layer))">
							Listen
						</div>
					</div>
					<div class="muted text">
						{{ row.detail }}
						<slot
							v-if="row.canListen"
							name="hearers"
							:layers="[row.layer]"
							:label="row.label"
							:sound="sound"
							:apply="apply"
						></slot>
					</div>
				</div>
			</template>
			<div v-if="!shot && parts.length" class="link" @click="showParts = !showParts">{{ partsText }}</div>
			<slot></slot>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { recordKey, recordOf, showError } from '@/script/modules/Gameplay';
import type { GameplayRow } from '@/script/modules/Gameplay';
import { referenceAt, targetOf } from '@/script/modules/GameplayRecords';
import type { Owner } from '@/script/modules/GameplayRecords';
import { errorText } from '@/script/modules/Utils';
import Picker from '../Weapon/WeaponAmmunitionPicker.vue';
import type { PickerOption } from '../Weapon/WeaponAmmunitionPicker.vue';
import SoundFiles from '../Weapon/WeaponSoundFiles.vue';
import {
	assignSound,
	changeSound,
	changeText,
	inspectSound,
	isShot,
	isSilent,
	layerAction,
	listen,
	readSoundChoices,
	sameLayer,
	shotLayers,
	silence,
	sounds,
	takeChangedFiles,
	weaponLayers,
	withChanges,
	without
} from '../Weapon/WeaponSounds';
import type {
	LayerChange,
	LayerNames,
	ListenAction,
	NamedAction,
	SoundFile,
	SoundLayer,
	WeaponSound
} from '../Weapon/WeaponSounds';

interface Row {
	layer: SoundLayer;
	label: string;
	files: SoundFile[];
	// Shown without a file of the author.
	text: string;
	detail: string;
	canListen: boolean;
}

// The sound that a record of a weapon or a vehicle names: what it plays, and the author's recordings in its place.
@Component({ components: { Picker, SelectMenu, SoundFiles } })
export default class SoundParts extends Vue {
	@Prop({ required: true }) row!: GameplayRow;
	@Prop({ required: true }) owner!: Owner;
	@Prop({ default: 'Sound' }) field!: string;
	// The sounds to choose from. null while they are read.
	@Prop({ required: true }) options!: PickerOption[] | null;
	// The name of the thing that a sound of the game belongs to, by the key of the sound.
	@Prop({ required: true }) nameOf!: (key: string) => string;
	// What else uses the sound.
	@Prop({ default: '' }) sharing!: string;
	// What an option gives to one layer, such as "from this weapon".
	@Prop({ required: true }) from!: string;
	@Prop({ default: () => weaponLayers }) names!: LayerNames;
	// Who hears it from nearby.
	@Prop({ default: 'The shooter' }) listener!: string;
	// What Listen plays for a shot. Without one, the sound has no shot.
	@Prop({ default: null }) shot!: ListenAction | null;
	@Prop({ default: 'Firing' }) shotTitle!: string;
	@Prop({ default: 'Shot' }) shotLabel!: string;
	@Prop({ default: () => [] }) actions!: NamedAction[];

	key = recordKey;
	layerAction = layerAction;
	distance = 0;
	showParts = false;
	message = '';
	// The one before, while isReading is true. Without it the page would lose its scroll position.
	sound: Readonly<WeaponSound> | null = null;
	isReading = false;

	get distances() {
		const away = [30, 100, 250].map((value) => ({ value, label: value + ' m away' }));
		return [{ value: 0, label: this.listener }, ...away];
	}

	get target() {
		return targetOf(this.owner, this.field);
	}

	get current() {
		const sound = referenceAt(this.owner, this.field);
		return sound ? recordKey(sound) : '';
	}

	get isBuilding() {
		return sounds.building.includes(this.row.path);
	}

	showError(error: unknown) {
		showError(error, this.row.path);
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

	get baseName() {
		if (!this.sound) return this.current ? '...' : 'No sound';
		const name = this.nameOf(recordKey(this.sound.base)) || 'Game sound';
		const { changes, heardByOthers } = this.sound;
		return changes.length || heardByOthers.length ? name + ', changed' : name;
	}

	changeOf(layer: SoundLayer) {
		return this.sound!.changes.find((change) => change.layer === layer.id);
	}

	get shotParts() {
		return shotLayers(this.sound!.layers);
	}

	filesOf(layer: SoundLayer) {
		return this.changeOf(layer)?.files || [];
	}

	get shotFiles() {
		return this.filesOf(this.shotParts.main);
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
		return this.shotParts.all.some((layer) => this.changeOf(layer)) ? 'Changed' : 'Original recordings';
	}

	// Labels of the layers that play a recording, by its partition.
	get waveUsers() {
		const users = new Map<string, string[]>();
		for (const layer of this.sound!.layers) {
			if (this.changeOf(layer)) continue;
			for (const wave of layer.waves)
				users.set(wave.partition, (users.get(wave.partition) || []).concat(this.names.labelOf(layer)));
		}
		return users;
	}

	get parts() {
		return this.sound!.layers.filter((layer) => this.names.isPart(layer));
	}

	get shotHint() {
		return this.shotFiles.length && this.shotParts.all.length > 1
			? 'Your recording replaces the close shot. The echo and the distant shot stay the same.'
			: '';
	}

	get partsText() {
		return (this.showParts ? 'Hide ' : 'Show ') + this.names.partsText(this.parts.length);
	}

	get groups() {
		const { groups, groupOf, isPart } = this.names;
		return groups
			.map((title) => ({
				title,
				rows: this.sound!.layers.filter((layer) => groupOf(layer) === title)
					.filter((layer) => this.showParts || !isPart(layer))
					.map((layer) => this.rowOf(layer))
			}))
			.filter(({ rows }) => rows.length);
	}

	rowOf(layer: SoundLayer): Row {
		const change = this.changeOf(layer);
		const label = this.names.labelOf(layer);
		const sharing = (this.waveUsers.get(layer.waves[0].partition) || []).filter((other) => other !== label);
		const shared = sharing.length && !change ? '. The same recording as ' + sharing.join(', ') : '';
		const detail = this.names.detailOf(layer);
		return {
			layer,
			label,
			files: this.filesOf(layer),
			text: change ? changeText(change) : 'Original recording',
			detail: change ? 'In place of ' + detail : detail === label && !shared ? '' : detail + shared,
			canListen: !this.actions.length && !isShot(layer)
		};
	}

	shotOptions: PickerOption[] = [
		{ key: 'game', label: 'Original recordings' },
		{ key: 'silent', label: 'No sound' }
	];

	layerOptions: PickerOption[] = [
		{ key: 'game', label: 'Original recording' },
		{ key: 'silent', label: 'Silent' }
	];

	get others() {
		const base = recordKey(this.sound!.base);
		return (this.options || [])
			.filter((option) => option.key !== base)
			.map((option) => ({ ...option, detail: this.from }));
	}

	fileChange(layer: SoundLayer, files: SoundFile[]): LayerChange {
		return { layer: layer.id, name: files.map(({ name }) => name).join(', '), files };
	}

	setLayerFiles(row: Row, files: SoundFile[]) {
		if (!files.length) return this.setLayer(row, 'game');
		return this.setLayers('Change ' + row.label, [this.fileChange(row.layer, files)]);
	}

	async setLayer(row: Row, choice: string) {
		if (choice === 'game') return this.apply('Restore ' + row.label, without(this.sound!.changes, [row.layer]));
		if (choice === 'silent') return this.setLayers('Silence ' + row.label, [silence(row.layer)]);
		try {
			const other = await inspectSound(recordOf(choice));
			const layer = sameLayer(this.names, row.layer, other.layers);
			const source = this.options!.find((option) => option.key === choice)!.label;
			if (!layer) {
				this.showError(`${source} has no sound for ${row.label}.`);
				return;
			}
			const wave = layer.waves[0].partition;
			await this.setLayers('Change ' + row.label, [{ layer: row.layer.id, name: 'From ' + source, wave }]);
		} catch (error) {
			this.showError(error);
		}
	}

	setLayers(name: string, changes: LayerChange[]) {
		return this.apply(name, withChanges(this.sound!.changes, ...changes));
	}

	setShotFiles(files: SoundFile[]) {
		if (!files.length) return this.setShot('game');
		const { main, blast, covered } = this.shotParts;
		const recorded = [main, ...blast].map((layer) => this.fileChange(layer, files));
		const changes = [...recorded, ...covered.map(silence)];
		// The echo and the distant shot of a silent shot come back.
		const before = this.shotSilent ? without(this.sound!.changes, this.shotParts.all) : this.sound!.changes;
		return this.apply('Record the shot', withChanges(before, ...changes));
	}

	setShot(choice: string) {
		const { all } = this.shotParts;
		if (choice === 'silent') return this.setLayers('Silence the shot', all.map(silence));
		return this.apply('Restore the shot', without(this.sound!.changes, all));
	}

	async apply(name: string, changes: LayerChange[], heardByOthers = this.sound!.heardByOthers) {
		if (this.isBuilding || this.isReading) return;
		const sound = { base: this.sound!.base, changes, heardByOthers };
		try {
			await changeSound(this.row, this.target, sound, name);
		} catch (error) {
			this.showError(error);
		}
	}

	useSound(choice: string) {
		if (choice === this.current) return;
		const name = this.options!.find((option) => option.key === choice)!.label;
		assignSound(this.row, this.target, recordOf(choice), 'Sound like ' + name).catch(() => undefined);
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
}
</script>
<style lang="scss" scoped>
@use '../rows' as *;
@import '../controls';

@include text;
@include link;
@include link-hover;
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
.section {
	margin: 12px 0 4px;
	font-weight: 700;
}
.listen {
	margin-left: 8px;
	font-weight: 400;
}
.action {
	margin-right: 8px;
}
.link {
	margin: 2px 0 6px;
}
</style>
