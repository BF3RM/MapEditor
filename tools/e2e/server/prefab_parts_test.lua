-- The parts of a placed prefab cannot be changed on their own: the server refuses it with a reason.
-- Run from the repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function() local s_New = setmetatable({}, s_Class) s_New:__init() return s_New end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
function Logger() return s_Noop end
UpdatePass = { UpdatePass_PreSim = 1 }
CARResponseType = { Success = 1, Queue = 2, Failure = 3 }
dofile("ext/Shared/Enums/Enums.lua")

local m_Changed, m_IsServer = {}, true
Realm = {}
SharedUtils = { IsServerModule = function() return m_IsServer end, IsClientModule = function() return not m_IsServer end }

local function New(p_Guid, p_Name, p_Origin, p_Parent)
	return { guid = p_Guid, name = p_Name, origin = p_Origin, parentData = { guid = p_Parent },
		SetOverrides = function() table.insert(m_Changed, p_Guid) return true, "path" end }
end
local m_Objects = {
	HOUSE = New("HOUSE", "House", GameObjectOriginType.Custom),
	DOOR = New("DOOR", "Door", GameObjectOriginType.CustomChild, "HOUSE"),
	TREE = New("TREE", "Tree", GameObjectOriginType.Vanilla, "LEVEL")
}
GameObjectManager = { GetGameObject = function(_, p_Guid) return m_Objects[p_Guid] end }
for _, l_Name in ipairs({ "DeleteGameObject", "SetTransform", "SetVariation", "SetObjectName", "DisableGameObject", "SetSelectable" }) do
	GameObjectManager[l_Name] = function(_, p_Guid) table.insert(m_Changed, p_Guid) return true end
end

dofile("ext/Shared/Modules/CommandActions.lua")


local function Run(p_Type, p_Guid)
	m_Changed = {}
	local _, s_Response, s_Reason = CommandActions[p_Type](nil, { sender = "ALICE", gameObjectTransferData = {
		guid = p_Guid, transform = "somewhere", variation = 1, name = "New name", isSelectable = false, overrides = {}
	} }, UpdatePass.UpdatePass_PreSim)
	return s_Response, s_Reason
end

for _, l_Type in ipairs({ "DeleteGameObjectCommand", "SetTransformCommand", "SetVariationCommand", "SetObjectNameCommand", "SetEBXFieldCommand" }) do
	local s_Response, s_Reason = Run(l_Type, "DOOR")
	assert(s_Response == CARResponseType.Failure and #m_Changed == 0, l_Type .. " changed a part of a prefab")
	assert(s_Reason:find("House", 1, true), l_Type .. " does not name the object the part belongs to")

	for _, l_Guid in ipairs({ "HOUSE", "TREE" }) do
		assert(Run(l_Type, l_Guid) == CARResponseType.Success and m_Changed[1] == l_Guid, l_Type .. " on " .. l_Guid)
	end
end

-- Hiding a part, and clicking through it, only help while editing.
assert(Run("DisableGameObjectCommand", "DOOR") == CARResponseType.Success)
assert(Run("SetSelectableCommand", "DOOR") == CARResponseType.Success)

-- A client puts a part back after a refused move.
m_IsServer = false
assert(Run("SetTransformCommand", "DOOR") == CARResponseType.Success and m_Changed[1] == "DOOR")
print("prefab_parts_test: ok")
