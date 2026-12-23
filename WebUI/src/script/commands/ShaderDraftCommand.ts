import Command from '@/script/libs/three/Command';
import type InspectionDocument from '@/script/modules/InspectionDocument';
import type { ShaderEdit } from '@/script/modules/InspectionGraph';

type Draft = Record<string, ShaderEdit>;

// One change of the unsent shader edits of a program in a shader inspection.
export default class ShaderDraftCommand extends Command {
	constructor(
		public inspection: InspectionDocument,
		public program: string,
		private before: Draft,
		private after: Draft
	) {
		super('ShaderDraftCommand');
		this.name = 'Edit shader';
	}

	public execute() {
		this.inspection.setDraft(this.program, this.after);
	}

	public undo() {
		this.inspection.setDraft(this.program, this.before);
	}
}
