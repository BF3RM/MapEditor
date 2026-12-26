-- Offline test (no game): updating an editor prefab from one placed instance, and bringing the other copies up to it.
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

-- Positions along x are enough: a transform is { trans, .. } and ToWorld / ToLocal add and subtract.
local s_Zero = { x = 0, y = 0, z = 0 }
function Vec3(x, y, z) return { x = x, y = y, z = z } end
function LinearTransform(p_Left, p_Up, p_Forward, p_Trans)
	return { left = p_Left or s_Zero, up = p_Up or s_Zero, forward = p_Forward or s_Zero, trans = p_Trans or s_Zero }
end
local function At(x) return LinearTransform(nil, nil, nil, Vec3(x, 0, 0)) end
function ToWorld(a, b) return At(a.trans.x + b.trans.x) end
function ToLocal(a, b) return At(a.trans.x - b.trans.x) end

local s_Sent = {}
NetEvents = { Subscribe = function() end, BroadcastLocal = function(_, p_Name, p_Data) s_Sent[p_Name] = p_Data end }
CommandActionType = { SpawnGameObjectCommand = 'Spawn', DeleteGameObjectCommand = 'Delete' }
GameObjectParentData = { GetRootParentData = function() end }
SharedUtils = { GetTimeMS = function() return 0 end }

-- The table is the "JSON".
json = { encode = function(p_Value) return p_Value end, decode = function(p_Value) return p_Value end }
local s_Rows = {}
SQL = { Open = function() end, Error = function() return '' end, Query = function(_, p_Query, ...)
	local s_Args = { ... }
	if p_Query:find('^INSERT') then
		s_Rows[s_Args[1]] = { name = s_Args[1], version = s_Args[2], data = s_Args[4] }
	elseif p_Query:find('WHERE name = %? LIMIT') then
		return { s_Rows[s_Args[1]] }
	end
	return { {} }
end }

GameObjectManager = { m_GameObjects = {}, GetGameObject = function(p_Self, p_Guid) return p_Self.m_GameObjects[p_Guid] end }
local s_NextGuid = 0
function GenerateCustomGuid() s_NextGuid = s_NextGuid + 1 return 'G' .. s_NextGuid end

local function Spawn(p_Data)
	GameObjectManager.m_GameObjects[p_Data.guid] = { guid = p_Data.guid, name = p_Data.name, transform = p_Data.transform,
		blueprintCtrRef = { GetTable = function() return {} end }, prefab = p_Data.prefab }
end
local s_Commands = 0
ServerTransactionManager = { QueueCommands = function(_, p_Commands)
	for _, l_Command in ipairs(p_Commands) do
		s_Commands = s_Commands + 1
		if l_Command.type == 'Spawn' then
			Spawn(l_Command.gameObjectTransferData)
		else
			GameObjectManager.m_GameObjects[l_Command.gameObjectTransferData.guid] = nil
		end
	end
end }

dofile('ext/Server/PrefabManager.lua')

local function Positions(p_InstanceId)
	local s_Out = {}
	for _, l_GO in ipairs(PrefabManager:InstanceMembers(p_InstanceId)) do
		table.insert(s_Out, string.format('%d@%d v%d', l_GO.prefab.member, l_GO.transform.trans.x, l_GO.prefab.version))
	end
	return table.concat(s_Out, ' ')
end

for l_Guid, l_X in pairs({ A = 100, B = 101, C = 102 }) do Spawn({ guid = l_Guid, name = l_Guid, transform = At(l_X) }) end
local _, s_Version, s_Source = PrefabManager:Save('Camp', { 'A', 'B', 'C' })
assert(s_Version == 1 and Positions(s_Source) == '1@100 v1 2@101 v1 3@102 v1')
local _, s_Copy = PrefabManager:Place('Camp', At(200))
local _, s_Other = PrefabManager:Place('Camp', At(300))
assert(Positions(s_Copy) == '1@200 v1 2@201 v1 3@202 v1')

-- An update reaches the page: the tags have the new version.
GameObjectManager.m_GameObjects.B.transform = At(105)
s_Sent['MapEditorClient:PrefabTags'] = nil
assert(PrefabManager:Update(s_Source))
assert(#s_Sent['MapEditorClient:PrefabTags'] == 3 and s_Sent['MapEditorClient:PrefabTags'][1].prefab.version == 2)
assert(Positions(s_Copy) == '1@200 v1 2@201 v1 3@202 v1')

-- The copies follow when asked to, and only the older ones are built again.
local s_Ok, s_Count = PrefabManager:UpdateCopies('Camp')
assert(s_Ok and s_Count == 2)
assert(Positions(s_Copy) == '1@200 v2 2@205 v2 3@202 v2', Positions(s_Copy))
assert(GameObjectManager.m_GameObjects.A ~= nil)
s_Commands = 0
s_Ok, s_Count = PrefabManager:UpdateCopies('Camp')
assert(s_Ok and s_Count == 0 and s_Commands == 0)

-- The pivot object is deleted: nothing else shifts, neither in a revert nor in the copies.
for _, l_GO in ipairs(PrefabManager:InstanceMembers(s_Other)) do
	if l_GO.prefab.member == 1 then GameObjectManager.m_GameObjects[l_GO.guid] = nil end
end
assert(PrefabManager:Revert(s_Other) and Positions(s_Other) == '1@300 v2 2@305 v2 3@302 v2', Positions(s_Other))
GameObjectManager.m_GameObjects.A = nil
assert(PrefabManager:Update(s_Source) and Positions(s_Source) == '2@105 v3 3@102 v3')
assert(PrefabManager:UpdateCopies('Camp') and Positions(s_Copy) == '2@205 v3 3@202 v3', Positions(s_Copy))
assert(PrefabManager:Revert(s_Copy) and Positions(s_Copy) == '2@205 v3 3@202 v3')

-- A prefab that was deleted from the library: its placed objects stay.
s_Rows.Camp = nil
s_Ok = PrefabManager:Revert(s_Copy)
assert(not s_Ok and Positions(s_Copy) == '2@205 v3 3@202 v3')
print('prefab_copies_test: ok')
