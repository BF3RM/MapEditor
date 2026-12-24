import { Signal } from 'typed-signals';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { ICommandHistory } from '@/script/types/VextCommand';
import { Guid } from '@/script/types/Guid';
import { IDependencyResult, IProjectDependency } from '@/script/messages/DependencyMessages';

import { GameObject } from '@/script/types/GameObject';
import { ILinearTransform } from '@/script/types/primitives/LinearTransform';
import { EDITOR_MODE, GIZMO_MODE, VIEW, WORLD_SPACE } from '@/script/types/Enums';
import type { Panel } from '@/script/modules/DockLayout';
import type { GameplayRow, GameplayTarget } from '@/script/modules/Gameplay';
import type { AnimationInspection } from '@/script/modules/RimeRequests';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import type { WeaponDocumentState } from '@/script/modules/WeaponDocumentState';

export interface MapStatus {
	status: 'making' | 'loading' | 'loaded' | 'error';
	message: string;
}

/** The state of File > Test Build. canReturn: the level runs the build and must reload the project. */
export interface ProjectTest {
	status: '' | 'unbuilt' | 'starting' | 'testing' | 'returning' | 'error';
	message?: string;
	canReturn?: boolean;
}

export const signals = {
	setDependencies: new Signal<(dependencies: IProjectDependency[]) => void>(),
	dependencyResult: new Signal<(result: IDependencyResult) => void>(),
	editor: {
		Initializing: new Signal(),
		Ready: new Signal()
	},

	menuRegistered: new Signal(),
	newMapRequested: new Signal(),
	mapSettingsRequested: new Signal(),
	onLog: new Signal(),

	levelLoaded: new Signal(),
	// Object actions
	windowResized: new Signal(),

	spawnBlueprintRequested: new Signal(),
	setProjectHeaders: new Signal(),
	setProjectData: new Signal(),
	projectImportFinished: new Signal(),
	setMapStatus: new Signal<(status: MapStatus) => void>(),
	setProjectTest: new Signal<(test: ProjectTest) => void>(),

	gizmoModeChanged: new Signal<(mode: GIZMO_MODE) => void>(),
	worldSpaceChanged: new Signal<(mode: WORLD_SPACE) => void>(),
	objectChanged: new Signal<(gameObject: GameObject, field: string, value: any) => void>(),

	spawnedGameObject: new Signal<(result: CommandActionResult) => void>(),
	blueprintSpawnInvoked: new Signal(),
	deletedGameObject: new Signal(),

	enabledGameObject: new Signal(),
	disabledGameObject: new Signal(),

	setEBXField: new Signal(),

	duplicateInRowRequested: new Signal(),
	createGroupRequested: new Signal(),
	createdGroup: new Signal(),
	deletedGroup: new Signal(),

	selectedGameObject: new Signal<(guid: Guid, isMultiSelection?: boolean, scrollTo?: boolean) => void>(),
	deselectedGameObject: new Signal<(guid: Guid) => void>(),
	// A plain click on an outliner row, also when the object is already selected.
	clickedInOutliner: new Signal<(object: GameObject) => void>(),
	// A right click on an object. Opens the menu of the selection at x, y.
	objectMenuRequested: new Signal<(x: number, y: number) => void>(),

	selectionGroupChanged: new Signal(),

	setTransform: new Signal(),
	folderSelected: new Signal(),
	folderFiltered: new Signal(),

	objectMoveStarted: new Signal(),
	objectMoved: new Signal(),
	objectMoveEnded: new Signal(),

	objectSelected: new Signal(),
	objectDeselected: new Signal(),

	objectAdded: new Signal(),
	objectRemoved: new Signal(),

	favoriteAdded: new Signal(),
	favoriteRemoved: new Signal(),
	favoritesChanged: new Signal(),

	setObjectName: new Signal(),
	setVariation: new Signal(),

	setScreenToWorldPosition: new Signal(),

	modalShowed: new Signal(),
	modalClosed: new Signal(),
	modalConfirmed: new Signal(),

	blueprintsRegistered: new Signal(),

	windowRegistered: new Signal(),

	historyChanged: new Signal(),
	setActiveView: new Signal<(mode: VIEW) => void>(),
	setLoadingInfo: new Signal<(info: string) => void>(),
	setCurrentProjectHeader: new Signal<(projectHeader: any) => void>(),
	saveRequested: new Signal<() => void>(),
	// Opens the Save and Reload dialog. beforeReload runs when the user confirms, before the request is sent.
	saveAndReloadRequested: new Signal<(beforeReload: () => void) => void>(),

	// Editor prefabs (ext PrefabManager): the server's list, pushed after every change.
	setPrefabs: new Signal<(prefabs: IPrefabHeader[]) => void>(),
	// One prefab definition with its members, the answer to GetPrefabMessage.
	setPrefab: new Signal<(prefab: IPrefabDefinition) => void>(),
	// The server's answer to one prefab operation, sent to the player who asked.
	prefabResult: new Signal<(result: IPrefabResult) => void>(),
	// The server refused one of this player's commands. It was not applied on any realm.
	commandRefused: new Signal<(refusal: ICommandRefusal) => void>(),
	// Editor knobs the ext pushes on UI init (component add allowlist, ...).
	setEditorConfig: new Signal<(config: IEditorConfig) => void>(),
	// Editor-authored blueprint assets (ext AssetManager): recipes pushed on join and on every change.
	setAssets: new Signal<(payload: IAssetsPayload) => void>(),
	// The versions that the library keeps of an asset, the answer to ListAssetVersionsMessage.
	setAssetVersions: new Signal<(payload: { name: string; versions: IAssetVersion[] }) => void>(),
	// The server's verdict on one asset operation.
	assetResult: new Signal<(result: { ok: boolean; result: any }) => void>(),
	// The server's answer to a vehicle-part edit or describe (ext VehiclePartManager).
	vehiclePartResult: new Signal<(result: any) => void>(),
	// Terrain mode (modules/TerrainBrush.ts): settings / painting / report changed, and the number of
	// strokes applied.
	terrainBrushChanged: new Signal<(change: any) => void>(),
	terrainLayerChanged: new Signal<(count: number) => void>(),

	// Open a dock panel or a document in it.
	openPanel: new Signal<(panel: Panel | 'reset' | 'new-details') => void>(),
	openGameplay: new Signal<(target: GameplayTarget) => void>(),
	// Opens the dialog that makes a weapon, with source picked when it is given.
	newWeapon: new Signal<(source?: GameplayRow) => void>(),
	// Shows the aiming soldier in the preview of a weapon.
	showAiming: new Signal<(document: WeaponDocumentState) => void>(),
	openDocument: new Signal<(panel: 'blueprint' | 'shader', object: GameObject) => void>(),
	openSurface: new Signal<(panel: 'material' | 'shader', surface: string, entry?: MaterialEntry) => void>(),
	openPrefab: new Signal<(name: string) => void>(),
	// Show a record of an animation report in the Game inspection.
	openAnimationRecord: new Signal<(report: AnimationInspection, id: string) => void>(),
	openVehicleParts: new Signal<(path: string) => void>(),
	// Show an asset path in the Content Browser.
	reveal: new Signal<(path: string) => void>()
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
	partitionGuid: string;
	base?: string;
	ops?: any[];
	members?: IAssetMember[];
	connections?: IAssetConnection[];
	history?: string[];
	// A variant's members and connections resolved by the client Lua (AssetFactory:Effective), or why it could not be.
	effective?: { members: IAssetMember[]; connections: IAssetConnection[] };
	effectiveError?: string;
}

