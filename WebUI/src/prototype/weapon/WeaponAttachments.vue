<template>
	<div>
		<template v-if="making">
			<div class="section">New attachment</div>
			<div class="line">
				<div class="label">Name</div>
				<input
					ref="name"
					v-model="making.name"
					class="text-input grow"
					placeholder="Name of the new attachment"
					@keydown.enter="create"
				/>
			</div>
			<div
				v-for="item in slots"
				:key="item.value"
				class="kind"
				:class="{ on: making.slot === item.value }"
				@click="making.slot = item.value"
			>
				<strong>{{ item.label }}</strong>
				<div class="muted">{{ item.summary }}</div>
			</div>
			<div class="line">
				<div class="label">Model</div>
				<SelectMenu class="grow" :value="making.model" :options="models" @input="making.model = $event" />
			</div>
			<div class="line buttons">
				<div class="button" @click="openPart('attachments')">Cancel</div>
				<div class="button primary" :class="{ off: !making.name.trim() }" @click="create">Create</div>
			</div>
		</template>

		<template v-else-if="open">
			<div class="line">
				<div class="link" @click="openPart('attachments')">All attachments</div>
			</div>
			<div class="line">
				<div class="label">Name</div>
				<input v-model="open.name" class="text-input grow" />
			</div>
			<div class="line">
				<div class="label">Type</div>
				<div class="grow">{{ open.slot }}</div>
			</div>
			<div class="line">
				<div class="label">Model</div>
				<SelectMenu class="grow" :value="open.model || ''" :options="models" @input="pickModel" />
			</div>
			<div v-if="needsPlacing(open)" class="note">
				Off because it was placed for another model. Move it, or keep it where it is.
				<div class="line fix">
					<div class="button" @click="toggleAllowed(open)">Keep it here</div>
				</div>
			</div>
			<div v-for="note in notes" :key="note.text" class="note">
				{{ note.text }}
				<div class="line fix">
					<div class="button" @click="note.fix.apply">{{ note.fix.label }}</div>
				</div>
			</div>
			<template v-if="open.model">
				<div class="section">Position <span class="muted hint">or drag it in the viewport</span></div>
				<FieldRow v-for="field in placeFields" :key="field.key" :field="field" :target="placeTarget(field)" />
			</template>

			<div class="section">What it changes</div>
			<div v-if="open.ammo" class="line">
				<div class="label">Ammunition</div>
				<SelectMenu class="grow" :value="open.ammo" :options="ammo" @input="pickAmmo" />
			</div>
			<FieldRow v-for="field in changes" :key="field.key" :field="field" :target="changeTarget(field)" />
			<SelectMenu
				v-if="addable.length"
				class="add"
				placeholder="Add a change..."
				:options="addable"
				@input="addChange"
			/>
			<div v-if="open.id.startsWith('project:')" class="line buttons">
				<div class="button" @click="removeAttachment(open)">Remove attachment</div>
			</div>
		</template>

		<template v-else>
			<div v-if="!weapon.attachments.length" class="muted">This weapon has no attachments.</div>
			<div v-for="item in weapon.attachments" :key="item.id" class="attachment">
				<div class="check" :class="{ on: isAllowed(item) }" @click="toggleAllowed(item)">
					<div class="box"></div>
				</div>
				<div class="grow name" @click="openAttachment(item.id)">
					<div>
						{{ item.name }} <span class="muted">{{ item.slot }}</span>
						<span v-if="isAllowed(item) && sightNotes(item).length" class="attention">!</span>
					</div>
					<div class="muted">
						{{ needsPlacing(item) ? 'Off: placed for another model' : describeAttachment(item) }}
					</div>
				</div>
				<div class="button" :class="{ on: prototype.loadout.includes(item.id) }" @click="toggleLoadout(item)">
					Preview
				</div>
			</div>
			<div class="line buttons">
				<div class="button" @click="startAttachment()">Add attachment</div>
			</div>
			<div class="muted source">
				Players can pick the ticked attachments, one of each type. Preview only changes this view.
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import FieldRow from './FieldRow.vue';
import { fields, slots } from './data';
import type { Attachment, Field, Place, Value } from './data';
import type { FieldTarget } from './state';
import {
	allAmmo,
	assetLabel,
	attachmentAssets,
	baseValue,
	createAttachment,
	describeAttachment,
	isAllowed,
	needsPlacing,
	openAttachment,
	openPart,
	placeOf,
	prototype,
	removeAttachment,
	setChange,
	setPlace,
	sightNotes,
	startAttachment,
	toggleAllowed,
	toggleLoadout
} from './state';

const position = { part: 'attachments' as const, step: 0.1, min: -150, max: 150, unit: 'cm' };

