-- A copied object must be enabled, also when its entity gets the instance id of an entity that no longer exists.
-- The same for its selection, and the objects around it. Run from the repo root: lua5.4 <this file>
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
	return { x = p_X, y = p_Y, z = p_Z, magnitude = (p_X * p_X + p_Y * p_Y + p_Z * p_Z) ^ 0.5, Clone = function(self) return Vec3(self.x, self.y, self.z) end,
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
local m_Partitions = { ["rock-blueprint"] = "rock", ["rock-model"] = "rock" }
InstanceParser = { GetPartition = function(_, p_Guid) return m_Partitions[tostring(p_Guid)] end }

local function LoadShared(p_File) return dofile("ext/Shared/" .. p_File .. ".lua") end

for _, l_File in ipairs { "Util/matrix", "Util/StringExtensions" } do
	package.preload["__shared/" .. l_File] = function() return LoadShared(l_File) end
end

package.preload["__shared/EbxEdits"] = function() return {} end
package.preload["__shared/ProjectLevel"] = function() return { AddLevelWater = NoOp } end
NetworkedPrefabs = { Place = NoOp, GiveReceived = NoOp, Take = NoOp }
package.preload["__shared/Modules/SingleLinks"] = function() return { IsChangedBy = NoOp, Problem = NoOp } end
ObjectVariations = { Shown = function(_, p_Variation) return p_Variation, false end }
BlueprintRecords = { BlueprintHasLayer = function() return false end, GetBlueprintOverrides = NoOp }
AssetFactory = { IsAssetGuid = NoOp, NameHash = NoOp }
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

local m_RockModel = Data("StaticModelEntityData", "rock-model")
local m_Rock = Data("ObjectBlueprint", "rock-blueprint")
m_Rock.name = "Props/Rock"
m_Rock.propertyConnections = {}
m_Rock.object = m_RockModel
ResourceManager = { FindInstanceByGuid = function() return m_Rock end }
EntityCreationParams = function() return {} end

-- An engine entity. A model stays invisible until it receives Enable.
local function NewEntity(p_Id, p_Data, p_Transform)
	local s_Entity = {
		instanceId = p_Id,
		typeInfo = { name = "ClientStaticModelEntity" },
		data = p_Data,
		transform = p_Transform,
		aabb = { min = Vec3(-1, -1, -1), max = Vec3(1, 1, 1) },
		aabbTransform = p_Transform,
		visible = false,
		callbacks = {},
		Init = NoOp
	}

	function s_Entity:Is(p_Type) return p_Type == "SpatialEntity" or p_Type == "GameEntity" end

	function s_Entity:RegisterDestroyCallback(p_Context, p_Callback)
		table.insert(self.callbacks, function() p_Callback(p_Context, self) end)
	end

	function s_Entity:FireEvent(p_Event)
		if p_Event == "Enable" then self.visible = true end
		if p_Event == "Disable" then self.visible = false end
	end

	function s_Entity:EngineDestroy()
		for _, l_Callback in ipairs(self.callbacks) do l_Callback() end
	end

	return s_Entity
end

-- EntityFactory:Create as the engine calls the hook
local function CreateEntity(p_Id, p_Data, p_Transform)
	local s_Entity = NewEntity(p_Id, p_Data, p_Transform)
	GameObjectManager:OnEntityCreate({ Call = function() return s_Entity end }, p_Data, p_Transform)
	return s_Entity
end

local m_NextId, m_LastModel

EntityManager = {
	CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
		local s_Bus
		GameObjectManager:OnEntityCreateFromBlueprint({
			Call = function()
				m_LastModel = CreateEntity(m_NextId, m_RockModel, p_Params.transform)
				s_Bus = { entities = { m_LastModel } }
				return s_Bus
			end,
			Return = NoOp
		}, p_Blueprint, p_Params.transform, p_Params.variationNameHash, nil)
		return s_Bus
	end
}

local function At(p_X) return LinearTransform(nil, Vec3(0, 1, 0), nil, Vec3(p_X, 0, 0)) end

-- What the SpawnGameObjectCommand of a copy does, followed by half a second of frames
local function SpawnCopy(p_Guid, p_EntityId)
	m_NextId = p_EntityId
	assert(GameObjectManager:InvokeBlueprintSpawn(p_Guid, "player", "rock", "rock-blueprint",
		{ guid = "root", typeName = "root" }, At(10), 0, false, {}, 1))
	for _ = 1, 30 do Timer:OnEngineUpdate(1 / 60, 1 / 60) end
	return m_LastModel
end

local m_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and "ok   " or "FAIL ") .. p_Name)
	if not p_Ok then m_Failed = m_Failed + 1 end
end

Timer:OnEngineUpdate(1 / 60, 1 / 60)

Check("copy with a new id is visible", SpawnCopy("COPY-1", 3946333056).visible)

-- An entity that belongs to no blueprint is created and destroyed again by the engine
local m_Projectile = CreateEntity(3946333200, Data("BulletEntityData", "bullet"), At(0))
m_Projectile:EngineDestroy()

local m_Copy = SpawnCopy("COPY-2", 3946333200)
Check("copy with the id of a destroyed entity is visible", m_Copy.visible)

GameObjectManager:SetTransform("COPY-2", At(25), false)
Check("that copy can be moved", m_Copy.transform.trans.x == 25)

GameObjectManager:DeleteGameObject("COPY-2")
Check("that copy is hidden when deleted", not m_Copy.visible)

-- The id of an entity that was part of an object
m_Copy:EngineDestroy()
Check("id can be reused once more", SpawnCopy("COPY-3", 3946333200).visible)

-- The game destroys the entity of an object that the editor still shows, and the next object gets the id
m_LastModel:EngineDestroy()
local m_Next = SpawnCopy("COPY-4", 3946333200)
GameObjectManager:DeleteGameObject("COPY-3")
Check("a click finds the object that has the id now", GameObjectManager.m_EntityOwners[3946333200] == GameObjectManager:GetGameObject("COPY-4"))
Check("deleting the older object leaves the newer one", m_Next.visible and GameObjectManager.m_ProcessedEntities[3946333200])

-- An entity that still exists keeps waiting for its object
local m_Waiting = CreateEntity(3946333488, Data("BulletEntityData", "bullet"), At(0))
CreateEntity(3946333632, Data("BulletEntityData", "bullet"), At(0)):EngineDestroy()
Check("living entity is still pending", GameObjectManager.m_PendingEntities[3946333488].entity == m_Waiting)

os.exit(m_Failed == 0 and 0 or 1)
