-- Another variation, a field edit and the undo of a delete build an object anew. It must keep the name it was given
-- and stay hidden when it was. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		if p_Name == "GameObjectManager" then return p_Self end
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init(...)
		return s_Instance
	end })
	return s_Class
end

local m_Timers = {}
Timer = { Simple = function(_, _, p_Function) table.insert(m_Timers, p_Function) end }
local function Wait()
	for _, l_Function in ipairs(m_Timers) do l_Function() end
	m_Timers = {}
end

function Logger() return s_Noop end
function Guid(p_Value) return p_Value end
function GenerateTempGuid() return "temp" .. math.random(1e9) end
function CtrRef(p_Value) p_Value.GetTable = function(p_Self) return p_Self end return p_Value end
function GameObjectParentData(p_Value) return CtrRef(p_Value) end
function LinearTransform(p_Value) return p_Value end
debug.setmetatable(0, { __index = { Clone = function(p_Value) return p_Value end } }) -- a transform is a number here
function ToLocal(p_World, p_Parent) return p_World - p_Parent end
function GetLength() return 0 end
Events, NetEvents, ShellPool, VehiclePreview, LevelInjector = s_Noop, s_Noop, s_Noop, s_Noop, s_Noop
EMPTY_GUID, PREVIEW_GUID, HAVOK_GUID = "empty", "preview", "havok"
Realm, ME_CONFIG = {}, { DEV_HOOK_READS = false }
UpdatePass = { UpdatePass_PreSim = 1 }
SharedUtils = { IsServerModule = function() return true end, IsClientModule = function() return false end, GetTimeMS = function() return 1 end }
InstanceParser = { GetPartition = function() return "PARTITION" end }
AssetFactory = { IsAssetGuid = function() return false end }
dofile("ext/Shared/Enums/Enums.lua")
function SanitizeEnum(p_Enum) return p_Enum end
dofile("ext/Shared/Types/EditorEntity.lua")
dofile("ext/Shared/Types/GameObject.lua")
dofile("ext/Shared/Modules/GameObjectManager.lua")
dofile("ext/Shared/Modules/CommandActions.lua")
local GOM = GameObjectManager
GOM:RegisterVars()
GOM.ReplicateSpatialEntities = function() end

-- The engine: a new entity is visible from the Enable that the editor sends it.
local BLUEPRINT = { instanceGuid = "BLUEPRINT", partitionGuid = "PARTITION", name = "Objects/Lamp", typeInfo = { name = "ObjectBlueprint" }, needNetworkId = false }
BLUEPRINT.Is = function() return false end
function ObjectBlueprint(p_Value) return p_Value end
function EntityCreationParams() return {} end
ResourceManager = { FindInstanceByGuid = function() return BLUEPRINT end }
local m_Entity, m_Ids = nil, 0
EntityManager = { CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
	local s_Bus
	GOM:OnEntityCreateFromBlueprint({ Call = function()
		m_Ids = m_Ids + 1
		local s_Entity = { visible = false, instanceId = m_Ids, typeInfo = { name = "ServerLampEntity" }, Is = function(_, p_Type) return p_Type == "GameEntity" end,
			Init = function() end, Destroy = function(p_Self) p_Self.visible = false end, RegisterDestroyCallback = function() end }
		function s_Entity:FireEvent(p_Event)
			if p_Event == "Enable" then self.visible = true elseif p_Event == "Disable" then self.visible = false end
		end
		GOM:OnEntityCreate({ Call = function() return s_Entity end }, { instanceGuid = "DATA", typeInfo = { name = "LampEntityData" } }, 0)
		m_Entity, s_Bus = s_Entity, { entities = { s_Entity } }
		return s_Bus
	end }, p_Blueprint, p_Params.transform, p_Params.variationNameHash, nil)
	return s_Bus
end }

local function Run(p_Type, p_Data)
	p_Data.guid = "LAMP"
	local _, s_Response = CommandActions[p_Type](CommandActions, { type = p_Type, sender = "ALICE", gameObjectTransferData = p_Data }, 1)
	assert(s_Response == CARResponseType.Success, p_Type)
end
local PAGE_DATA = { name = "Objects/Lamp", origin = GameObjectOriginType.Custom, transform = 5, variation = 0, parentData = { guid = "ROOT" },
	blueprintCtrRef = { instanceGuid = "BLUEPRINT", partitionGuid = "PARTITION", name = "Objects/Lamp" } }
local function Spawn(p_Command)
	local s_Data = {}
	for l_Key, l_Value in pairs(PAGE_DATA) do s_Data[l_Key] = l_Value end
	Run(p_Command, s_Data)
end

local s_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and "ok   " or "FAIL ") .. p_Name)
	if not p_Ok then s_Failed = s_Failed + 1 end
end
local function Lamp() return GOM.m_GameObjects.LAMP end

Spawn("SpawnGameObjectCommand")
Wait()
Check("a new object is visible and has the name of its blueprint", m_Entity.visible and Lamp().isEnabled and Lamp().name == "Objects/Lamp")

Run("SetObjectNameCommand", { name = "Porch light" })
Run("SetVariationCommand", { variation = 7 })
Wait()
Check("another variation keeps the name", Lamp().variation == 7 and Lamp().name == "Porch light")
Check("a visible object stays visible", m_Entity.visible and Lamp().isEnabled)

Run("DisableGameObjectCommand", {})
Run("SetVariationCommand", { variation = 8 })
Wait()
Check("another variation of a hidden object leaves it hidden", not m_Entity.visible and Lamp().isEnabled == false)

Run("DeleteGameObjectCommand", {})
Spawn("UndeleteGameObjectCommand")
Wait()
Check("undo of a delete keeps the name", Lamp().name == "Porch light")
Check("undo of deleting a hidden object leaves it hidden", not m_Entity.visible and Lamp().isEnabled == false)

Run("EnableGameObjectCommand", {})
Check("it can be shown again", m_Entity.visible and Lamp().isEnabled)
Run("DeleteGameObjectCommand", {})
Spawn("UndeleteGameObjectCommand")
Wait()
Check("and then it stays visible", m_Entity.visible and Lamp().isEnabled)

-- A project load: the object and that it is hidden come in the same batch.
Run("DeleteGameObjectCommand", {})
GOM:RegisterVars()
Spawn("SpawnGameObjectCommand")
Run("DisableGameObjectCommand", {})
Wait()
Check("a project's hidden object is hidden after the load", not m_Entity.visible)

os.exit(s_Failed == 0)
