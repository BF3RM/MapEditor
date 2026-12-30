<template>
	<!-- Keys stay in the panel, as in the workspace, so level hotkeys do not act on the selection. -->
	<div class="asset-details" @keydown.stop @keyup.stop>
		<div v-if="!doc.asset" class="hint">No imported asset. Send one from Blender to show its details.</div>
		<template v-else>
			<div class="details-head">
				<div class="field">
					<div class="value title" :title="doc.asset.name">{{ doc.asset.name }}</div>
					<div class="action" @click="$emit('open')">Open</div>
				</div>
			</div>
			<div class="details-body">
				<template v-if="doc.tab === 'Materials'">
					<template v-if="doc.conflicts.length">
						<div class="group-head">
							<span class="grow">Changed in Blender</span>
						</div>
						<div v-for="item in doc.conflicts" :key="'conflict' + item.slot" class="conflict">
							<div class="field">
								<div class="value title" :title="item.name">{{ item.name }}</div>
								<template v-if="session.owner">
									<div v-if="item.useBlender" class="action" @click="doc.takeBlender(item.slot)">
										Use Blender
									</div>
									<template v-if="item.removed">
										<SelectMenu
											class="move"
											placeholder="Use on..."
											:options="slotOptions"
											@input="doc.moveEdits(item.slot, $event)"
										/>
										<div class="action" @click="doc.moveEdits(item.slot)">Discard</div>
									</template>
								</template>
							</div>
							<div class="note warn">{{ item.text }}</div>
						</div>
					</template>
					<div v-if="!doc.material" class="hint">Choose a material slot to show its details.</div>
					<template v-else>
						<div class="group-head">
							<span class="grow">{{ doc.material.name }}</span>
						</div>
						<div class="field">
							<div class="label">Source</div>
							<div class="value">{{ scope ? 'Editor override' : 'From Blender' }}</div>
							<div
								v-if="scope && session.owner"
								class="action"
								title="Discard the editor changes for this slot"
								@click="doc.resetMaterial()"
							>
								Reset
							</div>
						</div>
						<div class="field">
							<div class="label">Base texture</div>
							<img v-if="doc.image" :src="doc.image" class="swatch" alt="Base texture" />
							<div class="value">{{ imageName }}</div>
							<OpenFile
								v-if="doc.canEdit"
								kind="material"
								@problem="fileProblem = $event"
								@file="doc.setImage($event)"
							/>
						</div>
						<div v-if="fileProblem" class="note warn">{{ fileProblem }}</div>
						<div class="field">
							<div class="label">Apply to</div>
							<div v-if="session.owner" class="choices">
								<div
									v-for="(label, value) in scopes"
									:key="value"
									class="action"
									:class="{ active: scope === value }"
									@click="doc.setScope(value)"
								>
									{{ label }}
								</div>
							</div>
							<div v-else class="value read-only">
								{{ scope ? scopes[scope] : 'Not overridden' }}
							</div>
						</div>

						<SettingRow
							v-if="doc.asset.isVehicle"
							class="setting"
							label="Heat in thermal view"
							hint="Brightness of the material in a thermal sight."
							unit="%"
							:min="0"
							:max="100"
							slider
							:value="Math.round(heat * 100)"
							:was="usualHeat * 100"
							:changed="heat !== usualHeat"
							@commit="doc.setHeat($event / 100)"
							@restore="doc.setHeat(usualHeat)"
						/>

						<div v-if="doc.graph && !node" class="hint">Select a node to show its details.</div>
						<template v-if="node">
							<div class="group-head">
								<span class="grow">{{ operationLabel(node.op) }}</span>
								<div
									v-if="doc.canEdit && node.id !== doc.graph.output"
									class="action"
									@click="doc.removeNode()"
								>
									Remove
								</div>
							</div>
							<div v-if="!isSupported(node)" class="note warn">
								This node isn't supported. It stays in the project, but Surface can't use it.
							</div>
							<div v-else-if="node.op === 'Color' || node.op === 'MaterialColor'" class="note">
								This is an old node. Use Vector or Custom in new graphs.
							</div>

							<template v-if="node.value">
								<div v-if="node.op === 'Vector' && doc.canEdit" class="field">
									<div class="label">Size</div>
									<div class="choices">
										<div
											v-for="width in [2, 3, 4]"
											:key="width"
											class="action"
											:class="{ active: node.value.length === width }"
											@click="doc.setWidth(node, width)"
										>
											{{ width }}
										</div>
									</div>
								</div>
								<div v-for="(value, i) in node.value" :key="i" class="field">
									<div class="label">{{ channelLabel(node, i) }}</div>
									<input
										class="value input"
										type="number"
										step="0.05"
										:aria-label="channelLabel(node, i)"
										:value="Number(value.toPrecision(6))"
										:disabled="!doc.canEdit"
										@change="doc.setChannel(node, i, $event)"
										@keydown.enter="$event.target.blur()"
									/>
								</div>
								<div v-if="node.value.length >= 3" class="field">
									<div class="label">Color</div>
									<ColorPicker
										:value="node.value"
										:disabled="!doc.canEdit"
										@change="doc.setColor(node, $event)"
									/>
								</div>
							</template>

							<template v-if="node.components !== undefined">
								<div class="field" title="Up to four of x, y, z, w or of r, g, b, a, such as a or zyx.">
									<div class="label"><span class="explained">Components</span></div>
									<input
										class="value input"
										aria-label="Components"
										:value="node.components"
										:disabled="!doc.canEdit"
										@change="doc.setComponents(node, $event)"
										@keydown.enter="$event.target.blur()"
									/>
								</div>
							</template>

							<template v-if="node.texture !== undefined">
								<div class="field">
									<div class="label">Texture</div>
									<SelectMenu
										v-if="doc.canEdit && doc.textureOptions.length"
										class="texture"
										:value="node.texture"
										:options="doc.textureOptions"
										:placeholder="node.texture ? node.texture + ' (missing)' : 'None'"
										@input="doc.setTexture(node, $event)"
									/>
									<div v-else class="value read-only">{{ node.texture || 'None' }}</div>
								</div>
								<div v-if="!doc.textures.length" class="note">
									This slot has no Blender texture. Assign an image in Blender to sample Diffuse.
									Or open a PNG file under Base texture.
								</div>
							</template>

							<template v-if="node.code !== undefined">
								<div class="note">
									{{
										node.op === 'Custom'
											? 'Return a float4 color. Color is the connected input, UV the texture coordinate.'
											: 'Return a float4 color. UV is the texture coordinate.'
									}}
									Press Ctrl+Enter to apply.
								</div>
								<textarea
									class="code input"
									aria-label="Custom shader code"
									spellcheck="false"
									:disabled="!doc.canEdit"
									:value="node.code"
									@change="doc.saveCode(node, $event)"
									@keydown.ctrl.enter.prevent="doc.saveCode(node, $event)"
								></textarea>
							</template>

							<template v-if="doc.pinDetails.length">
								<div class="sub">Inputs</div>
								<div
									v-for="pin in doc.pinDetails"
									:key="pin.key"
									class="field"
									:class="{ problem: pin.problem }"
								>
									<div class="label">{{ pin.label }}</div>
									<div class="value read-only" :title="pin.text">{{ pin.text }}</div>
								</div>
							</template>

							<template v-if="node.id === doc.graph.output">
								<div class="sub">Not available in this pass</div>
								<div v-for="group in doc.unavailableGroups" :key="group.reason" class="unavailable">
									<div>{{ group.names }}</div>
									<div class="read-only">{{ group.reason }}</div>
								</div>
							</template>
						</template>
					</template>
				</template>

				<template v-else-if="doc.tab === 'Animation'">
					<template v-if="doc.currentState">
						<div class="group-head">
							<span class="grow">State</span>
							<div
								class="action"
								:class="{ disabled: session.ragdoll }"
								@click="doc.playState(doc.currentState.id)"
							>
								Run
							</div>
							<div v-if="doc.canEdit" class="action" @click="doc.removeNode()">Remove</div>
						</div>
						<div class="field">
							<div class="label">Name</div>
							<input
								ref="stateName"
								class="value input"
								aria-label="State name"
								:value="doc.currentState.name"
								:disabled="!doc.canEdit"
								@change="doc.renameState($event)"
								@keydown.enter="$event.target.blur()"
							/>
						</div>
						<div class="field">
							<div class="label">Clip</div>
							<div class="value">{{ doc.clipName(doc.currentState.clip) }}</div>
							<div
								v-if="doc.canEdit"
								class="action"
								:class="{ disabled: !doc.clipId || doc.currentState.clip === doc.clipId }"
								:title="doc.clipId ? 'Use ' + doc.clipName(doc.clipId) : 'Select a clip first'"
								@click="doc.assignClip()"
							>
								Use selected clip
							</div>
						</div>
						<div class="field">
							<div class="label">Start state</div>
							<div class="value">{{ isStart ? 'Yes' : 'No' }}</div>
							<div v-if="doc.canEdit && !isStart" class="action" @click="doc.setStart()">
								Set as start
							</div>
						</div>
					</template>
					<div v-else class="hint">Select a state to show its details.</div>

					<template v-if="doc.animation.transitions.length">
						<div class="group-head">
							<span class="grow">Transitions</span>
						</div>
						<div
							v-for="(rule, i) in doc.animation.transitions"
							:key="'rule' + i"
							class="rule"
							:class="{ live: doc.lastRule === i }"
						>
							<div class="sub">
								<span class="sub-text">
									{{ doc.stateName(rule.from) }} to {{ doc.stateName(rule.to) }}
								</span>
								<div
									v-if="doc.canEdit"
									class="action"
									@click="doc.edit({ kind: 'disconnect', edges: ['t' + i] })"
								>
									Remove
								</div>
							</div>
							<div class="field">
								<div class="label">When</div>
								<input
									class="value input"
									aria-label="Input name"
									:value="rule.input"
									:disabled="!doc.canEdit"
									@change="doc.ruleField(rule, 'input', $event)"
									@keydown.enter="$event.target.blur()"
								/>
								<div
									class="action operator"
									:class="{ disabled: !doc.canEdit }"
									title="Switch between greater than and less than"
									@click="doc.toggleOperator(rule)"
								>
									{{ rule.op }}
								</div>
								<input
									class="input number"
									type="number"
									step="0.1"
									aria-label="Threshold"
									:value="rule.value"
									:disabled="!doc.canEdit"
									@change="doc.ruleField(rule, 'value', $event)"
									@keydown.enter="$event.target.blur()"
								/>
							</div>
							<div class="field">
								<div class="label">Blend</div>
								<input
									class="input number"
									type="number"
									min="0"
									step="0.05"
									aria-label="Blend seconds"
									:value="rule.blend"
									:disabled="!doc.canEdit"
									@change="doc.ruleField(rule, 'blend', $event)"
									@keydown.enter="$event.target.blur()"
								/>
								<div class="unit">s</div>
							</div>
						</div>
					</template>

					<template v-if="doc.inputNames.length">
						<div class="group-head">
							<span class="grow">Live inputs</span>
						</div>
						<div v-for="name in doc.inputNames" :key="name" class="field">
							<div class="label" :title="name">{{ name }}</div>
							<input
								class="input number"
								type="number"
								step="0.1"
								:aria-label="name"
								:value="doc.inputs[name] || 0"
								:disabled="session.ragdoll"
								@input="doc.setInput(name, $event)"
							/>
						</div>
					</template>
				</template>

				<template v-else-if="doc.tab === 'Destruction'">
					<div v-if="!doc.piece" class="hint">Select a part to show its connections.</div>
					<template v-else>
						<div class="group-head">
							<span class="grow">Connections from {{ doc.piece.name }}</span>
						</div>
						<div v-if="!doc.neighbours.length" class="note">This asset has no other parts.</div>
						<div v-for="other in doc.neighbours" :key="other.id" class="field">
							<div class="label" :title="other.name">{{ other.name }}</div>
							<div class="value read-only">
								{{ doc.connected(other.id) ? 'Connected' : 'Not connected' }}
							</div>
							<div v-if="session.owner" class="action" @click="doc.toggleConnection(other.id)">
								{{ doc.connected(other.id) ? 'Disconnect' : 'Connect' }}
							</div>
						</div>
					</template>
				</template>
			</div>
		</template>
	</div>
