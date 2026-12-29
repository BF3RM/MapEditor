---@class MapEditorShared
MapEditorShared = class 'MapEditorShared'

require "__shared/Config"
require "__shared/Util/LoadProfile"   -- first after Config: it wraps Events/Hooks for every module below
require "__shared/Util/Logger"

-- In front of the modules, which forget at this event what the level has.
if SharedUtils:IsServerModule() then
	Events:Subscribe('Level:Destroy', function()
		ProjectManager:SaveUnsavedCopy()
	end)
end

-- require "__shared/Util/Coroutiner"
require "__shared/Util/Util"
require "__shared/Util/DataContainerExt"
require "__shared/FastLoad"
require "__shared/FBSettingsManager"
require "__shared/Modules/GraphTypes"
require "__shared/Modules/EBXManager"
require "__shared/Modules/VehicleBuses"
require "__shared/Modules/GameObjectManager"
require "__shared/Modules/BlueprintRecords"
require "__shared/Modules/Placeholders"
require "__shared/Modules/ReplicatedEntities"
require "__shared/Modules/VehicleOwners"
require "__shared/Modules/VehiclePreview"
require "__shared/Modules/ProjectDependencies"
require "__shared/Modules/RegisteredCopies"
require "__shared/Modules/StagedBundles"
require "__shared/Modules/MotionSounds"
require "__shared/ProjectLevel"
require "__shared/Modules/TerrainEdits"
require "__shared/Modules/CommandActions"
require "__shared/Modules/InstanceParser"
require "__shared/Modules/ObjectVariations"
require "__shared/Modules/AssetFactory"
require "__shared/Modules/AssetParts"
require "__shared/Modules/NetworkedPrefabs"
require "__shared/Modules/PrivateSurfaces"
require "__shared/Enums/Enums"
require "__shared/GameData/GameModes"
require "__shared/GameData/Maps"
require "__shared/GameData/SuperBundles"
require "__shared/GameData/Bundles"
require "__shared/GameData/Blueprints"
require "__shared/EditorCommon"
require "__shared/Types/AABB"
require "__shared/Types/PlaceholderEntity"
require "__shared/Types/ReplicatedSpatialEntity"
require "__shared/Types/CtrRef"
require "__shared/Types/CommandActionResult"
require "__shared/Types/GameEntity"
require "__shared/Types/GameEntityTransferData"
require "__shared/Types/GameObject"
require "__shared/Types/GameObjectTransferData"
require "__shared/Types/GameObjectParentData"
require "__shared/Types/GameObjectSaveData"
require "__shared/Patches/Patches"
require "__shared/Util/Timer"

---@type Logger
local m_Logger = Logger("MapEditorShared", false)

function MapEditorShared:__init()
	m_Logger:Write("Initializing MapEditorShared")
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Extension:Unloading', self, self.OnExtensionUnloading)
end

function MapEditorShared:OnEngineUpdate(p_Delta, p_SimulationDelta)
	Timer:OnEngineUpdate(p_Delta, p_SimulationDelta)
end

function MapEditorShared:OnLevelDestroy()
	Timer:OnResetData()
	InstanceParser:OnLevelDestroy()
end

---@param p_LevelName string
---@param p_GameMode string
---@param p_IsDedicatedServer boolean
function MapEditorShared:OnLoadResources(p_LevelName, p_GameMode, p_IsDedicatedServer)
	FastLoad:OnLoadResources(p_LevelName, p_GameMode, p_IsDedicatedServer)
end

---@param p_LevelName string
---@param p_GameMode string
function MapEditorShared:OnLevelLoaded(p_LevelName, p_GameMode)
	FastLoad:OnLevelLoaded(p_LevelName, p_GameMode)
	InstanceParser.m_IsLevelLoaded = true
end

function MapEditorShared:OnExtensionUnloading()
	FastLoad:OnExtensionUnloading()
end

return MapEditorShared()
