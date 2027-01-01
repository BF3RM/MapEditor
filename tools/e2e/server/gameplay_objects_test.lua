-- Soldiers, their weapons and projectiles come and go all round long. The editor must not collect them (it did, until the
-- client ran out of memory), and it must leave their entities to the other mods. Run from the repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self) return p_Self end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
function Logger() return s_Noop end
Events, ME_CONFIG, Realm = s_Noop, {}, {}
UpdatePass = { UpdatePass_PreSim = 1 }
dofile("ext/Shared/Enums/Enums.lua")
SharedUtils = { IsServerModule = function() return true end, IsClientModule = function() return false end }
InstanceParser = { GetPartition = function() return "partition" end }
function Guid(p_Value) return p_Value end
function CtrRef(p_Value) return p_Value end
function EditorEntity(p_Value) return p_Value end
dofile("ext/Shared/Modules/GameObjectManager.lua")
GameObjectManager:RegisterVars()

-- Creates something the way the engine does: the hook first, and what is inside while the hook has the call
local m_Calls = 0
local function Hook(p_Result, p_Inside)
	return { Call = function()
		m_Calls = m_Calls + 1
		if p_Inside then p_Inside() end
		return p_Result
	end }
end
local function Entity(p_Id)
	m_Calls = 0
	GameObjectManager:OnEntityCreate(Hook({ instanceId = p_Id, typeInfo = { name = "Entity" }, Is = function() return false end }),
		{ instanceGuid = "data", typeInfo = { name = "EntityData" } })
	return m_Calls
end
local function Blueprint(p_Type, p_Inside)
	GameObjectManager:OnEntityCreateFromBlueprint(Hook(nil, p_Inside), { instanceGuid = p_Type, typeInfo = { name = p_Type } })
end
local function Count(p_Table)
	local s_Count = 0
	for _ in pairs(p_Table) do s_Count = s_Count + 1 end
	return s_Count
end

for _, l_Type in ipairs({ "SoldierBlueprint", "SoldierWeaponBlueprint", "ProjectileBlueprint" }) do
	local s_InsideRan = false
	Blueprint(l_Type, function()
		s_InsideRan = true
		Blueprint("LogicPrefabBlueprint", function() error("the part inside is left to the engine") end)
		assert(Entity(1) == 0, l_Type .. ": its entities are left to the other mods")
	end)
	assert(s_InsideRan, l_Type .. " is still created")
end

assert(Entity(2) == 0, "an entity of nobody, such as a bullet, is left to the other mods")
assert(Count(GameObjectManager.m_GameObjects) == 0 and Count(GameObjectManager.m_ProcessedEntities) == 0, "nothing was collected")

-- What belongs to a map object is still taken in
local s_House = { guid = "house", gameEntities = {} }
table.insert(GameObjectManager.m_BlueprintStack, s_House)
assert(Entity(3) == 1 and s_House.gameEntities[3], "the entity of a map object")

print("ok")
