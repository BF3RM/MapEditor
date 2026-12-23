import { signals } from '@/script/modules/Signals';
import JSZip from 'jszip';
import { JSZipUtils } from '@/script/libs/jszip-utils';
import { FBSuperBundle } from '@/script/types/gameData/FBSuperBundle';
import { Dictionary } from 'typescript-collections';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { Guid } from '@/script/types/Guid';
import Instance from '@/script/types/ebx/Instance';
import { CommandActionResult } from '@/script/types/CommandActionResult';

export class FrostbiteDataManager {
	public superBundles = new Dictionary<string, FBSuperBundle>();
	public partitions = new Dictionary<string, FBPartition>();

	public assetHashes = new Dictionary<string, string>();
	public eventHashes = new Dictionary<string, string>();
	public InterfaceIDs = new Dictionary<string, string>();
	public partitionGuids = new Dictionary<string, FBPartition>();

	private files = new Dictionary<string, any>();
	private data: JSZip;

	constructor() {
		this.superBundles.setValue(
			'all',
			new FBSuperBundle({
				name: 'all',
				chunkCount: 0,
				bundleCount: 0
			})
		);

		this.data = new JSZip();

		signals.editor.Initializing.connect(this._onEditorInitializing.bind(this));
		signals.editor.Ready.connect(this._onEditorReady.bind(this));
		signals.setEBXField.connect(this.onSetEBXField.bind(this));

		this._Init();
	}

	public _Init() {
		const scope = this;
		const jszu = new JSZipUtils();
		jszu.getBinaryContent('/data.zip', (err: any, data: any) => {
			if (err) {
				throw err; // or handle err
			}
			JSZip.loadAsync(data).then((zip) => {
				scope.data = zip;
				scope._ExtractFiles();
			});
		});
	}

	public _onEditorInitializing() {
		// editor.ui.RegisterWindow("ImportWindow", "Import bundle", this.window, false);
	}

	public _onEditorReady() {
		/* let scope = this;

		editor.ui.RegisterMenubarEntry(["Edit", "Import"], function () {
			editor.ui.OpenWindow("importwindow");
			scope.window.dom.dispatchEvent(new Event('resize')); // fix GoldenLayout having invalid sizes
			scope.window.Update();
		} );

		 */
	}

	public _ExtractFiles() {
		if (this.data === null) {
			return false;
		}
		Object.keys(this.data.files).forEach((fileNameJson) => {
			// Add filetype check here maybe?
			const fileName = fileNameJson.replace('.json', '');
			// @ts-ignore
			this.data
				.file(fileNameJson)
				.async('string')
				.then((text) => {
					this.files.setValue(fileName.toLowerCase(), JSON.parse(text));
					window.vext.SetLoadingInfo('Loading ' + fileName);
					this._HandleFile(fileName.toLowerCase());
				});
		});
	}

	public async _HandleFile(fileName: string) {
		fileName = fileName.toLowerCase();
		const scope = this;
		const file = this.files.getValue(fileName);
		Object.keys(file).forEach((entryName) => {
			const entry = file[entryName];
			switch (fileName) {
				case 'superbundles':
					scope.superBundles.setValue(entryName, new FBSuperBundle(entry));
					break;
				case 'partitions':
					// eslint-disable-next-line no-case-declarations
					const partition = new FBPartition(entry.name, entry.guid, entry.primaryInstance, entry.instances);
					scope.partitionGuids.setValue(partition.guid.toString().toLowerCase(), partition);
					scope.partitions.setValue(entryName, partition);
					break;
				default:
				// code block
			}
		});
		console.log('Loaded ' + fileName);
	}

	public getSuperBundles() {
		/*
		const scope = this;
		const superBundles = {};
		Object.keys(scope._files.superbundles).forEach(function(superBundleName) {
			superBundles[superBundleName] = scope.superBundles[superBundleName];
		});
		return superBundles;

		 */
	}

	public getPartitionByName(partitionName: string = ''): FBPartition | null {
		const partition = this.partitions.getValue(partitionName.toString().toLowerCase());
		return partition || null;
	}

	public getSuperBundle(superBundleName: string) {
		// return this.superBundles[superBundleName.toLowerCase()];
	}

	public getInstance(partitionGuid: Guid, instanceGuid: Guid): Instance | null {
		const partition = this.partitionGuids.getValue(partitionGuid.toString().toLowerCase());
		if (partition) {
			return partition.getInstance(instanceGuid);
		}
		return null;
	}

	public getPartition(partitionGuid: Guid): FBPartition | null {
		const partition = this.partitionGuids.getValue(partitionGuid.toString().toLowerCase());
		if (partition) {
			return partition;
		}
		return null;
	}

	public getPartitionName(partitionGuid: Guid): string {
		const partition = this.partitionGuids.getValue(partitionGuid.toString().toLowerCase());
		return partition ? partition.name : '';
	}

	private onSetEBXField(commandActionResult: CommandActionResult) {
		// IEBXFieldData
		for (const override of commandActionResult.gameObjectTransferData.overrides) {
			const gameObject = editor.getGameObjectByGuid(commandActionResult.gameObjectTransferData.guid);
			if (gameObject) {
				gameObject.setOverride(override);
			} else if (override.reference) {
				const partition = this.getPartition(override.reference.partitionGuid);
				if (partition && partition.isLoaded) {
					const reference = partition.getInstance(override.reference.instanceGuid);
					if (reference) {
						reference.fields[override.field].value = override.value; // TODO: Parse values
					}
				}
			}
		}
	}
}
