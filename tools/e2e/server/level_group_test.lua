-- A second copy of a big group of a level (Levels/MP_001/Buildings) crashes the client, so the server refuses to
-- place it and says why. Small groups, props and prefabs are placed as before. Run from the repo root:
-- lua5.4 <this file>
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
CARResponseType = { Success = 1, Queue = 2, Failure = 3 }
dofile("ext/Shared/Enums/Enums.lua")
local m_IsServer = true
SharedUtils = { IsServerModule = function() return m_IsServer end, IsClientModule = function() return not m_IsServer end }
function Guid(p_Value) return p_Value end

-- Containers as VEXT hands them out: untyped until cast, which is an error for the wrong type.
local m_Data = {}
local function Cast(...)
	local s_Types = { ... }
	return function(p_Container)
		for _, l_Type in ipairs(s_Types) do
			if p_Container.typeInfo.name == l_Type then return m_Data[p_Container] end
		end
		error("cast to " .. s_Types[1])
	end
end
for _, l_Type in ipairs({ "WorldPartData", "SubWorldData", "LevelData", "SpatialPrefabBlueprint", "ObjectBlueprint" }) do _G[l_Type] = Cast(l_Type) end
ReferenceObjectData = Cast("ReferenceObjectData", "WorldPartReferenceObjectData")

local function New(p_Type, p_Fields)
	local s_Container = { typeInfo = { name = p_Type }, Is = function(_, p_Base) return p_Type == p_Base or (p_Type:find(p_Base .. "$") ~= nil) end }
	m_Data[s_Container] = p_Fields
	return s_Container
end
local function Group(p_Type, p_Name, p_Count, ...)
	local s_Objects = {}
	for _, l_Nested in ipairs({ ... }) do table.insert(s_Objects, New("WorldPartReferenceObjectData", { blueprint = l_Nested })) end
	for _ = #s_Objects + 1, p_Count do table.insert(s_Objects, New("ReferenceObjectData", { blueprint = New("ObjectBlueprint", {}) })) end
	return New(p_Type, { name = p_Name, objects = s_Objects })
end

local BUILDINGS = Group("WorldPartData", "Levels/MP_001/Buildings", 317)
local m_Blueprints = {
	BUILDINGS = BUILDINGS,
	POLES = Group("WorldPartData", "Levels/MP_001/PolesAndWires", 10),
	LEVEL = Group("LevelData", "Levels/MP_001/MP_001", 60, BUILDINGS),
	RUSH = Group("SubWorldData", "Levels/MP_001/Rush", 21, Group("WorldPartData", "Levels/MP_001/Rush_Logic", 11)),
	DOOR = Group("SpatialPrefabBlueprint", "Levels/SP_Earthquake/AlleyDoor", 3),
	STATION = Group("SpatialPrefabBlueprint", "Architecture/Station", 400),
	STAIR = New("ObjectBlueprint", { name = "Levels/MP_001/Props/MP001_Stair_Custom/MP001_Stair_Custom_01" })
}
ResourceManager = { FindInstanceByGuid = function(_, _, p_Instance) return m_Blueprints[p_Instance] end }

dofile("ext/Shared/Modules/GameObjectManager.lua")
dofile("ext/Shared/Modules/CommandActions.lua")
local m_Existing, m_Spawned, m_Hidden
GameObjectManager.GetVanillaGameObjectsGuids = function() return {} end
GameObjectManager.GetGameObject = function() return m_Existing end
GameObjectManager.DeleteGameObject = function() m_Hidden = true return true end
GameObjectManager.InvokeBlueprintSpawn = function(_, _, _, _, p_Instance) m_Spawned = p_Instance return true end

local function Place(p_Blueprint)
	m_Spawned, m_Hidden = nil, false
	local _, s_Response, s_Reason = CommandActions.SpawnGameObject(nil, { sender = "ALICE", gameObjectTransferData = {
		guid = "new", parentData = { guid = "ROOT" }, blueprintCtrRef = { partitionGuid = "PARTITION", instanceGuid = p_Blueprint, name = p_Blueprint }
	} }, UpdatePass.UpdatePass_PreSim)
	return s_Response, s_Reason
end

for l_Blueprint, l_Name in pairs({ BUILDINGS = "Levels/MP_001/Buildings", LEVEL = "Levels/MP_001/MP_001" }) do
	local s_Response, s_Reason = Place(l_Blueprint)
	assert(s_Response == CARResponseType.Failure and m_Spawned == nil, l_Name .. " was placed")
	assert(s_Reason:find(l_Name, 1, true) and s_Reason:find("crash", 1, true), "the message says what and why")
end
assert(select(2, Place("BUILDINGS")):find("317 objects", 1, true), "and how big it is")

-- PolesAndWires was measured to work. The others are not groups of a level, whatever their name or size.
for _, l_Blueprint in ipairs({ "POLES", "RUSH", "DOOR", "STATION", "STAIR", "UNKNOWN" }) do
	assert(Place(l_Blueprint) == CARResponseType.Success and m_Spawned == l_Blueprint, l_Blueprint .. " is refused")
end

-- A saved change on the level's own group comes back in its place: no second copy.
m_Existing = { origin = GameObjectOriginType.Vanilla }
assert(Place("BUILDINGS") == CARResponseType.Success and m_Hidden and m_Spawned == "BUILDINGS", "the changed group of the level loads")

-- A client runs what the server accepted.
m_Existing, m_IsServer = nil, false
assert(Place("BUILDINGS") == CARResponseType.Success, "client")
print("level_group_test: ok")
