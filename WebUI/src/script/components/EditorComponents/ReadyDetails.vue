<template>
	<div class="details">
		<div class="row heading" :class="{ muted: !active }">
			<img class="icon" :src="readyIcon(item.type)" />
			<input
				v-if="active"
				:value="item.name"
				@change="edit({ name: $event.target.value })"
				@keydown.enter="$event.target.blur()"
			/>
			<span v-else>{{ item.name }}</span>
		</div>
		<div v-if="!active" class="row">
			<span class="grow">Not in {{ modeName(ready.mode) }}</span>
			<div v-if="otherMode" class="button" @click="openReadyMode(otherMode)">
				Open {{ modeName(otherMode) }}
			</div>
		</div>
		<template v-else>
			<div class="hint">{{ definition.text }}</div>
			<div v-for="(problem, i) in problems" :key="i" class="row problem">
				<span class="grow">{{ problem.text }}</span>
				<div v-if="problem.action" class="button" @click="repair(item.id, problem.action)">
					{{ problem.fix }}
				</div>
			</div>
			<div class="hint">{{ item.type === 'water' ? 'Shows at once' : 'Shows in a Test Build' }}</div>

			<template v-if="hasPlace">
				<div class="section" @click="showTransform = !showTransform">
					<span class="fx-caret" :class="{ open: showTransform }"></span>Transform
				</div>
				<template v-if="showTransform">
					<div class="row">
						<div class="label">Position</div>
						<NumberInput
							v-for="axis in ['x', 'y', 'z']"
							:key="axis"
							class="grow"
							:value="item[axis]"
							:step="0.1"
							:title="axis.toUpperCase()"
							@commit="edit({ [axis]: $event })"
						/>
					</div>
					<div class="row">
						<div class="label">Direction</div>
						<NumberInput class="grow" :value="item.rot" unit="°" @commit="edit({ rot: $event })" />
					</div>
				</template>
			</template>

			<div class="section">Settings</div>
			<div v-if="item.hint" class="hint">{{ item.hint }}</div>
			<template v-for="row in rows">
				<div
					v-if="row.kind === 'check'"
					:data-setting="row.key"
					:key="row.key"
					class="row"
					:title="row.hint"
					@click="set(row, !item.v[row.key])"
				>
					<span class="box" :class="{ on: item.v[row.key] }"></span>{{ row.label }}
				</div>
				<div v-else :key="row.key" class="row" :title="row.hint">
					<div class="label">{{ row.label }}</div>
					<NumberInput
						v-if="row.kind === 'num'"
						class="grow"
						:value="item.v[row.key]"
						:step="row.step"
						:unit="row.unit"
						:min="row.min"
						:max="row.max"
						@commit="set(row, $event)"
					/>
					<input
						v-else-if="row.kind === 'text'"
						class="grow"
						:value="item.v[row.key]"
						@change="set(row, $event.target.value)"
						@keydown.enter="$event.target.blur()"
					/>
					<ColorPicker
						v-else-if="row.kind === 'color'"
						:value="item.v[row.key]"
						hex-only
						@change="set(row, $event)"
					/>
					<SelectMenu
						v-else-if="row.kind === 'owner'"
						class="grow"
						:value="item.parent || ''"
						:options="owners"
						@input="edit({ parent: $event })"
					/>
					<SelectMenu
						v-else
						class="grow"
						:value="item.v[row.key]"
						:options="options(row)"
						@input="set(row, $event)"
					/>
				</div>
			</template>
			<div v-if="hasCorners" class="hint">
				Drag a corner in the view. Click between corners to add one. Delete removes the selected corner.
			</div>
			<div v-if="hasSet" class="row">
				<div class="button" @click="changeReady('spawns', { objectId: item.id })">Add eight spawns</div>
			</div>

			<template v-if="hasSet || parent">
				<div class="section">{{ hasSet ? 'Belongs to it' : 'Belongs to' }}</div>
				<div v-if="parent" class="row link" @click="selectReady(parent.id)">{{ parent.name }}</div>
				<div v-for="child in children" :key="child.id" class="row link" @click="selectReady(child.id)">
					<img class="small" :src="readyIcon(child.type)" />{{ child.name }}
					<div class="button" @click.stop="editReady(child, { parent: '' })">Detach</div>
				</div>
				<div v-if="hasSet" class="row">
					<SelectMenu
						class="grow"
						placeholder="Add to set"
						:options="candidates"
						@input="changeReady('edit', { objectId: $event, parent: item.id })"
					/>
				</div>
			</template>

			<template v-if="definition.outputs || definition.actions">
				<div class="section">
					<span class="grow">Connections</span>
					<span
						class="link"
						@click="
							ready.output = '';
							ready.graphOpen = true;
						"
						>Show in graph</span
					>
				</div>
				<div v-for="(label, key) in definition.outputs" :key="'output-' + key" class="row">
					<span class="grow">{{ label }}</span>
					<div
						class="button connect"
						tabindex="0"
						@click="ready.output = key"
						@keydown.enter.stop="ready.output = key"
					>
						Connect
					</div>
				</div>
				<div v-if="ready.output" class="row">
					<span class="grow">Pick a target in the view or Outliner.</span>
					<div class="button" @click="ready.output = ''">Cancel</div>
				</div>
				<template v-for="entry in connections">
					<div :key="entry.id" class="row">
						<span class="grow link" @click="selectReady(entry.other.id)">
							{{ entry.incoming ? 'From' : 'To' }} {{ entry.other.name }}
						</span>
						<div class="button" @click="update(entry)">Remove</div>
					</div>
					<div :key="entry.id + '-pins'" class="row">
						<SelectMenu
							class="grow"
							:value="entry.link.output"
							:options="entry.outputs"
							@input="update(entry, { output: $event })"
						/>
						<SelectMenu
							class="grow"
							:value="entry.link.action"
							:options="entry.actions"
							@input="update(entry, { action: $event })"
						/>
						<NumberInput
							class="delay"
							title="Delay in seconds"
							:value="entry.link.delay"
							:step="0.1"
							:min="0"
							unit="s"
							@commit="update(entry, { delay: $event })"
						/>
					</div>
				</template>
			</template>
		</template>

		<!-- A map has one water for all modes. -->
		<template v-if="item.type !== 'water'">
			<div class="section">Game modes</div>
			<div v-if="parent" class="hint">Same as {{ parent.name }}</div>
			<div
				v-for="mode in ready.modes"
				:key="mode"
				class="row mode"
				:class="{ muted: !canToggle(mode) }"
				@click="toggleMode(mode)"
			>
				<span class="box" :class="{ on: item.modes.includes(mode) }"></span>
				{{ modeName(mode) }}
				<span v-if="mode === ready.mode" class="open-label">Open</span>
				<span v-else class="link" @click.stop="openReadyMode(mode)">Open</span>
			</div>
		</template>

		<template v-if="active">
			<div v-if="definition.more.length" class="section" @click="showMore = !showMore">
				<span class="fx-caret" :class="{ open: showMore }"></span>More
			</div>
			<div class="section" @click="showProperties = !showProperties">
				<span class="fx-caret" :class="{ open: showProperties }"></span>Properties
			</div>
			<template v-if="showProperties">
				<div v-for="(value, key) in item.v" :key="key" class="row">
					<span class="label">{{ key }}</span>{{ value }}
				</div>
			</template>
		</template>
		<div class="row">
			<div v-if="active && hasPlace" class="button" @click="copyReady(item)">Copy</div>
			<div class="button delete" @click="changeReady('delete', { objectId: item.id })">Delete</div>
		</div>
	</div>
