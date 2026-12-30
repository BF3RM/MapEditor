import { Signal } from 'typed-signals';
import { CommandActionResult } from '@/script/types/CommandActionResult';
import { ICommandHistory } from '@/script/types/VextCommand';
import { Guid } from '@/script/types/Guid';
import { IDependencyResult, IProjectDependency } from '@/script/messages/DependencyMessages';

import { GameObject } from '@/script/types/GameObject';
import { EDITOR_MODE, GIZMO_MODE, VIEW, WORLD_SPACE } from '@/script/types/Enums';
import type { CreatedKind } from '@/script/modules/Creations';
import type { Panel } from '@/script/modules/DockLayout';
import type { GameplayRow, GameplayTarget } from '@/script/modules/Gameplay';
import type { GraphTypeTable } from '@/script/modules/GraphTypes';
import type { AnimationInspection } from '@/script/modules/RimeRequests';
import type { MaterialEntry } from '@/script/modules/SurfaceLibrary';
import type { MissingVariation } from '@/script/modules/MissingVariations';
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

/** The bake of the light of the built mod. step counts from 1 to 3. */
export interface ProjectLight {
	status: '' | 'baking' | 'success' | 'error';
	step?: number;
	message?: string;
}

/** What the loading view shows: what loads, and the present step. */
export interface LoadingInfo {
	title: string;
	step: string;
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
	setProjectLight: new Signal<(light: ProjectLight) => void>(),
	/** Shows the window of the last build. */
	buildShowRequested: new Signal<() => void>(),
	exportCopyRequested: new Signal<(instance: string) => void>(),
	buildAssetRequested: new Signal<(asset: { name: string; instance: string }) => void>(),

	gizmoChanged: new Signal(),
	gizmoModeChanged: new Signal<(mode: GIZMO_MODE) => void>(),
	worldSpaceChanged: new Signal<(mode: WORLD_SPACE) => void>(),
	objectChanged: new Signal<(gameObject: GameObject, field: string, value: any) => void>(),

	spawnedGameObject: new Signal<(result: CommandActionResult) => void>(),
	blueprintSpawnInvoked: new Signal(),
	deletedGameObject: new Signal(),

	enabledGameObject: new Signal(),
	disabledGameObject: new Signal(),

	setEBXField: new Signal(),
	/** The changes that all objects of a blueprint share. */
	setBlueprintOverrides: new Signal<() => void>(),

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
	// After a click in the level: whether it hit a model that is a fixed part of the level.
	pickedFixedPart: new Signal<(isFixed: boolean) => void>(),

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
	setLoadingInfo: new Signal<(info: LoadingInfo) => void>(),
	setCurrentProjectHeader: new Signal<(projectHeader: any) => void>(),
	saveRequested: new Signal<() => void>(),
	// Opens the Save and Reload dialog. beforeReload runs when the user confirms, before the request is sent.
	saveAndReloadRequested: new Signal<(beforeReload: () => void) => void>(),

	// The server refused one of this player's commands. It was not applied on any realm.
	commandRefused: new Signal<(refusal: ICommandRefusal) => void>(),
	// An author took objects that the level could not load out of the project, or put them back.
	setLeftOut: new Signal<(line: { reason: string; leftOut: 'kept' | 'removed' }) => void>(),
	// The objects whose variation the level does not have (modules/MissingVariations.ts). isOwn: this author brought them.
	setMissingVariations: new Signal<(groups: MissingVariation[], isOwn: boolean) => void>(),
	// The types that an author can add.
	setGraphTypes: new Signal<(table: GraphTypeTable) => void>(),
	// Editor-authored blueprint assets (ext AssetManager): recipes pushed on join and on every change.
	setAssets: new Signal<(payload: IAssetsPayload) => void>(),
	// The versions that the library keeps of an asset, the answer to ListAssetVersionsMessage.
	setAssetVersions: new Signal<(payload: { name: string; versions: IAssetVersion[] }) => void>(),
	// The server's verdict on one asset operation.
	assetResult: new Signal<(result: { ok: boolean; result: any }) => void>(),
	// Terrain mode (modules/TerrainBrush.ts): settings / painting / report changed, and the number of
	// strokes applied.
	terrainBrushChanged: new Signal<(change: any) => void>(),
	terrainLayerChanged: new Signal<(count: number) => void>(),

	// Open a dock panel or a document in it.
	openPanel: new Signal<(panel: Panel | 'reset' | 'new-details') => void>(),
	openGameplay: new Signal<(target: GameplayTarget) => void>(),
	// Opens the window that makes a new item, with source picked when it is given.
	createItem: new Signal<(kind: CreatedKind, source?: GameplayRow) => void>(),
	// Shows the aiming soldier in the preview of a weapon.
	showAiming: new Signal<(document: WeaponDocumentState) => void>(),
	openDocument: new Signal<(panel: 'blueprint' | 'shader', object: GameObject) => void>(),
	openVehicleGraph: new Signal<(vehicle: GameplayTarget) => void>(),
	openSurface: new Signal<(panel: 'material' | 'shader', surface: string, entry?: MaterialEntry) => void>(),
	openPrefab: new Signal<(name: string) => void>(),
	// Show a record of an animation report in the Game inspection.
	openAnimationRecord: new Signal<(report: AnimationInspection, id: string) => void>(),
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

export interface ICommandRefusal {
	guid?: string;
	type: string;
	reason: string;
	history?: ICommandHistory;
}
