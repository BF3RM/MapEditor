-- A mod.db with several saves of one project keeps all of them, each with a name of its own. DataBaseManager is the real one,
-- the database a table that knows its two statements. Run from the repo root: lua5.4 <this file>
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
end

local s_Log = ''
local s_Logger = { Write = function() end, Warning = function(_, p_Text) s_Log = s_Log .. p_Text end,
	Error = function(_, p_Text) error(p_Text) end }
Logger = function() return s_Logger end

local s_Headers = {}
SQL = { Open = function() return true end, Error = function() return 'error' end,
	Query = function(_, p_Query, ...)
		if p_Query:find('UPDATE project_header SET project_name', 1, true) then
			assert(p_Query == 'UPDATE project_header SET project_name = ? WHERE id = ?', p_Query)
			local s_Name, s_Id = ...
			for _, l_Row in ipairs(s_Headers) do
				if l_Row.id == s_Id then l_Row.project_name = s_Name end
			end
		elseif p_Query == 'SELECT id, project_name FROM project_header ORDER BY id DESC' then
			local s_Rows = {}
			for i = #s_Headers, 1, -1 do
				table.insert(s_Rows, { id = s_Headers[i].id, project_name = s_Headers[i].project_name })
			end
			return s_Rows
		end
		return {}
	end }

local function Start(...)
	s_Headers, s_Log = {}, ''
	for l_Index, l_Name in ipairs({ ... }) do
		-- SQLite gives numbers as floats.
		s_Headers[l_Index] = { id = l_Index + 0.0, project_name = l_Name }
	end
	dofile('ext/Server/DataBaseManager.lua')
end

local function Names()
	local s_Names = {}
	for l_Index, l_Row in ipairs(s_Headers) do s_Names[l_Index] = l_Row.project_name end
	return table.concat(s_Names, ', ')
end

Start('K', 'K', 'Metro', 'K')
assert(Names() == 'K (save 1), K (save 2), Metro, K', Names())
assert(s_Log:find('Renamed 2 older saves', 1, true), 'the log tells how many: ' .. s_Log)

s_Log = ''
dofile('ext/Server/DataBaseManager.lua')
assert(Names() == 'K (save 1), K (save 2), Metro, K' and s_Log == '', 'a second start changes nothing')

-- The author has a project with the name that an older save would get.
Start('K', 'K (save 1)', 'K (save 1) 2', 'K')
assert(Names() == 'K (save 1) 3, K (save 1), K (save 1) 2, K', Names())
print('mod_db_names_test: ok')
