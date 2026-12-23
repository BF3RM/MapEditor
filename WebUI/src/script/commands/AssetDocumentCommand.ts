import Command from '@/script/libs/three/Command';
import { assetDocument } from '@/script/modules/AssetDocument';

// One edit of a material graph or the animation graph of the asset open in Blender imports. The documents are JSON
// text, and layout is set when the edit only moved nodes.
export default class AssetDocumentCommand extends Command {
	constructor(
		public asset: string,
		private key: string,
		private before: string,
		private after: string,
		private layout: boolean
	) {
		super('AssetDocumentCommand');
		this.name = (layout ? 'Move nodes in ' : 'Edit ') + (key === 'animation' ? 'animation' : 'material');
	}

	public execute() {
		assetDocument.applyDocument(this.key, this.after, this.layout);
	}

	public undo() {
		assetDocument.applyDocument(this.key, this.before, this.layout);
	}
}
