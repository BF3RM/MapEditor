<template>
	<div v-if="!weapon" class="details muted">Create a weapon to see its settings.</div>
	<div v-else class="details">
		<div class="head">
			<strong>{{ title }}</strong>
			<input v-model="search" class="text-input search" placeholder="Search all settings" />
		</div>

		<div v-if="search" class="body">
			<div v-for="group in found" :key="group.part">
				<div class="section link" @click="open(group.part)">{{ partNames[group.part] }}</div>
				<FieldRow v-for="field in group.fields" :key="field.key" :field="field" />
			</div>
			<div v-if="!found.length" class="muted">No setting matches "{{ search }}".</div>
		</div>

		<div v-else class="body">
			<template v-if="part === 'weapon'">
				<div class="sentence">{{ press }}</div>
				<FieldRow v-for="field in tuned" :key="field.key" :field="field" />
				<div class="muted source">
					Based on {{ weapon.source.name }}. A changed setting shows the original value beside it.
				</div>
			</template>

			<template v-else-if="part === 'model'">
				<div v-for="item in modelUses" :key="item.use" class="line">
					<div class="label">{{ item.label }}</div>
					<SelectMenu
						class="grow"
						:value="modelIdFor(item.use)"
						:options="modelOptions(item.use)"
						@input="setModel(item.use, $event)"
					/>
				</div>
				<UnusedAssets kind="model" />
				<div class="section">Pretend to send from Blender</div>
				<div class="line buttons">
					<div v-for="item in samples" :key="item.label" class="button" @click="send(item)">
						{{ item.label }}{{ sent(item) ? ' again' : '' }}
					</div>
				</div>
			</template>

			<template v-else-if="part === 'ammo'">
				<div class="line">
					<div class="label">Fires</div>
					<SelectMenu class="grow" :value="ammo.id" :options="ammoOptions" @input="pickAmmo" />
				</div>
				<div v-if="modifier" class="note">
					{{ modifier.name }} are previewed, so these settings are for {{ modifier.name.toLowerCase() }} on
					this weapon.
				</div>
				<div class="muted source">{{ sharing }}</div>
				<div class="line">
					<div class="label">Projectile model</div>
					<SelectMenu
						class="grow"
						:value="modelIdFor('projectile')"
						:options="modelOptions('projectile')"
						@input="setModel('projectile', $event)"
					/>
				</div>
				<FieldRow v-for="field in basic" :key="field.key" :field="field" />
				<div v-if="!making" class="line buttons">
					<div class="button" @click="startMaking">New ammunition</div>
				</div>
				<div v-else class="make">
					<div class="line">
						<div class="label">Name</div>
						<input
							ref="ammoName"
							v-model="ammoName"
							class="text-input grow"
							placeholder="Name of the new ammunition"
							@keydown.enter="make"
						/>
					</div>
					<div
						v-for="kind in ammoKinds"
						:key="kind.value"
						class="kind"
						:class="{ on: ammoKind === kind.value }"
						@click="ammoKind = kind.value"
					>
						<strong>{{ kind.label }}</strong>
						<div class="muted">{{ kind.summary }}</div>
					</div>
					<div class="line buttons">
						<div class="button" @click="making = false">Cancel</div>
						<div class="button primary" :class="{ off: !ammoName.trim() }" @click="make">
							Create and use
						</div>
					</div>
				</div>
			</template>

			<template v-else-if="part === 'attachments'">
				<WeaponAttachments />
			</template>

			<template v-else-if="part === 'motions'">
				<div class="motion muted">
					<div class="action"></div>
					<div class="clip">First person</div>
					<div class="clip">Third person</div>
				</div>
				<div
					v-for="item in weapon.source.motions"
					:key="item.action"
					class="motion"
					:class="{ on: prototype.motion === item.action }"
					@click="prototype.motion = item.action"
				>
					<div class="action">{{ item.action }}</div>
					<SelectMenu
						v-for="perspective in perspectives"
						:key="perspective"
						class="clip"
						:value="weapon.motions[perspective][item.action] || ''"
						:options="clipOptions(perspective, item)"
						@input="setMotion(perspective, item.action, $event)"
					/>
				</div>
				<UnusedAssets kind="motion" />
			</template>

			<template v-else-if="part === 'sounds'">
				<div v-for="sound in weapon.source.sounds" :key="sound" class="line">
					<div class="label">{{ sound }}</div>
					<div class="grow muted">From {{ weapon.source.name }}</div>
				</div>
				<div class="muted source">Choosing sounds and effects is not in this prototype yet.</div>
			</template>

			<FieldRow v-for="field in plain" :key="field.key" :field="field" />

			<div v-if="advanced.length" class="section link" @click="showAdvanced = !showAdvanced">
				{{ showAdvanced ? 'Fewer settings' : 'More settings' }}
			</div>
			<template v-if="showAdvanced">
				<FieldRow v-for="field in advanced" :key="field.key" :field="field" />
			</template>

			<div v-for="note in notes" :key="note.text" class="note">
				{{ note.text }}
				<div v-if="note.fix" class="line fix">
					<div class="button" @click="note.fix.apply">{{ note.fix.label }}</div>
				</div>
			</div>
		</div>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import FieldRow from './FieldRow.vue';
