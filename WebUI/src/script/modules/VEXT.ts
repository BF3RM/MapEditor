import type { VEXTemulator } from '@/script/modules/VEXTemulator';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { signals } from '@/script/modules/Signals';
import { VextCommand } from '@/script/types/VextCommand';
import { IVec3, Vec3 } from '@/script/types/primitives/Vec3';
import { ILinearTransform } from '@/script/types/primitives/LinearTransform';
import { EDITOR_MODE, LOGLEVEL, VIEW } from '@/script/types/Enums';
import { SetScreenToWorldTransformMessage } from '@/script/messages/SetScreenToWorldTransformMessage';

type Handler = (payload: any) => void;

export type ReplyError = Error & { reply: any };

export const inEngine = typeof (window as any).WebUI !== 'undefined';

const handlers: Record<string, Handler> = {};

// Registers the handler of one path that Lua sends with WebUpdater:AddUpdate. Modules may call it on import. The
// returned function removes it.
export function on(path: string, handler: Handler) {
	handlers[path] = handler;
	return () => {
		if (handlers[path] === handler) delete handlers[path];
	};
}

// Lua encodes an empty table as {}, so a list can arrive as an object.
export function asList<T = any>(value: unknown): T[] {
	return Array.isArray(value) ? value : Object.values(value || {});
}

// Lua encodes an empty list as an object, so every list of a recipe goes through asList.
function assetRecipeOf(recipe: any) {
	const effective = recipe.effective && {
		members: asList(recipe.effective.members),
		connections: asList(recipe.effective.connections)
	};
	return {
		...recipe,
		ops: asList(recipe.ops),
		members: asList(recipe.members),
		connections: asList(recipe.connections),
		history: asList(recipe.history),
		effective
	};
}

// The one bridge between the WebUI and the client Lua. Lua sends through WebUpdater:AddUpdate(path, payload), which
// calls WebUpdateBatch. The WebUI sends through SendEvent, SendMessage and SendCommand. In a browser the emulator
// stands in for Lua on both sides.
export default class VEXTInterface {
	public paused = false;
	public executing = false;
	public doneExecuting = true;
	public queued = {
		commands: [] as VextCommand[],
		messages: [] as object[]
	};

	private commands: Record<string, any>;
	private nextRequest = 0;
	private requests = new Map<number, { resolve: (reply: any) => void; reject: (error: ReplyError) => void }>();

	constructor(public emulator: VEXTemulator | null) {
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
			SetField: signals.setEBXField.emit,
			TerrainStrokeApplied: (result: CommandActionResult) => editor.terrainBrush.onStrokeApplied(result.raw),
			TerrainStrokeReverted: (result: CommandActionResult) => editor.terrainBrush.onStrokeReverted(result.raw)
		};

