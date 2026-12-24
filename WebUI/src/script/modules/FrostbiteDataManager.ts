import Vue from 'vue';
import { signals } from '@/script/modules/Signals';
import JSZip from 'jszip';
import { JSZipUtils } from '@/script/libs/jszip-utils';
import { Dictionary } from 'typescript-collections';
import { FBPartition } from '@/script/types/gameData/FBPartition';
import { Guid } from '@/script/types/Guid';
import Instance from '@/script/types/ebx/Instance';
import { CommandActionResult } from '@/script/types/CommandActionResult';

export class FrostbiteDataManager {
	public partitions = new Dictionary<string, FBPartition>();
	public partitionGuids = new Dictionary<string, FBPartition>();
	// The dictionaries are not reactive. Views that show partition names watch this instead.
	public revision = Vue.observable({ partitions: 0 });

	private data: JSZip;

	constructor() {
		this.data = new JSZip();

		signals.editor.Initializing.connect(this._onEditorInitializing.bind(this));
		signals.editor.Ready.connect(this._onEditorReady.bind(this));
		signals.setEBXField.connect(this.onSetEBXField.bind(this));
		signals.commandRefused.connect(({ type, guid }) => {
			if (type === 'SetEBXFieldCommand') editor.getGameObjectByGuidStr(guid || '')?.stepAnswered();
		});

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
					signals.setLoadingInfo.emit('Loading ' + fileName);
					this._HandleFile(fileName, JSON.parse(text));
				});
		});
	}

	public async _HandleFile(fileName: string, file: any) {
		fileName = fileName.toLowerCase();
		const scope = this;
		Object.keys(file).forEach((entryName) => {
			const entry = file[entryName];
			switch (fileName) {
				case 'partitions':
					// eslint-disable-next-line no-case-declarations
					const partition =
						// A partition read before this list arrived keeps its instances.
						scope.partitionGuids.getValue(entry.guid.toString().toLowerCase()) ||
						new FBPartition(entry.name, entry.guid, entry.primaryInstance, entry.instances);
					partition.name = entry.name;
					scope.partitionGuids.setValue(partition.guid.toString().toLowerCase(), partition);
					scope.partitions.setValue(entryName, partition);
					break;
				default:
				// code block
			}
		});
		if (fileName === 'partitions') {
			this.revision.partitions++;
		}
		console.log('Loaded ' + fileName);
	}

	public getPartitionByName(partitionName: string = ''): FBPartition | null {
		const partition = this.partitions.getValue(partitionName.toString().toLowerCase());
		return partition || null;
	}

	// Register a partition on demand when it isn't in the preloaded metadata. Its
	// instances lazy-load via FBPartition.data (webx/server). Without this, selecting
	// an object whose partition wasn't preloaded leaves the inspector stuck loading,
	// because GameObject.partition returned null -> <Promised :promise="null">.
	public registerPartition(name: string, guid: Guid, instanceHint?: string): FBPartition {
		const key = name.toString().toLowerCase();
		let partition = this.partitions.getValue(key);
		if (!partition) {
			partition = new FBPartition(name, guid);
			this.partitions.setValue(key, partition);
			if (guid) {
				// Read on demand before the level sent its name, so it was named by its guid.
				if (this.partitionGuids.containsKey(guid.toString().toLowerCase())) this.revision.partitions++;
				this.partitionGuids.setValue(guid.toString().toLowerCase(), partition);
			}
		}
		// Carry a target-instance hint so the server can fall back to single-instance resolution
		// when the partition isn't cached (see FBPartition.instanceHint / PartitionSerializer).
		if (instanceHint && !partition.instanceHint) {
			partition.instanceHint = instanceHint;
		}
		return partition;
	}

	// The next use of the partition reads it again.
	public forgetPartition(name: string) {
		const partition = this.getPartitionByName(name);
		if (!partition) return;
		this.partitions.remove(name.toLowerCase());
		this.partitionGuids.remove(partition.id.toLowerCase());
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
		const { guid, overrides } = commandActionResult.gameObjectTransferData;
		const object = editor.getGameObjectByGuid(guid);
		object?.setOverrides(overrides);
		if (commandActionResult.sender === editor.playerName) object?.stepAnswered();
	}
}
