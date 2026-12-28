-- An enum field that is changed in the inspector is written, saved, and dropped when it is set back.
-- Run from the repo root: lua5.4 <this file>
local s_Classes = {}
function class(p_Name)
	local s_Class = setmetatable({}, { __call = function(p_Self) return p_Self end })
	s_Classes[p_Name], _G[p_Name] = s_Class, s_Class
	return s_Class
end
local LOG = {}
function Logger() return setmetatable({}, { __index = function(_, p_Name)
	return function(_, p_Text) if p_Name == "Error" then LOG[#LOG + 1] = p_Text end end
end }) end
function isPrintable(p_Type) return p_Type == "Float32" end
function LightData(p_Value) return p_Value end
EBXManager = nil
dofile("ext/Shared/Modules/EBXManager.lua")
dofile("ext/Shared/Types/GameObject.lua")

local function Container(p_Fields)
	p_Fields.typeInfo, p_Fields.instanceGuid, p_Fields.MakeWritable = { name = "LightData" }, "GUID", function() end
	return p_Fields
end
local s_Light = Container({ realm = 2 })
local s_Object = { overrides = {}, internalBlueprint = Container({ object = s_Light }) }
-- As the inspector sends it: the type is the name of the enum.
local function SetRealm(p_Value)
	return GameObject.SetOverride(s_Object, { field = "object", type = "GameObjectData",
		value = { field = "realm", type = "Realm", value = p_Value, oldValue = 2 } })
end

assert(SetRealm(0) and s_Light.realm == 0, "the enum is written")
assert(s_Object.overrides[".object.realm"] ~= nil, "and saved")
assert(SetRealm(2) and s_Light.realm == 2 and next(s_Object.overrides) == nil, "set back, nothing is saved")

SetRealm("nonsense")
assert(s_Light.realm == 2 and next(s_Object.overrides) == nil and #LOG == 1, "a value that is no number is refused")

print("enum_edit_test: ok")