</template>

<script lang="ts">
import { Component, Vue, Watch } from 'vue-property-decorator';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import NumberInput from '@/script/components/widgets/NumberInput.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import {
	canJoin,
	definitions,
	fogDistances,
	hasSet,
	ladderHeights,
	readyIcon,
	Setting
} from '@/script/modules/ReadyDefinitions';
import {
	changeReady,
	copyReady,
	currentObjects,
	editReady,
	inMode,
	modeName,
	openReadyMode,
	ready,
	repair,
	ReadyLink,
	ReadyObject,
	selectedObject,
	selectReady,
	supports
} from '@/script/modules/ReadyObjects';

// The Details of the selected ready-made object.
@Component({ components: { ColorPicker, NumberInput, SelectMenu } })
export default class ReadyDetails extends Vue {
	ready = ready;
	repair = repair;
	readyIcon = readyIcon;
	selectReady = selectReady;
	changeReady = changeReady;
	copyReady = copyReady;
	editReady = editReady;
	modeName = modeName;
	openReadyMode = openReadyMode;
	showTransform = true;
	showMore = false;
	showProperties = false;

	mounted() {
		this.openProtection();
	}

	// Spawn protection is under More of a flag, base or score rule.
	@Watch('ready.protection')
	openProtection() {
		if (ready.protection !== ready.selected) return;

		this.showTransform = false;
		this.showMore = true;
		ready.protection = '';
	}

