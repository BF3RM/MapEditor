-- Volume, radius and fade of a placed sound: the page gets the fields of the sound, and an edit finds the
-- blueprint of an asset that was made in the editor.
-- Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Instance = setmetatable({}, p_Self)
		if s_Instance.__init ~= nil then s_Instance:__init(...) end
		return s_Instance
	end })
end
function Logger() return s_Noop end
Events, NetEvents, ME_CONFIG = s_Noop, s_Noop, {}
function Guid(p_Value) return p_Value end
function isPrintable(p_Name) return p_Name == "Float32" end
function firstToLower(p_Name) return p_Name:sub(1, 1):lower() .. p_Name:sub(2) end
function getFields(p_TypeInfo) return p_TypeInfo.fields end

dofile("ext/Server/PartitionSerializer.lua")

local VOLUME = { name = "Volume", typeInfo = { name = "Float32" } }
local function Read(p_Type)
	return PartitionSerializer:_SerializeFields({ volume = 0.5 }, { name = p_Type, fields = { VOLUME } }, 0)
end
for _, l_Type in ipairs({ "SoundEntityData", "SoundPatchConfigurationAsset", "SoundPatchAsset", "SoundGraphData", "SoundGraphPluginRef" }) do
	assert(Read(l_Type).Volume ~= nil, l_Type .. " is read")
end
for _, l_Type in ipairs({ "SoundWaveAsset", "VoiceOverInfo" }) do
	assert(next(Read(l_Type)) == nil, l_Type .. " stays unread")
end

local s_Blueprint = { typeInfo = { name = "SpatialPrefabBlueprint" } }
local s_Stock = { typeInfo = s_Blueprint.typeInfo }
function SpatialPrefabBlueprint(p_Value) return p_Value end
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return p_Guid == "STOCK" and s_Stock or nil end }
AssetFactory = { IsAssetGuid = function(_, p_Guid) return p_Guid == "ASSET" end, Resolve = function() return s_Blueprint end }
dofile("ext/Shared/Types/CtrRef.lua")
local function Get(p_Guid) return CtrRef({ partitionGuid = "P", instanceGuid = p_Guid }):Get() end
assert(Get("ASSET") == s_Blueprint, "an asset made in the editor is found")
assert(Get("STOCK") == s_Stock, "a blueprint of the game is found as before")
assert(Get("OTHER") == nil, "anything else is not found")
print("sound_edit_test: ok")
