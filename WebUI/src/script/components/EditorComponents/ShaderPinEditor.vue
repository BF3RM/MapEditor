<template>
	<div class="pin-editor">
		<div v-for="pin in rows" :key="pin.key">
			<div v-if="pin.literals.length" class="row wrap">
				<span class="tag">{{ pin.label }}</span>
				<input
					v-for="literal in pin.literals"
					:key="literal.source"
					class="value"
					:value="literalValue(literal.source, pin.type)"
					:disabled="!literal.editable"
					:title="literal.editable ? '' : 'Rime cannot change this value.'"
					:aria-label="pin.label"
					@change="setLiteral(literal.source, pin.type, $event)"
					@keydown.enter="$event.target.blur()"
				/>
			</div>
			<div v-else-if="pin.slots.length" class="row wrap">
				<span class="tag">{{ pin.label }}</span>
				<template v-if="!pin.problem">
					<SelectMenu
						class="grow"
						:value="pin.node"
						:options="pin.options"
						placeholder="Several sources"
						@input="setNode(pin, $event)"
					/>
					<template v-if="nodes[pin.node]">
						<SelectMenu
							v-for="lane in pin.lanes"
							:key="lane.original"
							class="lane"
							:value="lane.source.split(':')[1]"
							:options="nodes[pin.node].lanes.map((lane) => ({ value: lane, label: lane }))"
							@input="setLane(pin, lane, $event)"
						/>
					</template>
				</template>
				<span v-else class="grow note">{{ pin.problem }}</span>
			</div>
		</div>
		<p v-if="problem" class="problem">{{ problem }}</p>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { editKey, literalText, literalWord, shaderNodeTitle } from '@/script/modules/InspectionGraph';
import type { NodeEditing, ShaderEdit, ShaderNode } from '@/script/modules/InspectionGraph';
import { relane, relink, slotSources } from '@/script/modules/MaterialOverview';
import type { PinSlot } from '@/script/modules/MaterialOverview';

interface Pin {
	key: string;
	label: string;
	// How the pin reads its values, when the nodes behind it only copy bits.
	type?: string;
	slots: PinSlot[];
}

// Controls for the pins of a group or of the Material node. Each pin stands for operands of the original program. A pin
// that reads fixed values edits the values, other pins choose the node and lanes they read. Emits the changed edits by
// key, null for an edit that returns to the original.
@Component({ components: { SelectMenu } })
export default class ShaderPinEditor extends Vue {
	@Prop({ required: true }) pins!: Pin[];
	@Prop({ required: true }) nodes!: Record<string, ShaderNode>;
	@Prop({ required: true }) editing!: Record<string, NodeEditing>;
	@Prop({ required: true }) edits!: Record<string, ShaderEdit>;
	@Prop({ required: true }) names!: Record<string, string>;

	problem = '';

	@Watch('pins')
	clearProblem() {
		this.problem = '';
	}

	get rows() {
		return this.pins.map((pin) => {
			const original = pin.slots.flatMap((slot) => {
				const sources = this.nodes[slot.node].arguments.find((a) => a.pin === slot.pin)!.sources;
				return slot.indices.map((i) => sources[i]);
			});
			const literals = Array.from(new Set(original))
				.filter((source) => this.nodes[source.split(':')[0]]?.kind === 'literal')
				.map((source) => ({ source, editable: !!this.editing[source.split(':')[0]]?.values }));
			// One control per lane the pin read in the original program, so lanes that now read the same stay apart.
			const lanes: { original: string; source: string }[] = [];
			for (const slot of pin.slots) {
				const sources = slotSources(slot, this.nodes, this.edits);
				const read = this.nodes[slot.node].arguments.find((a) => a.pin === slot.pin)!.sources;
				slot.indices.forEach((i, k) => {
					if (!lanes.some((lane) => lane.original === read[i]))
						lanes.push({ original: read[i], source: sources[k] });
				});
			}
			const ids = Array.from(new Set(lanes.map((lane) => lane.source.split(':')[0])));
			const capable = pin.slots.every(
				(slot) => this.editing[slot.node]?.pins?.find((p) => p.pin === slot.pin)?.sources
			);
			return {
				...pin,
				type: pin.type || (pin.slots.length ? this.nodes[pin.slots[0].node].type : undefined),
				literals,
				lanes,
				node: ids.length === 1 ? ids[0] : '',
				options: capable ? this.options(pin.slots) : [],
				problem: capable ? '' : 'Rime cannot relink this pin.'
			};
		});
	}

