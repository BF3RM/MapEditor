-- The blueprint copy that a save carries for the built level has a reference that was changed or cleared, for
-- example an object without collision. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self)
		local s_Instance = setmetatable({}, p_Self)
		if s_Instance.__init ~= nil then s_Instance:__init() end
		return s_Instance
	end })
end
function Logger() return s_Noop end
Events, NetEvents, ME_CONFIG = s_Noop, s_Noop, {}
g_RuntimeCloneGuids = {}
function WithLuaCollectorPaused(p_Function) return p_Function() end
function isPrintable(p_Type) return p_Type == "Float32" end
function firstToLower(p_Name) return p_Name:sub(1, 1):lower() .. p_Name:sub(2) end
function getFields(p_TypeInfo) return p_TypeInfo.fields end
function getFieldGroups() return {} end

local function Type(p_Name, p_Fields)
	_G[p_Name] = function(p_Value) return p_Value end
	return { name = p_Name, fields = p_Fields }
end
local PHYSICS, MESH = Type("PhysicsEntityData", {}), Type("MeshAsset", {})
local MODEL = Type("StaticModelEntityData", { { name = "PhysicsData", typeInfo = PHYSICS }, { name = "Mesh", typeInfo = MESH },
	{ name = "Parts", typeInfo = { name = "MeshAsset[]", array = true, elementType = MESH } } })
local BLUEPRINT = Type("ObjectBlueprint", { { name = "Object", typeInfo = MODEL } })
local function Stock(p_Type, p_Guid, p_Fields)
	p_Fields = p_Fields or {}
	p_Fields.typeInfo, p_Fields.instanceGuid, p_Fields.partitionGuid = p_Type, p_Guid, "STOCK"
	return p_Fields
end
local function Clone(p_Container, p_Guid)
	local s_Clone = {}
	for l_Key, l_Value in pairs(p_Container) do s_Clone[l_Key] = l_Value end
	s_Clone.instanceGuid, s_Clone.partitionGuid = p_Guid, nil
	g_RuntimeCloneGuids[p_Guid] = true
	return s_Clone
end

dofile("ext/Server/PartitionSerializer.lua")

local s_Original = Stock(BLUEPRINT, "BLUEPRINT", { object = Stock(MODEL, "MODEL", { physicsData = Stock(PHYSICS, "HAVOK"),
	mesh = Stock(MESH, "MESH"), parts = { Stock(MESH, "PART-1"), Stock(MESH, "PART-2") } }) })

-- The model in the copy, or nil when the copy points at the model of the game.
local function Save(p_Edit)
	local s_Clone = Clone(s_Original, "CLONE")
	s_Clone.object = Clone(s_Original.object, "CLONE-MODEL")
	p_Edit(s_Clone.object)
	local s_Partition = PartitionSerializer:SerializeOverlayPartition(s_Clone, s_Original, "Copy", "STOCK")
	local s_Object = s_Partition["$instances"][1]["$fields"].Object["$value"]["$instanceGuid"]
	local s_Model = s_Partition["$instances"][2]
	assert(s_Object == (s_Model and "CLONE-MODEL" or "MODEL"), "the blueprint points at the right model")
	return s_Model and s_Model["$fields"]
end

assert(Save(function() end) == nil, "an unchanged model stays the one of the game")

local s_Fields = Save(function(p_Model) p_Model.physicsData = nil end)
assert(s_Fields ~= nil, "a model without collision is saved")
assert(s_Fields.PhysicsData["$ref"] and s_Fields.PhysicsData["$value"] == nil, "without its physics")
assert(s_Fields.Mesh["$value"]["$instanceGuid"] == "MESH" and s_Fields.Mesh["$value"]["$partitionGuid"] == "STOCK", "with its mesh")

s_Fields = Save(function(p_Model) p_Model.mesh = Stock(MESH, "OTHER") end)
assert(s_Fields ~= nil and s_Fields.Mesh["$value"]["$instanceGuid"] == "OTHER", "a replaced reference is saved")

s_Fields = Save(function(p_Model) p_Model.parts = { p_Model.parts[1], Stock(MESH, "OTHER") } end)
assert(s_Fields ~= nil and s_Fields.Parts["$value"][2]["$instanceGuid"] == "OTHER", "in a list too")

print("reference_overlay_test: ok")
