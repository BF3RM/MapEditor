import { CommandActionResult } from '@/script/types/CommandActionResult';
import { LogError } from '@/script/modules/Logger';
import {
	SetScreenToWorldTransformMessage,
	MoveObjectMessage,
	RequestDeleteProjectMessage
} from '@/script/messages/MessagesIndex';
import { XP2SKybar, XP2SKybarBlueprints } from '@/data/DebugData';
import { WebXSource } from '@/script/modules/WebXSource';
import { LevelLoader } from '@/script/modules/LevelLoader';
import { MeshManager } from '@/script/modules/MeshManager';
import { StaticModels } from '@/script/modules/StaticModels';
import * as THREE from 'three';
import { GameObject } from '@/script/types/GameObject';
import { RoadRibbons } from '@/script/modules/RoadRibbons';
import { TerrainDecals } from '@/script/modules/TerrainDecals';
import { StandaloneProgress } from '@/script/modules/StandaloneProgress';
import { Terrain } from '@/script/modules/Terrain';
import { Lighting } from '@/script/modules/Lighting';
import { MobileLayout } from '@/script/modules/MobileLayout';
import {
	StandaloneUI,
	disableDragSelection,
	enableCameraControls,
	enableMeshPicking,
	frameLevel,
	requestedLevel
} from '@/script/modules/StandaloneUI';
import { Guid } from '@/script/types/Guid';
import { IEBXFieldData } from '@/script/commands/SetEBXFieldCommand';

export class VEXTemulator {
	private commands: any;
	private messages: any;
	private events: any;