	// Inputs, parameters, and operations and samples before every operand of the pin.
	options(slots: PinSlot[]) {
		const before = Math.min(...slots.map((slot) => this.nodes[slot.node].instruction ?? -1));
		const counts: Record<string, number> = {};
		const options: { value: string; label: string }[] = [];
		for (const node of Object.values(this.nodes)) {
			const computed = node.kind === 'operation' || node.kind === 'resource';
			if (computed ? (node.instruction ?? -1) >= before : node.kind !== 'input' && node.kind !== 'constant')
				continue;
			const title = shaderNodeTitle(node, this.names);
			counts[title] = (counts[title] || 0) + 1;
			options.push({ value: node.id, label: counts[title] > 1 ? title + ' ' + counts[title] : title });
		}
		return options;
	}

	literalValue(source: string, type?: string) {
		const [id, lane] = source.split(':');
		const values = this.edits[editKey(id)]?.values || this.nodes[id].values!;
		return literalText(values[this.nodes[id].lanes.indexOf(lane)], type);
	}
	setLiteral(source: string, type: string | undefined, e: Event) {
		const input = e.target as HTMLInputElement;
		const [id, lane] = source.split(':');
		const word = literalWord(input.value, type);
		if (word === undefined) {
			this.problem = 'Enter a number, or 0x and up to 8 hex digits.';
			input.value = this.literalValue(source, type);
			return;
		}
		const values = [...(this.edits[editKey(id)]?.values || this.nodes[id].values!)];
		values[this.nodes[id].lanes.indexOf(lane)] = word;
		const original = this.nodes[id].values!;
		const changed = values.some((value, i) => value !== original[i]);
		this.problem = '';
		this.$emit('edit', [[editKey(id), changed ? { node: id, values } : null]]);
	}

	// The pin reads the node's lanes from the first, in the order it read its values.
	setNode(pin: Pin, id: string) {
		this.apply(pin, id + ':' + this.nodes[id].lanes[0]);
	}
	setLane(pin: Pin, lane: { original: string; source: string }, value: string) {
		this.problem = '';
		this.$emit(
			'edit',
			relane(pin.slots, this.nodes, this.edits, lane.original, lane.source.split(':')[0] + ':' + value)
		);
	}
	apply(pin: Pin, source: string) {
		const { changes, problem } = relink(pin.slots, this.nodes, this.editing, this.edits, source);
		this.problem = problem;
		if (!problem) this.$emit('edit', changes);
	}
}
</script>
<style lang="scss" scoped>
.pin-editor {
	.row {
		display: flex;
		align-items: center;
		padding: 2px 8px;
	}
	.wrap {
		flex-wrap: wrap;
	}
	.grow {
		flex: 1;
		min-width: 110px;
	}
	// The same controls as GameInspection, whose scoped styles do not reach this component.
	input {
		font-size: 13px;
		color: #d4d8dd;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
		min-width: 0;
	}
	input:focus-visible {
		outline: 1px solid #ffc878;
	}
	input:disabled {
		color: #7d858f;
	}
	.tag {
		flex: 0 0 auto;
		margin-right: 6px;
		color: #abb3bd;
	}
	.note {
		color: #abb3bd;
	}
	.lane {
		width: 52px;
		margin: 2px;
	}
	.value {
		width: 72px;
		margin: 2px;
	}
	.problem {
		margin: 2px 8px;
		color: #ffb3b3;
	}
}
</style>