		Object.assign(handlers, {
			HandleResponse: (results: object[]) => this.HandleResponse(results),
			HandleRealmUpdate: (payload: any) => editor.UpdateGameObjectRealm(payload.guid, payload.realm),
			Reply: (payload: { id: number; reply: any }) => this.settle(payload.id, payload.reply),
			LoadLevel: (levelRaw: string) => editor.gameContext.loadLevel(JSON.parse(levelRaw)),
			RegisterBlueprints: (blueprintsRaw: string) => editor.blueprintManager.RegisterBlueprints(blueprintsRaw),
			MouseEnabled: () => editor.threeManager.mouseEnabled(),
			SetPlayerName: (name: string) => editor.setPlayerName(name),
			SetRaycastPosition: (position: IVec3) => editor.setRaycastPosition(Vec3.setFromTable(position)),
			SetScreenToWorldPosition: (message: SetScreenToWorldTransformMessage) =>
				editor.setScreenToWorldPosition(Vec3.setFromTable(message.position)),
			UpdateCameraTransform: (transform: ILinearTransform) =>
				editor.threeManager.updateCameraTransform(transform),
			EditorModeChanged: (mode: EDITOR_MODE) => signals.setActiveView.emit(VEXTInterface.view(mode)),
			SetLoadingInfo: signals.setLoadingInfo.emit,
			SetProjectHeaders: signals.setProjectHeaders.emit,
			SetProjectData: signals.setProjectData.emit,
			SetCurrentProjectHeader: signals.setCurrentProjectHeader.emit,
			ProjectImportFinished: signals.projectImportFinished.emit,
			MapStatus: signals.setMapStatus.emit,
			ProjectTest: signals.setProjectTest.emit,
			SetDependencies: (payload: any) => signals.setDependencies.emit(asList(payload)),
			DependencyResult: signals.dependencyResult.emit,
			SetBlueprintOverrides: (payload: any) => this.SetBlueprintOverrides(payload),
			SetPrefabTags: (tags: any) => this.SetPrefabTags(tags),
			SetPrefabs: (prefabs: any) => signals.setPrefabs.emit(asList(prefabs)),
			SetPrefab: (prefab: any) => signals.setPrefab.emit(prefab || {}),
			PrefabResult: (payload: any) => signals.prefabResult.emit(payload || {}),
			CommandRefused: (payload: any) => {
				editor.history.onCommandRefused(payload || {});
				signals.commandRefused.emit(payload || {});
			},
			SetAssets: (payload: any) =>
				signals.setAssets.emit({
					full: payload?.full === true,
					recipes: asList(payload && payload.recipes).map(assetRecipeOf),
					removed: asList(payload && payload.removed),
					types: payload?.types || {}
				}),
			SetAssetVersions: (payload: any) =>
				signals.setAssetVersions.emit({ name: payload.name, versions: asList(payload.versions) }),
			AssetResult: ({ ok, result, history }: any) => {
				if (!ok) {
					window.LogError(String(result));
					editor.history.onCommandRefused({ history, final: true });
				}
				signals.assetResult.emit({ ok, result });
			},
			VehiclePartResult: (payload: any) => signals.vehiclePartResult.emit(payload || {}),
			SetEditorConfig: (config: any) => this.SetEditorConfig(config),
			TerrainStrokeFinished: (stroke: any) => editor.terrainBrush.onStrokeFinished(stroke),
			SetTerrainLayer: (strokes: any) => editor.terrainBrush.setLayer(strokes),
			TerrainStatus: (status: any) => editor.terrainBrush.onStatus(status),
			TerrainPaintRefused: () => editor.terrainBrush.onPaintRefused(),
			TerrainReport: (report: any) => editor.terrainBrush.onReport(report),
			TerrainProbeResult: (result: any) => {
				(window as any).__terrainProbe = result;
			}
		});

