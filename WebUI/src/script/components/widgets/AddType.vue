<template>
	<div class="add-type">
		<span v-if="label" class="add-button" @click="isOpen ? close() : open()">{{ isOpen ? 'Cancel' : label }}</span>
		<div v-if="isOpen" class="picker">
			<Search v-model="query" :placeholder="needy ? 'Search ' + needy.needs.join(' and ') : 'Search types'" />
			<div class="choices">
				<template v-for="(choice, i) in listed">
					<div
						v-if="choice.group && (!i || listed[i - 1].group !== choice.group)"
						:key="choice.group"
						class="faint"
					>
						{{ choice.group }}
					</div>
					<div :key="choice.key" class="choice" :title="choice.key" @click="choice.pick()">
						<span class="name">{{ choice.name }}</span>
						<span class="faint">{{ choice.note }}</span>
					</div>
				</template>
				<div v-if="!listed.length" class="faint">{{ choices.length ? 'No match' : emptyText }}</div>
				<div v-if="matches.length > listed.length" class="faint">
					{{ matches.length - listed.length }} more. Type to narrow the list.
				</div>
				<div v-if="!needy && isCut" class="faint">
					Only {{ objects.length }} objects of this level are listed
				</div>
			</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import Search from '@/script/components/widgets/Search.vue';
import { friendlyType } from '@/script/modules/BlueprintGraph';
import { GraphType, LoadedObject, ObjectExample, loadedObjects, objectExamples } from '@/script/modules/GraphTypes';
import { errorText, matcher } from '@/script/modules/Utils';

interface Choice {
	key: string;
	name: string;
	note: string;
	group?: string;
	pick(): void;
}

// Gameface draws a long list slowly.
const maxListed = 60;

// An object has the name of its file, and a file can have several.
function numbered(choices: Choice[]): Choice[] {
	const counts: Record<string, number> = {};
	return choices.map((choice) => {
		const id = choice.name + ' ' + choice.note;
		counts[id] = (counts[id] || 0) + 1;
		return counts[id] > 1 ? { ...choice, name: choice.name + ' ' + counts[id] } : choice;
	});
}

/**
 * A button that asks for the type of a new object, and for the values that the type needs. Emits add with both. With
 * `loaded` it also lists the objects of the level that a field of this type can have, and emits choose with a reference.
 * Without a label it has no button and is open.
 */
@Component({ components: { Search } })
export default class AddType extends Vue {
	@Prop({ required: true }) types!: GraphType[];
	@Prop({ default: 'Add' }) label!: string;
	/** What the heading above the types says that the game does not have here. */
	@Prop({ default: '' }) place!: string;
	@Prop({ default: '' }) loaded!: string;

	isOpen = false;
	query = '';
	// The chosen type while the author looks for its values.
	needy: GraphType | null = null;
	examples: ObjectExample[] = [];
	emptyText = '';
	objects: LoadedObject[] = [];
	isCut = false;

	created() {
		if (!this.label) this.open();
	}

	async open() {
		this.isOpen = true;
		this.query = '';
		this.needy = null;
		this.emptyText = this.loaded ? 'Loading' : 'Nothing can be added here';
		this.$emit('open');
		if (!this.loaded) return;
		try {
			const { objects, isCut } = await loadedObjects(this.loaded);
			this.objects = Object.freeze(objects) as LoadedObject[];
			this.isCut = isCut;
			this.emptyText = 'This level has none';
		} catch (error) {
			this.emptyText = errorText(error);
		}
	}

	close() {
		this.isOpen = false;
		this.$emit('close');
	}

	private get newObjects(): Choice[] {
		return this.types.map((choice) => ({
			key: choice.type,
			name: friendlyType(choice.type),
			note: choice.needs.length ? 'Needs ' + choice.needs.join(' and ') : '',
			group: this.loaded ? 'New' : choice.isUsed ? undefined : 'Not used in original ' + this.place,
			pick: () => this.pickType(choice)
		}));
	}

	private get loadedObjects(): Choice[] {
		return numbered(
			this.objects.map(({ name, type, reference }) => ({
				key: reference.instance,
				name,
				note: friendlyType(type),
				group: 'In this level',
				pick: () => this.choose(reference)
			}))
		);
	}

	get choices(): Choice[] {
		if (!this.needy) return [...this.newObjects, ...this.loadedObjects];
		const { type } = this.needy;
		return numbered(
			this.examples.map(({ name, about, values }, i) => ({
				key: name + ' ' + i,
				name,
				note: about,
				pick: () => this.add(type, values)
			}))
		);
	}

	get matches(): Choice[] {
		const matches = matcher(this.query);
		return this.choices.filter(({ key, name, note }) => matches([key, name, note].join(' ')));
	}

	get listed(): Choice[] {
		return this.matches.slice(0, maxListed);
	}

	async pickType(choice: GraphType) {
		if (!choice.needs.length) {
			this.add(choice.type, {});
			return;
		}

		this.query = '';
		this.examples = [];
		this.emptyText = 'Loading';
		this.needy = choice;
		try {
			this.examples = await objectExamples(choice.type);
			this.emptyText = 'No object of this level has one';
		} catch (error) {
			this.emptyText = errorText(error);
		}
	}

	choose(reference: LoadedObject['reference']) {
		this.close();
		this.$emit('choose', reference);
	}

	add(type: string, values: ObjectExample['values']) {
		this.close();
		this.$emit('add', type, values);
	}
}
</script>

<style lang="scss" scoped>
.add-type {
	margin: 6px 0 2px 10px;
	font-size: 12px;
}

.add-button {
	display: inline-flex;
	align-items: center;
	height: 24px;
	box-sizing: border-box;
	padding: 0 10px;
	color: #dfe4ea;
	background-color: #313848;
	border: 1px solid rgba(255, 255, 255, 0.15);
	border-radius: 4px;
	cursor: pointer;
	white-space: nowrap;

	&:hover {
		color: #037fff;
		border-color: #037fff;
	}
}

.picker {
	display: flex;
	flex-direction: column;
	margin-top: 4px;
}

.choices {
	max-height: 220px;
	margin-top: 4px;
	overflow-y: auto;
}

.choice {
	display: flex;
	justify-content: space-between;
	padding: 2px 4px;
	cursor: pointer;

	&:hover {
		background-color: rgba(120, 170, 255, 0.18);
	}

	.name,
	.faint {
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
}

.faint {
	padding: 0 4px;
	color: #8da1b6;
}
</style>
