<template>
	<div class="animation-pane">
		<div class="section">
			<div class="row">
				<InputPlaceholder :value="animation.form.subject" text="Subject, such as a weapon or vehicle blueprint">
					<input
						v-model.trim="animation.form.subject"
						class="grow"
						aria-label="Subject"
						@keydown.enter.stop="inspectAnimation"
					/>
				</InputPlaceholder>
				<button
					class="primary"
					:disabled="!!animationProblem"
					:title="animationProblem"
					@click="inspectAnimation"
				>
					{{ inspection.pending === 'animation' ? 'Inspecting...' : 'Inspect' }}
				</button>
			</div>
			<div class="row">
				<button :disabled="!!selectedBlueprintProblem" :title="selectedBlueprintProblem" @click="useSelected">
					Use selected object
				</button>
				<button
					:aria-pressed="animation.form.advanced"
					@click="animation.form.advanced = !animation.form.advanced"
				>
					{{ animation.form.advanced ? 'Hide options' : 'Options' }}
				</button>
			</div>
			<template v-if="animation.form.advanced">
				<label class="field"
					>Depth <input v-model.number="animation.form.depth" type="number" min="0" step="1"
				/></label>
				<label class="field">Packages</label>
				<InputPlaceholder
					class="packages"
					:value="animation.form.packages"
					text="Extra packages, one per line"
					multiline
				>
					<textarea v-model="animation.form.packages" aria-label="Extra packages, one per line"></textarea>
				</InputPlaceholder>
			</template>
		</div>
		<div class="section">
			<div class="row">
				<strong class="grow">Players</strong>
				<button :disabled="!inspection.live.native" :title="inspection.liveProblem" @click="readPlayers">
					List players
				</button>
			</div>
			<p v-if="!inspection.live.native">You can only select live objects in the game.</p>
			<div class="row wrap">
				<button
					v-for="player in inspection.live.players || []"
					:key="player.id"
					:disabled="!player.soldier"
					:title="player.soldier ? '' : 'No soldier'"
					@click="snapshot(player.id)"
				>
					{{ player.name }}{{ player.local ? ' (you)' : '' }}
				</button>
			</div>
			<template v-if="inspection.live.snapshot">
				<div class="row">
					<span class="grow">Snapshot - player {{ inspection.live.snapshot.playerId }}</span>
					<span class="tag">{{ inspection.live.snapshot.snapshot.status }}</span>
				</div>
				<div class="row wrap">
					<button
						v-for="(name, role) in inspection.live.snapshot.subjects"
						:key="role"
						:disabled="!!inspection.pending"
						:title="name"
						@click="inspection.open({ kind: 'animation', subject: name })"
					>
						Inspect {{ role }}
					</button>
					<button
						v-for="(name, role) in inspection.live.snapshot.subjects"
						:key="'editor-' + role"
						:title="name"
						@click="openAnimationEditor(role, name)"
					>
						Open {{ role }} animation
					</button>
				</div>
				<div v-for="view in snapshotViews" :key="view.view" class="model">
					<div class="row">
						<strong class="grow">{{ viewLabels[view.view] }}</strong>
						<span class="tag">{{ view.text }}</span>
					</div>
					<div
						v-for="(occurrence, i) in view.controllers"
						:key="i"
						class="row occurrence"
						:style="{ paddingLeft: 8 + 10 * occurrence.depth + 'px' }"
					>
						<span class="grow" :title="identityText(occurrence.asset)"
							>{{ occurrence.kind }} - {{ identityLabel(occurrence.asset) }}</span
						>
						<button
							v-if="occurrence.clip && identityNode(occurrence.clip.anim)"
							@click="animation.open(identityNode(occurrence.clip.anim))"
						>
							Clip
						</button>
						<button
							v-if="identityNode(occurrence.asset)"
							@click="animation.open(identityNode(occurrence.asset))"
						>
							Open
						</button>
					</div>
				</div>
			</template>
		</div>
		<template v-if="animation.report">
			<div class="section">
				<div class="row note">Loaded level - {{ animation.report.request.level }}</div>
				<div class="tabs">
					<button
						v-for="name in animationLists"
						:key="name"
						:class="{ active: animation.list === name }"
						@click="animation.list = name"
					>
						{{ name }}
					</button>
				</div>
				<div v-if="animation.list === 'References'" class="list">
					<button
						v-for="reference in subjectReferences"
						:key="reference.index"
						class="item"
						:title="reference.item.instanceType + ' - ' + reference.item.path"
						@click="openReference(reference.item)"
					>
						{{ reference.item.path }} - {{ reference.item.kind
						}}{{ animation.statusSuffix(reference.item.resolution) }}
					</button>
				</div>
				<div v-else-if="animation.list === 'Packages'" class="list">
					<template v-for="item in animation.report.packages">
						<button
							:key="item.projectId + ':' + item.slot"
							class="item"
							:class="{ selected: animation.openPackage === item.name }"
							:title="item.error || item.name"
							@click="animation.openPackage = animation.openPackage === item.name ? '' : item.name"
						>
							{{ inspection.shortName(item.name) }} - {{ packageStatus(item) }}
						</button>
						<template v-if="animation.openPackage === item.name">
							<p v-if="item.error" :key="item.name + 'error'">{{ item.error }}</p>
							<button
								v-if="item.loaded && !item.contents.length"
								:key="item.name + 'inspect'"
								:disabled="!!inspection.pending"
								@click="inspectWithPackage(item.name)"
							>
								Inspect with this package
							</button>
							<button
								v-for="id in item.contents"
								:key="id"
								class="item record"
								:class="{ selected: id === animation.focus }"
								@click="animation.open(id)"
							>
								{{ recordLabel(id) }}
							</button>
						</template>
					</template>
				</div>
				<template v-else>
					<InputPlaceholder
						class="search"
						:value="animation.recordQuery"
						text="Name, type, key or project:slot:index"
					>
						<input v-model.trim="animation.recordQuery" aria-label="Search records" />
					</InputPlaceholder>
					<div class="list">
						<button
							v-for="id in foundRecords.ids"
							:key="id"
							class="item record"
							:class="{ selected: id === animation.focus }"
							@click="animation.open(id)"
						>
							{{ recordLabel(id) }}
						</button>
						<p v-if="foundRecords.more">{{ foundRecords.more }} more. Refine the search.</p>
					</div>
				</template>
			</div>
		</template>
	</div>
