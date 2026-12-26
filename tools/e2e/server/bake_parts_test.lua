-- What the level build gets of a placed prefab with changes on its parts: a blueprint of its own, with the
-- parts moved or excluded in it. Real editor code, faked engine. Run from the repo root: lua5.4 <this file>
-- With a file name as argument it also writes the save there, as input for LevelLoaderGen.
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
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
function Vec3() end
EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
Realm, ME_CONFIG = { Realm_ClientAndServer = 3 }, { SERIALIZE_TRANSFORMS = true }
Events, NetEvents, Hooks, ShellPool = s_Noop, s_Noop, s_Noop, s_Noop
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end, GetTimeMS = function() return 1 end }
VehiclePreview = setmetatable({ IsNetworkedBlueprint = function() return false end }, { __index = s_Noop })

-- Only the position counts here.
function LinearTransform(p_From)
	local s_Trans = p_From and p_From.trans or { x = 0, y = 0, z = 0 }
	return { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 },
		trans = { x = s_Trans.x, y = s_Trans.y, z = s_Trans.z } }
end
local function At(p_X) return LinearTransform({ trans = { x = p_X, y = 0, z = 0 } }) end
function ToWorld(a, b) return At(a.trans.x + b.trans.x) end
function ToLocal(a, b) return At(a.trans.x - b.trans.x) end

