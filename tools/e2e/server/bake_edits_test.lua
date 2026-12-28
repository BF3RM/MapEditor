-- What the level build gets of an edited object: the edits of an object that is never built (a capture
-- point) and of one the open level could not place, edits of a reference or a struct below the top
-- container, and the level's own object that a changed one replaces. Real editor code, faked engine.
-- Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })
local s_Singletons = { GameObjectManager = true, ProjectManager = true }

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	s_Class.static = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		if s_Singletons[p_Name] then return p_Self end
		local s_Instance = setmetatable({}, s_Class)
		if s_Class.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

local s_Errors = {}
function Logger()
	return setmetatable({ Error = function(_, p_Text) s_Errors[#s_Errors + 1] = p_Text end }, { __index = function() return function() end end })
end

function Guid(p_Value) return tostring(p_Value):upper() end
function LinearTransform(p_Value) return p_Value end
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
local s_Random = 0
MathUtils = { GetRandomInt = function() s_Random = s_Random * 7 % 16 + 1 return s_Random end }
function Vec3() end
EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
Realm, ME_CONFIG = { Realm_ClientAndServer = 3 }, { SERIALIZE_TRANSFORMS = true }
Events, NetEvents, Hooks, ShellPool = s_Noop, s_Noop, s_Noop, s_Noop
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end, GetTimeMS = function() return 1 end }
VehiclePreview = setmetatable({ IsNetworkedBlueprint = function() return false end }, { __index = s_Noop })

-- Text that is the same for the same content; Decoded gives back what went in.
local s_Decoded = {}
local function Text(p_Value)
	if type(p_Value) ~= "table" then return tostring(p_Value) end
	local s_Parts = {}
	for l_Key, l_Value in pairs(p_Value) do s_Parts[#s_Parts + 1] = tostring(l_Key) .. "=" .. Text(l_Value) end
	table.sort(s_Parts)
	return "{" .. table.concat(s_Parts, ",") .. "}"
end
json = { encode = function(p_Value) local s_Text = Text(p_Value) s_Decoded[s_Text] = p_Value return s_Text end }

-- The engine: containers with a type, copied one by one with Clone().
local s_Loaded = {}
local FLOAT, VEC = { name = "Float32" }, { name = "Falloff", fields = { { name = "Start", typeInfo = { name = "Float32" } } } }
local MESH, COMPONENT = { name = "MeshAsset", fields = {} }, nil
COMPONENT = { name = "ComponentData", fields = { { name = "Radius", typeInfo = FLOAT }, { name = "Mesh", typeInfo = MESH }, { name = "Falloff", typeInfo = VEC } } }
local BLUEPRINT = { name = "PrefabBlueprint", fields = { { name = "Name", typeInfo = { name = "CString" } },
	{ name = "Object", typeInfo = COMPONENT }, { name = "Untouched", typeInfo = COMPONENT } } }
for _, l_Name in ipairs({ "Falloff", "MeshAsset", "ComponentData", "PrefabBlueprint" }) do _G[l_Name] = function(p_Value) return p_Value end end

local function Container(p_Type, p_Guid, p_Fields)
	p_Fields.typeInfo, p_Fields.instanceGuid, p_Fields.isReadOnly, p_Fields.partitionGuid = p_Type, p_Guid, false, "STOCK"
	p_Fields.MakeWritable = function() end
	p_Fields.Clone = function(p_Self, p_NewGuid)
		local s_Copy = {}
		for l_Key, l_Value in pairs(p_Self) do s_Copy[l_Key] = l_Value end
		s_Copy.falloff = p_Self.falloff and { typeInfo = VEC, start = p_Self.falloff.start }
		s_Copy.instanceGuid, s_Copy.partitionGuid = p_NewGuid, nil
		return s_Copy
	end
	s_Loaded[p_Guid] = p_Fields
	return p_Fields
end
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return s_Loaded[p_Guid] end, SearchForInstanceByGuid = function(_, p_Guid) return s_Loaded[p_Guid] end }

local s_Mesh, s_OtherMesh = Container(MESH, "MESH", {}), Container(MESH, "OTHERMESH", {})
local s_Stock = Container(BLUEPRINT, "BLUEPRINT", { name = "Gameplay/Level_Setups/CapturePoint",
	object = Container(COMPONENT, "OBJECT", { radius = 10, mesh = s_Mesh, falloff = { typeInfo = VEC, start = 1 } }),
	untouched = Container(COMPONENT, "UNTOUCHED", { radius = 5, mesh = s_Mesh, falloff = { typeInfo = VEC, start = 1 } }) })

function require(p_Path) return dofile((p_Path:gsub("^__shared", "ext/Shared")) .. ".lua") end
dofile("ext/Shared/Util/DataContainerExt.lua")
for _, l_File in ipairs({ "Types/CtrRef", "Types/GameObjectParentData", "Types/PlaceholderEntity", "Types/GameObjectSaveData", "Modules/EBXManager", "Types/GameObject", "Modules/GameObjectManager" }) do
	dofile("ext/Shared/" .. l_File .. ".lua")
end
dofile("ext/Server/PartitionSerializer.lua")
ProjectLoadingState = {}
ServerTransactionManager, ContentPacks = { m_PendingProjectRecords = {} }, { m_Project = nil }
dofile("ext/Server/ProjectManager.lua")
local GOM = GameObjectManager
GOM:RegisterVars()

local s_Rows
DataBaseManager = { SaveProjectEbx = function(_, _, p_Guid, _, p_Partition) s_Rows[p_Guid] = s_Decoded[p_Partition] return true end }
local function Save(p_Kept)
	s_Rows = {}
	ProjectManager:SaveClonedBlueprints(1, p_Kept)
	return s_Rows
end
local function Instance(p_Partition, p_Type, p_Index)
	for _, l_Instance in ipairs(p_Partition["$instances"]) do
		if l_Instance["$type"] == p_Type then return l_Instance["$fields"] end
	end
end

local function Edit(p_Field, p_Type, p_Value, p_Old, p_Ref)
	return { field = "object", type = "ComponentData", value = { field = p_Field, type = p_Type, value = p_Value, oldValue = p_Old, ref = p_Ref } }
end
local RADIUS, WEB_KEY = Edit("radius", "Float32", 25, 10), "object.radius"

-- 1. A capture point: placed as a marker, its edit is recorded and nothing is built.
local REF = CtrRef { typeName = "PrefabBlueprint", name = s_Stock.name, partitionGuid = "STOCK", instanceGuid = "BLUEPRINT" }
GOM:SpawnPlaceholder("FLAG", "me", "STOCK", "BLUEPRINT", nil, {}, 0, { [WEB_KEY] = RADIUS }, 1, s_Stock, s_Stock)
local s_Flag = GOM.m_GameObjects.FLAG
assert(s_Flag.isPlaceholder and s_Flag.overrides[".object.radius"] == RADIUS and GetLength(s_Flag.overrides) == 1, "edits of a copied or loaded marker keep one key per field")
local s_Partition = Save().FLAG
assert(s_Partition ~= nil, "the blueprint of an edited capture point is saved for the build")
assert(s_Partition["$primaryInstance"] == "FLAG" and #s_Partition["$instances"] == 2, "only what the edit changes is copied")
assert(Instance(s_Partition, "ComponentData").Radius["$value"] == 25, "with the edit in it")
local s_Untouched = Instance(s_Partition, "PrefabBlueprint").Untouched["$value"]
assert(s_Untouched["$instanceGuid"] == "UNTOUCHED" and s_Untouched["$partitionGuid"] == "STOCK", "the rest is the game's own")
assert(s_Stock.object.radius == 10 and s_Stock.object.instanceGuid == "OBJECT", "the game's blueprint is not changed")

-- 2. A reference or a struct is all that changed.
s_Flag.overrides = { [".object.mesh"] = Edit("mesh", "MeshAsset", { partitionGuid = "STOCK", instanceGuid = "OTHERMESH" }, nil, true) }
s_Partition = Save().FLAG
assert(Instance(s_Partition, "ComponentData") ~= nil, "a changed reference is an edit")
assert(Instance(s_Partition, "ComponentData").Mesh["$value"]["$instanceGuid"] == "OTHERMESH", "with the new reference")
s_Flag.overrides = { [".object.falloff.start"] = { field = "object", type = "ComponentData", value = { field = "falloff", type = "Falloff", value = { field = "start", type = "Float32", value = 3, oldValue = 1 } } } }
s_Partition = Save().FLAG
assert(Instance(s_Partition, "ComponentData").Falloff["$value"].Start["$value"] == 3, "a changed field of a struct is an edit")

-- 3. An edit that no longer fits says so instead of saving a blueprint without it.
s_Flag.overrides = { [".gone.radius"] = { field = "gone", type = "ComponentData", value = { field = "radius", type = "Float32", value = 1 } } }
s_Errors = {}
assert(Save().FLAG == nil and s_Errors[#s_Errors]:find("will be missing in a built level", 1, true), "reported")
s_Flag.overrides = {}
assert(next(Save()) == nil, "an object without edits needs no blueprint")

-- 4. An object the open level could not place keeps the blueprint it was saved with.
assert(Save({ { objectGuid = "ELSEWHERE", name = "CustomBlueprints/elsewhere", partition = "kept" } }).ELSEWHERE == "kept", "carried over")

-- 5. A changed variation replaces the level's object. The save must name that object, or a built level has both.
local LEVEL_REF = CtrRef { typeName = "ReferenceObjectData", partitionGuid = "LEVEL", instanceGuid = "TREE_REFERENCE" }
local PARENT = GameObjectParentData { guid = EMPTY_GUID, typeName = "custom_root" }
local function New(p_Guid, p_Origin, p_Variation, p_OriginalRef)
	return GameObject { guid = p_Guid, name = "Tree", origin = p_Origin, blueprintCtrRef = REF, originalRef = p_OriginalRef, parentData = PARENT,
		transform = {}, variation = p_Variation, isDeleted = false, isEnabled = true, gameEntities = {}, children = {} }
end
GOM.InvokeBlueprintSpawn = function(p_Self, p_Guid, _, _, _, _, _, p_Variation)
	p_Self:ResolveRootObject(New("TEMP", GameObjectOriginType.Custom, p_Variation, CtrRef({})), { customGuid = p_Guid, parentData = PARENT })
end
local function SavedRef(p_Guid) return (GameObjectSaveData(GOM.m_GameObjects[p_Guid]):GetAsTable().originalRef or {}).instanceGuid end
GOM.m_GameObjects.TREE = New("TREE", GameObjectOriginType.Vanilla, 5, LEVEL_REF)
GOM:SetVariation("TREE", 7)
assert(SavedRef("TREE") == "TREE_REFERENCE", "names the level's object")
GOM:SetVariation("TREE", 8)
assert(SavedRef("TREE") == "TREE_REFERENCE", "also after the next change")

-- ...a child of a placed prefab as well...
GOM.m_GameObjects.CHILD = New("CHILD", GameObjectOriginType.CustomChild, 5, LEVEL_REF)
GOM:SetVariation("CHILD", 7)
assert(SavedRef("CHILD") == "TREE_REFERENCE", "names the prefab's child")

-- ...and after the project was saved and loaded again, on a server that has not made the level's object yet.
local s_Record = GameObjectSaveData(GOM.m_GameObjects.TREE):GetAsTable()
GOM:RegisterVars()
ServerTransactionManager.QueueCommands = function() end
ServerTransactionManager.SetLoadingProjectLastTransactionId = function() end
ProjectManager.m_GUID_To_Timestamps = {}
CommandActionType = {}
ProjectManager:CreateAndExecuteImitationCommands({ s_Record })
GOM:InvokeBlueprintSpawn("TREE", nil, nil, nil, nil, nil, 8)
assert(SavedRef("TREE") == "TREE_REFERENCE", "still named after a reload")

-- A project saved without it gets it from the level's object that the loaded one replaces.
GOM:RegisterVars()
GOM.m_GameObjects.TREE = New("TREE", GameObjectOriginType.Vanilla, 5, LEVEL_REF)
GOM:InvokeBlueprintSpawn("TREE", nil, nil, nil, nil, nil, 8)
assert(SavedRef("TREE") == "TREE_REFERENCE", "older projects")
GOM:InvokeBlueprintSpawn("NEW", nil, nil, nil, nil, nil, 8)
assert(SavedRef("NEW") == nil, "a new object replaces nothing")
print("bake_edits_test: ok")