import UnusedAssets from './UnusedAssets.vue';
import WeaponAttachments from './WeaponAttachments.vue';
import { ammoKinds, blenderSamples } from './data';
import type { AmmoKind, BlenderFile, ModelUse, Motion, Part, Perspective } from './data';
import {
	allAmmo,
	ammoModifier,
	assetLabel,
	assignAmmo,
	blenderClips,
	createAmmo,
	currentAmmo,
	describePress,
	modelAssets,
	modelIdFor,
	notesFor,
	openPart,
	prototype,
	receive,
	searchFields,
	setModel,
	setMotion,
	tunedFields,
	visibleFields
} from './state';
import { partNames } from './parts';

@Component({ components: { FieldRow, SelectMenu, UnusedAssets, WeaponAttachments } })
export default class WeaponPrototypeDetails extends Vue {
	prototype = prototype;
	partNames = partNames;
	ammoKinds = ammoKinds;
	setMotion = setMotion;
	setModel = setModel;
	modelIdFor = modelIdFor;
	samples = blenderSamples;
	perspectives: Perspective[] = ['first', 'third'];

	search = '';
	showAdvanced = false;
	making = false;
	ammoName = '';
	ammoKind: AmmoKind = 'missile';

	get weapon() {
		return prototype.weapon;
	}

	get part() {
		return prototype.part;
	}

	get title() {
		return this.part === 'weapon' ? this.weapon!.name : partNames[this.part];
	}

	get press() {
		return describePress();
	}

	get tuned() {
		return tunedFields();
	}

	get fields() {
		return visibleFields(this.part);
	}

	get basic() {
		return this.fields.filter((field) => !field.advanced);
	}

	// Ammunition lists its fields between its own controls.
	get plain() {
		return this.part === 'ammo' ? [] : this.basic;
	}

	get advanced() {
		return this.fields.filter((field) => field.advanced);
	}

	get notes() {
		return notesFor(this.part);
	}

	get found() {
		const fields = searchFields(this.search);
		return (Object.keys(partNames) as Part[])
			.map((part) => ({ part, fields: fields.filter((field) => field.part === part) }))
			.filter((group) => group.fields.length);
	}

	get ammo() {
		return currentAmmo();
	}

	get modifier() {
		return ammoModifier();
	}

	get ammoOptions() {
		return allAmmo().map((item) => ({ value: item.id, label: item.name }));
	}

	get sharing() {
		const others = this.ammo.usedBy.filter((name) => name !== this.weapon!.name);
		if (!others.length) return 'Only this weapon uses it.';
		return 'Also used by ' + others.join(' and ') + '. Changes here affect only ' + this.weapon!.name + '.';
	}

