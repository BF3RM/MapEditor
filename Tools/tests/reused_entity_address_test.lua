-- An object whose entity gets the address of a destroyed entity must still own, move and disable that entity.
-- Run from the repo root with plain Lua 5.4: lua Tools/tests/reused_entity_address_test.lua
-- The engine is stubbed; GameObjectManager and the types are the real files.

local function NoOp() end

-- Unknown functions and fields of the engine answer with something harmless
local function Harmless(p_Table)
	return setmetatable(p_Table or {}, { __index = function() return NoOp end })
end

-- Same behaviour as the VEXT class library, as far as the loaded files need it
function class(p_Name)
	local s_Class = { static = {} }
	s_Class.__index = s_Class
	setmetatable(s_Class, {
		__index = s_Class.static,
		__call = function(_, ...)
			local s_Instance = setmetatable({}, s_Class)
			s_Instance:__init(...)
			return s_Instance
		end
	})
	_G[p_Name] = s_Class
	return s_Class
end

function Logger() return Harmless() end

SharedUtils = Harmless { IsClientModule = function() return true end, IsServerModule = function() return false end, GetTimeMS = function() return 1 end }
Realm = { Realm_Client = 0, Realm_Server = 1, Realm_ClientAndServer = 2 }
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
ME_CONFIG = { LOAD_VANILLA = true }
EMPTY_GUID, PREVIEW_GUID, HAVOK_GUID = "empty", "preview", "havok"
InstanceParser = Harmless { GetPartition = function(_, p_Guid) return "partition of " .. tostring(p_Guid) end }

local m_Ready = {}
Events = Harmless { DispatchLocal = function(_, p_Name, p_GameObject)
	if p_Name == "GameObjectManager:GameObjectReady" then m_Ready[tostring(p_GameObject.guid)] = p_GameObject end
end }

-- One axis is enough to see something move
function Guid(p_Value) return p_Value end
function LinearTransform(p_Transform) return { trans = p_Transform and p_Transform.trans or 0 } end
function ToLocal(p_World, p_Parent) return { trans = p_World.trans - p_Parent.trans } end
function ToWorld(p_Local, p_Parent) return { trans = p_Local.trans + p_Parent.trans } end
function SanitizeVec3(p_Vec) return p_Vec end
function SpatialEntity(p_Entity) return p_Entity end
function GenerateTempGuid() return "temp" end
function GetLength(p_Table)
	local s_Count = 0
	for _ in pairs(p_Table) do s_Count = s_Count + 1 end
	return s_Count
end

for _, l_File in ipairs { "Modules/GameObjectManager", "Types/CtrRef", "Types/AABB", "Types/GameEntity",
	"Types/GameObject", "Types/GameObjectParentData" } do
	assert(loadfile("ext/Shared/" .. l_File .. ".lua"))()
end

----------- The engine ----------------
local function Vec(p_Value) return { value = p_Value, Clone = function() return Vec(p_Value) end } end

-- The instanceId of an entity is its address: the engine hands it out again after the entity is destroyed
local function CreateEntity(p_Address, p_DataGuid, p_Transform)
	local s_Data = { instanceGuid = p_DataGuid, typeInfo = { name = "EntityData" } }
	local s_Entity = Harmless {
		instanceId = p_Address, typeInfo = { name = "StaticModelEntity" }, data = s_Data, events = {}, callbacks = {},
		transform = LinearTransform(p_Transform), aabbTransform = LinearTransform(p_Transform),
		aabb = { min = Vec(-1), max = Vec(1) },
		Is = function(_, p_Type) return p_Type == "SpatialEntity" end,
		FireEvent = function(self, p_Event) table.insert(self.events, p_Event) end,
		RegisterDestroyCallback = function(self, p_Object, p_Function) table.insert(self.callbacks, { p_Object, p_Function }) end
	}
	GameObjectManager:OnEntityCreate({ Call = function() return s_Entity end }, s_Data, p_Transform)
	return s_Entity
end

local function DestroyEntity(p_Entity)
	for _, l_Callback in ipairs(p_Entity.callbacks) do l_Callback[2](l_Callback[1], p_Entity) end
end

local m_NextAddress, m_LastEntity
function VehicleBlueprint(p_Blueprint) return p_Blueprint end
EntityCreationParams = Harmless
ResourceManager = Harmless { FindInstanceByGuid = function(_, _, p_Guid)
	return { instanceGuid = p_Guid, name = "Vehicles/" .. p_Guid, typeInfo = { name = "VehicleBlueprint" }, needNetworkId = true,
		Is = function() return false end }
end }
EntityManager = Harmless { CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
	local s_Bus
	GameObjectManager:OnEntityCreateFromBlueprint(Harmless { Call = function()
		m_LastEntity = CreateEntity(m_NextAddress, "component", p_Params.transform)
		s_Bus = { entities = { m_LastEntity } }
		return s_Bus
	end }, p_Blueprint, p_Params.transform, 0, nil)
	return s_Bus
end }

local function Place(p_Guid, p_Address, p_Position)
	m_NextAddress = p_Address
	assert(GameObjectManager:InvokeBlueprintSpawn(p_Guid, "me", "partition", "tank", { guid = EMPTY_GUID }, { trans = p_Position }, 0, false, {}, 1))
	return m_LastEntity, assert(m_Ready[p_Guid], p_Guid .. " was never sent to the WebUI")
end

----------- Tests ----------------
local function CheckPlacedObject(p_Case, p_Guid, p_Entity, p_GameObject)
	local s_Sent = p_GameObject:GetGameObjectTransferData().gameEntities
	assert(#s_Sent == 1, p_Case .. ": the WebUI got " .. #s_Sent .. " entities instead of 1, so there is no bounding box")
	assert(s_Sent[1].isSpatial and s_Sent[1].aabb, p_Case .. ": the entity has no bounding box")

	assert(GameObjectManager:SetTransform(p_Guid, { trans = 70 }, true))
	assert(p_Entity.transform.trans == 70, p_Case .. ": the entity did not move with its object")

	p_Entity.events = {}
	assert(GameObjectManager:DeleteGameObject(p_Guid))
	assert(p_Entity.events[1] == "Disable", p_Case .. ": deleting the object left its entity in the world")
end

local s_Entity, s_GameObject = Place("A", 0xE0060040, 10)
CheckPlacedObject("fresh address", "A", s_Entity, s_GameObject)

-- A placed vehicle blows up, the next object gets its address
local s_Vehicle, s_VehicleObject = Place("B", 0xE0060B40, 20)
DestroyEntity(s_Vehicle)
s_Entity, s_GameObject = Place("C", 0xE0060B40, 30)
CheckPlacedObject("address of a placed entity", "C", s_Entity, s_GameObject)
assert(#s_VehicleObject:GetGameObjectTransferData().gameEntities == 1, "the destroyed vehicle must keep its bounding box")

-- An entity that never belonged to an object (projectile, debris) is destroyed, the next object gets its address
DestroyEntity(CreateEntity(0xE0063B90, "projectile", { trans = 0 }))
s_Entity, s_GameObject = Place("D", 0xE0063B90, 40)
CheckPlacedObject("address of a stray entity", "D", s_Entity, s_GameObject)

-- An entity that is still alive is not handed to a second object
s_Entity, s_GameObject = Place("E", 0xE0064200, 50)
assert(GameObjectManager.m_ProcessedEntities[0xE0064200], "a living entity must stay marked as processed")

print("reused_entity_address_test: ok")
