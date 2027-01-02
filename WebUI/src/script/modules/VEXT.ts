import Command from '../libs/three/Command';
import { VEXTemulator } from '@/script/modules/VEXTemulator';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { signals } from '@/script/modules/Signals';
import { mergeSpawns } from '@/script/modules/WebUpdates';
import { VextCommand } from '@/script/types/VextCommand';
import { IVec3, Vec3 } from '@/script/types/primitives/Vec3';
import { ILinearTransform } from '@/script/types/primitives/LinearTransform';
import { EDITOR_MODE, LOGLEVEL, REALM, VIEW } from '@/script/types/Enums';
import { SetScreenToWorldTransformMessage } from '@/script/messages/SetScreenToWorldTransformMessage';

export default class VEXTInterface {
	public emulator: VEXTemulator;
	public commandQueue: Command[];
	public commands: any;
	public messages: any;
	public paused: boolean;
	public executing: boolean;
	public doneExecuting: boolean = true;
	/** Id of the last command sent, see SendCommand. */
	public lastCommandId = 0;
	public queued: {
		commands: VextCommand[];
		messages: object[];
	};

	public receivedBlueprints: any = [];

	constructor(debug: boolean) {
		this.emulator = new VEXTemulator();
		this.commandQueue = [];
		this.commands = {
			SpawnedGameObject: editor.onSpawnedGameObject.bind(editor),
			BlueprintSpawnInvoked: signals.blueprintSpawnInvoked.emit,
			DeletedGameObject: signals.deletedGameObject.emit,
			CreatedGroup: signals.createdGroup.emit,
			SetObjectName: signals.setObjectName.emit,
			SetTransform: signals.setTransform.emit,
			SetVariation: signals.setVariation.emit,
			EnabledGameObject: signals.enabledGameObject.emit,
			DisabledGameObject: signals.disabledGameObject.emit,
			SetSelectable: editor.onSetSelectable.bind(editor),
			SetField: signals.setEBXField.emit,
			TerrainStrokeApplied: (result: CommandActionResult) => editor.terrainBrush.onStrokeApplied(result.raw),
			TerrainStrokeReverted: (result: CommandActionResult) => editor.terrainBrush.onStrokeReverted(result.raw)
		};

		this.messages = {
			SetCameraTransformMessage: signals.setCameraTransform.emit,
			SetRaycastTransformMessage: signals.setRaycastPosition.emit,
			SetPlayerNameMessage: signals.setPlayerName.emit,
			SetScreenToWorldPositionMessage: this.SetScreenToWorldPosition,
			SetUpdateRateMessage: signals.setUpdateRateMessage.emit,
			GetProjectsMessage: signals.getProjects.emit,
			SetProjectHeaders: signals.setProjectHeaders.emit,
			SetProjectData: signals.setProjectData.emit,
			SetCurrentProjectHeader: signals.setCurrentProjectHeader.emit,
			SetPrefabs: signals.setPrefabs.emit,
			SetAssets: (payload: any) => this.SetAssets(payload),
			SetSounds: (payload: any) =>
				signals.setSounds.emit(Array.isArray(payload) ? payload : Object.values(payload || {})),
			AssetResult: (payload: any) => this.AssetResult(payload),
			VehiclePartResult: (payload: any) => signals.vehiclePartResult.emit(payload || {}),
			BundleCatalog: (payload: any) => signals.bundleCatalog.emit(payload || {}),
			BundleStatus: (payload: any) => signals.bundleStatus.emit(payload || {}),
			SetLightingPresets: (payload: any) => signals.setLightingPresets.emit(payload || {}),
			SetEditorConfig: this.SetEditorConfig
		};
		this.paused = false;
		this.executing = false;

		this.queued = {
			commands: [],
			messages: []
		};
		console.log('UI is ready');

		// This is a dirty hack to force UI reload when the UI source is updated.
		// eslint-disable-next-line no-prototype-builtins
		setTimeout(() => {
			console.log(window.vext);
			signals.editor.Ready.emit(true);
			if (!debug) {
				WebUI.Call('DispatchEventLocal', 'MapEditor:UIReady');
			}
		}, 1);
	}

	// Internal

	public Pause() {
		this.paused = true;
	}

