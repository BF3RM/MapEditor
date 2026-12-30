-- Offline test (no game): undoing the delete of a custom object, or redoing its spawn, gives it back
-- its creation stamp. Saves are ordered by that stamp, so it keeps its place in the scene tree (GH #26).
-- Run from the MapEditor root with Lua 5.4.
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class() return setmetatable({}, { __call = function(p_Class) return p_Class end }) end
function Logger() return s_Noop end
function Guid(p_Value) return p_Value end
SharedUtils = s_Noop
Realm = {}
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
ShellPool, VehiclePreview = s_Noop, s_Noop
AssetFactory = { IsAssetGuid = function() return false end }
ResourceManager = { FindInstanceByGuid = function()
	return { instanceGuid = 'BLUEPRINT', name = 'Objects/Test', typeInfo = { name = 'ObjectBlueprint' } }
end }
function ObjectBlueprint(p_Value) return p_Value end

dofile('ext/Shared/Modules/GameObjectManager.lua')
local GOM = GameObjectManager
GOM.UntrackDescendants = function() end
GOM.ForgetEntitiesOf = function() end
GOM.IsPlaceholderBlueprint = function() return false end

local function NewManager()
	local s_Manager = setmetatable({}, { __index = GOM })
	s_Manager.m_GameObjects = {}
	s_Manager.m_SpatialEntityCount = 0
	s_Manager.m_InstanceClones, s_Manager.m_PendingReinstantiate, s_Manager.m_Placeholders = {}, {}, {}
	s_Manager.m_ReplacedVanilla = {}
	s_Manager.m_PendingCustomBlueprintGuids, s_Manager.m_DeletedTimeStamps = {}, {}
	-- Stops InvokeBlueprintSpawn after it queued the spawn, before it needs the engine.
	s_Manager.m_WritableBlueprints = { BLUEPRINT = 'Objects/Test' }
	s_Manager.m_DeletedParts, s_Manager.m_RemovedParts, s_Manager.m_DeletedNames, s_Manager.m_DeletedHidden = {}, {}, {}, {}
	return s_Manager
end

local function Place(p_Manager, p_Guid, p_TimeStamp)
	p_Manager.m_GameObjects[p_Guid] = { guid = p_Guid, origin = GameObjectOriginType.Custom, timeStamp = p_TimeStamp,
		isDeleted = false, Destroy = function() end }
end

local function SpawnStamp(p_Manager, p_Guid, p_TimeStamp)
	p_Manager:InvokeBlueprintSpawn(p_Guid, 'test', 'PARTITION', 'BLUEPRINT', {}, {}, 0, false, nil, p_TimeStamp)
	return p_Manager.m_PendingCustomBlueprintGuids.BLUEPRINT.timeStamp
end

local s_Manager = NewManager()
Place(s_Manager, 'AAAA-1', 1001)
Place(s_Manager, 'AAAA-2', 1002)
assert(s_Manager:DeleteGameObject('AAAA-1'))
assert(s_Manager.m_GameObjects['AAAA-1'] == nil)

assert(SpawnStamp(s_Manager, 'AAAA-1') == 1001, 'the undeleted object lost its stamp')
assert(SpawnStamp(s_Manager, 'aaaa-1') == 1001, 'the guid of a WebUI command can be lower case')
assert(SpawnStamp(s_Manager, 'AAAA-3') == nil, 'a new object must get a new stamp')
assert(SpawnStamp(s_Manager, 'AAAA-1', 7) == 7, 'a stamp given by the caller (project load) wins')

print('undelete_order_test: all passed')
