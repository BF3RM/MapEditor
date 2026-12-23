import { getFilename, getPaths } from '@/script/modules/Utils';

export class FBSuperBundle {
	public name: string;
	public chunkCount: number;
	public bundleCount: number;

	constructor(superBundleData: any) {
		this.name = superBundleData.name;
		this.chunkCount = superBundleData.chunkCount;
		this.bundleCount = superBundleData.bundleCount;
	}

	get paths() {
		return getPaths(this.name);
	}

	get fileName() {
		return getFilename(this.name);
	}
}
