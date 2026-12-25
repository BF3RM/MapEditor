-- The inspector shows an asset that was made in the editor: its blueprint and members come as one partition.
-- Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self)
		local s_Instance = setmetatable({}, p_Self)
		if s_Instance.__init ~= nil then s_Instance:__init() end
		return s_Instance
	end })
end
local s_Errors, s_Sent = {}, {}
function Logger() return { Write = function() end, Error = function(_, p_Text) s_Errors[#s_Errors + 1] = p_Text end } end
Events, NetEvents, ME_CONFIG = s_Noop, { Subscribe = function() end, SendToLocal = function(_, p_Event) s_Sent[#s_Sent + 1] = p_Event end }, {}
ResourceManager = { FindDatabasePartition = function() end }
SharedUtils = { IsClientModule = function() return false end }
function Guid(p_Value) return p_Value end
function WithLuaCollectorPaused(p_Function) return p_Function() end
function isPrintable() return false end
function firstToLower(p_Name) return p_Name:sub(1, 1):lower() .. p_Name:sub(2) end
function getFields(p_TypeInfo) return p_TypeInfo.fields end
function getFieldGroups() return {} end
json = { decode = function(p_Value) return p_Value end, encode = function(p_Value) JSON = p_Value return "{}" end }

dofile("ext/Shared/Modules/AssetFactory.lua")
if AssetFactory.m_Recipes == nil then AssetFactory = AssetFactory() end
dofile("ext/Server/PartitionSerializer.lua")

local function Type(p_Name, p_Fields)
	_G[p_Name] = function(p_Value) return p_Value end
	return { name = p_Name, fields = p_Fields }
end
local SOUND = Type("SoundEntityData", {})
local BLUEPRINT = Type("SpatialPrefabBlueprint", { { name = "Object", typeInfo = SOUND } })
local s_Member = { typeInfo = SOUND, instanceGuid = "MEMBER" }
local s_Blueprint = { typeInfo = BLUEPRINT, instanceGuid = "VERSION", object = s_Member }

AssetFactory:SetRecipe({ name = "Rain", guid = "VERSION" })
AssetFactory.m_Built.VERSION, AssetFactory.m_Pinned.VERSION = s_Blueprint, { s_Blueprint, s_Member }

local s_Guid = AssetFactory.PartitionGuidOf("Rain")
PartitionSerializer:_ServeRequest(nil, { requestId = 1, guid = s_Guid:lower(), name = "MapEditor/Assets/Rain" })
assert(#s_Errors == 0 and JSON ~= nil, "the partition of an asset is sent: " .. tostring(s_Errors[1]))
assert(JSON["$primaryInstance"] == "VERSION" and #JSON["$instances"] == 2, "it has the blueprint and the member")
local s_Ref = JSON["$instances"][1]["$fields"].Object["$value"]
assert(s_Ref["$instanceGuid"] == "MEMBER" and s_Ref["$partitionGuid"] == s_Guid:lower(), "the blueprint points at the member in it")
assert(PartitionSerializer.m_RefMap == nil, "later partitions are not changed")

JSON = nil
PartitionSerializer:_ServeRequest(nil, { requestId = 2, guid = "00000000-0000-0000-0000-000000000001" })
assert(JSON == nil and #s_Errors == 1 and s_Sent[#s_Sent] == "MapEditorClient:PartitionDataError", "an unknown partition is still an error")
print("asset_partition_test: ok")