	public Resume() {
		this.paused = false;
		if (this.queued.commands.length > 0) {
			this.SendCommands(this.queued.commands);
			this.queued.commands = [];
		}
		if (this.queued.messages.length > 0) {
			this.SendMessage(this.queued.messages);
			this.queued.messages = [];
		}
	}

	// public HideGizmo() {
	// 	editor.threeManager.hideGizmo();
	// }
	//
	// public ShowGizmo() {
	// 	editor.threeManager.showGizmo();
	// 	window.editor.threeManager.showGizmo();
	// }

	public SendCommand(command: VextCommand) {
		command.sender = editor.playerName;
		command.id = ++this.lastCommandId;

		if (this.paused) {
			window.Log(LOGLEVEL.VERBOSE, 'Out: ' + command.type);
			this.queued.commands.push(command);
		} else {
			// Sending this individual command as an array of commands
			this.SendCommands([command]);
		}
	}

	public SendCommands(commands: VextCommand[]) {
		if (commands.length === 0) {
			return;
		}
		const scope = this;
		for (const command of commands) {
			console.log(command);
		}
		if (editor.debug) {
			scope.emulator.Receive(commands);
		} else {
			// @ts-ignore
			WebUI.Call('DispatchEventLocal', 'MapEditor:SendToServer', JSON.stringify(commands));
		}
	}

	public HandleResponse(CARArray: object[], emulator: boolean) {
		const scope = this;
		scope.executing = true;
		scope.doneExecuting = false;
		const commandActionResults: CommandActionResult[] = [];
		CARArray.forEach((obj: object) => {
			commandActionResults.push(CommandActionResult.FromObject(obj));
		});
		let index = 0;

		commandActionResults.forEach((commandActionResult: CommandActionResult) => {
			if (scope.commands[commandActionResult.type] === undefined) {
				window.LogError('Failed to call a null signal: ' + commandActionResult.type);
				scope.executing = false;
				return;
			}
			if (index === commandActionResults.length - 1) {
				scope.executing = false;
			}
			window.Log(LOGLEVEL.VERBOSE, 'In: ' + commandActionResult.type, commandActionResult.type);

			scope.commands[commandActionResult.type](commandActionResult);
			index++;
		});
		editor.threeManager.setPendingRender();
		setTimeout(() => {
			scope.doneExecuting = true;
		}, 1);
	}

	/** The server could not run these commands of ours (ext ClientTransactionManager). */
	public CommandsFailed(failures: { id: number; type: string; name?: string; reason?: string }[]) {
		const names = failures
			.slice(0, 5)
			.map((f) => f.type + (f.name ? ' on ' + f.name : '') + (f.reason ? ' (' + f.reason + ')' : ''));
		if (failures.length > names.length) {
			names.push(failures.length - names.length + ' more');
		}
		window.LogError('The server could not run: ' + names.join(', '));
		editor.history.removeFailed(failures.map((f) => f.id));
		signals.commandsFailed.emit();
	}

	public HandleRealmUpdate(payload: any) {
		editor.UpdateGameObjectRealm(payload.guid, payload.realm);
	}

	public SendEvent(eventName: string, param?: any) {
		if (editor.debug) {
			this.emulator.ReceiveEvent(eventName, param);
		} else {
			WebUI.Call('DispatchEventLocal', 'MapEditor:' + eventName, JSON.stringify(param));
		}
	}

	public SendMessage(message: any) {
		if (message == null) {
			console.log('NIL?!');
		}
		const scope = this;
		// If we're not sending an array of commands, make us send an array of commands.

		message.sender = editor.playerName;

		if (this.paused) {
			this.queued.messages.push(message);
		} else {
			// Sending this individual command as an array of commands
			this.SendMessages([message]);
		}
	}

	public SendMessages(messages: any[]) {
		if (messages.length === 0) {
			return;
		}
		const scope = this;
		if (editor.debug) {
			// window.Log(LOGLEVEL.VERBOSE, 'OUT: ');
			// window.Log(LOGLEVEL.VERBOSE, messages);
			scope.emulator.ReceiveMessage(messages);
		} else {
			WebUI.Call('DispatchEventLocal', 'MapEditor:ReceiveMessage', JSON.stringify(messages));
		}
	}

	// Functions called from VEXT