</template>
<script lang="ts">
import { Component, Prop, Vue } from 'vue-property-decorator';
import type InspectionDocument from '@/script/modules/InspectionDocument';
import { SEARCH_LIMIT } from '@/script/modules/InspectionDocument';
import type { InspectRequest } from '@/script/modules/AssetSession';
import { players, snapshotPlayer } from '@/script/modules/LiveInspection';
import { animationTitle, instanceNode, isBundlePackage, recordText } from '@/script/modules/InspectionGraph';
import type { AnimationPackage, AnimationReference } from '@/script/modules/RimeRequests';
import { signals } from '@/script/modules/Signals';
import { matcher } from '@/script/modules/Utils';
import type { GameplayKind } from '@/script/modules/Gameplay';
import InputPlaceholder from '@/script/components/widgets/InputPlaceholder.vue';

// The animation side of a game inspection document: the subject to inspect, the live players' animation snapshots,
// and the report's references, packages and records.
@Component({ components: { InputPlaceholder } })
export default class AnimationInspectionPane extends Vue {
	@Prop({ required: true }) inspection!: InspectionDocument;

	viewLabels = { firstPerson: 'First person', thirdPerson: 'Third person' };
	animationLists = ['References', 'Packages', 'Search'];
	get animation() {
		return this.inspection.animation;
	}
	get animationProblem() {
		if (this.inspection.pending) return 'Wait until the current inspection is done.';
		if (!this.animation.form.subject) return 'Enter the name of a blueprint.';
		const depth = this.animation.form.depth;
		if (this.animation.form.advanced && (!Number.isInteger(depth) || depth < 0))
			return 'Depth must be a whole number.';
		return '';
	}
	get selectedBlueprintProblem() {
		return this.selectedBlueprint() ? '' : 'Select an object in the map first.';
	}
	get subjectReferences() {
		return (this.animation.report?.references || [])
			.map((item, index) => ({ item, index }))
			.filter((reference) => !isBundlePackage(reference.item));
	}
	get foundRecords() {
		const { nodes, recordQuery } = this.animation;
		if (!recordQuery.trim()) return { ids: [] as string[], more: 0 };
		const matches = matcher(recordQuery);
		const ids = Object.keys(nodes).filter((id) => matches(recordText(id, nodes[id])));
		return { ids: ids.slice(0, SEARCH_LIMIT), more: Math.max(0, ids.length - SEARCH_LIMIT) };
	}
	// Live identities name their bank in lower case. Keyed by package and full key.
	get identityIndex() {
		const index: Record<string, string> = {};
		for (const [id, node] of Object.entries(this.animation.nodes))
			index[node.package.toLowerCase() + '|' + node.key] = id;
		return index;
	}
	get snapshotViews() {
		const snapshot = this.inspection.live.snapshot?.snapshot;
		if (!snapshot) return [];
		return ['firstPerson', 'thirdPerson'].map((name) => {
			const view = this.inspection
				.list<{ view: string; [key: string]: any }>(snapshot.views)
				.find((v) => v.view === name);
			if (!view) return { view: name, text: 'Not in this snapshot', controllers: [] };
			const state = [
				view.status,
				view.active ? 'active' : '',
				view.visible ? 'visible' : 'hidden',
				'generation ' + view.generation
			];
			return {
				view: name,
				text: state.filter(Boolean).join(' - '),
				controllers: this.inspection.list(view.controllers)
			};
		});
	}

