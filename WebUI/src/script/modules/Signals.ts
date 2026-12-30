import { Signal } from 'typed-signals';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { Guid } from '@/script/types/Guid';

import { GameObject } from '@/script/types/GameObject';
import { EDITOR_MODE, GIZMO_MODE, VIEW, WORLD_SPACE } from '@/script/types/Enums';
import { ILoadedSound } from '@/script/modules/SoundAssets';

export const signals = {
	editor: {
		Initializing: new Signal(),
		Ready: new Signal()
	},

	menuRegistered: new Signal(),
	onLog: new Signal(),

	levelLoaded: new Signal(),
	// Object actions
	windowResized: new Signal(),

	spawnBlueprintRequested: new Signal(),
	getProjects: new Signal(),
	setProjectHeaders: new Signal(),
	setProjectData: new Signal(),
	projectImportFinished: new Signal(),
	realityModImportProgress: new Signal(),

	gizmoModeChanged: new Signal<(mode: GIZMO_MODE) => void>(),
	worldSpaceChanged: new Signal<(mode: WORLD_SPACE) => void>(),
	objectChanged: new Signal<(gameObject: GameObject, field: string, value: any) => void>(),

	spawnedGameObject: new Signal<(result: CommandActionResult) => void>(),
	blueprintSpawnInvoked: new Signal(),
	deletedGameObject: new Signal(),

	enabledGameObject: new Signal(),
	disabledGameObject: new Signal(),

	setEBXField: new Signal(),

	createGroupRequested: new Signal(),
	createdGroup: new Signal(),
	deletedGroup: new Signal(),

	selectedGameObject: new Signal<(guid: Guid, isMultiSelection?: boolean, scrollTo?: boolean) => void>(),
	deselectedGameObject: new Signal<(guid: Guid) => void>(),

	selectionGroupChanged: new Signal(),

	setTransform: new Signal(),
	folderSelected: new Signal(),
	folderFiltered: new Signal(),

	objectMoveStarted: new Signal(),
	objectMoved: new Signal(),
	objectMoveEnded: new Signal(),

	objectSelected: new Signal(),
	objectDeselected: new Signal(),

	objectFocused: new Signal(),

	objectAdded: new Signal(),
	objectRemoved: new Signal(),

	favoriteAdded: new Signal(),
	favoriteRemoved: new Signal(),
	favoritesChanged: new Signal(),

	setObjectName: new Signal(),
	setVariation: new Signal(),

	setCameraTransform: new Signal(),
	setRaycastPosition: new Signal(),
	setPlayerName: new Signal(),
	setScreenToWorldPosition: new Signal(),
	setUpdateRateMessage: new Signal(),

	modalShowed: new Signal(),
	modalClosed: new Signal(),
	modalConfirmed: new Signal(),

	blueprintsRegistered: new Signal(),

	windowRegistered: new Signal(),

	historyChanged: new Signal(),
	commandsFailed: new Signal<() => void>(),
	setActiveView: new Signal<(mode: VIEW) => void>(),
	setLoadingInfo: new Signal<(info: string) => void>(),
	setCurrentProjectHeader: new Signal<(projectHeader: any) => void>(),
	saveRequested: new Signal<() => void>(),

	// Editor prefabs (ext PrefabManager): the server's list, pushed after every change.
	setPrefabs: new Signal<(prefabs: IPrefabHeader[]) => void>(),
	// Editor knobs the ext pushes on UI init (component add allowlist, ...).
	setEditorConfig: new Signal<(config: IEditorConfig) => void>(),
	// Editor-authored blueprint assets (ext AssetManager): recipes pushed on join and on every change.
	setAssets: new Signal<(payload: IAssetsPayload) => void>(),
	// The sounds that are loaded in the level (ext InstanceParser:GetLoadedSounds).
	setSounds: new Signal<(sounds: ILoadedSound[]) => void>(),
	// The server's verdict on one asset operation.
	assetResult: new Signal<(result: { ok: boolean; result: any }) => void>(),
	// The server's answer to a vehicle-part edit or describe (ext VehiclePartManager).
	vehiclePartResult: new Signal<(result: any) => void>(),
	// Bundle Manager: the local catalog, and the server's state (ext BundleSync).
	bundleCatalog: new Signal<(catalog: any) => void>(),
	bundleStatus: new Signal<(status: any) => void>(),
	// The lighting presets of the level (ext LightingPresets), pushed after every change.
	setLightingPresets: new Signal<(presets: any) => void>(),
	// Terrain mode (modules/TerrainBrush.ts): settings / painting / report changed, and the number of
	// strokes applied.
	terrainBrushChanged: new Signal<(change: any) => void>(),
	terrainLayerChanged: new Signal<(count: number) => void>()
};

/** One member of an asset: a component (entity data) or a reference to a blueprint / another asset. */
export interface IAssetMember {
	key: string;
	typeName: string;
	label?: string;
	blueprint?: { instanceGuid?: string; partitionGuid?: string; name?: string; asset?: string };
	transform?: any;
	variation?: number;
	fields?: { [name: string]: { type: string; value: any; ref?: boolean } };
	realm?: number;
}

export interface IAssetConnection {
	id: string;
	kind: 'property' | 'link' | 'event';
	source: string;
	sourceField: string | number;
	target: string;
	targetField: string | number;
	targetType?: number;
}

/** The current version of an asset (ext/Shared/Modules/AssetFactory.lua). */
export interface IAssetRecipe {
	name: string;
	version: number;
	guid: string;
	base?: string;
	ops?: any[];
	members?: IAssetMember[];
	connections?: IAssetConnection[];
	history?: string[];
}

export interface IAssetsPayload {
	recipes: IAssetRecipe[];
	removed: string[];
}

export interface IPrefabHeader {
	id: number;
	name: string;
	version: number;
	timestamp: number;
	members: number;
}

export interface IEditorConfig {
	componentAddAllowed: string[];
	componentAddUnrestricted: boolean;
	assetMemberAllowed?: string[];
}
