-- A change to a vanilla object that was undone must not end up in the save.
-- Run from the repo root with plain Lua 5.4: lua Tools/tests/undone_vanilla_changes_test.lua
-- The engine is stubbed; Util, EBXManager, GameObjectManager and the types are the real files.

local function NoOp() end

-- Same behaviour as the VEXT class library, as far as the loaded files need it
function class(p_Name)
	local s_Class = { static = {} }
	s_Class.__index = s_Class
	setmetatable(s_Class, {
		__index = s_Class.static,
		__call = function(_, ...)
			local s_Instance = setmetatable({}, s_Class)
			if s_Class.__init then s_Instance:__init(...) end
			return s_Instance
		end
	})
	_G[p_Name] = s_Class
	return s_Class
end

function Logger()
	return { Write = NoOp, WriteTable = NoOp, Warning = NoOp, Error = function(_, p_Msg) error(p_Msg, 2) end }
end

local function Float32(p_Value)
	return (string.unpack("f", string.pack("f", p_Value)))
end

-- Engine userdata: float precision, a missing field throws, == is identity
local function Userdata(p_Fields, p_Convert)
	local s_Values = {}
	for l_Key, l_Value in pairs(p_Fields) do s_Values[l_Key] = p_Convert(l_Value) end
	return setmetatable({}, {
		__index = function(_, p_Key)
			if s_Values[p_Key] == nil then error("no field " .. tostring(p_Key)) end
			return s_Values[p_Key]
		end,
		__newindex = function(_, p_Key, p_Value) s_Values[p_Key] = p_Convert(p_Value) end
	})
end

function Vec3(p_X, p_Y, p_Z)
	return Userdata({ x = p_X, y = p_Y, z = p_Z }, Float32)
end

function LinearTransform(p_Left, p_Up, p_Forward, p_Trans)
	if p_Left ~= nil and p_Up == nil then
		return LinearTransform(p_Left.left, p_Left.up, p_Left.forward, p_Left.trans)
	end
	return Userdata({
		left = p_Left or Vec3(1, 0, 0), up = p_Up or Vec3(0, 1, 0),
		forward = p_Forward or Vec3(0, 0, 1), trans = p_Trans or Vec3(0, 0, 0)
	}, function(p_Vec) return Vec3(p_Vec.x, p_Vec.y, p_Vec.z) end)
end

function Guid(p_Value)
	return setmetatable({}, { __tostring = function() return tostring(p_Value) end })
end

SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end, GetTimeMS = function() return 1 end }
Realm = { Realm_Client = 0, Realm_Server = 1, Realm_ClientAndServer = 2 }
Events = { Subscribe = NoOp, DispatchLocal = NoOp }
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
ME_CONFIG = { LOAD_VANILLA = true }
InstanceParser = { GetPartition = function() return "partition" end }

-- Util.lua assigns to its loop variable, which Lua 5.5 rejects. Rename it so that the test runs there too.
local function LoadShared(p_File)
	local s_Handle = assert(io.open("ext/Shared/" .. p_File .. ".lua"))
	local s_Source = s_Handle:read("a"):gsub("for k, v in pairs%(o%) do", "for key, v in pairs(o) do local k = key")
	s_Handle:close()
	return assert(load(s_Source, "@ext/Shared/" .. p_File .. ".lua"))()
end

for _, l_File in ipairs { "Util/matrix", "Util/StringExtensions" } do
	package.preload["__shared/" .. l_File] = function() return LoadShared(l_File) end
end

for _, l_File in ipairs { "Util/Util", "Util/DataContainerExt", "Modules/EBXManager", "Modules/GameObjectManager",
	"Types/CtrRef", "Types/GameObject", "Types/GameObjectParentData" } do
	LoadShared(l_File)
end

local m_GuidCount = 0
local function NextGuid()
	m_GuidCount = m_GuidCount + 1
	return Guid("guid-" .. m_GuidCount)
end
GenerateTempGuid, GenerateVanillaGuid = NextGuid, NextGuid

-- Blueprints: a prefab with one child object
local function Container(p_Type, p_Fields)
	p_Fields.typeInfo = { name = p_Type }
	p_Fields.instanceGuid = p_Fields.instanceGuid or NextGuid()
	p_Fields.Is = function(_, p_Other) return p_Other == p_Type end
	p_Fields.MakeWritable = NoOp
	return p_Fields
end
local function Cast(p_Instance) return p_Instance end
PrefabBlueprint, ObjectBlueprint, ReferenceObjectData, StaticModelEntityData = Cast, Cast, Cast, Cast

-- Transform rotated around Y, so that the parent maths is not trivial
local function At(p_X, p_Y, p_Z, p_Angle)
	local s_Cos, s_Sin = math.cos(p_Angle), math.sin(p_Angle)
	return LinearTransform(Vec3(s_Cos, 0, -s_Sin), Vec3(0, 1, 0), Vec3(s_Sin, 0, s_Cos), Vec3(p_X, p_Y, p_Z))
end

