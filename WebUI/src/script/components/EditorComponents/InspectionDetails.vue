<template>
	<div class="inspection-details">
		<template v-if="inspection.kind === 'shader'">
			<div v-if="inspection.draftEdits.length || inspection.liveEdit || inspection.editResult" class="section">
				<div class="row">
					<strong class="grow">Edits</strong>
					<span class="tag">{{ inspection.draftEdits.length }}</span>
				</div>
				<div class="list">
					<button
						v-for="(edit, i) in inspection.draftEdits"
						:key="i"
						class="item"
						:title="inspection.editText(edit)"
						@click="inspection.revealNode(inspection.editTarget(edit.node))"
					>
						{{ inspection.editText(edit) }}
					</button>
				</div>
				<div class="row wrap">
					<button
						:disabled="!!inspection.previewProblem"
						:title="inspection.previewProblem"
						@click="inspection.runEdit(false)"
					>
						{{ inspection.pending === 'edit' ? 'Checking...' : 'Preview' }}
					</button>
					<button
						class="primary"
						:disabled="!!inspection.applyProblem"
						:title="inspection.applyProblem"
						@click="inspection.runEdit(true)"
					>
						Apply
					</button>
					<button
						:disabled="!inspection.canUndoEdit || !!inspection.pending"
						:title="inspection.canUndoEdit ? 'Undo the last edit (Ctrl+Z)' : 'Nothing to undo.'"
						@click="inspection.undoEdit"
					>
						Undo
					</button>
					<button
						v-if="inspection.liveEdit"
						:disabled="!!inspection.revertProblem"
						:title="inspection.revertProblem"
						@click="inspection.revertEdit"
					>
						Revert in game
					</button>
				</div>
				<div v-if="inspection.privateName" class="row">
					<span class="grow">Apply to</span>
					<button
						:class="{ active: inspection.editScope === 'surface' }"
						@click="inspection.setScope('surface')"
					>
						Every material
					</button>
					<button
						:class="{ active: inspection.editScope === 'material' }"
						@click="inspection.setScope('material')"
					>
						This material
					</button>
				</div>
				<p>{{ inspection.scopeText }}</p>
				<p v-if="inspection.liveEdit">
					In game: {{ inspection.liveEdit.count }} edit{{ inspection.liveEdit.count === 1 ? '' : 's'
					}}{{
						inspection.liveEdit.edits === inspection.draftKey
							? ''
							: '. These edits differ, apply them to update the game.'
					}}
				</p>
				<template v-if="inspection.editResult">
					<div class="row">
						<span class="grow">{{
							inspection.editResult.refusal ? 'Rime refused the edits' : 'Regenerated and verified'
						}}</span>
						<span v-if="!inspection.editResult.refusal" class="tag">{{ inspection.passedChecks }}</span>
					</div>
					<p v-if="inspection.editResult.refusal" class="problem">{{ inspection.editResult.refusal }}</p>
					<template v-for="result in inspection.editResult.programs">
						<p
							v-if="result.status !== 'other-mode' && (result.detail || inspection.shaderForm.advanced)"
							:key="result.program"
							:class="{ problem: result.status === 'kept' || result.status === 'failed' }"
						>
							{{ result.program.slice(0, 16) }} {{ result.status
							}}{{ result.matchingOutputs ? ', outputs as edited ' + result.matchingOutputs : ''
							}}{{ result.detail ? ': ' + result.detail : '' }}
						</p>
					</template>
				</template>
			</div>
			<div v-if="inspection.materialSlot && !inspection.primary" class="section">
				<div class="row">
					<strong class="grow">{{ slotName(inspection.materialSlot) }}</strong>
				</div>
				<p :class="{ warning: !inspection.materialSlot.owner }">{{ inspection.materialScope }}</p>
				<MaterialInspector
					:key="inspection.materialSlot.key"
					:blueprint="inspection.materialSlot.blueprint"
					:class="{ locked: !inspection.materialSlot.owner }"
					:inert="inspection.materialSlot.owner ? null : ''"
					:overrides="inspection.materialSlot.owner && inspection.materialSlot.owner.EBXOverrides"
					:slotIndex="inspection.materialSlot.index"
					@input="inspection.editMaterial"
				/>
			</div>
			<div v-if="inspection.showOutputs" class="section">
				<div class="row">
					<strong class="grow">{{
						inspection.selectedChannel ? inspection.selectedChannel.name : 'Material outputs'
					}}</strong>
					<button v-if="inspection.selectedChannel" @click="inspection.selection = []">All outputs</button>
				</div>
				<div v-for="channel in inspection.surfaceChannels" :key="channel.id">
					<div class="row">
						<button
							v-if="!inspection.selectedChannel"
							class="grow"
							@click="inspection.selectNodes([channel.id])"
						>
							{{ channel.name }}
						</button>
						<template v-if="channel.constant && inspection.capabilities[channel.constant.node]">
							<span v-if="inspection.selectedChannel" class="tag grow">Value (0 to 1)</span>
							<input
								class="scalar"
								:aria-label="channel.name"
								:value="inspection.constantText(channel.constant)"
								@change="inspection.setConstant(channel.constant, $event.target)"
								@keydown.enter="$event.target.blur()"
							/>
						</template>
					</div>
					<p v-if="!inspection.selectedChannel && !channel.constant" class="note">
						{{ inspection.channelSummary(channel) }}
					</p>
				</div>
				<template v-if="inspection.selectedChannel">
					<div v-for="sample in inspection.surfaceSamples" :key="sample.id" class="section">
						<div class="row">
							<strong class="grow">{{ sample.name }}</strong>
							<button @click="inspection.revealNode(sample.id)">Sample</button>
						</div>
						<div v-for="lane in sample.lanes" :key="lane.index">
							<div class="row">
								<span class="tag grow">{{ lane.label }}</span>
								<button
									v-for="(letter, index) in 'RGBA'"
									:key="index"
									:disabled="
										!inspection.capabilities[sample.id] ||
										!inspection.capabilities[sample.id].channels
									"
									:class="{ active: lane.value === index }"
									@click="inspection.setSample(sample.id, lane.index, index)"
								>
									{{ letter }}
								</button>
							</div>
							<p v-if="lane.shared">Also affects {{ lane.shared }}</p>
						</div>
					</div>
				</template>
				<template v-if="inspection.selectedChannel">
					<p v-if="!inspection.selectedChannel.constant">
						{{ inspection.channelSummary(inspection.selectedChannel) }}
					</p>
					<button class="item" @click="inspection.chooseOutput(inspection.selectedChannel.id)">
						Show {{ inspection.selectedChannel.name.toLowerCase() }} operations
					</button>
				</template>
				<template v-if="inspection.selectedPins.length && !inspection.editProblem">
					<div class="row"><strong class="grow">Links</strong></div>
					<ShaderPinEditor
						:pins="inspection.selectedPins"
						:nodes="inspection.originalNodes"
						:editing="inspection.capabilities"
						:edits="inspection.draft"
						:names="inspection.registerNames"
						@edit="inspection.editNodes"
					/>
				</template>
				<p v-if="inspection.editProblem">{{ inspection.editProblem }}</p>
			</div>
			<div v-else-if="inspection.shaderNode" class="section">
				<div class="row">
					<strong class="grow">{{ inspection.shaderTitle(inspection.shaderNode) }}</strong>
					<span class="tag">{{ inspection.shaderNode.kind }}</span>
				</div>
				<template v-for="parameter in inspection.nodeParameters">
					<div :key="parameter.name" class="row">
						<span class="tag grow">{{ inspection.shaderLabel(parameter.name) }}</span>
						<ColorPicker
							v-if="parameter.color"
							:value="inspection.parameterValue(parameter).slice(0, 3)"
							:disabled="!inspection.materialData || !inspection.materialSlot.owner"
							@change="inspection.setParameter(parameter, $event)"
						/>
						<input
							v-for="(lane, i) in parameter.lanes"
							v-else
							:key="lane"
							class="value"
							:value="inspection.parameterValue(parameter)[i]"
							:aria-label="inspection.shaderLabel(parameter.name) + ' ' + lane"
							:disabled="!inspection.materialData || !inspection.materialSlot.owner"
							@change="setLane(parameter, i, $event)"
							@keydown.enter="$event.target.blur()"
						/>
					</div>
				</template>
				<p v-if="inspection.nodeParameters.length">{{ inspection.parameterScope }}</p>
				<img
					v-if="
						inspection.projected &&
						inspection.projected.textures &&
						inspection.preview(inspection.projected.textures[inspection.shaderNode.id])
					"
					class="texture"
					:src="inspection.preview(inspection.projected.textures[inspection.shaderNode.id])"
					:title="inspection.projected.textures[inspection.shaderNode.id]"
					alt=""
				/>
				<div v-if="inspection.memberOf(inspection.shaderNode.id)" class="row">
					<span class="grow"
						>In {{ inspection.shaderLabel(inspection.memberOf(inspection.shaderNode.id).op) }}</span
					>
					<button @click="inspection.collapse(inspection.memberOf(inspection.shaderNode.id).id)">
						Collapse group
					</button>
				</div>
				<ShaderNodeEditor
					v-if="inspection.editableNode"
					:node="inspection.editableNode"
					:nodes="inspection.originalNodes"
					:editing="inspection.capabilities"
					:edits="inspection.draft"
					:names="inspection.registerNames"
					:sources="inspection.sourceOptions"
					@edit="inspection.editNode"
				/>
				<p v-else-if="inspection.nodeEditProblem">{{ inspection.nodeEditProblem }}</p>
				<div v-for="row in inspection.shaderRows" :key="row[0]" class="row top">
					<span class="tag">{{ row[0] }}</span>
					<span class="grow text">{{ row[1] }}</span>
				</div>
				<div v-for="(binding, i) in inspection.nodeBindings" :key="'b' + i" class="binding">
					<div class="row">
						<strong class="grow">{{ binding.name || binding.kind }}</strong>
						<span v-if="inspection.shaderForm.advanced" class="tag">{{ binding.evidence }}</span>
					</div>
					<div v-if="inspection.shaderForm.advanced" class="row text">
						{{ binding.kind }} - {{ binding.register }} - {{ binding.block }} block
						{{ binding.blockIndex }}, entry {{ binding.entry }}, slot {{ binding.slot }}
					</div>
					<div v-if="inspection.shaderForm.advanced" class="row text">
						{{ inspection.fieldsText(binding) }}
					</div>
				</div>
			</div>
			<div v-else-if="inspection.shaderGroup" class="section">
				<div class="row">
					<strong class="grow">{{ inspection.shaderLabel(inspection.shaderGroup.op) }}</strong>
					<button @click="inspection.openNode(inspection.shaderGroup.id)">Expand group</button>
				</div>
				<div v-if="inspection.parentGroup" class="row">
					<span class="grow">In {{ inspection.shaderLabel(inspection.parentGroup.op) }}</span>
					<button @click="inspection.collapse(inspection.parentGroup.id)">Collapse group</button>
				</div>
				<ShaderPinEditor
					v-if="inspection.groupEditable"
					:pins="inspection.selectedPins"
					:nodes="inspection.originalNodes"
					:editing="inspection.capabilities"
					:edits="inspection.draft"
					:names="inspection.registerNames"
					@edit="inspection.editNodes"
				/>
				<p v-if="inspection.groupEditable">Expand the group to edit each operation.</p>
				<template v-else>
					<div v-for="input in inspection.shaderGroup.inputs" :key="input.pin" class="row top">
						<span class="tag">{{ input.pin }}</span>
						<span class="grow text">{{ inspection.argumentText(input) }}</span>
					</div>
				</template>
				<template v-if="inspection.shaderForm.advanced">
					<div class="row top">
						<span class="tag">Members</span>
						<span class="grow text">{{ inspection.shaderGroup.members.join(', ') }}</span>
					</div>
					<div class="row top">
						<span class="tag">Output</span
						><span class="grow text">{{ inspection.shaderGroup.output }}</span>
					</div>
					<div v-if="inspection.shaderGroup.shared.length" class="row top">
						<span class="tag">Shared</span>
						<span class="grow text">{{ inspection.shaderGroup.shared.join(', ') }}</span>
					</div>
				</template>
			</div>
			<div v-else-if="inspection.shaderOutput" class="section">
				<div class="row">
					<strong class="grow">{{ inspection.outputText(inspection.shaderOutput) }}</strong>
					<span v-if="inspection.shaderForm.advanced" class="tag"
						>{{ inspection.shaderOutput }} {{ inspection.registerNames[inspection.shaderOutput] }}</span
					>
				</div>
				<div
					v-for="output in inspection.recovered.outputs.filter((o) => o.register === inspection.shaderOutput)"
					:key="output.lane"
					class="row top"
				>
					<span class="tag">{{ output.lane }}</span>
					<span class="grow text"
						>{{ inspection.sourceLabel(output.source)
						}}{{ output.readOnly.length ? ' - behind read-only code' : '' }}</span
					>
				</div>
			</div>
			<div v-else-if="inspection.program" class="section">
				<div v-for="row in inspection.programRows" :key="row[0]" class="row top">
					<span class="tag">{{ row[0] }}</span>
					<span class="grow text">{{ row[1] }}</span>
				</div>
				<p
					v-for="(diagnostic, i) in inspection.shaderForm.advanced ? inspection.program.diagnostics : []"
					:key="'d' + i"
				>
					{{ diagnostic.message }}
				</p>
				<template v-if="inspection.recovered">
					<div class="row">
						<strong class="grow">Editable</strong>
						<span v-if="inspection.editableNodes.length" class="tag">{{
							inspection.editableNodes.length
						}}</span>
					</div>
					<p v-if="inspection.editProblem">{{ inspection.editProblem }}</p>
					<div v-else class="list">
						<button
							v-for="item in inspection.editableNodes"
							:key="item.id"
							class="item"
							:class="{ edited: inspection.editMarks.edited.has(item.id) }"
							:title="item.label"
							@click="inspection.revealNode(item.id)"
						>
							{{ item.label }}
						</button>
					</div>
				</template>
				<div class="row">
					<strong class="grow">Material inputs</strong>
				</div>
				<p v-if="!inspection.parameters.length">This pass reads no named parameters.</p>
				<div v-for="binding in inspection.parameters" :key="binding.name" class="row top">
					<span class="grow" :title="binding.name">{{ inspection.shaderLabel(binding.name) }}</span>
					<span v-if="inspection.shaderForm.advanced" class="grow text">{{
						inspection.fieldsText(binding)
					}}</span>
					<span v-else class="tag">{{
						binding.kind.toLowerCase().includes('texture') ? 'Texture' : 'Value'
					}}</span>
				</div>
				<template v-if="!inspection.recovered">
					<p>Rime recovers pixel programs only. The instructions and bindings stay readable.</p>
					<template v-if="inspection.shaderForm.advanced">
						<div v-for="(binding, i) in inspection.stage.bindings" :key="'s' + i" class="row text">
							{{ binding.name || binding.kind }} - {{ binding.register || 'no register' }} -
							{{ binding.evidence }}
						</div>
						<pre>{{ inspection.instructionText }}</pre>
					</template>
				</template>
			</div>
		</template>
		<template v-else-if="animation.report">
			<div v-if="animation.record" class="section">
				<div class="row">
					<strong class="grow">{{ animation.record.name || animation.record.type }}</strong>
					<button v-if="animation.primary !== animation.focus" @click="animation.open(animation.primary)">
						Open
					</button>
				</div>
				<div v-for="row in animation.recordRows" :key="row[0]" class="row top">
					<span class="tag">{{ row[0] }}</span>
					<span class="grow text">{{ row[1] }}</span>
				</div>
				<div v-for="(ref, i) in animation.record.refs" :key="'r' + i" class="row top">
					<span class="tag">{{ ref.field }}</span>
					<span class="grow text"
						>{{ ref.name || ref.type || ref.expects }} - {{ ref.key
						}}{{ animation.statusSuffix(ref.resolution) }}</span
					>
				</div>
			</div>
			<div v-else-if="animation.selectedLink" class="section">
				<div class="row">
					<strong class="grow">{{ animation.selectedLink.name || animation.selectedLink.expects }}</strong>
					<span class="tag">{{ animation.selectedLink.resolution.status }}</span>
				</div>
				<div class="row top">
					<span class="tag">Field</span><span class="grow text">{{ animation.selectedLink.field }}</span>
				</div>
				<div class="row top">
					<span class="tag">Key</span><span class="grow text">{{ animation.selectedLink.key }}</span>
				</div>
				<div class="row top">
					<span class="tag">Expects</span><span class="grow text">{{ animation.selectedLink.expects }}</span>
				</div>
				<p v-if="animation.selectedLink.resolution.reason">{{ animation.selectedLink.resolution.reason }}</p>
				<p v-else-if="animation.selectedLink.resolution.status === 'resolved'">
					Resolved, but the report does not list this record. Add its package to the request to list it.
				</p>
			</div>
			<div v-else-if="animation.selectedReferences.length" class="section">
				<div v-for="(reference, i) in animation.selectedReferences" :key="i" class="reference">
					<div class="row">
						<strong class="grow">{{ reference.path }}</strong>
						<span class="tag">{{ reference.resolution.status }}</span>
					</div>
					<div class="row text">{{ animation.referenceText(reference) }}</div>
					<p v-if="reference.resolution.reason">{{ reference.resolution.reason }}</p>
				</div>
			</div>
			<div v-else class="section">
				<p v-for="(note, i) in animation.report.notes" :key="i">{{ note }}</p>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import ShaderNodeEditor from './ShaderNodeEditor.vue';