	public WebUpdateBatch(updates: any[]) {
		// console.log('[VEXT] WebUpdateBatch');
		// console.log(JSON.stringify(updates));
		// A path is a method of this class or, failing that, an entry of `messages` (VehiclePartResult,
		// SetProjectData, BundleStatus... are only there). Each update runs on its own: one that throws
		// must not drop the rest of the batch.
		mergeSpawns(updates).forEach((obj: any) => {
			const handler = (this as any)[obj.path] || this.messages[obj.path];
			if (typeof handler !== 'function') {
				window.LogError('No handler for the update ' + obj.path);
				return;
			}
			try {
				handler.call(this, obj.payload);
			} catch (e) {
				window.LogError('Update ' + obj.path + ' failed: ' + e);
			}
		});
	}

	public HandleMessage(messageRaw: any) {
		let message: any;
		let emulator = false;
		if (messageRaw === null) {
			return;
		}
		if (typeof messageRaw === 'object') {
			message = messageRaw;
			emulator = true;
		} else {
			window.Log(LOGLEVEL.VERBOSE, 'Parsing message');
			window.Log(LOGLEVEL.VERBOSE, messageRaw);
			message = JSON.parse(messageRaw);
			console.log(message.type);
		}
		if (this.messages[message.type] === undefined) {
			window.LogError('Failed to call a null message signal: ' + message.type);
			return;
		}
		this.messages[message.type](message.payload);
		editor.threeManager.setPendingRender();
	}

	public SetPlayerName(name: string) {
		editor.setPlayerName(name);
	}

	public SetRaycastPosition(pos: IVec3) {
		editor.setRaycastPosition(Vec3.setFromTable(pos));
	}

	public SetScreenToWorldPosition(message: SetScreenToWorldTransformMessage) {
		const position = Vec3.setFromTable(message.position);
		editor.setScreenToWorldPosition(position);
		editor.threeManager.assetDrag.onRayPosition(position.clone(), message.id);
		editor.threeManager.miniBrush.onRayPosition(position.clone(), message.id);
	}

	public UpdateCameraTransform(transform: ILinearTransform) {
		editor.threeManager.updateCameraTransform(transform);
	}

	public LoadLevel(levelRaw: string) {
		const levelData = JSON.parse(levelRaw);
		editor.gameContext.loadLevel(levelData);
	}

	public RegisterBlueprints(blueprintsRaw: string) {
		// const blueprints = JSON.parse(blueprintsRaw);
		// this.receivedBlueprints.push(blueprints);
		editor.blueprintManager.RegisterBlueprints(blueprintsRaw);
	}

	public MouseEnabled() {
		editor.threeManager.mouseEnabled();
	}

	public SetProjectHeaders(headers: any) {
		signals.setProjectHeaders.emit(headers);
	}

	public SetCurrentProjectHeader(header: any) {
		signals.setCurrentProjectHeader.emit(header);
	}

	public ProjectImportFinished(msg: string) {
		signals.projectImportFinished.emit(msg);
	}

	public RealityModImportProgress(msg: string) {
		signals.realityModImportProgress.emit(msg);
	}

	/**
	 * The blueprint layer of one blueprint changed (Apply / Revert to Vanilla on any client): the
	 * client ext forwards the server's MapEditor:BlueprintOverrides here. Every LIVE instance of
	 * that blueprint takes the new set; before this only a new spawn's transfer data carried it,
	 * so the applied instance showed nothing after Apply. An empty Lua table arrives as [] or {}.
	 */
	public SetBlueprintOverrides(payload: any) {
		if (!payload || payload.guid === undefined) {
			return;
		}
		const bpGuid = String(payload.guid).toUpperCase();
		// [] is how an empty Lua table encodes; a map is keyed by path exactly as the transfer data is.
		const raw = payload.overrides || {};
		for (const gameObject of editor.gameObjects.values()) {
			const ref = gameObject && gameObject.blueprintCtrRef;
			if (!ref || String(ref.instanceGuid).toUpperCase() !== bpGuid) {
				continue;
			}
			gameObject.setBlueprintOverrides(raw);
		}
	}

