-- Offline test of the save-format upgrade (no game): ProjectManager:UpgradeSaveStructure against
-- real save files, e.g. RealityMod's 0.1.1 / 0.1.2 saves (BF3RM/RMLevelLoaderGen in/map_saves/).
--
--     ~/Projects/vu-devenv/tools/lua54 tools/e2e/server/save_upgrade_test.lua <save.json>...
--
-- This is the path every save written by the `development` branch takes on its first import or
-- project load: missing timestamps are filled in, colliding ones are re-spaced once, edit chains
-- become EbxEdits records (SaveConverter), and the header is stamped 0.3.0. What must hold for each file:
--   * it upgrades (no error) and comes out as 0.3.0
--   * no object is lost or invented (same guid multiset)
--   * every object has a timestamp and no two share one (the 0.1.3 ordering guarantee)
--   * a save whose stamps were already present and unique keeps them and keeps its order
--   * upgrading the result again changes nothing
-- Plus one synthetic check: a save from a NEWER format is refused, not mangled.

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'

-- ---- stubs ----------------------------------------------------------------------------------------
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Obj = setmetatable({}, p_Self)
		if s_Obj.__init then s_Obj:__init(...) end
		return s_Obj
	end })
	return s_Class
end

Logger = class('Logger')
function Logger:__init() end
function Logger:Write() end
function Logger:Warning() end
function Logger:Error() end
function Logger:WriteTable() end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
NetEvents, Events, Hooks = s_Noop, s_Noop, s_Noop
ProjectLoadingState = { Loaded = 0 }
DataBaseManager = { m_ExportHeaderName = 'header', m_ExportDataName = 'data' }
dofile(ROOT .. '/ext/Shared/Enums/Enums.lua')

ME_CONFIG = { COMPONENT_ADD_DEFAULT_REALM = {} }
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end }
ResourceManager = { SearchForInstanceByGuid = function() return nil end }
Guid = function(p_Text) return p_Text end
isPrintable = function(p_Type) return p_Type == 'Boolean' end
package.preload['ShaderEditServer'] = function() return {} end
package.preload['GameplayProject'] = function() return true end
package.preload['BuildLevel'] = function() return {} end
package.preload['AuthoringProject'] = function() return {} end
package.preload['__shared/EbxEdits'] = function() return dofile(ROOT .. '/ext/Shared/EbxEdits.lua') end
package.preload['SaveConverter'] = function() return dofile(ROOT .. '/ext/Server/SaveConverter.lua') end

-- ---- minimal JSON decoder (objects, arrays, strings, numbers, true/false/null) ------------------
local function DecodeJson(p_Text)
	local s_Pos = 1
	local s_Value

	local function SkipWs()
		s_Pos = p_Text:find('[^ \t\r\n]', s_Pos) or #p_Text + 1
	end

	local s_Escapes = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }

	local function String()
		local s_Out = {}
		s_Pos = s_Pos + 1
		while true do
			local s_Start, s_End = p_Text:find('["\\]', s_Pos)
			table.insert(s_Out, p_Text:sub(s_Pos, s_Start - 1))
			if p_Text:sub(s_Start, s_Start) == '"' then
				s_Pos = s_Start + 1
				return table.concat(s_Out)
			end
			local s_Esc = p_Text:sub(s_Start + 1, s_Start + 1)
			if s_Esc == 'u' then
				table.insert(s_Out, utf8.char(tonumber(p_Text:sub(s_Start + 2, s_Start + 5), 16)))
				s_Pos = s_Start + 6
			else
				table.insert(s_Out, s_Escapes[s_Esc])
				s_Pos = s_Start + 2
			end
		end
	end

	function s_Value()
		SkipWs()
		local s_Char = p_Text:sub(s_Pos, s_Pos)
		if s_Char == '{' then
			local s_Obj = {}
			s_Pos = s_Pos + 1
			SkipWs()
			if p_Text:sub(s_Pos, s_Pos) == '}' then s_Pos = s_Pos + 1 return s_Obj end
			while true do
				SkipWs()
				local s_Key = String()
				SkipWs()
				s_Pos = s_Pos + 1 -- ':'
				s_Obj[s_Key] = s_Value()
				SkipWs()
				local s_Sep = p_Text:sub(s_Pos, s_Pos)
				s_Pos = s_Pos + 1
				if s_Sep == '}' then return s_Obj end
			end
		elseif s_Char == '[' then
			local s_Arr = {}
			s_Pos = s_Pos + 1
			SkipWs()
			if p_Text:sub(s_Pos, s_Pos) == ']' then s_Pos = s_Pos + 1 return s_Arr end
			while true do
				table.insert(s_Arr, s_Value())
				SkipWs()
				local s_Sep = p_Text:sub(s_Pos, s_Pos)
				s_Pos = s_Pos + 1
				if s_Sep == ']' then return s_Arr end
			end
		elseif s_Char == '"' then
			return String()
		elseif p_Text:sub(s_Pos, s_Pos + 3) == 'true' then
			s_Pos = s_Pos + 4 return true
		elseif p_Text:sub(s_Pos, s_Pos + 4) == 'false' then
			s_Pos = s_Pos + 5 return false
		elseif p_Text:sub(s_Pos, s_Pos + 3) == 'null' then
			s_Pos = s_Pos + 4 return nil
		else
			local s_Start, s_End = p_Text:find('^-?[%d.eE+-]+', s_Pos)
			s_Pos = s_End + 1
			return math.tointeger(tonumber(p_Text:sub(s_Start, s_End))) or tonumber(p_Text:sub(s_Start, s_End))
		end
	end

	return s_Value()
end

-- ---- load the code under test ---------------------------------------------------------------------
dofile(ROOT .. '/ext/Server/ProjectManager.lua')
local PM = ProjectManager