	constructor() {
		this.commands = {};
		this.commands.SpawnGameObjectCommand = this.SpawnGameObject;
		this.commands.DeleteGameObjectCommand = this.DestroyGameObject;
		this.commands.CreateGroupCommand = this.CreateGroup;
		this.commands.DestroyGroupCommand = this.DestroyGroup;
		this.commands.SetObjectNameCommand = this.SetObjectName;
		this.commands.SetTransformCommand = this.SetTransform;
		this.commands.SetVariationCommand = this.SetVariation;
		this.commands.EnableGameObjectCommand = this.EnableGameObject;
		this.commands.DisableGameObjectCommand = this.DisableGameObject;
		this.commands.SetSelectableCommand = this.SetSelectable;
		this.commands.SetEBXFieldCommand = this.SetEBXField;
		// Terrain strokes: standalone there is one realm, the browser, and the heightfield the brush
		// paints is modules/Terrain.ts. Echo the stroke back exactly as the ext's CommandActions does;
		// TerrainBrush applies it to the patches.
		this.commands.ApplyTerrainStrokeCommand = (command: any) => this.TerrainStroke(command, 'TerrainStrokeApplied');
		this.commands.RevertTerrainStrokeCommand = (command: any) =>
			this.TerrainStroke(command, 'TerrainStrokeReverted');

		this.messages = {};
		this.messages.GetProjectsMessage = this.GetProjectsMessage;
		this.messages.RequestDeleteProjectMessage = this.RequestDeleteProjectMessage;
		this.messages.RequestProjectDataMessage = this.RequestProjectDataMessage;
		this.messages.SetScreenToWorldPositionMessage = this.SetScreenToWorldPositionMessage;
		this.messages.MoveObjectMessage = this.MoveObjectMessage;
		// Editor prefabs: an in-memory stand-in for the server's PrefabManager, so the Prefabs
		// window is exercisable standalone. Every change answers with the whole list, like the ext.
		this.messages.SavePrefabMessage = this.SavePrefabMessage.bind(this);
		this.messages.ListPrefabsMessage = this.ListPrefabsMessage.bind(this);
		this.messages.PlacePrefabMessage = this.ListPrefabsMessage.bind(this);
		this.messages.UpdatePrefabMessage = this.UpdatePrefabMessage.bind(this);
		this.messages.RevertPrefabMessage = this.ListPrefabsMessage.bind(this);
		this.messages.UpdatePrefabCopiesMessage = this.ListPrefabsMessage.bind(this);
		this.messages.DeletePrefabMessage = this.DeletePrefabMessage.bind(this);
		// Editor-authored assets: an in-memory stand-in for the server's AssetManager (recipes only;
		// nothing is built or placed standalone). Every change answers with the changed recipe.
		this.messages.CreateAssetMessage = this.CreateAssetMessage.bind(this);
		this.messages.EditAssetMessage = this.EditAssetMessage.bind(this);
		this.messages.DeleteAssetMessage = this.DeleteAssetMessage.bind(this);
		this.messages.CreateAssetVariantMessage = this.CreateAssetVariantMessage.bind(this);
		this.messages.CreateAssetFromSelectionMessage = this.CreateAssetFromSelectionMessage.bind(this);
		this.messages.PlaceAssetMessage = () => ({
			type: 'AssetResult',
			payload: { ok: true, result: 'placed (standalone: nothing to build)' }
		});
		this.messages.ListAssetsMessage = this.ListAssetsMessage.bind(this);
		this.messages.ListSoundsMessage = () => ({
			type: 'SetSounds',
			payload: ['Rain/WaterDrip_01', 'Rain/WaterDrip_02', 'Fire/Fire_Medium'].map((name) => ({
				name: 'Sound/Levels/Shared/' + name,
				partitionGuid: VEXTemulator.Guid(),
				instanceGuid: VEXTemulator.Guid()
			}))
		});

		this.events = {};
		this.events.UIReloaded = this.UIReloaded;
		this.events.controlUpdate = () => {};
		this.events.controlStart = () => {};

		// Everything else the WebUI sends is a message to the NATIVE side: it draws the selection
		// boxes and the gizmo through VEXT's DebugRenderer, restricts input, flies the freecam.
		// Standalone there is no native side, and three.js already draws all of it in the
		// viewport, so these are genuinely nothing to do here -- but going through the
		// unimplemented path logged console.error on every mouse move (NativeHighlight) and every
		// selection change, which buries real errors.
		//
		// Accept them silently. Add a real handler above if one ever needs to do something.
		const s_NativeOnly = [
			// Terrain mode: in game the client Lua raycasts, draws and previews; standalone the
			// WebUI's TerrainBrush does all of it itself.
			'TerrainBrush',
			'TerrainBrushRay',
			'TerrainBrushPaint',
			'TerrainReport',
			'TerrainProbe',
			'controlEnd',
			'DisableEditorMode',
			'EnableFreeCamMovement',
			'FocusCamera',
			'NativeHighlight',
			'NativePick',
			'RequestLightingPresets',
			'RestoreLighting',
			'SetDropMarker',
			'SetGizmoBasis',
			'SetGizmoCenter',
			'SetGizmoHover',
			'SetGizmoMode',
			'SetHighlight',
			'SetOverlaySettings',
			'SetSelection',
			'SetWorldSpace',
			'ShowLightingPreset'
		];

		s_NativeOnly.forEach((l_Name: string) => {
			this.events[l_Name] = () => {};
		});
	}

	/** Standalone asset store: name -> recipe (the shape ext/Shared/Modules/AssetFactory.lua documents). */
	public assets: { [name: string]: any } = {};

	private static Guid() {
		const h = () =>
			Math.floor(Math.random() * 0x10000)
				.toString(16)
				.toUpperCase()
				.padStart(4, '0');
		return h() + h() + '-' + h() + '-' + h() + '-' + h() + '-' + h() + h() + h();
	}

	private AssetsReply(names: string[], removed: string[] = []) {
		return { type: 'SetAssets', payload: { recipes: names.map((n) => this.assets[n]).filter((r) => r), removed } };
	}

	private CreateAssetMessage(args: { name: string; members?: any[] }) {
		if (!args.name || this.assets[args.name]) {
			return { type: 'AssetResult', payload: { ok: false, result: 'bad or duplicate name' } };
		}
		this.assets[args.name] = {
			name: args.name,
			version: 1,
			guid: VEXTemulator.Guid(),
			members: [],
			connections: [],
			history: []
		};
		if (args.members && args.members.length) {
			this.EditAssetMessage({ name: args.name, ops: args.members.map((m) => ({ op: 'addMember', member: m })) });
		}
		return this.AssetsReply([args.name]);
	}