</template>

<script lang="ts">
import { Component, Vue } from 'vue-property-decorator';
import OpenFile from '@/script/components/EditorComponents/OpenFile.vue';
import SettingRow from '@/script/components/EditorComponents/Gameplay/SettingRow.vue';
import ColorPicker from '@/script/components/controls/ColorPicker.vue';
import SelectMenu from '@/script/components/widgets/SelectMenu.vue';
import { session } from '@/script/modules/AssetSession';
import { assetDocument, scopes, channelLabel, usualHeat } from '@/script/modules/AssetDocument';
import { operationLabel, isSupported } from '@/script/modules/AssetGraph';

@Component({ components: { ColorPicker, OpenFile, SelectMenu, SettingRow } })
export default class AssetDetails extends Vue {
	doc = assetDocument;
	session = session;
	scopes = scopes;
	channelLabel = channelLabel;
	usualHeat = usualHeat;
	operationLabel = operationLabel;
	isSupported = isSupported;
	fileProblem = '';

	get imageName() {
		const own = this.doc.graph?.image;
		return own ? own.name : this.doc.image ? 'From Blender' : 'None';
	}

	get scope() {
		return this.doc.draft.scopes[this.doc.slot] || '';
	}

	get heat() {
		return this.doc.draft.heat[this.doc.slot] ?? usualHeat;
	}