local s_Passed, s_Failed = 0, 0

local function Check(p_Name, p_Ok, p_Detail)
	if p_Ok then
		s_Passed = s_Passed + 1
		print('  PASS ' .. p_Name)
	else
		s_Failed = s_Failed + 1
		print('  FAIL ' .. p_Name .. (p_Detail and (' -- ' .. tostring(p_Detail)) or ''))
	end
end

local function Snapshot(p_Data)
	local s_Guids, s_Stamps = {}, {}
	for l_Index, l_Entry in ipairs(p_Data) do
		s_Guids[l_Index] = tostring(l_Entry.guid)
		s_Stamps[l_Index] = l_Entry.timeStamp
	end
	return s_Guids, s_Stamps
end

local function Multiset(p_List)
	local s_Set = {}
	for _, l_Value in ipairs(p_List) do s_Set[l_Value] = (s_Set[l_Value] or 0) + 1 end
	return s_Set
end

local function SameMultiset(p_A, p_B)
	local s_A, s_B = Multiset(p_A), Multiset(p_B)
	for l_Key, l_Count in pairs(s_A) do if s_B[l_Key] ~= l_Count then return false end end
	for l_Key, l_Count in pairs(s_B) do if s_A[l_Key] ~= l_Count then return false end end
	return true
end

for _, l_Path in ipairs(arg) do
	local s_File = assert(io.open(l_Path, 'r'))
	local s_Save = DecodeJson(s_File:read('a'))
	s_File:close()

	local s_From = tostring(s_Save.header.saveVersion)
	local s_Guids, s_Stamps = Snapshot(s_Save.data)
	local s_HadUnique = true
	local s_Seen = {}
	for l_Index = 1, #s_Guids do
		local s_Stamp = s_Stamps[l_Index]
		if s_Stamp == nil or s_Seen[s_Stamp] then s_HadUnique = false end
		if s_Stamp ~= nil then s_Seen[s_Stamp] = true end
	end

	print(l_Path:match('[^/]*$') .. ' (' .. s_From .. ', ' .. #s_Guids .. ' objects, stamps ' ..
		(s_HadUnique and 'complete+unique' or 'missing/colliding') .. ')')

	local s_Out, s_Err = PM:UpgradeSaveStructure(s_Save)
	Check('upgrades', s_Out ~= nil, s_Err)

	if s_Out then
		Check('stamped 0.3.0', s_Out.header.saveVersion == '0.3.0', s_Out.header.saveVersion)

		local s_NewGuids, s_NewStamps = Snapshot(s_Out.data)
		Check('same objects', #s_NewGuids == #s_Guids and SameMultiset(s_Guids, s_NewGuids))

		local s_AllUnique, s_SeenNew = true, {}
		for l_Index = 1, #s_NewGuids do
			local s_Stamp = s_NewStamps[l_Index]
			if s_Stamp == nil or s_SeenNew[s_Stamp] then s_AllUnique = false end
			if s_Stamp ~= nil then s_SeenNew[s_Stamp] = true end
		end
		Check('every object has a unique timestamp', s_AllUnique)

		if s_HadUnique then
			local s_Kept = true
			for l_Index = 1, #s_Guids do
				if s_NewGuids[l_Index] ~= s_Guids[l_Index] or s_NewStamps[l_Index] ~= s_Stamps[l_Index] then
					s_Kept = false
					break
				end
			end
			Check('collision-free save keeps its stamps and order', s_Kept)
		end

		local s_AgainGuids, s_AgainStamps = Snapshot(s_Out.data)
		local s_Again = PM:UpgradeSaveStructure(s_Out)
		local s_Guids2, s_Stamps2 = Snapshot(s_Again.data)
		local s_Idem = true
		for l_Index = 1, #s_AgainGuids do
			if s_Guids2[l_Index] ~= s_AgainGuids[l_Index] or s_Stamps2[l_Index] ~= s_AgainStamps[l_Index] then
				s_Idem = false
				break
			end
		end
		Check('second upgrade is a no-op', s_Idem)
	end
end

print('edit chains of a 0.1.3 save')
local s_Chain = { field = 'object', value = { field = 'enabled', type = 'Boolean', value = false, oldValue = true } }
local s_Old = PM:UpgradeSaveStructure({ header = { saveVersion = '0.1.3' }, data = { { guid = 'A', timeStamp = 1, overrides = { ['.object.enabled'] = s_Chain } } } })
local s_Record = s_Old and s_Old.data[1].overrides['object.enabled']
Check('a chain override becomes a set record', s_Record ~= nil and s_Record.op == 'set' and s_Record.value == false and s_Record.stock == true)

print('settings of a 0.1.3 save that this release does not read')
local _, s_Lost = PM:UpgradeSaveStructure({ header = { saveVersion = '0.1.3', bundleManifest = { packs = { 'coop' } } },
	data = { { guid = 'A', timeStamp = 1 } } })
Check('the author is told', s_Lost ~= nil and s_Lost:find('packs: coop', 1, true) ~= nil, s_Lost)
local s_Kept, s_Nothing = PM:UpgradeSaveStructure({ header = { saveVersion = '0.1.3' },
	data = { { guid = 'A', timeStamp = 1, isSelectable = false }, { guid = 'B', timeStamp = 2 } } })
Check('an object that cannot be selected stays so, without a message', s_Nothing == nil and s_Kept.data[1].isSelectable == false and
	s_Kept.data[2].isSelectable == nil, s_Nothing)

print('newer format')
local s_Refused, s_Msg = PM:UpgradeSaveStructure({ header = { saveVersion = '0.3.1' }, data = {} })
Check('a newer save format is refused, not mangled', s_Refused == nil and s_Msg ~= nil, s_Msg)

print(s_Passed .. ' passed, ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