import ShaderPinEditor from './ShaderPinEditor.vue';
import MaterialInspector from './Inspector/MaterialInspector.vue';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import { slotName } from '@/script/modules/SurfaceLibrary';
import type InspectionDocument from '@/script/modules/InspectionDocument';

// Details of the shader document: the selected node, group or output, the material's values, the material outputs and
// the pending edits.
// The unpinned Details tab shows them for the focused shader document.
@Component({ components: { ColorPicker, MaterialInspector, ShaderNodeEditor, ShaderPinEditor } })
export default class InspectionDetails extends Vue {
	@Prop({ required: true }) inspection!: InspectionDocument;

	slotName = slotName;

	get animation() {
		return this.inspection.animation;
	}

	setLane(parameter: { name: string; lanes: string; color: boolean; defaults: number[] }, index: number, e: Event) {
		const input = e.target as HTMLInputElement;
		const value = Number(input.value);
		const values = this.inspection.parameterValue(parameter).slice();
		if (input.value.trim() === '' || Number.isNaN(value)) {
			input.value = String(values[index]);
			return;
		}
		values[index] = value;
		this.inspection.setParameter(parameter, values);
	}
}
</script>
<style lang="scss" scoped>
@use '@/style/inspection.scss' as *;

.warning {
	color: #ffd27a;
}
.locked {
	pointer-events: none;
}

.inspection-details {
	height: 100%;
	overflow: auto;
	color: #d4d8dd;
	font-family: Roboto, sans-serif;
	font-size: 13px;
	line-height: 18px;
	background-color: #292d32;
	@include inspection-controls;

	.texture {
		display: block;
		width: calc(100% - 16px);
		max-width: 256px;
		margin: 4px 8px;
		background-color: #15181b;
	}
}
</style>