	clipOptions(perspective: Perspective, item: Motion) {
		return [{ value: '', label: item.clip }].concat(
			blenderClips()
				.filter((clip) => clip.perspective === perspective)
				.map((clip) => ({ value: clip.id, label: assetLabel(clip) }))
		);
	}

	get modelUses() {
		return [
			{ use: 'held', label: 'Held model' },
			{ use: 'aiming', label: 'While aiming' },
			{ use: 'others', label: 'Seen by others' }
		];
	}

	modelOptions(use: ModelUse) {
		const own = this.ammo.id.startsWith('project:');
		const first = {
			held: this.weapon!.source.name + ' (original)',
			aiming: 'Same as held model',
			others: 'Same as held model',
			projectile: own ? 'None' : this.ammo.name + ' (original)'
		}[use];
		const original = use === 'held' ? 'game/' + this.weapon!.source.id : '';
		return [{ value: '', label: first }].concat(
			modelAssets()
				.filter((item) => item.id !== original)
				.map((item) => ({ value: item.id, label: assetLabel(item) }))
		);
	}

	@Watch('part')
	onPart() {
		this.search = '';
		this.showAdvanced = false;
		this.making = false;
	}

	open(part: Part) {
		openPart(part);
		this.search = '';
	}

	sent(sample: { versions: BlenderFile[] }) {
		return prototype.received.some((file) => file.name === sample.versions[0].name);
	}

	send(sample: { versions: BlenderFile[] }) {
		receive(sample.versions[this.sent(sample) ? sample.versions.length - 1 : 0]);
	}

	pickAmmo(id: string) {
		assignAmmo(id);
	}

	startMaking() {
		this.making = true;
		this.ammoName = '';
		this.$nextTick(() => (this.$refs.ammoName as HTMLInputElement).focus());
	}

	make() {
		if (!this.ammoName.trim()) return;
		createAmmo(this.ammoName.trim(), this.ammoKind);
		this.making = false;
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.details {
	height: 100%;
	padding: 8px 10px;
	box-sizing: border-box;
	overflow-y: auto;
	font-size: 13px;
	color: #d4d8dd;
}
.head {
	display: flex;
	align-items: center;
	margin-bottom: 8px;
	color: #f2f6fb;
	font-size: 14px;
}
.head strong {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.search {
	flex: 0 0 150px;
	margin-left: 8px;
}
.sentence {
	margin-bottom: 8px;
	padding: 8px;
	background-color: #22262a;
	border-radius: 3px;
	line-height: 18px;
}
.source {
	margin: 6px 0;
	line-height: 17px;
}
.section {
	margin: 8px 0 2px;
	font-weight: 700;
}
.link {
	color: #65b5ed;
	cursor: pointer;
}
.link:hover {
	text-decoration: underline;
}
.line,
.motion {
	display: flex;
	align-items: center;
	min-height: 28px;
}
.motion {
	padding: 1px 4px;
	border-left: 2px solid transparent;
	cursor: pointer;
}
.motion.on {
	border-left-color: #65b5ed;
	background-color: #2b3138;
}
.action {
	flex: 0 0 60px;
	color: #abb3bd;
}
.clip {
	flex: 1 1 0;
	min-width: 0;
	margin-left: 6px;
}
.label {
	flex: 0 0 40%;
	color: #abb3bd;
}
.buttons {
	margin: 6px 0;
}
.fix {
	margin-top: 4px;
}
.buttons .button {
	margin-right: 6px;
}
.make {
	margin: 8px 0;
	padding: 8px;
	background-color: #22262a;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.kind {
	margin: 4px 0;
	padding: 6px 8px;
	border: 1px solid #15181b;
	border-radius: 3px;
	line-height: 17px;
	cursor: pointer;
}
.kind:hover,
.kind.on {
	border-color: #65b5ed;
}
.kind.on {
	background-color: #2f4b63;
}
</style>
