-- A reference that points at another instance is saved, and setting it back leaves nothing to save.
-- Run from the repo root: lua5.4 <this file>
function class(p_Name)
	_G[p_Name] = {}
	return _G[p_Name]
end
function Logger() return setmetatable({}, { __index = function() return function() end end }) end
function isPrintable(p_Type) return p_Type == "Float32" end
EBXManager = { StructuralLeaf = function() end, SetField = function() return ".object.mesh" end }
dofile("ext/Shared/Types/GameObject.lua")

local function PointAt(p_Guid)
	return { field = "object", type = "GameObjectData", value = { field = "mesh", type = "MeshAsset", ref = true,
		value = { partitionGuid = "PARTITION", instanceGuid = p_Guid }, oldValue = { partitionGuid = "PARTITION", instanceGuid = "ab12" } } }
end

local s_Object = { overrides = {} }
GameObject.SetOverride(s_Object, PointAt("CD34"))
assert(s_Object.overrides[".object.mesh"] ~= nil, "a replaced reference is saved")
GameObject.SetOverride(s_Object, PointAt("AB12"))
assert(next(s_Object.overrides) == nil, "a reference that is set back is not saved")

print("reference_override_test: ok")
