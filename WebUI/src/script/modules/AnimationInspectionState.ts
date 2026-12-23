import { Component, Vue } from 'vue-property-decorator';
import { animationGraph, subjectGraph } from '@/script/modules/InspectionGraph';
import type { AnimationGraph } from '@/script/modules/InspectionGraph';
import type { AnimationInspection, AnimationReference, AnimationResolution } from '@/script/modules/RimeRequests';

// The animation side of a game inspection document: the inspect_animation report it shows, the record it has open,
// the records opened before it and the selected graph nodes. It is a Vue instance without a template so that the graph
// and the lookups that read it are cached.
@Component
export default class AnimationInspectionState extends Vue {
	form = { subject: '', advanced: false, depth: 2, packages: '' };
	report: AnimationInspection | null = null;
	list = 'References';
	openPackage = '';
	recordQuery = '';
	// The open record, empty for the subject's references.
	focus = '';
	selection: string[] = [];
	trail: { focus: string; selection: string[] }[] = [];

	get nodes() {
		return this.report?.nodes || {};
	}
	get primary() {
		return this.selection[this.selection.length - 1] || '';
	}
	get record() {
		return this.nodes[this.primary];
	}
	get projection(): AnimationGraph | null {
		if (!this.report) return null;
		if (this.nodes[this.focus]) return animationGraph(this.nodes, this.focus);
		return subjectGraph(this.report.references, this.nodes);
	}
	// The reference or user link behind a selected node that the report does not list.
	get selectedLink() {
		return this.record ? undefined : this.projection?.links[this.primary];
	}
	get selectedReferences(): AnimationReference[] {
		return this.projection?.references[this.primary] || [];
	}
	get recordRows() {
		const node = this.record!;
		const rows: [string, string][] = [
			['Type', node.type],
			['Record', this.primary + ' - ' + node.package],
			['Key', node.key],
			['Users', node.userCount + ' in the loaded banks, ' + node.users.length + ' listed']
		];
		const clip = node.clip;
		if (clip) {
			rows.push([
				'Clip',
				[clip.codec, clip.frames !== null ? clip.frames + ' frames' : '', 'end ' + clip.endFrame]
					.filter(Boolean)
					.join(' - ')
			]);
			rows.push(['Flags', 'additive ' + clip.additive + ' - cycle ' + clip.cycle + ' - trim ' + clip.trimOffset]);
			rows.push(['Payload', clip.payload + (clip.payloadDetail ? ' - ' + clip.payloadDetail : '')]);
		}
		return rows;
	}
	statusSuffix(resolution: AnimationResolution) {
		return resolution.status === 'resolved' ? '' : ' - ' + resolution.status;
	}
	referenceText(reference: AnimationReference) {
		const parts = [reference.kind, reference.instanceType];
		if (reference.assetId !== null) parts.push('asset ' + reference.assetId);
		if (reference.projectId !== null)
			parts.push(
				reference.projectId + ':' + reference.slot + (reference.index !== null ? ':' + reference.index : '')
			);
		if (reference.enumerator) parts.push(reference.enumerator + ' (' + reference.enumerationValue + ')');
		if (reference.package) parts.push(reference.package);
		if (reference.resolution.via) parts.push('via ' + reference.resolution.via);
		return parts.join(' - ');
	}

	// Opens a record, or the subject's references for an empty id, and selects it. Back returns to what was open.
	open(id: string) {
		if (id !== this.focus) {
			this.trail.push({ focus: this.focus, selection: this.selection.slice() });
			this.focus = id;
		}
		this.selection = id ? [id] : [];
	}
	back() {
		const previous = this.trail.pop();
		if (!previous) return;
		this.focus = previous.focus;
		this.selection = previous.selection;
	}
	openNode(id: string) {
		if (this.nodes[id]) this.open(id);
	}
	show(report: AnimationInspection) {
		this.report = Object.freeze(report);
		this.focus = '';
		this.selection = [];
		this.trail = [];
		this.openPackage = '';
		this.list = 'References';
	}
}