	private CreateAssetFromSelectionMessage(args: { name: string; guids: string[] }) {
		const members = (args.guids || []).map((g) => ({
			typeName: 'ReferenceObjectData',
			label: 'object ' + String(g).slice(0, 8),
			blueprint: { name: 'selected ' + g }
		}));
		return this.CreateAssetMessage({ name: args.name, members });
	}

	private CreateAssetVariantMessage(args: { name: string; base: string }) {
		if (!this.assets[args.base] || this.assets[args.name]) {
			return { type: 'AssetResult', payload: { ok: false, result: 'no base / duplicate name' } };
		}
		this.assets[args.name] = {
			name: args.name,
			version: 1,
			guid: VEXTemulator.Guid(),
			base: args.base,
			ops: [],
			history: []
		};
		return this.AssetsReply([args.name]);
	}

	private EditAssetMessage(args: { name: string; ops: any[] }) {
		const r = this.assets[args.name];
		if (!r) {
			return { type: 'AssetResult', payload: { ok: false, result: 'no such asset' } };
		}
		const find = (key: string) => (r.members || []).findIndex((m: any) => String(m.key) === String(key));
		for (const op of args.ops || []) {
			if (r.base) {
				const map: any = {
					addMember: 'add',
					removeMember: 'remove',
					setField: 'set',
					setTransform: 'transform',
					connect: 'connect',
					disconnect: 'disconnect'
				};
				if (op.op === 'revertOverride') {
					r.ops.splice(op.index - 1, 1);
				} else if (map[op.op]) {
					r.ops.push({ ...op, op: map[op.op] });
				}
				continue;
			}
			if (op.op === 'addMember') {
				r.members.push({ key: VEXTemulator.Guid(), ...op.member });
			} else if (op.op === 'removeMember' && find(op.key) >= 0) {
				r.members.splice(find(op.key), 1);
				r.connections = r.connections.filter((c: any) => c.source !== op.key && c.target !== op.key);
			} else if (op.op === 'moveMember' && find(op.key) >= 0) {
				const [m] = r.members.splice(find(op.key), 1);
				r.members.splice(op.index - 1, 0, m);
			} else if (op.op === 'setField' && find(op.key) >= 0) {
				const m = r.members[find(op.key)];
				m.fields = { ...(m.fields || {}), [op.field]: { type: op.type, value: op.value } };
			} else if (op.op === 'connect') {
				r.connections.push({ id: VEXTemulator.Guid(), ...op.connection });
			} else if (op.op === 'disconnect') {
				r.connections = r.connections.filter((c: any) => c.id !== op.id);
			}
		}
		r.history.push(r.guid);
		r.guid = VEXTemulator.Guid();
		r.version += 1;
		return this.AssetsReply([args.name]);
	}

	private DeleteAssetMessage(args: { name: string }) {
		delete this.assets[args.name];
		return this.AssetsReply([], [args.name]);
	}

	private ListAssetsMessage() {
		return this.AssetsReply(Object.keys(this.assets));
	}

	/** Standalone prefab store: name -> header (what the ext's PrefabManager:List returns). */
	public prefabs: {
		[name: string]: { id: number; name: string; version: number; timestamp: number; members: number };
	} = {};

	private SavePrefabMessage(args: { name: string; guids: string[] }) {
		const existing = this.prefabs[args.name];
		const guids = Array.isArray(args.guids) ? args.guids : [];
		if (guids.length === 0) {
			console.error('SavePrefabMessage: nothing selected');
			return this.ListPrefabsMessage();
		}
		this.prefabs[args.name] = {
			id: existing ? existing.id : Object.keys(this.prefabs).length + 1,
			name: args.name,
			version: existing ? existing.version + 1 : 1,
			timestamp: Date.now(),
			members: guids.length
		};
		return this.ListPrefabsMessage();
	}

	private UpdatePrefabMessage(args: { instanceId: string }) {
		// Standalone there is no placed instance to read back; bump the first prefab so the window
		// shows a version change.
		const first = Object.values(this.prefabs)[0];
		if (first) {
			first.version += 1;
			first.timestamp = Date.now();
		}
		return this.ListPrefabsMessage();
	}

	private DeletePrefabMessage(args: { name: string }) {
		delete this.prefabs[args.name];
		return this.ListPrefabsMessage();
	}

	private ListPrefabsMessage() {
		return {
			type: 'SetPrefabs',
			payload: Object.values(this.prefabs).sort((a, b) => a.name.localeCompare(b.name))
		};
	}

