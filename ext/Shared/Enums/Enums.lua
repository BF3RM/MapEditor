---@class CameraMode
CameraMode = {
	FirstPerson = 1,
	FreeCam = 2,
	Orbital = 3,
	Editor = 4
}

---@class RaycastType
RaycastType = {
	Camera = 1,
	Mouse = 2
}

---@class GameObjectOriginType
GameObjectOriginType = {
	Vanilla = 1,
	Custom = 2,
	CustomChild = 3,
	NoHavok = 4
}

---@class EditorMode
EditorMode = {
	Loading = 1,
	Editor = 2,
	Playing = 3,
	FreeCam = 4
}

---@class ProjectLoadingState
ProjectLoadingState = {
	Loaded = 1,
	PendingLevelLoad = 2,
	PendingProjectLoad = 3,
}

---Command Action Response Type
---@class CARResponseType
CARResponseType = {
	Success = 1,
	Failure = 2,
	Queue = 3
}

---@class CommandActionType
CommandActionType = {
	SpawnGameObjectCommand = "SpawnGameObjectCommand",
	DeleteGameObjectCommand = "DeleteGameObjectCommand",
	UndeleteGameObjectCommand = "UndeleteGameObjectCommand",
	SetTransformCommand = "SetTransformCommand",
	SelectGameObjectCommand = "SelectGameObjectCommand",
	EnableGameObjectCommand = "EnableGameObjectCommand",
	DisableGameObjectCommand = "DisableGameObjectCommand",
	SetSelectableCommand = "SetSelectableCommand",
	SetVariationCommand = "SetVariationCommand",
	SetEBXFieldCommand = "SetEBXFieldCommand",
	SetObjectNameCommand = "SetObjectNameCommand",
	ApplyTerrainStrokeCommand = "ApplyTerrainStrokeCommand",
	RevertTerrainStrokeCommand = "RevertTerrainStrokeCommand",
	ApplyBlueprintOverridesCommand = "ApplyBlueprintOverridesCommand",
}

---@class CARType
CARType = {
	SpawnedGameObject = "SpawnedGameObject",
	DeletedGameObject = "DeletedGameObject",
	UndeletedGameObject = "UndeletedGameObject",
	EnabledGameObject = "EnabledGameObject",
	DisabledGameObject = "DisabledGameObject",
	SetSelectable = "SetSelectable",
	SelectedGameObject = "SelectedGameObject",
	SetTransform = "SetTransform",
	SetVariation = "SetVariation",
	SetObjectName = "SetObjectName",
	SetField = "SetField",
	TerrainStrokeApplied = "TerrainStrokeApplied",
	TerrainStrokeReverted = "TerrainStrokeReverted"
}

---@class CoroutineState
CoroutineState = {
	Scheduled = "scheduled",
	Suspended = "suspended",
	Running = "running",
	Dead = "dead"
}
