-- Offline test (no game): the selectable flag (GH #328). A project stores it only when it is off, so a
-- save without it loads as before with every object selectable, and an object that is built anew
-- (undo of a delete, variation change) keeps it.
-- Run from the MapEditor root with Lua 5.4.
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Object = setmetatable({}, s_Class)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

function Logger() return s_Noop end
function Guid(p_Value) return p_Value end
SharedUtils, NetEvents, Events, Hooks, VehiclePreview = s_Noop, s_Noop, s_Noop, s_Noop, s_Noop
Realm = { Realm_Server = 1 }
ProjectLoadingState = { Loaded = 0 }
DataBaseManager = {}
ME_CONFIG = { LOAD_INJECTION = false }
ServerTransactionManager = { QueueCommands = function(p_Self, p_Commands) p_Self.m_Queued = p_Commands end,
	SetLoadingProjectLastTransactionId = function() end }
dofile('ext/Shared/Enums/Enums.lua')
dofile('ext/Shared/Types/GameObject.lua')
dofile('ext/Shared/Types/GameObjectSaveData.lua')
dofile('ext/Shared/Modules/GameObjectManager.lua')
dofile('ext/Shared/Modules/CommandActions.lua')
dofile('ext/Server/ProjectManager.lua')

local s_Ref = { GetTable = function() return { name = 'Objects/Test' } end }

local function NewObject(p_Guid, p_Origin, p_Children)
	return GameObject { guid = p_Guid, name = 'Objects/Test', origin = p_Origin, isEnabled = true, isDeleted = false,
		variation = 0, blueprintCtrRef = s_Ref, children = p_Children }
end

local function Save(p_Object) return GameObjectSaveData(p_Object):GetAsTable() end

local function Run(p_Guid, p_Selectable)
	return CommandActions.SetSelectable(nil, { type = 'SetSelectableCommand',
		gameObjectTransferData = { guid = p_Guid, isSelectable = p_Selectable } })
end

-- Default: selectable, and nothing about it in the save.
local s_Child = NewObject('B', GameObjectOriginType.Vanilla)
local s_Vanilla = NewObject('A', GameObjectOriginType.Vanilla, { s_Child })
assert(s_Vanilla.isSelectable == true and Save(s_Vanilla).isSelectable == nil)
assert(not s_Vanilla:IsUserModified())

-- Off: saved, for the object it was set on; its children follow.
GameObjectManager.m_GameObjects = { A = s_Vanilla, B = s_Child }
local s_Result, s_Response = Run('A', false)
assert(s_Response == CARResponseType.Success and s_Result.type == CARType.SetSelectable)
assert(s_Result.gameObjectTransferData.isSelectable == false)
assert(s_Vanilla:IsUserModified() and Save(s_Vanilla).isSelectable == false)
assert(s_Child.isSelectable == false and not s_Child:IsUserModified())

-- An object built anew under the same guid keeps it; another object is not affected.
local s_Respawned = NewObject('A', GameObjectOriginType.Custom)
GameObjectManager:RestoreSelectable(s_Respawned)
assert(s_Respawned.isSelectable == false)
local s_Other = NewObject('C', GameObjectOriginType.Custom)
GameObjectManager:RestoreSelectable(s_Other)
assert(s_Other.isSelectable == true)

-- On again: as if it was never touched.
Run('A', true)
assert(s_Vanilla.isSelectable and s_Child.isSelectable and not s_Vanilla:IsUserModified())
assert(Save(s_Vanilla).isSelectable == nil)
local s_Again = NewObject('A', GameObjectOriginType.Custom)
GameObjectManager:RestoreSelectable(s_Again)
assert(s_Again.isSelectable == true)

-- Bad input fails instead of making something unselectable.
assert(select(2, Run('A', nil)) == CARResponseType.Failure)
assert(select(2, Run('GONE', false)) == CARResponseType.Failure)

-- Loading a project.
ProjectManager.TranslateProjectRefs = function() end
ProjectManager.m_GUID_To_Timestamps = {}
GameObjectParentData = { GetRootParentData = function() return {} end }
local function Load(p_Origin, p_Flags)
	local s_Entry = { guid = 'a', name = 'Objects/Test', origin = p_Origin, transform = {},
		blueprintCtrRef = { name = 'Objects/Test' } }
	for l_Key, l_Value in pairs(p_Flags) do s_Entry[l_Key] = l_Value end
	ProjectManager:CreateAndExecuteImitationCommands({ s_Entry })
	local s_Types = {}
	for l_Index, l_Command in ipairs(ServerTransactionManager.m_Queued) do s_Types[l_Index] = l_Command.type end
	return table.concat(s_Types, ' '), ServerTransactionManager.m_Queued
end

assert(Load(GameObjectOriginType.Custom, {}) == 'SpawnGameObjectCommand') -- an older save
assert(Load(GameObjectOriginType.Vanilla, {}) == 'SetTransformCommand')
assert(Load(GameObjectOriginType.Custom, { isSelectable = false }) == 'SpawnGameObjectCommand SetSelectableCommand')
assert(Load(GameObjectOriginType.Custom, { isEnabled = false }) == 'SpawnGameObjectCommand DisableGameObjectCommand')
local s_Types, s_Commands = Load(GameObjectOriginType.Vanilla, { isSelectable = false, isEnabled = false })
assert(s_Types == 'SetTransformCommand DisableGameObjectCommand SetSelectableCommand')
assert(s_Commands[3].gameObjectTransferData.guid == 'A' and s_Commands[3].gameObjectTransferData.isSelectable == false)
-- A vanilla object can be missing on the server until the first client joins; these then wait for it.
for _, l_Command in ipairs(s_Commands) do assert(ServerTransactionManager.m_PendingProjectRecords[l_Command]) end

-- Clicking in the world goes through objects that are not selectable, to the one behind them.
require = function() return s_Noop end
RayCastFlags = {}
TerrainBrush = s_Noop
local s_VecMeta = {}
s_VecMeta.__add = function(a, b) return Vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
s_VecMeta.__mul = function(a, n) return Vec3(a.x * n, a.y * n, a.z * n) end
function Vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, s_VecMeta) end
local s_Walls = { { x = 10, guid = 'NEAR' }, { x = 20, guid = 'FAR' }, { x = 30, guid = '' } }
RaycastManager = { Raycast = function(_, p_From)
	for _, l_Wall in ipairs(s_Walls) do
		if l_Wall.x > p_From.x then return { position = Vec3(l_Wall.x, 0, 0), rigidBody = l_Wall.guid } end
	end
end }
dofile('ext/Client/__init__.lua')
local FindGuidAtPoint = MapEditorClient.FindGuidAtPoint
MapEditorClient.FindGuidAtPoint = function(_, _, p_Body) return p_Body end
GameObjectManager.m_GameObjects = { NEAR = NewObject('NEAR', 1), FAR = NewObject('FAR', 1) }
local function Pick() return MapEditorClient:PickAlongRay({ ox = 0, oy = 0, oz = 0, dx = 1, dy = 0, dz = 0 }) end
assert(Pick() == 'NEAR')
Run('NEAR', false)
assert(Pick() == 'FAR')
Run('FAR', false)
assert(Pick() == '')

-- A destroyed vehicle keeps the id of its entity, and the game gives that id to the next object.
local s_Wreck, s_New = NewObject('WRECK', 1), NewObject('NEW', 1)
s_Wreck.gameEntities, s_New.gameEntities = { [7] = { instanceId = 7 } }, { [7] = { instanceId = 7, entity = {} } }
for _, l_Objects in ipairs({ { WRECK = s_Wreck, NEW = s_New }, { WRECK = s_Wreck } }) do
	GameObjectManager.m_GameObjects = l_Objects
	local s_Wanted = l_Objects.NEW and 'NEW' or ''
	s_Wreck.transform, s_New.transform = { trans = Vec3(1000, 0, 0) }, { trans = Vec3(1000, 0, 0) }
	assert(FindGuidAtPoint(MapEditorClient, Vec3(0, 0, 0), { instanceId = 7 }) == s_Wanted, 'a click selects the new object')
end

print('selectable_test: all passed')