// The attachments a weapon offers, and one of them opened for editing.
@Component({ components: { FieldRow, SelectMenu } })
export default class WeaponAttachments extends Vue {
	prototype = prototype;
	slots = slots;
	describeAttachment = describeAttachment;
	isAllowed = isAllowed;
	needsPlacing = needsPlacing;
	openAttachment = openAttachment;
	openPart = openPart;
	removeAttachment = removeAttachment;
	sightNotes = sightNotes;
	startAttachment = startAttachment;
	toggleAllowed = toggleAllowed;
	toggleLoadout = toggleLoadout;

	placeFields: Field[] = [
		{ ...position, key: 'forward', label: 'Forward', native: 'Transform.trans.z' },
		{ ...position, key: 'up', label: 'Up', native: 'Transform.trans.y' },
		{ ...position, key: 'side', label: 'Right', native: 'Transform.trans.x' },
		{ ...position, key: 'turn', label: 'Turn', native: 'Transform', unit: '°', step: 5, min: -180, max: 180 }
	];

	get weapon() {
		return prototype.weapon!;
	}

	get making() {
		return prototype.newAttachment;
	}

	get open(): Attachment | undefined {
		return this.weapon.attachments.find((item) => item.id === prototype.attachment);
	}

	get notes() {
		return needsPlacing(this.open!) ? [] : sightNotes(this.open!);
	}

	get models() {
		return [{ value: '', label: 'None' }].concat(
			attachmentAssets().map((item) => ({ value: item.id, label: assetLabel(item) }))
		);
	}

	get ammo() {
		return [{ value: '', label: 'No change' }].concat(
			allAmmo().map((item) => ({ value: item.id, label: item.name }))
		);
	}

	get changes() {
		return fields.filter((field) => this.open!.values?.[field.key] !== undefined);
	}

	get addable() {
		const free = fields.filter((field) => field.attachment && !this.changes.includes(field));
		const options = free.map((field) => ({ value: field.key, label: field.label }));
		return this.open!.ammo ? options : options.concat({ value: 'ammo', label: 'Ammunition' });
	}

	mounted() {
		this.focusName();
	}

	@Watch('making')
	focusName() {
		if (this.making) this.$nextTick(() => (this.$refs.name as HTMLInputElement)?.focus());
	}

	create() {
		if (this.making!.name.trim()) createAttachment();
	}

	pickModel(id: string) {
		if (id) this.$set(this.open!, 'model', id);
		else this.$delete(this.open!, 'model');
	}

	pickAmmo(id: string) {
		if (id) this.open!.ammo = id;
		else this.$delete(this.open!, 'ammo');
	}

	placeTarget(field: Field): FieldTarget {
		const item = this.open!;
		return {
			value: placeOf(item)[field.key as keyof Place],
			set: (value) => setPlace(item, { [field.key]: value })
		};
	}

	changeTarget(field: Field): FieldTarget {
		const item = this.open!;
		return {
			value: item.values![field.key],
			original: baseValue(field),
			set: (value: Value) => setChange(item, field.key, value),
			reset: () => setChange(item, field.key, undefined)
		};
	}

	addChange(key: string) {
		const item = this.open!;
		if (key === 'ammo') this.$set(item, 'ammo', this.weapon.ammo);
		else setChange(item, key, baseValue(fields.find((field) => field.key === key)!));
	}
}
</script>
<style lang="scss" scoped>
@import './controls';

.section {
	margin: 10px 0 2px;
	font-weight: 700;
}
.hint {
	margin-left: 4px;
	font-weight: 400;
}
.link {
	color: #65b5ed;
	cursor: pointer;
}
.link:hover {
	text-decoration: underline;
}
.line {
	display: flex;
	align-items: center;
	min-height: 28px;
}
.label {
	flex: 0 0 40%;
	color: #abb3bd;
}
.buttons {
	margin: 6px 0;
}
.buttons .button {
	margin-right: 6px;
}
.fix {
	margin-top: 4px;
}
.add {
	margin-top: 4px;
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
.attachment {
	display: flex;
	align-items: center;
	padding: 5px 0;
	border-bottom: 1px solid #1e2125;
	line-height: 17px;
}
.name {
	cursor: pointer;
}
.name:hover {
	color: #fff;
}
.attention {
	color: #f2b354;
	font-weight: 700;
}
.check {
	flex: 0 0 auto;
	padding: 4px 10px 4px 0;
	cursor: pointer;
}
.box {
	width: 11px;
	height: 11px;
	border: 1px solid #6b737c;
	border-radius: 2px;
}
.check.on .box {
	background-color: #65b5ed;
	border-color: #65b5ed;
}
.source {
	margin: 6px 0;
	line-height: 17px;
}
</style>
