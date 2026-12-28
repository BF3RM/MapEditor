-- Offline test (no game): what the author changed on a part of a placed prefab is saved and done again after a load.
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
EMPTY_GUID, PREVIEW_GUID = 'empty', 'preview'
ServerTransactionManager = { QueueCommands = function(p_Self, p_Commands) p_Self.m_Queued = p_Commands end,
	SetLoadingProjectLastTransactionId = function() end }
GameObjectParentData = { GetRootParentData = function() return { typeName = 'custom_root' } end }

-- Only the position counts here.
function LinearTransform(p_From)
	local s_Trans = p_From and p_From.trans or { x = 0, y = 0, z = 0 }
	return { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 },
		trans = { x = s_Trans.x, y = s_Trans.y, z = s_Trans.z } }
end
local function At(p_X) return LinearTransform({ trans = { x = p_X, y = 0, z = 0 } }) end
function ToWorld(a, b) return At(a.trans.x + b.trans.x) end
function ToLocal(a, b) return At(a.trans.x - b.trans.x) end

dofile('ext/Shared/Enums/Enums.lua')
dofile('ext/Shared/Types/GameObject.lua')
dofile('ext/Shared/Types/GameObjectSaveData.lua')
dofile('ext/Shared/Modules/GameObjectManager.lua')
dofile('ext/Server/ProjectManager.lua')
ProjectManager.TranslateProjectRefs = function() end
ProjectManager.m_GUID_To_Timestamps = {}

local s_Ref = { GetTable = function() return { name = 'Objects/Test' } end }

---A prefab with two parts, as the spawn builds it.
local function Build()
	local function New(p_Guid, p_Origin, p_X, p_Parent, p_Children)
		local s_Object = GameObject { guid = p_Guid, name = 'Objects/Test', origin = p_Origin, isEnabled = true, isDeleted = false,
			variation = 0, transform = At(p_X), blueprintCtrRef = s_Ref, children = p_Children,
			parentData = { guid = p_Parent, typeName = p_Parent == EMPTY_GUID and 'custom_root' or 'PrefabBlueprint',
				GetTable = function() return { guid = p_Parent } end } }
		GameObjectManager.m_GameObjects[p_Guid] = s_Object
		return s_Object
	end
	GameObjectManager.m_GameObjects = {}
	local s_Parts = { New('B', GameObjectOriginType.CustomChild, 11, 'A'), New('C', GameObjectOriginType.CustomChild, 12, 'A') }
	return New('A', GameObjectOriginType.Custom, 10, EMPTY_GUID, s_Parts), s_Parts[1], s_Parts[2]
end

---Saves the scene, builds it again and runs the commands that the load queues.
local function SaveAndLoad()
	local s_Save = {}
	for _, l_Guid in ipairs({ 'A', 'B', 'C' }) do
		table.insert(s_Save, GameObjectSaveData(GameObjectManager.m_GameObjects[l_Guid]):GetAsTable())
	end
	local s_Prefab, s_Left, s_Right = Build()
	ProjectManager:CreateAndExecuteImitationCommands(s_Save)
	local s_Types = {}
	for _, l_Command in ipairs(ServerTransactionManager.m_Queued) do
		local s_Data = l_Command.gameObjectTransferData
		table.insert(s_Types, s_Data.guid .. ' ' .. l_Command.type)
		if l_Command.type == 'SpawnGameObjectCommand' then
			assert(s_Data.guid == 'A')
			s_Prefab:SetTransform(s_Data.transform, true, true)
		elseif l_Command.type == 'SetTransformCommand' then
			GameObjectManager:SetTransform(s_Data.guid, s_Data.transform, true)
		elseif l_Command.type == 'DisableGameObjectCommand' then
			GameObjectManager:DisableGameObject(s_Data.guid)
		end
	end
	return table.concat(s_Types, ', '), s_Prefab, s_Left, s_Right, s_Save
end

-- Nothing changed on a part: only the prefab is built, also after the whole prefab was moved or disabled.
local s_Prefab = Build()
s_Prefab:SetTransform(At(20), true)
local s_Types, _, s_Left = SaveAndLoad()
assert(s_Types == 'A SpawnGameObjectCommand', s_Types)
assert(s_Left.transform.trans.x == 21)
s_Prefab = Build()
s_Prefab:Disable()
assert(SaveAndLoad() == 'A SpawnGameObjectCommand, A DisableGameObjectCommand')

-- A moved and a disabled part come back, and a second save keeps them.
local _, s_B, s_C = Build()
s_B:SetTransform(At(15), true)
s_C:Disable()
for l_Save = 1, 2 do
	local s_Right, s_Save
	s_Types, _, s_Left, s_Right, s_Save = SaveAndLoad()
	assert(s_Types == 'A SpawnGameObjectCommand, B SetTransformCommand, C DisableGameObjectCommand', s_Types)
	assert(s_Left.transform.trans.x == 15 and s_Left.isEnabled and not s_Right.isEnabled and s_Right.transform.trans.x == 12)
	assert(table.concat(s_Save[2].changedFields) == 'transform' and s_Save[1].changedFields == nil)
end

-- A move that was undone is no change. An older save does not say what changed: its parts stay as they are built.
_, s_B = Build()
s_B:SetTransform(At(15), true)
s_B:SetTransform(At(11), true)
assert(SaveAndLoad() == 'A SpawnGameObjectCommand')
ProjectManager:CreateAndExecuteImitationCommands({
	{ guid = 'A', name = 'Objects/Test', origin = GameObjectOriginType.Custom, transform = At(10), blueprintCtrRef = { name = 'Objects/Test' } },
	{ guid = 'B', name = 'Old', origin = GameObjectOriginType.CustomChild, transform = At(99), isEnabled = false,
		blueprintCtrRef = { name = 'Objects/Test' }, parentData = { guid = 'A' } } })
assert(#ServerTransactionManager.m_Queued == 1)
print('part_changes_test: ok')