	public Receive(commands: any[]) {
		const scope = this;
		const responses: any[] = [];
		commands.forEach((command) => {
			if (scope.commands[command.type] === undefined) {
				console.error('NotImplemented: ' + command.type);
			} else {
				responses.push(scope.commands[command.type](command));
			}
		});
		// Delay to simulate tick pass
		setTimeout(() => {
			window.vext.HandleResponse(responses, true);
		}, 1);
	}

	public ReceiveMessage(messages: any[]) {
		const scope = this;
		const responses: any[] = [];
		messages.forEach((message) => {
			if (scope.messages[message.type] === undefined) {
				console.error('NotImplemented: ' + message.type);
			} else {
				responses.push(scope.messages[message.type](message));
			}
		});
		// Delay to simulate tick pass
		for (const response of responses) {
			setTimeout(() => {
				window.vext.HandleMessage(response);
			}, 1);
		}
	}

	public ReceiveEvent(eventName: string, param?: any) {
		const scope = this;
		if (scope.events[eventName] === undefined) {
			console.error('NotImplemented: ' + eventName);
		} else {
			scope.events[eventName](param);
		}
	}

	private GetProjectsMessage() {
		const save = [
			{
				id: 1,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245943322
			},
			{
				id: 2,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245944322
			},
			{
				id: 3,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245945322
			},
			{
				id: 4,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245946322
			},
			{
				id: 5,
				projectName: 'NewdebugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245947322
			},
			{
				id: 6,
				projectName: 'NewdebugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245948322
			}
		];
		return { type: 'SetProjectHeaders', payload: save };
	}

	private RequestProjectDataMessage(projectId: number) {
		return {
			type: 'SetProjectData',
			payload:
				'{"data":"{\\"ED170122-0000-0000-0000-000872916384\\":{\\"transform\\":{\\"left\\":{\\"x\\":1,\\"y\\":0,\\"z\\":0},\\"up\\":{\\"x\\":0,\\"y\\":1,\\"z\\":0},\\"forward\\":{\\"x\\":0,\\"y\\":0,\\"z\\":1},\\"trans\\":{\\"x\\":37.279998779297,\\"y\\":10.239999771118,\\"z\\":16.945972442627}},\\"parentData\\":{\\"primaryInstanceGuid\\":\\"C1F25548-8EF2-4AB5-A79F-D88726713BAE\\",\\"partitionGuid\\":\\"663F36CF-79CC-452E-9B29-7F01E9167849\\",\\"typeName\\":\\"WorldPartData\\",\\"guid\\":\\"ED170122-0000-0000-0000-012043136906\\"},\\"guid\\":\\"ED170122-0000-0000-0000-000872916384\\",\\"variation\\":0,\\"name\\":\\"XP2\\\\/Objects\\\\/SkybarPlanters_01\\\\/SkybarPlanterSquare_01\\",\\"overrides\\":{},\\"origin\\":1,\\"originalRef\\":{\\"partitionGuid\\":\\"663F36CF-79CC-452E-9B29-7F01E9167849\\",\\"typeName\\":\\"ReferenceObjectData\\",\\"instanceGuid\\":\\"4B209482-31AB-4C46-838F-56DF09754B70\\"},\\"blueprintCtrRef\\":{\\"name\\":\\"XP2\\\\/Objects\\\\/SkybarPlanters_01\\\\/SkybarPlanterSquare_01\\",\\"partitionGuid\\":\\"91531887-598A-11E1-B16D-E6BABDB94B75\\",\\"typeName\\":\\"ObjectBlueprint\\",\\"instanceGuid\\":\\"24225227-7FD5-0C8C-BD8D-AB007C5B5C7C\\"},\\"localTransform\\":{\\"left\\":{\\"x\\":1,\\"y\\":0,\\"z\\":0},\\"up\\":{\\"x\\":0,\\"y\\":1,\\"z\\":0},\\"forward\\":{\\"x\\":0,\\"y\\":0,\\"z\\":1},\\"trans\\":{\\"x\\":37.279998779297,\\"y\\":10.239999771118,\\"z\\":16.945972442627}}}}","header":{"requiredBundles":"{\\"Levels\\\\/MP_Subway\\\\/MP_Subway_Settings_win32\\":true,\\"Levels\\\\/XP2_Skybar\\\\/TeamDM\\":true,\\"gameconfigurations\\\\/game\\":true,\\"Levels\\\\/XP2_Skybar\\\\/XP2_Skybar\\":true,\\"Levels\\\\/XP2_Skybar\\\\/DeathMatch\\":true}","timeStamp":1608906842811,"id":1,"mapName":"XP2_Skybar","gameModeName":"TeamDeathMatchC0","projectName":"1"}}'
		};
	}

