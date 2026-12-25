-- The Console of the editor tells what a project load could not do. Run from the repo root: lua5.4 <this file>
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
Logger, Events, NetEvents = function() return s_Noop end, s_Noop, s_Noop
json = { encode = function(p_Value) return p_Value end }
local s_Shown = nil
CommandActionType = { SpawnGameObjectCommand = 'SpawnGameObjectCommand' }
local m_Lines = {}
WebUpdater = { m_TakesResponses = true, AddUpdate = function(_, p_Name, p_Update)
	assert(p_Name == 'CommandRefused')
	table.insert(m_Lines, p_Update.reason)
end }
WebUI = { ExecuteJS = function(_, p_Script) s_Shown = p_Script end }
dofile('ext/Client/ClientTransactionManager.lua')

local function Load(p_Unplaced, p_Unchanged)
	s_Shown = nil
	ClientTransactionManager.m_IsPlayerReady = true
	ClientTransactionManager:OnServerLoadProgress({ done = true, processed = 9, total = 9, unplaced = p_Unplaced, unchanged = p_Unchanged })
	return s_Shown
end

assert(Load(0, 0) == nil, 'nothing to tell')
assert(Load(3, 0):find('3 objects of the project are not in the level', 1, true) and not s_Shown:find('objects of the level', 1, true), s_Shown)
assert(Load(0, 2):find('2 objects of the level are not as the project has them', 1, true) and
	not s_Shown:find('of the project are not in', 1, true), s_Shown)
assert(Load(3, 2):find('3 objects', 1, true) and s_Shown:find('2 objects', 1, true) and s_Shown:find('A save keeps', 1, true), s_Shown)

-- The Output Log has a line for each reason, once for a load.
local function Progress(p_IsDone, p_Refused)
	m_Lines = {}
	ClientTransactionManager:OnServerLoadProgress({ done = p_IsDone, processed = 0, total = 9, unplaced = 1, unchanged = 0, refused = p_Refused })
	return table.concat(m_Lines, '|')
end
Progress(false, {})
assert(Progress(true, { ['no WALL'] = true }) == 'no WALL', 'the reason is told')
assert(Progress(true, { ['no WALL'] = true }) == '', 'a resync does not tell it again')
ClientTransactionManager:ReportRefusedInLoad()
assert(m_Lines[1] == 'no WALL', 'a page that boots later gets it')
Progress(false, {})
assert(Progress(true, { ['no TREE'] = true }) == 'no TREE', 'the next load has its own')
print('load_message_test: ok')
