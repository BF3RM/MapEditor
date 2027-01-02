-- Removing a component from a placed object: edits of the other components stay on the right one, and a
-- part that the physics counts by position is not removed. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init ~= nil then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

function Logger() return s_Noop end
function isPrintable(p_Type) return p_Type == "Float32" end
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
function Guid(p_Value) return p_Value end
local s_Minted = 0
function GenerateGuid() s_Minted = s_Minted + 1 return "MINTED-" .. s_Minted end
GameObjectOriginType, Realm, ME_CONFIG = { Vanilla = 1, Custom = 2 }, {}, {}
SharedUtils = { IsClientModule = function() return false end }
VehiclePreview = { IsNetworkedBlueprint = function() return false end }

for _, l_Type in ipairs({ "ObjectBlueprint", "StaticModelEntityData", "Light", "PartLinkData" }) do
	_G[l_Type] = function(p_Value) return p_Value end
end

-- An array of the game: elements by position (the page sends the position as text), add() and clear().
local s_ArrayMeta = {}
s_ArrayMeta.__index = function(p_Array, p_Key)
	if p_Key == "add" then return function(_, p_Value) table.insert(p_Array.items, p_Value) end end
	if p_Key == "clear" then return function() p_Array.items = {} end end
	return rawget(p_Array, "items")[tonumber(p_Key)]
end
s_ArrayMeta.__len = function(p_Array) return #rawget(p_Array, "items") end
local function Array(p_Items) return setmetatable({ items = p_Items }, s_ArrayMeta) end

local function Container(p_Type, p_Guid, p_Fields)
	p_Fields.typeInfo, p_Fields.instanceGuid, p_Fields.MakeWritable = { name = p_Type }, p_Guid, function() end
	return p_Fields
end

local s_Parts, s_Links = {}, {}
local function Stock()
	local s_Components = {}
	for i = 1, 4 do s_Components[i] = Container("Light", "LIGHT-" .. i, { radius = i }) end
	return Container("ObjectBlueprint", "BLUEPRINT", { object = Container("StaticModelEntityData", "OBJECT", {
		components = Array(s_Components), physicsPartInfos = Array(s_Parts), partLinks = Array(s_Links) }) })
end
local STOCK = Stock()

-- Like DataContainerExt:DeepCopy: only the listed containers are copied, under their new guid.
g_DataContainerExt = { DeepCopy = function(_, p_Shared, p_Guids)
	local function Copy(p_Value)
		if getmetatable(p_Value) == s_ArrayMeta then
			local s_Items = {}
			for i, l_Item in ipairs(p_Value.items) do s_Items[i] = Copy(l_Item) end
			return Array(s_Items)
		end
		if type(p_Value) ~= "table" or p_Guids[p_Value.instanceGuid or ""] == nil then return p_Value end
		local s_Copy = {}
		for l_Key, l_Field in pairs(p_Value) do s_Copy[l_Key] = l_Key == "typeInfo" and l_Field or Copy(l_Field) end
		s_Copy.instanceGuid = p_Guids[p_Value.instanceGuid]
		return s_Copy
	end
	return Copy(p_Shared)
end }

dofile("ext/Shared/Modules/EBXManager.lua")
local s_Clones = {}
GameObjectManager = {
	GetInstanceClone = function(_, p_Guid) return s_Clones[p_Guid] end,
	RegisterInstanceClone = function(_, p_Guid, p_Clone) s_Clones[p_Guid] = p_Clone end,
	DropInstanceCloneDC = function(_, p_Guid) s_Clones[p_Guid] = nil end,
	RequestReinstantiate = function() end,
}
dofile("ext/Shared/Types/GameObject.lua")
GameObject.SetField = function(p_Self, p_Name, p_Value) p_Self[p_Name] = p_Value end

local function New()
	s_Clones, STOCK = {}, Stock()
	local s_Object = GameObject { guid = "LAMP", name = "Lamp", origin = 2, overrides = {}, gameEntities = {}, children = {},
		blueprintCtrRef = { instanceGuid = "BLUEPRINT", partitionGuid = "PARTITION",
			Get = function() return STOCK end, GetTable = function() return {} end } }
	s_Object.isCloneRespawn = true
	return s_Object
end

local function Radius(p_Index, p_Value)
	return { field = "object", value = { field = "components", value = { field = tostring(p_Index),
		value = { field = "radius", type = "Float32", value = p_Value } } } }
end
local function Remove(p_Index)
	return { field = "object", value = { field = "components", op = "remove", guid = "LIGHT-" .. p_Index } }
end
local function Is(p_Expected, p_What)
	local s_Radii = {}
	for i, l_Light in ipairs(s_Clones.LAMP.object.components.items) do s_Radii[i] = l_Light.radius end
	local s_Got = table.concat(s_Radii, " ")
	assert(s_Got == p_Expected, p_What .. ": expected " .. p_Expected .. ", got " .. s_Got)
	for i, l_Light in ipairs(STOCK.object.components.items) do assert(l_Light.radius == i, "the shared blueprint is untouched") end
end

-- One edit after another, as in the inspector.
local s_Lamp = New()
assert(s_Lamp:SetOverrides({ Remove(1) }))
Is("2 3 4", "the first light is removed")
assert(s_Lamp:SetOverrides({ Radius(3, 30) }))
Is("2 30 4", "the third light is still the third one after the first was removed")
assert(s_Lamp:SetOverrides({ Remove(2) }))
Is("30 4", "a second removal keeps the edit")

-- All at once, as when a save is loaded.
local s_Saved = s_Lamp.overrides
assert(GetLength(s_Saved) == 3, "two removals and one edit are saved")
s_Lamp = New()
assert(s_Lamp:SetOverrides(s_Saved))
Is("30 4", "a loaded save gives the same lights")

-- An edited light can be removed too, although its copy has another guid.
s_Lamp = New()
assert(s_Lamp:SetOverrides({ Radius(2, 20) }))
assert(s_Lamp:SetOverrides({ Remove(2) }))
Is("1 3 4", "an edited light is removed")

-- A second edit, of a light that the first edit did not copy.
s_Lamp = New()
assert(s_Lamp:SetOverrides({ Radius(1, 10) }))
assert(s_Lamp:SetOverrides({ Radius(3, 30) }))
Is("10 2 30 4", "both edits are on this object only")
local s_Copy = s_Clones.LAMP
assert(s_Lamp:SetOverrides({ Radius(3, 31) }))
Is("10 2 31 4", "the same light can be edited again")
assert(s_Clones.LAMP == s_Copy, "an edit of a light that is copied already needs no new copy")

-- Components 1 and 2 are parts of the physics; a number past the end names nothing.
s_Parts = { { partComponentIndex = 0 }, { partComponentIndex = 1 }, { partComponentIndex = 4294967295 } }
s_Lamp = New()
assert(s_Lamp:SetOverrides({ Remove(2) }) == false, "a part of the physics is not removed")
assert(next(s_Lamp.overrides) == nil, "a refused removal is not saved")
s_Lamp = New()
assert(s_Lamp:SetOverrides({ Remove(3) }))
Is("1 2 4", "a component after the parts can be removed")

s_Parts, s_Links = {}, { Container("PartLinkData", "LINK", { partComponentIndex1 = 0, partComponentIndex2 = 2 }) }
s_Lamp = New()
assert(s_Lamp:SetOverrides({ Remove(3) }) == false, "a linked part is not removed")

print("component removal: ok")