	/** Prefab tags the server gave existing objects (the source objects of a Save). */
	public SetPrefabTags(tags: any) {
		const list: any[] = Array.isArray(tags) ? tags : Object.values(tags || {});
		for (const tag of list) {
			if (!tag || tag.guid === undefined) {
				continue;
			}
			const want = String(tag.guid).toUpperCase();
			for (const gameObject of editor.gameObjects.values()) {
				if (gameObject && String(gameObject.guid).toUpperCase() === want) {
					gameObject.prefab = tag.prefab;
					break;
				}
			}
		}
		// The Prefabs window re-reads the selection's tags when the list arrives (SetPrefabs follows).
	}

	/** The ext's prefab list (MapEditorClient:ReceivePrefabs -> WebUpdater 'SetPrefabs'). */
	public SetPrefabs(prefabs: any) {
		signals.setPrefabs.emit(Array.isArray(prefabs) ? prefabs : Object.values(prefabs || {}));
	}

	/** Asset recipes from the ext (AssetFactory:OnAssets -> 'SetAssets'): { recipes, removed }. */
	public SetAssets(payload: any) {
		const list = (v: any) => (Array.isArray(v) ? v : Object.values(v || {}));
		signals.setAssets.emit({
			recipes: list(payload && payload.recipes),
			removed: list(payload && payload.removed)
		});
	}

	/** The server's answer to one asset operation (MapEditorClient:AssetResult). */
	public AssetResult(result: any) {
		signals.assetResult.emit({ ok: !!(result && result.ok), result: result ? result.result : undefined });
	}

	/** Editor knobs from the ext (Editor:InitializeUIData). An empty Lua table arrives as {} -- normalise. */
	public SetEditorConfig(config: any) {
		const allowed = config && config.componentAddAllowed;
		const list: string[] = Array.isArray(allowed) ? allowed.map(String) : Object.values(allowed || {}).map(String);
		editor.config.componentAddAllowed = list;
		editor.config.componentAddUnrestricted = !!(config && config.componentAddUnrestricted);
		const assetAllowed = config && config.assetMemberAllowed;
		editor.config.assetMemberAllowed = Array.isArray(assetAllowed)
			? assetAllowed.map(String)
			: Object.values(assetAllowed || {}).map(String);
		signals.setEditorConfig.emit({
			componentAddAllowed: list,
			componentAddUnrestricted: editor.config.componentAddUnrestricted,
			assetMemberAllowed: editor.config.assetMemberAllowed
		});
	}

	SetProjectData(projectDataJSON: any) {
		signals.setProjectData.emit(projectDataJSON);
	}

	public EditorModeChanged(mode: EDITOR_MODE) {
		let view = VIEW.LOADING;
		switch (mode) {
			case EDITOR_MODE.LOADING:
				view = VIEW.LOADING;
				break;
			case EDITOR_MODE.EDITOR:
				view = VIEW.EDITOR;
				break;
			case EDITOR_MODE.PLAYING:
				view = VIEW.PLAYING;
				break;
			case EDITOR_MODE.FREECAM:
				view = VIEW.FREECAM;
				break;
		}

		signals.setActiveView.emit(view);
	}

	// Terrain mode, from the client Lua (ext/Client/TerrainBrush.lua through WebUpdater).

	/** A stroke the in-game brush finished painting: make it one undoable command. */
	public TerrainStrokeFinished(stroke: any) {
		editor.terrainBrush.onStrokeFinished(stroke);
	}

	/** The server's whole terrain layer (join, project load). */
	public SetTerrainLayer(strokes: any) {
		editor.terrainBrush.setLayer(strokes);
	}

	/** Whether terrain edits take on this level, on the client and the server. */
	public TerrainStatus(status: any) {
		editor.terrainBrush.onStatus(status);
	}

	/** A click the client refused to paint: this game or the server can no longer change its terrain. */
	public TerrainPaintRefused() {
		editor.terrainBrush.onPaintRefused();
	}

	/** Answer to MapEditor:TerrainReport (tests / support). */
	public TerrainReport(report: any) {
		editor.terrainBrush.onReport(report);
	}

	/** Answer to MapEditor:TerrainProbe: the client's own physics heights (tests / support). */
	public TerrainProbeResult(result: any) {
		(window as any).__terrainProbe = result;
	}

	public SetLoadingInfo(info: string) {
		signals.setLoadingInfo.emit(info);
	}
}
