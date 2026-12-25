-- Offline test (no game): Remove from project takes a loaded dependency out of the project, unless a placed object uses
-- it. Run from the root of the repo:
--
--     lua5.4 tools/e2e/server/remove_dependency_test.lua
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function()
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init()
		return s_Instance
	end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
Logger = function() return s_Noop end
Events, Hooks = s_Noop, s_Noop

local s_Answer, s_Sent, s_Changes = nil, nil, 0
NetEvents = { Subscribe = function() end,
	SendToLocal = function(_, _, _, p_Result) s_Answer = p_Result end,
	BroadcastRetainedLocal = function(_, _, p_List) s_Sent = p_List end }
SharedUtils = { IsClientModule = function() return false end, GetLevelName = function() return 'Levels/MP_001/MP_001' end }
Guid = function(p_Text) return p_Text end
-- Everything is in the level.
ResourceManager = { MountSuperBundle = function() end, FindDatabasePartition = function() return {} end,
	GetBundlesFromMountedSuperBundle = function(_, p_Name) return { p_Name } end }
BuildTest = { IsActive = function() return false end, Changed = function() s_Changes = s_Changes + 1 end }
GameObjectManager = { m_GameObjects = { TREE = { name = 'Props/Lamp', blueprintCtrRef = { partitionGuid = 'AAAA' } } } }
local s_Unplaced = {}
ServerTransactionManager = { GetUnplacedRecords = function() return s_Unplaced end }
dofile('ext/Shared/Modules/ProjectDependencies.lua')

local function Record(p_Id)
	return { id = p_Id, name = 'Props/' .. p_Id, source = 'Levels/MP_003/MP_003', bundles = { 'Levels/MP_003/MP_003' } }
end

local s_Failed = 0
local function Check(p_What, p_Ok)
	print((p_Ok and 'PASS  ' or 'FAIL  ') .. p_What)
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

ProjectDependencies:Set({ Record('aaaa'), Record('bbbb') })
assert(s_Sent[1].state == 'loaded' and s_Sent[2].state == 'loaded')

ProjectDependencies:OnRemove('ALICE', 'aaaa')
Check('one that a placed object uses stays, and the answer names the object', not s_Answer.ok and s_Answer.id == 'aaaa' and
	s_Answer.reason == 'It is used by Props/Lamp' and #ProjectDependencies:Get() == 2 and s_Changes == 0)

ProjectDependencies:OnRemove('ALICE', 'bbbb')
Check('one that nothing uses leaves the project, and every client hears it', s_Answer.ok and #s_Sent == 1 and
	#ProjectDependencies:Get() == 1 and s_Changes == 1)

GameObjectManager.m_GameObjects = {}
s_Unplaced = { { name = 'Props/Lamp', blueprintCtrRef = { partitionGuid = 'AAAA' } } }
ProjectDependencies:OnRemove('ALICE', 'aaaa')
Check('one that an unplaced object needs stays', not s_Answer.ok and #ProjectDependencies:Get() == 1)

s_Unplaced = {}
ProjectDependencies:OnRemove('ALICE', 'aaaa')
Check('the first one goes once its object is deleted', s_Answer.ok and #ProjectDependencies:Get() == 0)

print(s_Failed == 0 and 'remove dependency: all checks passed' or 'remove dependency: ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
