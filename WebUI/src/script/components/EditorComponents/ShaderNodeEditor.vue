<template>
	<div class="node-editor">
		<div v-if="capability && capability.opcodes && capability.opcodes.length > 1" class="row">
			<span class="tag">Operation</span>
			<SelectMenu
				class="grow"
				:value="current('', 'opcode', node.opcode)"
				:options="opcodeOptions"
				@input="set('', { opcode: $event })"
			/>
		</div>
		<div v-if="capability && capability.saturate" class="row">
			<span class="tag">Clamp to 0-1</span>
			<button
				:class="{ active: current('', 'saturate', node.saturate) }"
				:aria-pressed="current('', 'saturate', node.saturate)"
				@click="set('', { saturate: !current('', 'saturate', node.saturate) })"
			>
				{{ current('', 'saturate', node.saturate) ? 'On' : 'Off' }}
			</button>
		</div>
		<div v-if="capability && capability.channels && node.channels" class="row wrap">
			<span class="tag">Channels</span>
			<SelectMenu
				v-for="(channel, i) in current('', 'channels', node.channels)"
				:key="i"
				class="lane"
				:value="channel"
				:options="channelOptions"
				@input="setChannel(i, $event)"
			/>
		</div>
		<div v-for="argument in node.arguments" :key="argument.pin">
			<div v-if="literalOf(argument)" class="row wrap">
				<span class="tag">{{ argument.pin }}</span>
				<input
					v-for="source in literalSources(argument)"
					:key="source"
					class="value"
					:value="literalValue(source)"
					:aria-label="argument.pin + ' ' + source.split(':')[1]"
					@change="setLiteral(source, $event)"
					@keydown.enter="$event.target.blur()"
				/>
			</div>
			<template v-else-if="pinOf(argument.pin)">
				<div v-if="pinOf(argument.pin).sources && !readsLiteral(argument)" class="row wrap">
					<span class="tag">{{ argument.pin }}</span>
					<SelectMenu
						class="grow"
						:value="sourceNode(argument)"
						:options="sources"
						placeholder="Several sources"
						@input="setSourceNode(argument, $event)"
					/>
					<template v-if="nodes[sourceNode(argument)]">
						<SelectMenu
							v-for="(source, i) in current(argument.pin, 'sources', argument.sources)"
							:key="i"
							class="lane"
							:value="source.split(':')[1]"
							:options="laneOptions(sourceNode(argument))"
							@input="setSourceLane(argument, i, $event)"
						/>
					</template>
				</div>
				<div v-if="pinOf(argument.pin).modifiers" class="row">
					<span class="tag">{{ argument.pin }}</span>
					<button
						v-for="modifier in modifiers"
						:key="modifier.field"
						:class="{ active: current(argument.pin, modifier.field, argument[modifier.field]) }"
						:aria-pressed="current(argument.pin, modifier.field, argument[modifier.field])"
						@click="
							set(argument.pin, {
								[modifier.field]: !current(argument.pin, modifier.field, argument[modifier.field])
							})
						"
					>
						{{ modifier.label }}
					</button>
				</div>
				<div v-if="registerOptions(argument.pin).length" class="row">
					<span class="tag">{{ argument.pin }}</span>
					<SelectMenu
						class="grow"
						:value="current(argument.pin, 'register', baseRegister(argument))"
						:options="registerOptions(argument.pin)"
						@input="set(argument.pin, { register: $event })"
					/>
				</div>
			</template>
		</div>
		<p v-if="problem" class="problem">{{ problem }}</p>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue, Watch } from 'vue-property-decorator';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { editKey, literalText, literalWord, opcodeLabel, shaderLabel } from '@/script/modules/InspectionGraph';
import type { NodeEditing, ShaderArgument, ShaderEdit, ShaderNode } from '@/script/modules/InspectionGraph';

type NodeField = 'opcode' | 'saturate' | 'channels';
type PinField = 'negate' | 'absolute' | 'sources' | 'register';

const CHANNELS = ['Red', 'Green', 'Blue', 'Alpha'];

// Controls for what generate_surface can change on one node of the original graph. Each control emits the edit of its node
// and pin, holding only the fields that differ from the original, or null when none do.
@Component({ components: { SelectMenu } })
export default class ShaderNodeEditor extends Vue {
	@Prop({ required: true }) node!: ShaderNode;
	// The original graph's nodes and what generate_surface can change on each, by id.
	@Prop({ required: true }) nodes!: Record<string, ShaderNode>;
	@Prop({ required: true }) editing!: Record<string, NodeEditing>;
	@Prop({ required: true }) edits!: Record<string, ShaderEdit>;
	@Prop({ required: true }) names!: Record<string, string>;
	// Nodes whose lanes can feed this node's pins.
	@Prop({ required: true }) sources!: { value: string; label: string }[];

	problem = '';
	modifiers: { field: 'negate' | 'absolute'; label: string }[] = [
		{ field: 'negate', label: 'Negate' },
		{ field: 'absolute', label: 'Absolute' }
	];
	channelOptions = CHANNELS.map((label, value) => ({ value, label }));

	get capability() {
		return this.editing[this.node.id];
	}
	get opcodeOptions() {
		return (this.capability?.opcodes || []).map((opcode) => ({ value: opcode, label: opcodeLabel(opcode) }));
	}

	@Watch('node')
	clearProblem() {
		this.problem = '';
	}