local function Text(p_Value)
	if type(p_Value) == "string" then return '"' .. p_Value .. '"' end
	if type(p_Value) ~= "table" then return tostring(p_Value) end
	local s_Parts = {}
	if #p_Value > 0 then
		for _, l_Value in ipairs(p_Value) do s_Parts[#s_Parts + 1] = Text(l_Value) end
		return "[" .. table.concat(s_Parts, ",") .. "]"
	end
	for l_Key, l_Value in pairs(p_Value) do s_Parts[#s_Parts + 1] = '"' .. tostring(l_Key) .. '":' .. Text(l_Value) end
	table.sort(s_Parts)
	return "{" .. table.concat(s_Parts, ",") .. "}"
end
local s_Decoded = {}
json = { encode = function(p_Value) local s_Text = Text(p_Value) s_Decoded[s_Text] = p_Value return s_Text end }

-- The engine: containers with a type, copied one by one with Clone().
local s_Loaded = {}
local TYPE = {}
TYPE.LinearTransform, TYPE.Boolean, TYPE.CString = { name = "LinearTransform" }, { name = "Boolean" }, { name = "CString" }
TYPE.GameObjectData = { name = "GameObjectData", fields = {} }
TYPE.ObjectBlueprint = { name = "ObjectBlueprint", fields = { { name = "Name", typeInfo = TYPE.CString } } }
TYPE.ReferenceObjectData = { name = "ReferenceObjectData", fields = { { name = "BlueprintTransform", typeInfo = TYPE.LinearTransform },
	{ name = "Blueprint", typeInfo = TYPE.ObjectBlueprint }, { name = "Excluded", typeInfo = TYPE.Boolean } } }
TYPE.PrefabBlueprint = { name = "PrefabBlueprint", fields = { { name = "Name", typeInfo = TYPE.CString },
	{ name = "Objects", typeInfo = { name = "GameObjectData-Array", array = true, elementType = TYPE.GameObjectData } } } }
for _, l_Name in ipairs({ "ReferenceObjectData", "PrefabBlueprint", "ObjectBlueprint" }) do _G[l_Name] = function(p_Value) return p_Value end end

local s_Next = 0
local function NextGuid(p_Group)
	s_Next = s_Next + 1
	return string.format("%08X-0000-0000-0000-%012X", p_Group, s_Next)
end
local STOCK, OTHER = NextGuid(1), NextGuid(1)
local function Container(p_Type, p_Partition, p_Fields)
	p_Fields.typeInfo, p_Fields.instanceGuid, p_Fields.isReadOnly, p_Fields.partitionGuid = TYPE[p_Type], NextGuid(2), false, p_Partition
	p_Fields.MakeWritable = function() end
	p_Fields.Clone = function(p_Self, p_NewGuid)
		local s_Copy = {}
		for l_Key, l_Value in pairs(p_Self) do s_Copy[l_Key] = l_Value end
		s_Copy.objects = p_Self.objects and table.move(p_Self.objects, 1, #p_Self.objects, 1, {})
		s_Copy.instanceGuid, s_Copy.partitionGuid = p_NewGuid, nil
		return s_Copy
	end
	s_Loaded[p_Fields.instanceGuid] = p_Fields
	return p_Fields
end
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return s_Loaded[p_Guid] end, SearchForInstanceByGuid = function(_, p_Guid) return s_Loaded[p_Guid] end }

function require(p_Path) return dofile((p_Path:gsub("^__shared", "ext/Shared")) .. ".lua") end
dofile("ext/Shared/Util/DataContainerExt.lua")
GenerateGuid = function() return NextGuid(3) end
for _, l_File in ipairs({ "Types/CtrRef", "Types/GameObjectParentData", "Types/GameObjectSaveData", "Modules/EBXManager", "Types/GameObject", "Modules/GameObjectManager" }) do
	dofile("ext/Shared/" .. l_File .. ".lua")
end
dofile("ext/Server/PartitionSerializer.lua")
ProjectLoadingState = {}
ServerTransactionManager, ContentPacks = { m_PendingProjectRecords = {} }, { m_Project = nil }
dofile("ext/Server/ProjectManager.lua")
local GOM = GameObjectManager

-- A house has four lamps and the same shed twice; a shed has two lamps.
local s_Lamp = Container("ObjectBlueprint", OTHER, { name = "Lamp" })
local function Reference(p_X, p_Blueprint) return Container("ReferenceObjectData", STOCK, { blueprint = p_Blueprint, blueprintTransform = At(p_X), excluded = false }) end
local s_Shed = Container("PrefabBlueprint", STOCK, { name = "Shed", objects = { Reference(1, s_Lamp), Reference(2, s_Lamp) } })
local s_House = Container("PrefabBlueprint", STOCK, { name = "House",
	objects = { Reference(1, s_Lamp), Reference(2, s_Lamp), Reference(3, s_Lamp), Reference(4, s_Lamp), Reference(100, s_Shed), Reference(200, s_Shed) } })
local s_StockText = Text({ s_House.objects[1].blueprintTransform, s_Shed.objects[1].blueprintTransform, s_Shed.objects[2].blueprintTransform })

---What the game builds of a blueprint, as editor objects. p_Built: the edited copy it was built from.
local ROOT = GameObjectParentData { guid = EMPTY_GUID, typeName = "custom_root" }
local function Build(p_Blueprint, p_Transform, p_Built, p_Parent, p_Reference)
	local s_Object = GameObject { guid = NextGuid(4), name = p_Blueprint.name, origin = p_Parent and GameObjectOriginType.CustomChild or GameObjectOriginType.Custom,
		isDeleted = false, isEnabled = true, variation = 0, transform = p_Transform, gameEntities = {}, children = {}, timeStamp = s_Next,
		parentData = p_Parent and GameObjectParentData { guid = p_Parent.guid, typeName = "PrefabBlueprint" } or ROOT,
		blueprintCtrRef = CtrRef { typeName = p_Blueprint.typeInfo.name, name = p_Blueprint.name, partitionGuid = p_Blueprint.partitionGuid, instanceGuid = p_Blueprint.instanceGuid },
		originalRef = CtrRef(p_Reference and { typeName = "ReferenceObjectData", partitionGuid = STOCK, instanceGuid = p_Reference.instanceGuid } or {}) }
	GOM.m_GameObjects[s_Object.guid] = s_Object
	for _, l_Reference in ipairs((p_Built or p_Blueprint).objects or {}) do
		table.insert(s_Object.children, (Build(l_Reference.blueprint, ToWorld(l_Reference.blueprintTransform, p_Transform), nil, s_Object, l_Reference)))
	end
	return s_Object
end

local s_Rows
DataBaseManager = { SaveProjectEbx = function(_, _, p_Guid, _, p_Partition) s_Rows[p_Guid] = s_Decoded[p_Partition] return true end }
local function Save()
	s_Rows, s_Errors = {}, {}
	ProjectManager:SaveClonedBlueprints(1)
	return s_Rows
end
local function Field(p_Partition, p_Guid, p_Name)
	for _, l_Instance in ipairs(p_Partition["$instances"]) do
		if l_Instance["$guid"] == p_Guid then return l_Instance["$fields"][p_Name]["$value"] end
	end
end
local function Reset()
	GOM:RegisterVars()
	return Build(s_House, At(1000))
end
GOM.InvokeBlueprintSpawn = function(p_Self, p_Guid, _, _, _, p_Parent, p_Transform, p_Variation)
	local s_New = Build(s_Lamp, p_Transform)
	p_Self.m_GameObjects[s_New.guid], s_New.guid, s_New.variation = nil, "TEMP", p_Variation
	p_Self:ResolveRootObject(s_New, { customGuid = p_Guid, parentData = p_Parent })
end

-- 1. Nothing changed on a part, also after the whole prefab was moved: the shared blueprint is fine.
local s_Object = Reset()
assert(next(Save()) == nil)
s_Object:SetTransform(At(2000), true)
assert(next(Save()) == nil, "a moved prefab needs no blueprint of its own")

-- 2. Moved, disabled, deleted and replaced (new variation), in one of two houses.
s_Object = Reset()
Build(s_House, At(5000))
local s_Moved, s_Disabled, s_Deleted, s_Replaced = table.unpack(s_Object.children, 1, 4)
s_Moved:SetTransform(At(1050), true)
s_Disabled:Disable()
GOM:DeleteGameObject(s_Deleted.guid)
GOM:SetVariation(s_Replaced.guid, 7)
s_Object:SetTransform(At(2000), true)
Save()
assert(GetLength(s_Rows) == 1 and #s_Errors == 0, "only that house gets its own blueprint")
local s_Row = s_Rows[s_Object.guid]
local s_Parts = s_Row["$parts"]
assert(GetLength(s_Parts) == 4 and #s_Row["$instances"] == 5, "only the changed references are copied")
assert(Field(s_Row, s_Parts[s_Moved.guid], "BlueprintTransform").trans["$value"].x["$value"] == 50, "a place inside the prefab, not in the world")
assert(Field(s_Row, s_Parts[s_Moved.guid], "Excluded") == false)
for _, l_Part in ipairs({ s_Disabled, s_Deleted, s_Replaced }) do
	assert(Field(s_Row, s_Parts[l_Part.guid], "Excluded") == true, "not built by the prefab any more")
end
local s_Objects = Field(s_Row, s_Row["$primaryInstance"], "Objects")
assert(#s_Objects == 6 and s_Objects[1]["$instanceGuid"] == s_Parts[s_Moved.guid] and s_Objects[5]["$instanceGuid"] == s_House.objects[5].instanceGuid
	and s_Objects[5]["$partitionGuid"] == STOCK, "the other parts are the game's own")

if arg[1] ~= nil then
	local s_Records = {}
	for _, l_Object in pairs(GOM.m_GameObjects) do table.insert(s_Records, GameObjectSaveData(l_Object):GetAsTable()) end
	for _, l_Record in ipairs(GOM:GetDeletedParts()) do table.insert(s_Records, l_Record) end
	local s_File = assert(io.open(arg[1], "w"))
	s_File:write(Text({ header = { mapName = "MP_001", gameModeName = "ConquestLarge0" }, data = s_Records,
		ebx = { { objectGuid = s_Object.guid, name = s_Row["$name"], partition = s_Row } } }))
	s_File:close()
end

-- 3. The part moved back: nothing is left to save.
s_Object = Reset()
s_Object.children[1]:SetTransform(At(1050), true)
s_Object.children[1]:SetTransform(At(1001), true)
assert(next(Save()) == nil, "a move that was undone")

-- 4. Parts inside a prefab that is used twice: each place has its own copy of it.
s_Object = Reset()
local s_First, s_Second = s_Object.children[5], s_Object.children[6]
s_First.children[1]:SetTransform(At(1110), true)
GOM:DeleteGameObject(s_Second.children[1].guid)
s_Second:SetTransform(At(1300), true)
s_Row = Save()[s_Object.guid]
s_Parts = s_Row["$parts"]
assert(GetLength(s_Parts) == 4, "the references to both sheds are copies too")
local s_FirstShed = Field(s_Row, s_Parts[s_First.guid], "Blueprint")["$instanceGuid"]
local s_SecondShed = Field(s_Row, s_Parts[s_Second.guid], "Blueprint")["$instanceGuid"]
assert(s_FirstShed ~= s_SecondShed)
assert(Field(s_Row, s_Parts[s_First.guid], "BlueprintTransform").trans["$value"].x["$value"] == 100, "this shed did not move")
assert(Field(s_Row, s_Parts[s_Second.guid], "BlueprintTransform").trans["$value"].x["$value"] == 300, "this one did")
local s_Lamps = Field(s_Row, s_FirstShed, "Objects")
assert(s_Lamps[2]["$instanceGuid"] == s_Shed.objects[2].instanceGuid and Field(s_Row, s_Lamps[1]["$instanceGuid"], "BlueprintTransform").trans["$value"].x["$value"] == 10)
assert(Field(s_Row, Field(s_Row, s_SecondShed, "Objects")[1]["$instanceGuid"], "Excluded") == true)

-- 5. The house was built from an edited copy, so its part names the reference in that copy.
local s_Clone = s_House:Clone(NextGuid(3))
s_Clone.objects[1] = s_House.objects[1]:Clone(NextGuid(3))
GOM:RegisterVars()
s_Object = Build(s_House, At(1000), s_Clone)
GOM:RegisterInstanceClone(s_Object.guid, s_Clone, s_Object.blueprintCtrRef:GetTable())
s_Object.children[1]:Disable()
s_Row = Save()[s_Object.guid]
assert(Field(s_Row, s_Row["$parts"][s_Object.children[1].guid], "Excluded") == true)
assert(s_Clone.objects[1].excluded == false, "the live copy is not changed")

-- 6. A part that is not in the blueprint is reported, not left out quietly.
s_Object = Reset()
s_Object.children[1].originalRef = CtrRef({})
s_Object.children[1]:Disable()
assert(next(Save()) == nil and s_Errors[#s_Errors]:find("cannot be built into a level", 1, true), "reported")

assert(s_StockText == Text({ s_House.objects[1].blueprintTransform, s_Shed.objects[1].blueprintTransform, s_Shed.objects[2].blueprintTransform })
	and s_House.objects[2].excluded == false and #s_House.objects == 6, "the game's blueprints are not changed")
print("bake_parts_test: ok")