	selectedBlueprint(): string {
		return window.editor?.selectionGroup?.selectedGameObjects[0]?.blueprintCtrRef?.name || '';
	}
	useSelected() {
		const name = this.selectedBlueprint();
		if (name) this.animation.form.subject = name;
	}
	inspectAnimation() {
		if (this.animationProblem) return;
		const f = this.animation.form;
		const request: InspectRequest = { kind: 'animation', subject: f.subject };
		if (f.advanced) {
			request.depth = f.depth;
			const packages = f.packages
				.split('\n')
				.map((p) => p.trim())
				.filter(Boolean);
			if (packages.length) request.packages = packages;
		}
		this.inspection.open(request);
	}
	inspectWithPackage(name: string) {
		const request = this.animation.report!.request;
		const packages = Array.from(new Set([...(request.packages || []), name]));
		this.animation.form.packages = packages.join('\n');
		this.animation.form.subject = request.subject;
		this.inspection.open({ kind: 'animation', subject: request.subject, depth: request.depth, packages });
	}
	readPlayers() {
		players();
	}
	snapshot(id: number) {
		snapshotPlayer(id);
	}
	// Subjects are blueprint and partition names. Gameplay documents use lowercase partition names.
	openAnimationEditor(kind: string, name: string) {
		signals.openGameplay.emit({ kind: kind as GameplayKind, path: name.toLowerCase(), section: 'animation' });
	}
	identityNode(identity?: { package?: string; key?: string }) {
		if (!identity?.package || !identity.key) return '';
		return this.identityIndex[identity.package.toLowerCase() + '|' + identity.key] || '';
	}
	identityLabel(identity?: { package?: string; key?: string; unresolved?: string }) {
		if (!identity) return 'no asset';
		if (identity.unresolved) return 'unresolved - ' + identity.unresolved;
		const id = this.identityNode(identity);
		return id
			? animationTitle(this.animation.nodes[id])
			: this.inspection.shortName(identity.package || '') + ' - ' + (identity.key || '').slice(0, 8);
	}
	identityText(identity?: { package?: string; key?: string; unresolved?: string }) {
		if (!identity || identity.unresolved) return '';
		return (
			identity.package + ' - ' + identity.key + (this.identityNode(identity) ? '' : ' - not in this inspection')
		);
	}
	recordLabel(id: string) {
		const node = this.animation.nodes[id];
		return node ? animationTitle(node) + ' - ' + node.type : id;
	}
	packageStatus(item: AnimationPackage) {
		if (item.contents.length) return item.contents.length + ' records listed';
		if (item.loaded) return 'loaded for key lookups';
		return item.partitionFound ? 'unavailable' : 'partition not mounted';
	}
	openReference(reference: AnimationReference) {
		const target = reference.resolution.nodes.find((id) => this.animation.nodes[id]);
		if (target) this.animation.open(target);
		else {
			this.animation.open('');
			this.animation.selection = [instanceNode(reference.instance)];
		}
	}
}
</script>
<style lang="scss" scoped>
@use '@/style/inspection.scss' as *;

.animation-pane {
	@include inspection-controls;

	.packages {
		flex: none;
		margin: 0 5px;
	}
	textarea {
		height: 54px;
		user-select: text;
	}
	.tabs {
		background-color: #1e2125;
	}
	.tabs button {
		flex: 1;
		margin: 0;
		background-color: transparent;
		border-radius: 0;
		border-bottom: 2px solid transparent;
		padding: 4px;
	}
	.tabs button.active {
		border-color: transparent;
		border-bottom-color: #65b5ed;
		background-color: #292d32;
	}
	.field {
		display: flex;
		align-items: center;
		padding: 0 8px;
	}
	.field input {
		flex: 1;
	}
	.search {
		flex: none;
		margin: 2px 5px;
	}
	.model {
		margin: 2px 0 2px 8px;
		border-left: 2px solid #15181b;
	}
	.occurrence button {
		padding: 0 6px;
	}
}
</style>
