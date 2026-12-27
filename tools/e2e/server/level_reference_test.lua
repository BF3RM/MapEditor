-- An object of the level that the game makes without its ReferenceObjectData gets it from the world part that is being
-- built (GH #336). The places are those of FX_Amb_DLC_Generic_FlyingPalmLeaves_01 on XP1_002, the case of RealityMod #783.
-- Run from the repo root: lua5.4 <this file>
-- The engine is stubbed; Util, Timer, GameObjectManager and the types are the real files.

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
	return setmetatable({ Error = function(_, p_Msg) error(p_Msg, 2) end }, { __index = function() return NoOp end })
end

function Vec3(p_X, p_Y, p_Z)
	return { x = p_X, y = p_Y, z = p_Z, Clone = function(self) return Vec3(self.x, self.y, self.z) end,
		Dot = function(self, p_Other) return self.x * p_Other.x + self.y * p_Other.y + self.z * p_Other.z end }
end

-- Nothing in this test is turned or scaled
local function Moved(p_Transform, p_By, p_Factor)
	local a, b = p_Transform.trans, p_By.trans
	return LinearTransform(nil, Vec3(0, 1, 0), nil, Vec3(a.x + p_Factor * b.x, a.y + p_Factor * b.y, a.z + p_Factor * b.z))
end

local m_Transform = { __mul = function(p_Local, p_Parent) return Moved(p_Local, p_Parent, 1) end }
m_Transform.__index = {
	Inverse = function(self) return Moved(LinearTransform(), self, -1) end,
	Clone = function(self) return LinearTransform(self) end
}

function LinearTransform(p_Left, p_Up, p_Forward, p_Trans)
	if p_Left ~= nil and p_Up == nil then
		return LinearTransform(p_Left.left, p_Left.up, p_Left.forward, p_Left.trans)
	end
	return setmetatable({
		left = p_Left or Vec3(1, 0, 0), up = p_Up or Vec3(0, 1, 0),
		forward = p_Forward or Vec3(0, 0, 1), trans = p_Trans or Vec3(0, 0, 0)
	}, m_Transform)
end

function Guid(p_Value) return tostring(p_Value) end

local m_Random = 10000000
MathUtils = {
	FNVHash = function(_, p_Text)
		local s_Hash = 5381
		for i = 1, #p_Text do s_Hash = (s_Hash * 33 + p_Text:byte(i)) % 4294967296 end
		return s_Hash
	end,
	GetRandomInt = function()
		m_Random = m_Random + 1
		return m_Random
	end
}
SharedUtils = {
	IsClientModule = function() return true end,
	IsServerModule = function() return false end,
	GetTimeMS = function() return 1 end,
	GetLevelName = function() return "Levels/MP_001/MP_001" end
}
Realm = { Realm_Client = 0, Realm_Server = 1, Realm_ClientAndServer = 2 }
Events = setmetatable({}, { __index = function() return NoOp end })
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
ME_CONFIG = { LOAD_VANILLA = true }
EMPTY_GUID, HAVOK_GUID, PREVIEW_GUID = "empty", "havok", "preview"

-- Only instances of blueprint partitions are known, as in the real InstanceParser
local m_Partitions = { ["world-part"] = "level", ["leaves"] = "leaves-partition",
	["4C49C191"] = "level", ["810F41E0"] = "level", ["world-part-ref"] = "level-root" }
InstanceParser = {
	GetPartition = function(_, p_Guid) return m_Partitions[tostring(p_Guid)] end,
	GetPrimaryInstance = NoOp,
	GetOwner = NoOp
}

local function LoadShared(p_File) return dofile("ext/Shared/" .. p_File .. ".lua") end

for _, l_File in ipairs { "Util/matrix", "Util/StringExtensions" } do
	package.preload["__shared/" .. l_File] = function() return LoadShared(l_File) end
end

package.preload["__shared/EbxEdits"] = function() return {} end
package.preload["__shared/ProjectLevel"] = function() return { AddLevelWater = NoOp } end
package.preload["__shared/Modules/SingleLinks"] = function() return { IsChangedBy = NoOp, Problem = NoOp } end
ObjectVariations = { Shown = function(_, p_Variation) return p_Variation, false end }
BlueprintRecords = { BlueprintHasLayer = function() return false end, GetBlueprintOverrides = NoOp }
AssetFactory = { IsAssetGuid = NoOp }
AssetParts = { OwnMemberOf = NoOp }
Placeholders = { IsPlaceholderBlueprint = NoOp, IsStartPosition = NoOp }
Symbols = { Add = NoOp }
ClientTransactionManager = { AddResponse = NoOp }
EBXManager = { IsRuntimeGuid = NoOp }

for _, l_File in ipairs { "Util/Util", "Util/Timer", "Modules/GameObjectManager", "Types/AABB", "Types/CtrRef",
	"Types/GameEntity", "Types/GameObject", "Types/GameObjectParentData" } do
	LoadShared(l_File)
end

local m_TempGuid = 0
GenerateTempGuid = function()
	m_TempGuid = m_TempGuid + 1
	return "temp-" .. m_TempGuid
end

local function Cast(p_Instance) return p_Instance end
ObjectBlueprint, SpatialEntity = Cast, Cast

local function Data(p_Type, p_Guid)
	return { typeInfo = { name = p_Type }, instanceGuid = p_Guid, Is = function(_, p_Other) return p_Other == p_Type end }
end

local function At(p_X, p_Y, p_Z) return LinearTransform(nil, Vec3(0, 1, 0), nil, Vec3(p_X, p_Y, p_Z)) end

PrefabBlueprint, WorldPartData, EffectBlueprint, ReferenceObjectData = Cast, Cast, Cast, Cast

local m_Leaves = Data("EffectBlueprint", "leaves")
m_Leaves.name = "FX_FlyingPalmLeaves_01"

local function Reference(p_Guid, p_Place)
	local s_Data = Data("EffectReferenceObjectData", p_Guid)
	s_Data.Is = function(_, p_Type) return p_Type == "ReferenceObjectData" end
	s_Data.blueprint, s_Data.blueprintTransform = m_Leaves, p_Place
	return s_Data
end

local PLACE_1, PLACE_2 = At(5.405151844, 45.585201263, -111.244827270), At(-253.446731567, 49.696517944, -175.892837524)
local m_WorldPart = Data("WorldPartData", "world-part")
m_WorldPart.name = "Levels/XP1_002/FX"
m_WorldPart.objects = { Reference("4C49C191", PLACE_1), Reference("810F41E0", PLACE_2) }
m_WorldPart.Is = function(_, p_Type) return p_Type == "WorldPartData" or p_Type == "PrefabBlueprint" end
ResourceManager = {
	FindInstanceByGuid = function() return m_WorldPart end,
	SearchForInstanceByGuid = function() return m_WorldPart end
}

-- The game builds a blueprint and what is in it.
local function Build(p_Blueprint, p_Transform, p_Parent, p_Inside)
	GameObjectManager:OnEntityCreateFromBlueprint({ Call = function()
		p_Inside()
		return { entities = {} }
	end }, p_Blueprint, p_Transform, 0, p_Parent)
end

-- Exact, because two of the objects are less than 0.1 mm apart
local function Find(p_X)
	for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
		if l_Object.name == m_Leaves.name and l_Object.transform.trans.x == p_X then return l_Object end
	end
end

local m_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and "ok   " or "FAIL ") .. p_Name)
	if not p_Ok then m_Failed = m_Failed + 1 end