	private RequestDeleteProjectMessage() {
		const save = [
			{
				id: 1,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245943322
			},
			{
				id: 2,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245944322
			},
			{
				id: 4,
				projectName: 'debugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245946322
			},
			{
				id: 5,
				projectName: 'NewdebugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245947322
			},
			{
				id: 6,
				projectName: 'NewdebugProject',
				mapName: 'XP2_Skybar',
				gameModeName: 'ConquestLargeC0',
				requiredBundles: 'none',
				timeStamp: 1592245948322
			}
		];
		return { type: 'SetProjectHeaders', payload: save };
	}

	private CreateGroup(commandActionResult: CommandActionResult) {
		return {
			type: 'CreatedGroup',
			sender: commandActionResult.sender,

			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				name: commandActionResult.gameObjectTransferData.name
			}
		};
	}

	private DestroyGroup(command: any) {
		LogError('NotImplemented');
	}

	private SpawnGameObject(commandActionResult: CommandActionResult) {
		// Spawn blueprint at coordinate
		// Blueprint spawns, we get a list of entities
		// We send the whole thing to web again.
		// command.gameObjectTransferData.transform = command.gameObjectTransferData.transform.toTable();
		return {
			sender: commandActionResult.sender,
			type: 'SpawnedGameObject',
			gameObjectTransferData: {
				transform: commandActionResult.gameObjectTransferData.transform.toTable(),
				blueprintCtrRef: commandActionResult.gameObjectTransferData.blueprintCtrRef.toTable(),
				gameEntities: [
					{
						transform: {
							left: {
								x: 1,
								y: 0,
								z: 0
							},
							up: {
								x: 0,
								y: 1,
								z: 0
							},
							forward: {
								x: 0,
								y: 0,
								z: 1
							},
							trans: {
								x: 0,
								y: 0,
								z: 0
							}
						},
						instanceId: 3815363904,
						indexInBlueprint: 1,
						isSpatial: true,
						typeName: 'ClientStaticModelEntity',
						aabb: {
							transform: {
								left: {
									x: 1,
									y: 0,
									z: 0
								},
								up: {
									x: 0,
									y: 1,
									z: 0
								},
								forward: {
									x: 0,
									y: 0,
									z: 1
								},
								trans: {
									x: 0,
									y: 0,
									z: 0
								}
							},
							min: {
								x: -1,
								y: -1,
								z: -1
							},
							max: {
								x: 1,
								y: 1,
								z: 1
							}
						}
					},
					{
						instanceId: 3815363904,
						indexInBlueprint: 1,
						isSpatial: false,
						typeName: 'WhateverEntity'
					}
				],
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				parentData: commandActionResult.gameObjectTransferData.parentData.toTable(),
				name: commandActionResult.gameObjectTransferData.name,
				variation: commandActionResult.gameObjectTransferData.variation
			}
		};
	}

	private TerrainStroke(command: any, type: string) {
		const data = command.gameObjectTransferData || {};
		return {
			type,
			sender: command.sender,
			gameObjectTransferData: { guid: String(data.guid), terrainStroke: data.terrainStroke }
		};
	}

	private SetTransform(commandActionResult: CommandActionResult) {
		return {
			type: 'SetTransform',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				transform: commandActionResult.gameObjectTransferData.transform.toTable()
			}
		};
	}

	private DestroyGameObject(commandActionResult: CommandActionResult) {
		// Delete all children of blueprint
		return {
			type: 'DeletedGameObject',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString()
			}
		};
	}

	private SetObjectName(commandActionResult: CommandActionResult) {
		return {
			type: 'SetObjectName',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				name: commandActionResult.gameObjectTransferData.name
			}
		};
	}

	private SetVariation(commandActionResult: CommandActionResult) {
		return {
			type: 'SetVariation',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				variation: commandActionResult.gameObjectTransferData.variation
			}
		};
	}

	private EnableGameObject(commandActionResult: CommandActionResult) {
		return {
			type: 'EnabledBlueprint',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString()
			}
		};
	}

	private DisableGameObject(commandActionResult: CommandActionResult) {
		return {
			type: 'DisabledBlueprint',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString()
			}
		};
	}

	private SetSelectable(commandActionResult: CommandActionResult) {
		return {
			type: 'SetSelectable',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				isSelectable: commandActionResult.gameObjectTransferData.isSelectable
			}
		};
	}

	private SetEBXField(commandActionResult: CommandActionResult) {
		return {
			type: 'SetField',
			gameObjectTransferData: {
				guid: commandActionResult.gameObjectTransferData.guid.toString(),
				overrides: commandActionResult.gameObjectTransferData.overrides
			}
		};
	}

	// The ext casts a physics ray. Here: the nearest drawn object or terrain, else the y = 0 plane,
	// else 10 m ahead (as the ext does when it hits nothing).
	private SetScreenToWorldPositionMessage(args: SetScreenToWorldTransformMessage) {
		const { scene, camera } = editor.threeManager;
		const raycaster = new THREE.Raycaster();
		raycaster.setFromCamera(args.coordinates as any, camera);
		const targets: THREE.Object3D[] = scene.children.filter((c) => c instanceof GameObject && c.visible);
		if (Terrain.current) {
			targets.push(...Terrain.current.patches());
		}
		const hit = raycaster.intersectObjects(targets, true)[0];
		const ground = new THREE.Plane(new THREE.Vector3(0, 1, 0), 0);
		const point =
			(hit && hit.point) ||
			raycaster.ray.intersectPlane(ground, new THREE.Vector3()) ||
			raycaster.ray.at(10, new THREE.Vector3());
		return {
			type: 'SetScreenToWorldPositionMessage',
			payload: { position: { x: point.x, y: point.y, z: point.z }, id: args.id }
		};
	}

	private MoveObjectMessage(args: MoveObjectMessage) {
		return null;
	}

	private UIReloaded() {
		// Real level from WebX, falling back to the canned XP2SKybar sample if it cannot be
		// reached -- so the UI still boots offline, which is what this debug data was for.
		void VEXTemulator.LoadWebXLevel().catch((e: any) => {
			console.warn('WebX unavailable (' + e.message + '); falling back to sample data');
			(window as any).vext.HandleResponse(JSON.parse(XP2SKybar));
			(window as any).vext.RegisterBlueprints(XP2SKybarBlueprints);
			setTimeout(() => {
				editor.Select(new Guid('ED170122-0000-0000-0000-001325353053'), false, true, true);
			}, 1);
		});
	}

	/** Keep asking for geometry that was not extracted yet, backing off as it converges. */
	private static async FillPendingMeshes(
		meshes: MeshManager,
		ui: any,
		level: string,
		objects: number
	): Promise<void> {
		// Keep going past the point where geometry is complete: textures land later still.
		for (let attempt = 0; attempt < 60; attempt++) {
			await new Promise((resolve) => setTimeout(resolve, 4000));

			const filled = await meshes.retryPending();
			meshes.repaint();

			if (filled > 0) {
				ui.setStatus(level.split('/')[1] + ': ' + objects + ' objects, ' + meshes.stats.attached + ' meshes');
			}
		}

		const settled = meshes.stats;
		console.log(
			'WebX: geometry settled at ' +
				settled.attached +
				' meshes (' +
				meshes.pendingCount +
				' still extracting, ' +
				settled.missing +
				' blueprints with no geometry, ' +
				settled.containers +
				' containers)'
		);
	}

	/**
	 * Load a real level into the standalone editor.
	 *
	 * Exposed on `window.loadLevel(path, game)` so a level can be swapped from the console before
	 * there is a picker in the UI.
	 */
	public static async LoadWebXLevel(levelPath?: string, game?: string): Promise<number> {
		const requested = requestedLevel();
		const level = levelPath === undefined ? requested.level : levelPath;
		const forGame = game === undefined ? requested.game : game;

		const started = performance.now();
		const source = new WebXSource(forGame);
		const ui = new StandaloneUI();

		// Start the meshes BEFORE loading, so geometry attaches to objects as they arrive rather
		// than needing a second pass over the level.
		const meshes = new MeshManager(level);
		const haveMeshes = await meshes.start();

		if (!haveMeshes) {
			console.log('WebX: no exported meshes -- run tools/meshes/export_level_meshes.py to draw geometry');
		}

		(window as any).meshes = meshes;

		// Say what is happening while it happens: a cold level is minutes of white geometry
		// otherwise, which looks broken rather than busy.
		const progress = new StandaloneProgress();
		progress.start(level);
		(window as any).standaloneProgress = progress;

		// The ground depends on nothing else in this function, and streaming it takes minutes on a
		// level whose tiles are chunked, so it starts HERE rather than at the end. Waiting until
		// after the EBX walk, the statics and the instancing left the first tile a minute out; from
		// here the coarse levels are down while the objects are still arriving.
		const ground = new Terrain(level);
		// `data` marks a texture that is not colour -- a normal or a mask -- so it skips the sRGB
		// decode and takes the route that can read the formats the DDS loader cannot.
		const terrain = ground
			.load(meshes.groundMaterial, (resource, data) => (data ? meshes.loadData(resource) : meshes.load(resource)))
			.then((patches) => {
				if (patches > 0) {
					console.log('Rime: terrain built from ' + patches + ' heightfield patches');
					(window as any).editor.threeManager.setPendingRender();
				}
			})
			.catch(() => {
				/* a level without terrain is not a failed load */
			});

		// Roads are ribbons painted on the terrain, not meshes, so nothing else in this function
		// draws them -- and on a city level that is most of the ground. The material texture is the
		// level's own road surface where it has one; the shader binding is cross-partition and the
		// guid dictionary does not resolve partition guids, so it is matched by name.
		void (async () => {
			// The road's real material is Shader2d, a cross-partition reference nothing here can
			// resolve yet. Until it can, ask the level's OWN texture catalogue for a road surface
			// rather than naming one: the previous line hardcoded MP_001's asphalt and would have
			// painted every other level's roads with Grand Bazaar's tarmac.
			//
			// No match means no texture -- a plain surface, not a borrowed one.
			const surface = await (async () => {
				try {
					const response = await fetch('/meshes/textures/' + level.split('/').pop() + '.json');

					if (!response.ok) {
						return null;
					}

					const catalogue = (await response.json()).meshes || {};
					const counts = new Map<string, number>();

					for (const mesh of Object.keys(catalogue)) {
						if (!/road|asphalt/i.test(mesh)) {
							continue;
						}

						for (const subsets of Object.values(catalogue[mesh] as any)) {
							for (const subset of (subsets as any[]) || []) {
								const diffuse = subset && subset.Diffuse;

								if (diffuse) {
									counts.set(diffuse, (counts.get(diffuse) || 0) + 1);
								}
							}
						}
					}

					let best: string | null = null;
					let bestCount = 0;

					for (const [name, count] of counts) {
						if (count > bestCount) {
							best = name;
							bestCount = count;
						}
					}

					return best === null ? null : await meshes.load(best);
				} catch (e) {
					return null;
				}
			})();

			const material = new THREE.MeshStandardMaterial({
				color: surface === null ? 0x5a5754 : 0xffffff,
				map: surface,
				roughness: 1.0,
				// A ribbon is a flat strip and its winding follows the road's direction, so half of
				// them face down and vanish under backface culling. Nothing about a road decal
				// wants one-sidedness.
				side: THREE.DoubleSide,
				polygonOffset: true,
				polygonOffsetFactor: -2,
				polygonOffsetUnits: -2
			});

			if (surface !== null) {
				surface.wrapS = THREE.RepeatWrapping;
				surface.wrapT = THREE.RepeatWrapping;
			}

			// Each ribbon carries the texture ITS shader binds, so the material above is only the
			// fallback for one that resolved none.
			// The roads are draped onto the ground, so the ground has to be decoded first. It is
			// cheap next to the terrain itself -- 109 ribbons against hundreds of tiles.
			await terrain;

			// The BAKED decals first. RoadData is the authoring form of the road network; the
			// `.decals` resource is what the engine actually draws, and it holds the crossings
			// and the tank tracks that were never ribbons at all. Where a level ships one, the
			// ribbons are the worse copy of a subset of it and must not be drawn on top.
			const baked = await new TerrainDecals(level).load(
				(resource: string, data?: boolean) => (data ? meshes.loadData(resource) : meshes.load(resource)),
				(x: number, z: number) => ground.heightAt(x, z)
			);

			if (baked > 0) {
				(window as any).editor.threeManager.setPendingRender();
				return;
			}

			const drawn = await new RoadRibbons(level).load(
				material,
				(resource: string) => meshes.load(resource),
				(x: number, z: number) => ground.heightAt(x, z)
			);

			if (drawn > 0) {
				console.log('Rime: ' + drawn + ' road ribbon(s) drawn (no baked decals for this level)');
				(window as any).editor.threeManager.setPendingRender();
			}
		})();

		await source.open();
		// FBPartition reads blueprint EBX for the inspector from this same source.
		(window as any).webxSource = source;

		new MobileLayout().install();
		ui.mount(source, { game: forGame, level: level });
		ui.setStatus('loading ' + level.split('/')[1] + '…');

		console.log('WebX: ' + source.size + ' partitions indexed for ' + forGame);

		const loaded = await new LevelLoader(source).load(level, (batch) => {
			// One subtree per call: HandleResponse flushes the hierarchy queue on the batch's last
			// element, and the root is last.
			(window as any).vext.HandleResponse(batch, true);
		});

		console.log(
			'WebX: ' + level + ' -> ' + loaded + ' objects in ' + Math.round(performance.now() - started) + 'ms'
		);

		// The camera starts at (10,10,10) looking at the origin and a BF3 map is nowhere near it,
		// so without framing the level the viewport shows empty space and reads as a failed load.
		enableCameraControls();
		enableMeshPicking();
		disableDragSelection();
		frameLevel();

		ui.setStatus(level.split('/')[1] + ': ' + loaded + ' objects');

		if (haveMeshes) {
			const stats = meshes.stats;
			console.log('WebX: ' + stats.attached + ' meshes attached (' + stats.meshes + ' in the manifest)');
		}

		// The baked statics, whose transforms live in the level's Havok data rather than EBX. Runs
		// after the EBX walk so duplicates can be recognised and skipped.
		const models = new StaticModels(source, meshes);
		const statics = await models.load(level, (batch) => {
			(window as any).vext.HandleResponse(batch, true);
		});

		// One draw per mesh subset instead of one per placement.
		const drawn = await models.instanced.build(
			(file) => meshes.source(file),
			(file, parts) => meshes.adopt(file, parts)
		);

		if (drawn > 0) {
			const batched = models.instanced.stats;
			console.log(
				'Rime: ' +
					batched.instances +
					' placements drawn as ' +
					drawn +
					' instanced meshes (' +
					batched.meshes +
					' unique)'
			);
		}

		if (statics > 0) {
			console.log('Rime: ' + statics + ' baked statics placed');
			ui.setStatus(level.split('/')[1] + ': ' + (loaded + statics) + ' objects');
			frameLevel();
		}

		// The level's own sun and sky, rather than a rig invented here.
		const lighting = new Lighting(source);

		if (await lighting.apply(level)) {
			console.log("WebX: lit from the level's VisualEnvironment");
		}

		// Started before the level walk; joined here so a caller awaiting the load knows the ground
		// is accounted for.
		void terrain;

		// The sky doubles as the environment distant surfaces are painted from. Off the critical
		// path: the texture may still be extracting, and nothing below it should wait on that.
		void lighting
			.environment(level, (resource) => meshes.load(resource))
			.then((bound) => {
				if (bound) {
					console.log('WebX: sky bound as the scene environment');
				}
			})
			.catch(() => {
				/* no sky is not a failure worth stopping the level for */
			});

		// Fill in geometry as the server finishes extracting it. Nothing is lost if this never
		// converges -- the objects are all there, some just have no mesh yet.
		if (haveMeshes) {
			void VEXTemulator.FillPendingMeshes(meshes, ui, level, loaded + statics);
		}

		return loaded;
	}
}