export interface IAssetVersion {
	version: number;
	/** Milliseconds since 1970. */
	timestamp: number;
	author: string;
	/** What the author did. */
	change: string;
}

export interface IAssetsPayload {
	full: boolean;
	recipes: IAssetRecipe[];
	removed: string[];
	/** The default values of each type of component in the recipes. */
	types: Record<string, EBX.JSON.Instance>;
}

export interface IPrefabHeader {
	id: number;
	name: string;
	version: number;
	timestamp: number;
	members: number;
}

export interface IPrefabMember {
	member: number;
	name: string;
	blueprintCtrRef: any;
	variation: number;
	localTransform: ILinearTransform;
	overrides: { [path: string]: any };
	isEnabled: boolean;
}

export interface IPrefabDefinition {
	name: string;
	version?: number;
	timestamp?: number;
	missing?: boolean;
	data?: { members: IPrefabMember[] };
}

/**
 * `result` is the error text on failure, otherwise the new version or instance id when there is one.
 * `note` says which other uses an apply rebuilt and which it kept.
 */
export interface IPrefabResult {
	op: string;
	ok: boolean;
	result?: string | number;
	note?: string;
}

export interface ICommandRefusal {
	guid?: string;
	type: string;
	reason: string;
	history?: ICommandHistory;
}

export interface IEditorConfig {
	componentAddAllowed: string[];
	componentAddUnrestricted: boolean;
	assetMemberAllowed?: string[];
}