end

-- 0.1 mm away, as 32-bit math gives it
local s_Given = At(-253.4468, 49.6965, -175.8928)

Build(m_WorldPart, LinearTransform(), Data("WorldPartReferenceObjectData", "world-part-ref"), function()
	Build(m_Leaves, s_Given, nil, NoOp)
	Build(m_Leaves, PLACE_1, m_WorldPart.objects[1], NoOp)
	Build(m_Leaves, At(100, 0, 0), nil, NoOp)
	Build(m_Leaves, PLACE_2, nil, NoOp)
end)

local s_Leaves = Find(-253.4468)
Check("the object gets the reference at its place", s_Leaves.originalRef.instanceGuid == "810F41E0" and s_Leaves.originalRef.partitionGuid == "level")
Check("it is in the world part", GameObjectManager:GetGameObject(s_Leaves.parentData.guid).name == m_WorldPart.name)
Check("a reference that the game gives is kept", Find(PLACE_1.trans.x).originalRef.instanceGuid == "4C49C191")
Check("an object at another place gets none", Find(100).originalRef.instanceGuid == nil)

local s_Count = 0
for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
	if l_Object.originalRef.instanceGuid == "810F41E0" then s_Count = s_Count + 1 end
end
Check("a reference has only one object", s_Count == 1)

Build(m_Leaves, At(7, 0, 0), nil, NoOp)
Check("an object that the game makes later gets none", Find(7).originalRef.instanceGuid == nil)

os.exit(m_Failed == 0 and 0 or 1)