-- What comes back from the WebUI: new objects, slightly off
local function RoundTrip(p_Transform)
	local function Off(p_Vec, p_Error) return Vec3(p_Vec.x + p_Error, p_Vec.y - p_Error, p_Vec.z + p_Error) end
	return LinearTransform(Off(p_Transform.left, 1e-7), Off(p_Transform.up, 1e-7), Off(p_Transform.forward, 1e-7), Off(p_Transform.trans, 1e-4))
end

local m_PrefabTransform = At(1204.37, 71.25, -893.11, 0.7)
local m_ChildTransform = At(1210.02, 71.4, -899.93, 1.9)

local function CreateVanilla()
	GameObjectManager:RegisterVars()

	local s_Rod = Container("ReferenceObjectData", {})
	local s_Data = Container("StaticModelEntityData", { radius = 5, offset = Vec3(1, 2, 3) })
	local s_Child = Container("ObjectBlueprint", { name = "Props/Barrel", object = s_Data })
	local s_Prefab = Container("PrefabBlueprint", { name = "Prefabs/Camp", objects = { s_Rod } })
	local s_Hook = { Call = NoOp }

	GameObjectManager:OnEntityCreateFromBlueprint(s_Hook, s_Prefab, LinearTransform(m_PrefabTransform), 0, nil)
	GameObjectManager:OnEntityCreateFromBlueprint(s_Hook, s_Child, LinearTransform(m_ChildTransform), 0, s_Rod)

	local s_Root, s_ChildObject
	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		if l_GameObject.name == "Prefabs/Camp" then s_Root = l_GameObject else s_ChildObject = l_GameObject end
	end
	assert(s_Root.children[1] == s_ChildObject and s_ChildObject.origin == GameObjectOriginType.Vanilla)
	s_ChildObject.internalBlueprint = s_Child
	return s_Root, s_ChildObject, s_Data
end

local function Move(p_GameObject, p_Transform)
	assert(GameObjectManager:SetTransform(p_GameObject.guid, RoundTrip(p_Transform), true))
end

-- ProjectManager:SaveProjectCoroutine
local function IsSaved(p_GameObject)
	return p_GameObject:IsUserModified() == true or p_GameObject:HasOverrides()
end

local m_Failed = 0
local function Check(p_What, p_Expected, p_Actual)
	if p_Expected ~= p_Actual then m_Failed = m_Failed + 1 end
	print((p_Expected == p_Actual and "ok    " or "FAIL  ") .. p_What)
end

local m_Root, m_Child, m_Data = CreateVanilla()
Check("untouched objects are not saved", false, IsSaved(m_Root) or IsSaved(m_Child))
Move(m_Root, At(1254.37, 71.25, -893.11, 0.7))
Check("moved root object is saved", true, IsSaved(m_Root))
Check("its child is not", false, IsSaved(m_Child))
Move(m_Root, m_PrefabTransform)
Check("root object moved back is not saved", false, IsSaved(m_Root))

m_Root, m_Child = CreateVanilla()
Move(m_Child, At(1210.02, 75.4, -899.93, 1.9))
Check("moved prefab child is saved", true, IsSaved(m_Child))
Move(m_Child, m_ChildTransform)
Check("prefab child moved back is not saved", false, IsSaved(m_Child))
Move(m_Child, At(1210.03, 71.4, -899.93, 1.9))
Check("child moved by one centimetre is saved", true, IsSaved(m_Child))
Move(m_Child, At(1210.02, 71.4, -899.93, 1.901))
Check("child turned by 0.06 degrees is saved", true, IsSaved(m_Child))

m_Root, m_Child = CreateVanilla()
Move(m_Root, At(1254.37, 71.25, -893.11, 0.7))
local m_CarriedTransform = LinearTransform(m_Child.transform)
Move(m_Child, At(1260, 80, -899.93, 1.9))
Move(m_Child, m_CarriedTransform)
Move(m_Root, m_PrefabTransform)
Check("move prefab, move child, undo both: prefab is not saved", false, IsSaved(m_Root))
Check("move prefab, move child, undo both: child is not saved", false, IsSaved(m_Child))

local function Override(p_Field, p_Type, p_Value, p_OldValue)
	m_Child:SetOverrides({ { field = "object", type = "GameObjectData",
		value = { field = p_Field, type = p_Type, value = p_Value, oldValue = p_OldValue } } })
end

m_Root, m_Child, m_Data = CreateVanilla()
Override("radius", "Single", 9, 5)
Check("override is saved", true, IsSaved(m_Child))
Override("offset", "Vec3", { x = 1, y = 2, z = 4 }, { x = 1, y = 2, z = 3 })
Override("radius", "Single", 5, 5)
Check("base value is written back", 5, m_Data.radius)
Check("the other override is still saved", true, IsSaved(m_Child))
Override("offset", "Vec3", { x = 1, y = 2, z = 3 }, { x = 1, y = 2, z = 3 })
Check("overrides set back to the base value are not saved", false, IsSaved(m_Child))
Override("radius", "Single", 9, 5)
Override("radius", "Single", 5, 9)
Check("override undone with swapped values is not saved", false, IsSaved(m_Child))

if m_Failed > 0 then
	print(m_Failed .. " failed")
	os.exit(1)
end