	get item() {
		return selectedObject()!;
	}

	get active() {
		return inMode(this.item);
	}

	get otherMode() {
		return this.item.modes.find((mode) => ready.modes.includes(mode));
	}

	get definition() {
		return definitions[this.item.type];
	}

	/** The connections from this object and to it. ready.problems has those that do not work. */
	get connections() {
		const objects = new Map(ready.objects.map((item) => [item.id, item]));
		const entries = [];

		for (const source of ready.objects) {
			for (const [index, link] of source.links.entries()) {
				const incoming = link.target === this.item.id;
				if (!incoming && source.id !== this.item.id) continue;

				const target = objects.get(link.target);
				if (!target || !target.modes.some((mode) => source.modes.includes(mode))) continue;

				entries.push({
					id: source.id + '-' + index,
					source,
					link,
					incoming,
					other: incoming ? source : target,
					outputs: this.choices(definitions[source.type].outputs!),
					actions: this.choices(definitions[target.type].actions!)
				});
			}
		}
		return entries;
	}

	/** Changes a connection, or removes it without values. */
	update({ source, link }: { source: ReadyObject; link: ReadyLink }, values?: Partial<ReadyLink>) {
		const links = source.links.slice();
		const index = links.indexOf(link);
		if (values) links[index] = { ...link, ...values };
		else links.splice(index, 1);
		editReady(source, { links });
	}

	get problems() {
		return ready.problems.filter((problem) => problem.id === this.item.id);
	}

	// A map has only one of the others, and they are nowhere in it.
	get hasPlace() {
		return this.item.type !== 'score' && this.item.type !== 'water';
	}

	get hasSet() {
		return hasSet(this.item.type);
	}

	get hasCorners() {
		return this.item.type === 'border' || this.item.v.shape === 'corners';
	}

	get parent() {
		return ready.objects.find((object) => object.id === this.item.parent);
	}

	get children() {
		return ready.objects.filter((object) => object.parent === this.item.id);
	}

	// What "Add to set" offers.
	get candidates() {
		return currentObjects()
			.filter((object) => canJoin(object.type) && !object.parent)
			.map(({ id, name }) => ({ value: id, label: name }));
	}

	get owners() {
		const sets = currentObjects().filter((object) => hasSet(object.type));
		return [
			{ value: '', label: 'No flag or base' },
			...sets.map(({ id, name }) => ({ value: id, label: name }))
		];
	}

	get rows() {
		const { rows, more } = this.definition;
		return [...rows, ...(this.showMore ? more : [])].filter(
			(row) => (!row.modes || row.modes.test(ready.mode)) && (!row.when || row.when(this.item.v))
		);
	}