	get slotOptions() {
		return this.doc.asset!.materials.map(({ id, name }) => ({ value: id, label: name }));
	}

	get node() {
		return this.doc.selectedNode;
	}

	get isStart() {
		return !!this.doc.currentState && this.doc.animation.initial === this.doc.currentState.id;
	}

	focusName() {
		const input = this.$refs.stateName as HTMLInputElement | undefined;
		input?.focus();
		input?.select();
	}
}
</script>

<style lang="scss" scoped>
.asset-details {
	height: 100%;
	display: flex;
	flex-direction: column;
	color: #dfe4ea;
	font-size: 12px;
}
.details-head {
	flex: 0 0 auto;
	padding: 6px 10px;
	border-bottom: 1px solid #15181b;
}
.details-body {
	flex: 1 1 auto;
	min-height: 0;
	overflow-y: auto;
	padding: 2px 10px 8px;
}
.group-head {
	display: flex;
	align-items: center;
	min-height: 26px;
	margin-top: 6px;
	border-bottom: 1px solid #15181b;
}
.sub {
	display: flex;
	align-items: center;
	min-height: 25px;
	margin-top: 6px;
}
.sub-text,
.grow {
	display: block;
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.field {
	display: flex;
	flex-direction: row;
	align-items: center;
	min-height: 25px;
	min-width: 0;
	margin: 2px 0;
	padding-left: 8px;
}
.details-head .field {
	padding-left: 0;
}
.label {
	flex: 0 0 96px;
	color: #abb3bd;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.value {
	flex: 1 1 auto;
	min-width: 0;
	overflow: hidden;
	text-overflow: ellipsis;
	white-space: nowrap;
}
.title {
	font-weight: bold;
}
.conflict {
	margin-bottom: 6px;
}
.texture {
	flex: 1 1 auto;
	min-width: 0;
}
.move {
	flex: 0 0 110px;
	margin-right: 6px;
}
.read-only {
	color: #abb3bd;
}
.setting {
	padding-left: 8px;
}
.problem .value {
	color: #ffb3b3;
}
.choices {
	display: flex;
	flex-wrap: wrap;
	min-width: 0;
}
.choices > .action {
	margin: 1px 4px 1px 0;
}
.input {
	box-sizing: border-box;
	height: 22px;
	padding: 0 6px;
	color: #dfe4ea;
	font-size: 12px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.input:focus {
	border-color: #65b5ed;
}
.input[disabled] {
	color: #6b737c;
}
.number {
	flex: 0 0 72px;
	width: 72px;
	margin-left: 6px;
}
.label + .number {
	margin-left: 0;
}
.code {
	display: block;
	width: 100%;
	height: 120px;
	margin: 4px 0;
	padding: 4px 6px;
	font-family: monospace;
	resize: vertical;
}
.swatch {
	flex: 0 0 auto;
	width: 22px;
	height: 22px;
	margin-right: 6px;
	border: 1px solid #15181b;
	border-radius: 3px;
}
.unit {
	flex: 0 0 auto;
	margin-left: 6px;
	color: #abb3bd;
}
.action {
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	height: 22px;
	margin-left: 6px;
	padding: 0 10px;
	background-color: #1e2125;
	border: 1px solid #15181b;
	border-radius: 3px;
	cursor: pointer;
	white-space: nowrap;
}
.action:hover,
.action.active {
	border-color: #65b5ed;
}
.action.active {
	color: #fff;
}
.action.disabled {
	color: #6b737c;
	pointer-events: none;
}
.operator {
	padding: 0 8px;
}
.rule {
	padding-bottom: 4px;
	border-bottom: 1px solid #15181b;
}
.rule.live {
	border-bottom-color: #65b5ed;
}
.unavailable {
	padding: 2px 8px 4px;
}
.note {
	padding: 2px 8px;
	color: #abb3bd;
}
.note.warn {
	color: #ffd27a;
}
.hint {
	padding: 10px;
	color: #abb3bd;
}
</style>
