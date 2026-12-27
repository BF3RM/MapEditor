-- An effect that the author turned must play. The game stops it, also after Start, until it is made again (GH #289).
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
UpdatePass = { UpdatePass_PreSim = 0, UpdatePass_PostSim = 1 }
CARType, CARResponseType = { SetTransform = 1 }, { Success = 1, Queue = 2, Failure = 3 }
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
ME_CONFIG = { LOAD_VANILLA = true }
EMPTY_GUID, HAVOK_GUID, PREVIEW_GUID = "empty", "havok", "preview"

-- Only instances of blueprint partitions are known, as in the real InstanceParser
local m_Partitions = { ["fire-blueprint"] = "fire", ["fire-effect"] = "fire", ["rock-blueprint"] = "fire" }
InstanceParser = { GetPartition = function(_, p_Guid) return m_Partitions[tostring(p_Guid)] end }

local function LoadShared(p_File) return dofile("ext/Shared/" .. p_File .. ".lua") end

for _, l_File in ipairs { "Util/matrix", "Util/StringExtensions" } do
	package.preload["__shared/" .. l_File] = function() return LoadShared(l_File) end
end

package.preload["__shared/EbxEdits"] = function() return {} end
package.preload["__shared/ProjectLevel"] = function() return { AddLevelWater = NoOp } end
NetworkedPrefabs = { Place = NoOp, GiveReceived = NoOp }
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
	"Types/GameEntity", "Types/GameObject", "Types/GameObjectParentData", "Modules/CommandActions" } do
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

local m_Effect = Data("EffectEntityData", "fire-effect")
local m_Fire = Data("EffectBlueprint", "fire-blueprint")
m_Fire.name = "FX/Fire"
m_Fire.object = m_Effect
local m_Rock = Data("ObjectBlueprint", "rock-blueprint")
m_Rock.name = "Props/Rock"
m_Rock.propertyConnections = {}
EffectBlueprint = Cast
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return p_Guid == "fire-blueprint" and m_Fire or m_Rock end }
EntityCreationParams = function() return {} end

local m_Made, m_Last = 0, nil

-- An entity of the game. An effect plays only in the direction in which it was made.
local function NewEntity(p_Data, p_Transform)
	m_Made = m_Made + 1
	local s_Entity = { instanceId = m_Made, typeInfo = { name = "Client" }, data = p_Data, transform = p_Transform,
		aabb = { min = Vec3(-1, -1, -1), max = Vec3(1, 1, 1) }, aabbTransform = LinearTransform(), Init = NoOp, started = false }
	local s_Up = p_Transform.up

	function s_Entity:Is(p_Type) return p_Type == "SpatialEntity" or p_Type == "EffectEntity" end
	function s_Entity:RegisterDestroyCallback(p_Context, p_Callback) self.onDestroy = function() p_Callback(p_Context) end end
	function s_Entity:FireEvent(p_Event)
		if p_Event == "Start" then self.started = true elseif p_Event == "Stop" then self.started = false end
	end
	function s_Entity:Destroy() self.isGone = true self.onDestroy() end
	function s_Entity:IsPlaying()
		return not self.isGone and self.started and self.transform.up.x == s_Up.x and self.transform.up.y == s_Up.y
	end

	m_Last = s_Entity
	return s_Entity
end

EntityManager = {
	CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
		local s_Bus
		GameObjectManager:OnEntityCreateFromBlueprint({
			Call = function()
				local s_Entity = NewEntity(m_Effect, p_Params.transform)
				GameObjectManager:OnEntityCreate({ Call = function() return s_Entity end }, m_Effect, p_Params.transform)
				s_Bus = { entities = { s_Entity } }
				return s_Bus
			end,
			Return = NoOp
		}, p_Blueprint, p_Params.transform, p_Params.variationNameHash, nil)
		return s_Bus
	end
}

local function Wait() for _ = 1, 30 do Timer:OnEngineUpdate(1 / 60, 1 / 60) end end

local function Place(p_Guid, p_Blueprint)
	assert(GameObjectManager:InvokeBlueprintSpawn(p_Guid, "player", "fire", p_Blueprint, { guid = "root", typeName = "root" },
		LinearTransform(), 0, false, {}, 1))
	Wait()
	return m_Last
end

local TURNED = LinearTransform(Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(5, 0, 0))
ToWorld = function(_, p_Parent) return p_Parent end

local function Turn(p_Guid, p_Pass)
	local _, s_Response = CommandActions.SetTransform(nil, { type = "SetTransformCommand",
		gameObjectTransferData = { guid = p_Guid, transform = TURNED } }, p_Pass)
	Wait()
	return s_Response
end

local m_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and "ok   " or "FAIL ") .. p_Name)
	if not p_Ok then m_Failed = m_Failed + 1 end
end

Timer:OnEngineUpdate(1 / 60, 1 / 60)

local m_Old = Place("FIRE", "fire-blueprint")
Check("a placed effect plays", m_Old:IsPlaying())
Check("the turn waits for PreSim", Turn("FIRE", UpdatePass.UpdatePass_PostSim) == CARResponseType.Queue)
Check("the turn succeeds", Turn("FIRE", UpdatePass.UpdatePass_PreSim) == CARResponseType.Success)
Check("a turned effect plays", m_Last:IsPlaying() and m_Last.transform.up.x == 1)
Check("the effect in the old direction is gone", m_Last ~= m_Old and m_Old.isGone)
Check("it is still the same object", GameObjectManager:GetGameObject("FIRE").transform.trans.x == 5)

GameObjectManager:DisableGameObject("FIRE")
local m_Count = m_Made
Turn("FIRE", UpdatePass.UpdatePass_PreSim)
Check("a disabled effect stays off", m_Made == m_Count and not m_Last:IsPlaying())

Place("ROCK", "rock-blueprint")
m_Count = m_Made
Check("another object does not wait", Turn("ROCK", nil) == CARResponseType.Success)
Check("and is not made again", m_Made == m_Count)

os.exit(m_Failed == 0 and 0 or 1)