	pinOf(pin: string) {
		return this.capability?.pins?.find((p) => p.pin === pin);
	}
	current(pin: string, field: NodeField | PinField, original: unknown): any {
		const edit = this.edits[editKey(this.node.id, pin)];
		return edit && field in edit ? edit[field] : original;
	}
	// Merges fields into the edit of node and pin. A field equal to the original is dropped.
	set(pin: string, fields: Partial<ShaderEdit>, node = this.node.id) {
		const key = editKey(node, pin);
		const edit: Record<string, unknown> = { ...(this.edits[key] || { node }), ...fields };
		if (pin) edit.pin = pin;
		for (const [field, value] of Object.entries(fields)) {
			if (JSON.stringify(value) === JSON.stringify(this.original(node, pin, field))) delete edit[field];
		}
		const changed = Object.keys(edit).some((field) => field !== 'node' && field !== 'pin');
		this.problem = '';
		this.$emit('edit', key, changed ? edit : null);
	}
	original(node: string, pin: string, field: string): unknown {
		const original = this.nodes[node];
		if (!pin) return (original as unknown as Record<string, unknown>)[field];
		const argument = original.arguments.find((a) => a.pin === pin)!;
		return field === 'register'
			? this.baseRegister(argument)
			: (argument as unknown as Record<string, unknown>)[field];
	}

	setChannel(index: number, channel: number) {
		const channels = [...this.current('', 'channels', this.node.channels)];
		channels[index] = channel;
		this.set('', { channels });
	}

	// The literal node of an operand whose values generate_surface can change.
	literalOf(argument: ShaderArgument) {
		const ids = Array.from(new Set(argument.sources.map((source) => source.split(':')[0])));
		const literal = ids.length === 1 ? this.nodes[ids[0]] : undefined;
		return literal?.kind === 'literal' && this.editing[literal.id]?.values ? literal : undefined;
	}
	// A literal operand cannot become a link. Rime refuses that change of form.
	readsLiteral(argument: ShaderArgument) {
		return argument.sources.some((source) => this.nodes[source.split(':')[0]]?.kind === 'literal');
	}
	literalSources(argument: ShaderArgument) {
		return Array.from(new Set(argument.sources));
	}
	literalWords(id: string): number[] {
		const edit = this.edits[editKey(id)];
		return edit?.values || this.nodes[id].values!;
	}
	literalValue(source: string) {
		const [id, lane] = source.split(':');
		return literalText(this.literalWords(id)[this.nodes[id].lanes.indexOf(lane)], this.node.type);
	}
	setLiteral(source: string, e: Event) {
		const input = e.target as HTMLInputElement;
		const [id, lane] = source.split(':');
		const word = literalWord(input.value, this.node.type);
		if (word === undefined) {
			this.problem =
				this.node.type === 'int' || this.node.type === 'uint'
					? 'Enter a whole number, or 0x with up to 8 hex digits.'
					: 'Enter a number, or 0x and up to 8 hex digits.';
			input.value = this.literalValue(source);
			return;
		}
		const values = [...this.literalWords(id)];
		values[this.nodes[id].lanes.indexOf(lane)] = word;
		this.set('', { values }, id);
	}

	// The node that feeds every lane of a pin, or empty when the lanes come from several nodes.
	sourceNode(argument: ShaderArgument) {
		const sources: string[] = this.current(argument.pin, 'sources', argument.sources);
		const ids = Array.from(new Set(sources.map((source) => source.split(':')[0])));
		return ids.length === 1 ? ids[0] : '';
	}
	laneOptions(id: string) {
		return this.nodes[id].lanes.map((lane) => ({ value: lane, label: lane }));
	}
	// Keeps each lane where the new node has it, else takes the new node's lanes in order.
	setSourceNode(argument: ShaderArgument, id: string) {
		const lanes = this.nodes[id].lanes;
		const sources: string[] = this.current(argument.pin, 'sources', argument.sources);
		const next = sources.map((source, i) => {
			const lane = source.split(':')[1];
			return id + ':' + (lanes.includes(lane) ? lane : lanes[Math.min(i, lanes.length - 1)]);
		});
		this.set(argument.pin, { sources: next });
	}
	setSourceLane(argument: ShaderArgument, index: number, lane: string) {
		const sources: string[] = [...this.current(argument.pin, 'sources', argument.sources)];
		sources[index] = sources[index].split(':')[0] + ':' + lane;
		this.set(argument.pin, { sources });
	}

	baseRegister(argument: ShaderArgument) {
		return (argument.register || '').split('.')[0];
	}
	// The declared registers a texture or sampler pin can read, by their binding names.
	registerOptions(pin: string) {
		return (this.pinOf(pin)?.registers || []).map((register) => ({
			value: register,
			label: this.names[register] ? shaderLabel(this.names[register]) : register
		}));
	}
}
</script>
<style lang="scss" scoped>
.node-editor {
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
		min-width: 0;
	}
	// The same controls as GameInspection, whose scoped styles do not reach this component.
	button {
		font-size: 13px;
		color: #d4d8dd;
		cursor: pointer;
		background-color: #33383f;
		padding: 3px 8px;
		line-height: 16px;
		border: 1px solid transparent;
		border-radius: 4px;
		margin: 2px 3px;
		white-space: nowrap;
	}
	button:hover {
		background-color: #3c424a;
	}
	button.active {
		color: #fff;
		background-color: #3c424a;
		border-color: #65b5ed;
	}
	button:focus-visible,
	input:focus-visible {
		outline: 1px solid #ffc878;
	}
	input {
		font-size: 13px;
		color: #d4d8dd;
		background-color: #1e2125;
		border: 1px solid #15181b;
		border-radius: 3px;
		min-width: 0;
	}
	.tag {
		flex: 0 0 auto;
		margin-right: 6px;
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