	options(row: Setting) {
		if (this.item.type === 'station' && row.key === 'letter' && this.item.modes.includes('SquadRush0')) {
			return this.choices({ A: 'A' });
		}
		if (row.kind === 'height') {
			return this.heightsOf(this.item.v.style).map((height) => ({ value: height, label: height + ' m' }));
		}
		return this.choices(row.options!);
	}

	choices(options: Record<string, string>) {
		return Object.entries(options).map(([value, label]) => ({ value, label }));
	}

	// The names of the ladders have the height, so it is a text.
	heightsOf(style: unknown) {
		return ladderHeights[String(style)].map(String);
	}

	edit(values: Partial<ReadyObject>) {
		editReady(this.item, values);
	}

	set(row: Setting, value: ReadyObject['v'][string]) {
		const v = { [row.key]: value };
		if (row.key === 'look') Object.assign(v, fogDistances[String(value)]);
		if (row.key === 'from' && Number(value) >= Number(this.item.v.to)) v.to = Number(value) + 1;
		if (row.key === 'to' && Number(value) <= Number(this.item.v.from)) v.from = Number(value) - 1;
		if (row.key === 'style') {
			// Not every ladder has the same heights.
			const heights = this.heightsOf(value);
			if (!heights.includes(String(this.item.v.height))) v.height = heights[0];
		}
		this.edit({ v });
	}

	canToggle(mode: string) {
		if (this.parent || !supports(this.item.type, mode)) return false;
		const isOnly = this.item.modes.length === 1 && this.item.modes[0] === mode;
		return !isOnly;
	}

	toggleMode(mode: string) {
		if (!this.canToggle(mode)) return;
		const { modes } = this.item;
		this.edit({ modes: modes.includes(mode) ? modes.filter((name) => name !== mode) : [...modes, mode] });
	}
}
</script>

<style lang="scss" scoped>
.details {
	display: flex;
	flex-direction: column;
	color: #e3e6ea;
	font: 13px Roboto, sans-serif;
}
.row,
.section {
	display: flex;
	align-items: center;
	min-height: 28px;
	padding: 2px 8px;
}

.heading {
	background: #23272b;
	padding: 6px;
}
.heading.muted .icon {
	opacity: 0.45;
}
.icon {
	width: 30px;
	height: 30px;
	margin-right: 6px;
}
.small {
	width: 18px;
	height: 18px;
	margin-right: 5px;
}

input,
.grow {
	flex: 1 1 0;
	min-width: 0;
}
input {
	background: #1b1e22;
	color: #e3e6ea;
	padding: 3px;
	border: 1px solid #14171a;
}

.delay {
	flex: 0 0 76px;
}
.delay ::v-deep .input {
	width: 54px;
}
.section {
	background: #343a40;
	cursor: pointer;
	margin-top: 3px;
}
.fx-caret {
	margin-right: 5px;
}
.label {
	flex: 0 1 46%;
	color: #abb3bd;
}
.hint {
	color: #abb3bd;
	padding: 5px 8px;
}
.problem {
	white-space: normal;
	background: #4a391d;
	color: #ffce75;
}

.problem .button {
	max-width: 48%;
	white-space: normal;
}

.button {
	flex: 0 0 auto;
	background: #1e2125;
	border: 1px solid #15181b;
	padding: 2px 7px;
	margin-left: 5px;
	color: #e3e6ea;
	cursor: pointer;
}

.link {
	cursor: pointer;
	color: #65b5ed;
}
.link .button,
.problem .button,
.mode span.link,
.open-label {
	margin-left: auto;
}
.mode,
.box {
	cursor: pointer;
}
.muted,
.open-label {
	color: #939ca6;
}
.box {
	width: 12px;
	height: 12px;
	border: 1px solid #7d858f;
	margin-right: 6px;
}
.box.on {
	background: #65b5ed;
}
</style>