		setTimeout(() => {
			signals.editor.Ready.emit(true);
			this.SendEvent('UIReady');
		}, 1);
	}

	// Lua to WebUI

	public WebUpdateBatch(updates: { path: string; payload: any }[]) {
		for (const update of updates) {
			this.Receive(update.path, update.payload);
		}
	}

	public Receive(path: string, payload?: any) {
		const handler = handlers[path];
		if (handler === undefined) {
			window.LogError('No handler for ' + path);
			return;
		}
		handler(payload);
		editor.threeManager.setPendingRender();
	}

	public HandleResponse(results: object[]) {
		this.executing = true;
		this.doneExecuting = false;
		const commandActionResults = results.map((result) => CommandActionResult.FromObject(result));

		commandActionResults.forEach((commandActionResult, index) => {
			const command = this.commands[commandActionResult.type];
			if (command === undefined) {
				window.LogError('Failed to call a null signal: ' + commandActionResult.type);
				this.executing = false;
				return;
			}
			if (index === commandActionResults.length - 1) {
				this.executing = false;
			}
			window.Log(LOGLEVEL.VERBOSE, 'In: ' + commandActionResult.type, commandActionResult.type);
			command(commandActionResult);
		});
		setTimeout(() => {
			this.doneExecuting = true;
		}, 1);
	}

	// WebUI to Lua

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
			this.SendMessages(this.queued.messages);
			this.queued.messages = [];
		}
	}

	/** The commands that `run` sends, for a message that takes them along. */
	public Collect(run: () => void): VextCommand[] {
		const { queued, paused } = this;
		const commands: VextCommand[] = [];
		this.queued = { commands, messages: [] };
		this.paused = true;
		run();
		this.queued = queued;
		this.paused = paused;
		return commands;
	}

	public SendCommand(command: VextCommand) {
		command.sender = editor.playerName;

		if (this.paused) {
			window.Log(LOGLEVEL.VERBOSE, 'Out: ' + command.type);
			this.queued.commands.push(command);
		} else {
			this.SendCommands([command]);
		}
	}

	public SendCommands(commands: VextCommand[]) {
		if (commands.length === 0) {
			return;
		}
		if (this.emulator) {
			this.emulator.Receive(commands);
		} else {
			WebUI.Call('DispatchEventLocal', 'MapEditor:SendToServer', JSON.stringify(commands));
		}
	}

	public SendMessage(message: any) {
		message.sender = editor.playerName;

		if (this.paused) {
			this.queued.messages.push(message);
		} else {
			this.SendMessages([message]);
		}
	}

	public SendMessages(messages: any[]) {
		if (messages.length === 0) {
			return;
		}
		if (this.emulator) {
			this.emulator.ReceiveMessage(messages);
		} else {
			WebUI.Call('DispatchEventLocal', 'MapEditor:ReceiveMessage', JSON.stringify(messages));
		}
	}

	public SendEvent(eventName: string, param?: any) {
		if (this.emulator) {
			this.emulator.ReceiveEvent(eventName, param);
		} else {
			WebUI.Call('DispatchEventLocal', 'MapEditor:' + eventName, JSON.stringify(param));
		}
	}

	// Sends MapEditor:<eventName> with an id. Lua answers with WebUpdater:Reply(id, reply). A reply with an error field
	// rejects, and the error keeps the whole reply. A timeout of 0 waits as long as the answer takes.
	public request<T = any>(eventName: string, args: Record<string, unknown> = {}, timeout = 15000): Promise<T> {
		const id = ++this.nextRequest;
		const reply = new Promise<T>((resolve, reject) => {
			this.requests.set(id, { resolve, reject });
			if (!timeout) return;
			setTimeout(() => {
				if (this.requests.delete(id)) {
					reject(Object.assign(new Error('The game did not answer ' + eventName), { reply: null }));
				}
			}, timeout);
		});
		this.SendEvent(eventName, { ...args, id });
		return reply;
	}

	private settle(id: number, text: any) {
		const request = this.requests.get(id);
		if (!request) {
			return;
		}
		this.requests.delete(id);
		const reply = typeof text === 'string' ? JSON.parse(text) : text;
		if (reply && reply.error) {
			request.reject(Object.assign(new Error(reply.error), { reply }));
		} else {
			request.resolve(reply);
		}
	}

	private static view(mode: EDITOR_MODE) {
		switch (mode) {
			case EDITOR_MODE.EDITOR:
				return VIEW.EDITOR;
			case EDITOR_MODE.PLAYING:
				return VIEW.PLAYING;
			case EDITOR_MODE.FREECAM:
				return VIEW.FREECAM;
			default:
				return VIEW.LOADING;
		}
	}

	// The blueprint layer of one blueprint changed on any client. Every live instance of it takes the new set, keyed
	// by path as in the transfer data.
	private SetBlueprintOverrides(payload: any) {
		if (!payload || payload.guid === undefined) {
			return;
		}
		const bpGuid = String(payload.guid).toUpperCase();
		const raw = payload.overrides || {};
		for (const gameObject of editor.gameObjects.values()) {
			const ref = gameObject && gameObject.blueprintCtrRef;
			if (!ref || String(ref.instanceGuid).toUpperCase() !== bpGuid) {
				continue;
			}
			gameObject.setBlueprintOverrides(raw);
		}
	}

	// Prefab tags the server gave existing objects (the source objects of a Save). The Prefabs window re-reads the
	// selection's tags when the list arrives with SetPrefabs.
	private SetPrefabTags(tags: any) {
		for (const tag of asList(tags)) {
			if (!tag || tag.guid === undefined) {
				continue;
			}
			const gameObject = editor.getGameObjectByGuidStr(String(tag.guid));
			if (gameObject) gameObject.prefab = tag.prefab;
		}
	}

	private SetEditorConfig(config: any) {
		editor.config.componentAddAllowed = asList(config && config.componentAddAllowed).map(String);
		editor.config.componentAddUnrestricted = !!(config && config.componentAddUnrestricted);
		editor.config.componentAddDefaultRealm = (config && config.componentAddDefaultRealm) || {};
		editor.config.assetMemberAllowed = asList(config && config.assetMemberAllowed).map(String);
		signals.setEditorConfig.emit({
			componentAddAllowed: editor.config.componentAddAllowed,
			componentAddUnrestricted: editor.config.componentAddUnrestricted,
			assetMemberAllowed: editor.config.assetMemberAllowed
		});
	}
}
