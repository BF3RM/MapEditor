---@class DataBaseManager
DataBaseManager = class 'DataBaseManager'

local m_Logger = Logger("DataBaseManager", false)

local m_DB_Header_Table_Name = "project_header"
local m_ProjectName_Unique_Index = "idx_project_name"
local m_ProjectName_Text_Column_Name = "project_name"
local m_MapName_Text_Column_Name = "map_name"
local m_GameModeName_Text_Column_Name = "gamemode_name"
local m_RequiredBundles_Text_Column_Name = "required_bundles"
local m_SaveVersion_Text_Column_Name = "save_version"
local m_TimeStamp_Text_Column_Name = "timestamp"

local m_DB_Data_Table_Name = "project_data"
local m_ProjectHeader_Id_Column_Name = "project_header_id"
local m_SaveFile_Text_Column_Name = "save_file_json"

-- Per-instance blueprint clones, serialized as standalone EBX partitions so the level generator can
-- compile them into the custom bundle and repoint the object at its OWN blueprint (GH #396).
-- Without this, EBX overrides survive save/reload inside the editor but vanish silently at bake.
local m_DB_Ebx_Table_Name = "project_ebx"
-- Installed partitions from other bundles that the project places (ProjectDependencies), one row per record.
local m_DB_Dependencies_Table_Name = "project_dependencies"
local m_ObjectGuid_Text_Column_Name = "object_guid"
local m_PartitionName_Text_Column_Name = "partition_name"
local m_PartitionJson_Text_Column_Name = "partition_json"

-- Every table holding rows of one save, with its header id column (the list tools/import_save.py
-- keeps). VU denies PRAGMA, so foreign keys are off and ON DELETE CASCADE never runs: the rows of a
-- deleted or replaced save are removed from each of these by hand. The last four are the record tables
-- of saves older than 0.2.0 (SaveConverter reads them).
local m_Project_Tables = {
	{ m_DB_Data_Table_Name, m_ProjectHeader_Id_Column_Name },
	{ m_DB_Ebx_Table_Name, m_ProjectHeader_Id_Column_Name },
	{ m_DB_Dependencies_Table_Name, m_ProjectHeader_Id_Column_Name },
	{ "project_shaders", m_ProjectHeader_Id_Column_Name },
	{ "project_terrain_edits", "header_id" },
	{ "project_assets", m_ProjectHeader_Id_Column_Name },
	{ "project_edits", "header_id" },
	{ "project_blueprint_layer", m_ProjectHeader_Id_Column_Name },
	{ "project_vehicle_parts", "header_id" },
	{ "project_gameplay_edits", "header_id" },
	{ "project_level_connections", "header_id" },
}

-- A table that does not exist yet fails its DELETE, which is fine: it has no rows to remove.
local function DeleteProjectRows(p_HeaderId)
	for _, l_Table in ipairs(m_Project_Tables) do
		SQL:Query('DELETE FROM ' .. l_Table[1] .. ' WHERE ' .. l_Table[2] .. ' = ?', p_HeaderId)
	end
end

-- The asset authoring workspace of a project (AuthoringProject), by header id; 0 is the unsaved workspace. Not in
-- m_Project_Tables: a save replaces the rows of those, and these outlive a save. DeleteProject removes them.
local m_Authoring_Tables = { "authoring_workspace", "authoring_editor" }

function DataBaseManager:__init()
	m_Logger:Write("Initializing DataBaseManager")

	---@type string
	self.m_ExportHeaderName = "header"
	---@type string
	self.m_ExportDataName = "data"

	self:CreateOrUpdateDatabase()
	--TODO: maybe update all project save files' structure if they are not up-to-date?
end

---@param p_ProjectName string
---@param p_MapName string
---@param p_GameModeName string
---@param p_RequiredBundles table|string
---@param p_GameObjectSaveDatas table|string
---@param p_SaveVersion string
---@param p_TimeStamp number|nil
---@return boolean success, string|nil errorMessage
function DataBaseManager:SaveProject(p_ProjectName, p_MapName, p_GameModeName, p_RequiredBundles, p_GameObjectSaveDatas, p_SaveVersion, p_TimeStamp)
	local s_TimeStamp = p_TimeStamp or SharedUtils:GetTimeMS()

	local s_GameObjectSaveDatasJson = p_GameObjectSaveDatas
	local s_RequiredBundlesJson = p_RequiredBundles

	if type(p_GameObjectSaveDatas) ~= 'string' then
		s_GameObjectSaveDatasJson = json.encode(p_GameObjectSaveDatas)
	end
	---@cast s_GameObjectSaveDatasJson -table

	-- Round transform numbers to 3 decimals
	s_GameObjectSaveDatasJson = string.gsub(s_GameObjectSaveDatasJson, '(%"[xyz]%":%s*)([-]?%d+%.%d+)', function(prefix, n)
		return prefix .. string.format("%.3f", tonumber(n))
	end)

	if type(p_RequiredBundles) ~= 'string' then
		s_RequiredBundlesJson = json.encode(p_RequiredBundles)
	end
	---@cast s_RequiredBundlesJson -table

	local s_Success, s_ErrorMsg, s_HeaderId = self:SaveProjectHeader(p_ProjectName, p_MapName, p_GameModeName, s_RequiredBundlesJson, p_SaveVersion, s_TimeStamp)

	if s_Success then
		---@cast s_HeaderId -nil
		-- Pass the header id back: cloned-blueprint partitions are written against it afterwards
		-- (SaveProjectEbx), and the caller has no other way to learn which row it just created.
		local s_DataOk, s_DataErr = self:SaveProjectData(s_HeaderId, s_GameObjectSaveDatasJson)
		return s_DataOk, s_DataErr, s_HeaderId
	else
		return s_Success, s_ErrorMsg
	end
end

function DataBaseManager:CreateOrUpdateDatabase()
	m_Logger:Write("DataBaseManager:CreateOrUpdateDatabase()")

	if not SQL:Open() then
		return
	end

	-- Create our data table:
	local s_CreateProjectHeaderTableQuery = [[
		CREATE TABLE IF NOT EXISTS ]] .. m_DB_Header_Table_Name .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			]] .. m_ProjectName_Text_Column_Name .. [[ TEXT,
			]] .. m_MapName_Text_Column_Name .. [[ TEXT,
			]] .. m_GameModeName_Text_Column_Name .. [[ TEXT,
			]] .. m_RequiredBundles_Text_Column_Name .. [[ TEXT,
			]] .. m_TimeStamp_Text_Column_Name .. [[ INTEGER,
			]] .. m_SaveVersion_Text_Column_Name .. [[ TEXT
		);

		CREATE UNIQUE INDEX IF NOT EXISTS ]] .. m_ProjectName_Unique_Index .. [[ ON ]] .. m_DB_Header_Table_Name .. [[(]] .. m_ProjectName_Text_Column_Name .. [[);
	]]

	-- m_Logger:Write(createProjectHeaderTableQuery)

	if not SQL:Query(s_CreateProjectHeaderTableQuery) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	self:RenameOlderSaves()

	-- Add column if it doesn't exist (Added in savefile version 0.1.0)
	if not SQL:Query('SELECT ' .. m_SaveVersion_Text_Column_Name .. ' FROM ' .. m_DB_Header_Table_Name) then
		if not SQL:Query('ALTER TABLE ' .. m_DB_Header_Table_Name.. ' ADD COLUMN ' .. m_SaveVersion_Text_Column_Name .. ';') then
			m_Logger:Error('Failed to create save version column')
		end
		m_Logger:Write('Added save version column successfully')
	end

	-- Create our data table:
	local s_CreateProjectDataTableQuery = [[
		CREATE TABLE IF NOT EXISTS ]] .. m_DB_Data_Table_Name .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			]] .. m_ProjectHeader_Id_Column_Name .. [[ INTEGER REFERENCES ]] .. m_DB_Header_Table_Name.. [[(id) ON DELETE CASCADE,
			]] .. m_SaveFile_Text_Column_Name .. [[ TEXT
		);
	]]

	if not SQL:Query(s_CreateProjectDataTableQuery) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	-- Cloned-blueprint EBX table. Purely additive: a side table keyed by header id, so saves
	-- written before it existed still load and SAVE_VERSION does not move.
	local s_CreateProjectEbxTableQuery = [[
		CREATE TABLE IF NOT EXISTS ]] .. m_DB_Ebx_Table_Name .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			]] .. m_ProjectHeader_Id_Column_Name .. [[ INTEGER REFERENCES ]] .. m_DB_Header_Table_Name .. [[(id) ON DELETE CASCADE,
			]] .. m_ObjectGuid_Text_Column_Name .. [[ TEXT,
			]] .. m_PartitionName_Text_Column_Name .. [[ TEXT,
			]] .. m_PartitionJson_Text_Column_Name .. [[ TEXT
		);
	]]

	if not SQL:Query(s_CreateProjectEbxTableQuery) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	if not SQL:Query('CREATE TABLE IF NOT EXISTS project_shaders (project_header_id INTEGER PRIMARY KEY, shaders_json TEXT NOT NULL)') then
		m_Logger:Error('Could not create the shader table: ' .. SQL:Error())
		return
	end

	if not self:EnsureAuthoringTables() then
		return
	end

	m_Logger:Write("Successfully created database!")
end

---Other releases kept each save of a project as a header with the same name. A save here replaces all headers of its name,
---so the older ones get names of their own.
function DataBaseManager:RenameOlderSaves()
	local s_Rows = SQL:Query('SELECT id, project_name FROM project_header ORDER BY id DESC') or {}
	local s_IsTaken = {}
	local s_Older = {}

	for _, l_Row in ipairs(s_Rows) do
		if l_Row.project_name ~= nil then
			if s_IsTaken[l_Row.project_name] then
				table.insert(s_Older, l_Row)
			end

			s_IsTaken[l_Row.project_name] = true
		end
	end

	local s_Renamed = 0

	for _, l_Row in ipairs(s_Older) do
		local s_Name = l_Row.project_name .. ' (save ' .. math.floor(l_Row.id) .. ')'
		local s_Free = s_Name
		local s_Number = 2

		while s_IsTaken[s_Free] do
			s_Free = s_Name .. ' ' .. s_Number
			s_Number = s_Number + 1
		end

		if SQL:Query('UPDATE project_header SET project_name = ? WHERE id = ?', s_Free, l_Row.id) then
			s_IsTaken[s_Free] = true
			s_Renamed = s_Renamed + 1
		else
			m_Logger:Error('Could not rename save ' .. l_Row.id .. ' of ' .. l_Row.project_name .. ': ' .. tostring(SQL:Error()))
		end
	end

	if s_Renamed > 0 then
		m_Logger:Warning('Renamed ' .. s_Renamed .. ' older saves that had the name of a newer one to "NAME (save ID)"')
	end
end

---@param p_ProjectName string
---@param p_MapName string
---@param p_GameModeName string
---@param p_RequiredBundlesJson string
---@param p_SaveVersion string
---@param p_TimeStamp number
---@return boolean success, string|nil errorMessage, number|nil headerId
function DataBaseManager:SaveProjectHeader(p_ProjectName, p_MapName, p_GameModeName, p_RequiredBundlesJson, p_SaveVersion, p_TimeStamp)
	if p_ProjectName == nil or type(p_ProjectName) ~= "string" then
		return false, "Failed to save Project - header.projectName is invalid: " .. tostring(p_ProjectName)
	end

	if p_MapName == nil or type(p_MapName) ~= "string" then
		return false, "Failed to save Project - header.mapName is invalid: " .. tostring(p_MapName)
	end

	if p_GameModeName == nil or type(p_GameModeName) ~= "string" then
		return false, "Failed to save Project - header.gameModeName is invalid: " .. tostring(p_GameModeName)
	end

	if p_RequiredBundlesJson == nil or type(p_RequiredBundlesJson) ~= "string" then
		return false, "Failed to save Project - header.requiredBundles is invalid: " .. tostring(p_RequiredBundlesJson)
	end

	if p_SaveVersion == nil or type(p_SaveVersion) ~= "string" then
		return false, "Failed to save Project - header.saveVersion is invalid: " .. tostring(p_SaveVersion)
	end

	if p_TimeStamp == nil or type(p_TimeStamp) ~= "number" then
		return false, "Failed to save Project - header.timeStamp is invalid: " .. tostring(p_TimeStamp)
	end

	-- A save of an existing project keeps its header id (the armed boot project refers to it) and replaces its rows.
	-- The unique index on the name is never created (SQL:Query runs only the first statement of the create query),
	-- so older databases can hold several headers of one name: the newest is kept, the others go.
	local s_Rows = SQL:Query('SELECT id FROM ' .. m_DB_Header_Table_Name .. ' WHERE ' .. m_ProjectName_Text_Column_Name ..
		' = ? ORDER BY id DESC', p_ProjectName) or {}

	for l_Index, l_Row in ipairs(s_Rows) do
		DeleteProjectRows(l_Row.id)

		if l_Index > 1 then
			SQL:Query('DELETE FROM ' .. m_DB_Header_Table_Name .. ' WHERE id = ?', l_Row.id)
		end
	end

	m_Logger:Write("Saving header:")
	m_Logger:Write(p_ProjectName .. " | " .. p_MapName .. " | " .. p_GameModeName .. " | " .. p_RequiredBundlesJson .. " | " .. p_SaveVersion .. " | " .. tostring(p_TimeStamp))

	if s_Rows[1] ~= nil then
		local s_Query = 'UPDATE ' .. m_DB_Header_Table_Name .. ' SET ' .. m_MapName_Text_Column_Name .. ' = ?, ' ..
			m_GameModeName_Text_Column_Name .. ' = ?, ' .. m_RequiredBundles_Text_Column_Name .. ' = ?, ' ..
			m_SaveVersion_Text_Column_Name .. ' = ?, ' .. m_TimeStamp_Text_Column_Name .. ' = ? WHERE id = ?'

		if not SQL:Query(s_Query, p_MapName, p_GameModeName, p_RequiredBundlesJson, p_SaveVersion, p_TimeStamp, s_Rows[1].id) then
			m_Logger:Error('Failed to execute query: ' .. SQL:Error())
			return false, 'Internal database error, check server output for more info'
		end

		return true, nil, s_Rows[1].id
	end

	local s_Query = [[INSERT INTO ]] .. m_DB_Header_Table_Name .. [[ (]] .. m_ProjectName_Text_Column_Name .. [[, ]] .. m_MapName_Text_Column_Name .. [[, ]] .. m_GameModeName_Text_Column_Name .. [[, ]] .. m_RequiredBundles_Text_Column_Name .. [[, ]] .. m_SaveVersion_Text_Column_Name .. [[, ]] .. m_TimeStamp_Text_Column_Name ..[[) VALUES (?, ?, ?, ?, ?, ?)]]

	if not SQL:Query(s_Query, p_ProjectName, p_MapName, p_GameModeName, p_RequiredBundlesJson, p_SaveVersion, p_TimeStamp) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return false, 'Internal database error, check server output for more info'
	end

	m_Logger:Write('Inserted header. Insert ID: ' .. tostring(SQL:LastInsertId()))
	return true, nil, SQL:LastInsertId()
end

---@param p_HeaderId number
---@param p_GameObjectSaveDatasJson string
---@return boolean success, string|nil errorMessage
function DataBaseManager:SaveProjectData(p_HeaderId, p_GameObjectSaveDatasJson)
	m_Logger:Write("SaveProjectData() " .. tostring(p_HeaderId))
	--m_Logger:Write(p_GameObjectSaveDatasJson)

	local s_Query = 'INSERT INTO ' .. m_DB_Data_Table_Name .. ' (' .. m_ProjectHeader_Id_Column_Name .. ', ' .. m_SaveFile_Text_Column_Name .. ') VALUES (?, ?)'

	m_Logger:Write(s_Query)

	if not SQL:Query(s_Query, p_HeaderId, p_GameObjectSaveDatasJson) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return false, 'Internal database error, check server output for more info'
	end

	m_Logger:Write('Inserted data. Insert ID: ' .. tostring(SQL:LastInsertId()) .. '. Rows affected: ' .. tostring(SQL:AffectedRows()))
	return true
end

---Store one cloned-blueprint partition for a saved project (GH #396).
---@param p_HeaderId number
---@param p_ObjectGuid string editor GameObject guid the clone belongs to
---@param p_PartitionName string
---@param p_PartitionJson string
---@return boolean
function DataBaseManager:SaveProjectEbx(p_HeaderId, p_ObjectGuid, p_PartitionName, p_PartitionJson)
	local s_Query = 'INSERT INTO ' .. m_DB_Ebx_Table_Name .. ' (' ..
		m_ProjectHeader_Id_Column_Name .. ', ' ..
		m_ObjectGuid_Text_Column_Name .. ', ' ..
		m_PartitionName_Text_Column_Name .. ', ' ..
		m_PartitionJson_Text_Column_Name .. ') VALUES (?, ?, ?, ?)'

	if not SQL:Query(s_Query, p_HeaderId, p_ObjectGuid, p_PartitionName, p_PartitionJson) then
		m_Logger:Error('Failed to store cloned blueprint: ' .. SQL:Error())
		return false
	end

	return true
end

---The cloned blueprint partitions saved with a project (project_ebx), in the export file's shape:
---{ objectGuid, name, partition = decoded JSON }. Empty for a project without overrides.
---@param p_HeaderId number
---@return table[]
function DataBaseManager:GetProjectEbx(p_HeaderId)
	local s_Out = {}
	local s_Rows = SQL:Query('SELECT ' .. m_ObjectGuid_Text_Column_Name .. ', ' .. m_PartitionName_Text_Column_Name .. ', ' ..
		m_PartitionJson_Text_Column_Name .. ' FROM ' .. m_DB_Ebx_Table_Name .. ' WHERE ' ..
		m_ProjectHeader_Id_Column_Name .. ' = ? ORDER BY id', math.floor(p_HeaderId))

	if not s_Rows then
		m_Logger:Error('Failed to read cloned blueprints: ' .. tostring(SQL:Error()))
		return s_Out
	end

	for _, l_Row in ipairs(s_Rows) do
		local s_Ok, s_Partition = pcall(function() return json.decode(l_Row[m_PartitionJson_Text_Column_Name]) end)

		if s_Ok and type(s_Partition) == 'table' then
			table.insert(s_Out, {
				objectGuid = l_Row[m_ObjectGuid_Text_Column_Name],
				name = l_Row[m_PartitionName_Text_Column_Name],
				partition = s_Partition
			})
		else
			m_Logger:Error('Cloned blueprint ' .. tostring(l_Row[m_PartitionName_Text_Column_Name]) .. ' does not decode')
		end
	end

	return s_Out
end

local function DecodeOrNil(p_Json)
	local s_Ok, s_Value = pcall(function() return json.decode(p_Json) end)

	return s_Ok and s_Value or nil
end

---The project's editor-authored asset recipes (project_assets, AssetManager) as tools/export_save.py exports them:
---{ name, recipe }. Empty when the table does not exist yet.
---@param p_HeaderId number
---@return table[] assets
function DataBaseManager:GetProjectAssets(p_HeaderId)
	local s_Id = math.floor(p_HeaderId)
	local s_Assets = {}

	for _, l_Row in ipairs(SQL:Query('SELECT name, recipe_json FROM project_assets WHERE ' ..
		m_ProjectHeader_Id_Column_Name .. ' = ? ORDER BY id', s_Id) or {}) do
		table.insert(s_Assets, { name = l_Row.name, recipe = DecodeOrNil(l_Row.recipe_json) })
	end

	return s_Assets
end

---Create the project asset table if missing. Lazy and idempotent, like EnsureDependenciesTable.
---@return boolean
function DataBaseManager:EnsureProjectAssetsTable()
	if self.m_ProjectAssetsTableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS project_assets (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		m_ProjectHeader_Id_Column_Name .. ' INTEGER, name TEXT, recipe_json TEXT);') then
		m_Logger:Error('Failed to create project_assets: ' .. tostring(SQL:Error()))
		return false
	end

	self.m_ProjectAssetsTableReady = true

	return true
end

---Store asset recipes ({ name, recipe }, GetProjectAssets' shape) under a header id: a save's, or an imported file's
---as tools/import_save.py does. The table must exist (EnsureProjectAssetsTable).
---@param p_HeaderId number
---@param p_Assets table[]|nil
---@return boolean ok, string|nil error
function DataBaseManager:SaveProjectAssets(p_HeaderId, p_Assets)
	for _, l_Asset in ipairs(p_Assets or {}) do
		if not SQL:Query('INSERT INTO project_assets (' .. m_ProjectHeader_Id_Column_Name .. ', name, recipe_json) VALUES (?, ?, ?)',
			p_HeaderId, tostring(l_Asset.name), json.encode(l_Asset.recipe)) then
			m_Logger:Error('Failed to store asset ' .. tostring(l_Asset.name) .. ': ' .. tostring(SQL:Error()))
			return false, 'Could not store asset ' .. tostring(l_Asset.name) .. ' with the project'
		end
	end

	return true
end

---Create the dependency table if missing, and verify it exists on THIS connection. Lazy and idempotent, called
---before every access (a CREATE at init "succeeded" and the first write still reported "no such table"). SQL:Open()
---returns false when the connection is already open, so its result is not the verdict; the sqlite_master check is.
---@return boolean
function DataBaseManager:EnsureDependenciesTable()
	if self.m_DependenciesTableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	local s_Query = [[
		CREATE TABLE IF NOT EXISTS ]] .. m_DB_Dependencies_Table_Name .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			]] .. m_ProjectHeader_Id_Column_Name .. [[ INTEGER REFERENCES ]] .. m_DB_Header_Table_Name .. [[(id) ON DELETE CASCADE,
			partition_guid TEXT,
			name TEXT,
			type TEXT,
			source TEXT,
			bundles_json TEXT,
			revision TEXT
		);
	]]

	if not SQL:Query(s_Query) then
		m_Logger:Error('Failed to create the dependency table: ' .. tostring(SQL:Error()))
		return false
	end

	local s_Check = SQL:Query("SELECT name FROM sqlite_master WHERE type='table' AND name='" .. m_DB_Dependencies_Table_Name .. "'")

	if not s_Check or s_Check[1] == nil then
		m_Logger:Error('Dependency table still missing after CREATE (' .. tostring(SQL:Error()) .. ')')
		return false
	end

	self.m_DependenciesTableReady = true

	return true
end

function DataBaseManager:SaveProjectShaders(p_HeaderId, p_Shaders)
	if #p_Shaders == 0 then
		return true
	end

	return SQL:Query('INSERT INTO project_shaders VALUES (?, ?)', p_HeaderId, json.encode(p_Shaders))
end

function DataBaseManager:GetProjectShaders(p_HeaderId)
	local s_Rows = SQL:Query('SELECT shaders_json FROM project_shaders WHERE project_header_id = ?', p_HeaderId)
	if s_Rows and s_Rows[1] then
		local s_Shaders = json.decode(s_Rows[1].shaders_json)

		-- An older project has the edits of one program directly in the entry.
		for _, l_Entry in ipairs(s_Shaders) do
			if not l_Entry.programs then
				l_Entry.programs = { { program = l_Entry.program, edits = l_Entry.edits, additions = l_Entry.additions } }
				l_Entry.program, l_Entry.edits, l_Entry.additions = nil, nil, nil
			end
		end

		return s_Shaders
	end
end

---Store a saved project's dependency records ({ id, name, type, source, bundles, revision }).
---@param p_HeaderId number
---@param p_Dependencies table[]|nil
---@return boolean
function DataBaseManager:SaveProjectDependencies(p_HeaderId, p_Dependencies)
	if not self:EnsureDependenciesTable() then
		return false
	end

	local s_Query = 'INSERT INTO ' .. m_DB_Dependencies_Table_Name .. ' (' .. m_ProjectHeader_Id_Column_Name ..
		', partition_guid, name, type, source, bundles_json, revision) VALUES (?, ?, ?, ?, ?, ?, ?)'

	for _, l_Dependency in ipairs(p_Dependencies or {}) do
		if not SQL:Query(s_Query, p_HeaderId, tostring(l_Dependency.id), tostring(l_Dependency.name or ''), tostring(l_Dependency.type or ''),
			tostring(l_Dependency.source), json.encode(l_Dependency.bundles or {}), tostring(l_Dependency.revision or '')) then
			m_Logger:Error('Failed to store dependency ' .. tostring(l_Dependency.name) .. ': ' .. tostring(SQL:Error()))
			return false
		end
	end

	return true
end

---A saved project's dependency records in the order they were added. Empty for saves without any.
---@param p_HeaderId number
---@return table[]
function DataBaseManager:GetProjectDependencies(p_HeaderId)
	local s_Out = {}

	if not self:EnsureDependenciesTable() then
		return s_Out
	end

	local s_Rows = SQL:Query('SELECT partition_guid, name, type, source, bundles_json, revision FROM ' .. m_DB_Dependencies_Table_Name ..
		' WHERE ' .. m_ProjectHeader_Id_Column_Name .. ' = ? ORDER BY id', math.floor(p_HeaderId))

	for _, l_Row in ipairs(s_Rows or {}) do
		table.insert(s_Out, {
			id = l_Row.partition_guid,
			name = l_Row.name,
			type = l_Row.type,
			source = l_Row.source,
			bundles = DecodeOrNil(l_Row.bundles_json) or {},
			revision = l_Row.revision,
		})
	end

	return s_Out
end

---@return ProjectHeader[]|nil projectHeaders
function DataBaseManager:GetProjectHeaders()
	local s_ProjectHeaderRows = SQL:Query('SELECT * FROM ' .. m_DB_Header_Table_Name)

	if not s_ProjectHeaderRows then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	---@type ProjectHeader[]
	local s_ProjectHeaders = { }

	for _, l_Row in pairs(s_ProjectHeaderRows) do
		---@type ProjectHeader
		local s_Header = {
			projectName = l_Row[m_ProjectName_Text_Column_Name],
			mapName = l_Row[m_MapName_Text_Column_Name],
			gameModeName = l_Row[m_GameModeName_Text_Column_Name],
			requiredBundles = json.decode(l_Row[m_RequiredBundles_Text_Column_Name]),
			timeStamp = l_Row[m_TimeStamp_Text_Column_Name],
			saveVersion = l_Row[m_SaveVersion_Text_Column_Name],
			id = l_Row['id']
		}

		table.insert(s_ProjectHeaders, s_Header)
	end

	return s_ProjectHeaders
end

---@param p_ProjectId number
---@return ProjectHeader|nil projectHeader
function DataBaseManager:GetProjectHeader(p_ProjectId)
	local s_ProjectIdInt = math.floor(p_ProjectId)

	m_Logger:Write("GetProjectHeader()" .. s_ProjectIdInt)

	local s_ProjectHeaderRow = SQL:Query('SELECT * FROM ' .. m_DB_Header_Table_Name .. ' WHERE '.. 'id' .. ' = ' .. s_ProjectIdInt .. ' LIMIT 1')

	if not s_ProjectHeaderRow then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	if s_ProjectHeaderRow[1] == nil then
		m_Logger:Error('No project with id ' .. s_ProjectIdInt)
		return
	end

	---@type ProjectHeader
	local s_Header = {
		projectName = s_ProjectHeaderRow[1][m_ProjectName_Text_Column_Name],
		mapName = s_ProjectHeaderRow[1][m_MapName_Text_Column_Name],
		gameModeName = s_ProjectHeaderRow[1][m_GameModeName_Text_Column_Name],
		requiredBundles = json.decode(s_ProjectHeaderRow[1][m_RequiredBundles_Text_Column_Name]),
		timeStamp = s_ProjectHeaderRow[1][m_TimeStamp_Text_Column_Name],
		saveVersion = s_ProjectHeaderRow[1][m_SaveVersion_Text_Column_Name],
		id = s_ProjectHeaderRow[1]['id']
	}

	return s_Header
end

---@param p_ProjectId number
---@return string|nil
function DataBaseManager:GetProjectDataJSONByProjectId(p_ProjectId)
	local s_ProjectIdInt = math.floor(p_ProjectId)
	m_Logger:Write("GetProjectDataJSONByProjectId()" .. s_ProjectIdInt)

	local s_ProjectDataTable = SQL:Query('SELECT ' .. m_SaveFile_Text_Column_Name .. ' FROM ' .. m_DB_Data_Table_Name .. ' WHERE '.. m_ProjectHeader_Id_Column_Name .. ' = ' .. s_ProjectIdInt .. ' LIMIT 1')

	if not s_ProjectDataTable then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end

	local s_ProjectDataJSON = s_ProjectDataTable[1] and s_ProjectDataTable[1][m_SaveFile_Text_Column_Name]

	if not s_ProjectDataJSON then
		m_Logger:Error('Failed to get project data')
		return
	end

	return s_ProjectDataJSON
end

---@param p_ProjectId number
---@return ProjectDataEntry[]|nil projectData
function DataBaseManager:GetProjectDataByProjectId(p_ProjectId)
	local s_ProjectDataJSON = self:GetProjectDataJSONByProjectId(p_ProjectId)

	if not s_ProjectDataJSON then
		return
	end

	local s_ProjectData = DecodeParams(json.decode(s_ProjectDataJSON))
	---@cast s_ProjectData ProjectDataEntry[]

	if not s_ProjectData then
		m_Logger:Error('Failed to decode project data')
		return
	end

	return s_ProjectData
end

---@param p_ProjectId number
---@return ProjectSave|nil
function DataBaseManager:GetProjectByProjectId(p_ProjectId)
	m_Logger:Write("GetProjectByProjectId()" .. p_ProjectId)

	local s_ProjectData = self:GetProjectDataByProjectId(p_ProjectId)
	local s_Header = self:GetProjectHeader(p_ProjectId)

	if s_ProjectData == nil or s_Header == nil then
		m_Logger:Error('Failed to get project save')
		return
	end

	---@type ProjectSave
	return {
		[self.m_ExportHeaderName] = s_Header,
		[self.m_ExportDataName] = s_ProjectData
	}
end

---Create the authoring tables if missing. Call it outside a transaction, like EnsureProjectAssetsTable.
---@return boolean
function DataBaseManager:EnsureAuthoringTables()
	if self.m_AuthoringTablesReady then
		return true
	end

	if not SQL:Query('CREATE TABLE IF NOT EXISTS authoring_workspace (header_id INTEGER PRIMARY KEY, record TEXT)') or
		not SQL:Query('CREATE TABLE IF NOT EXISTS authoring_editor (header_id INTEGER, asset TEXT, editor TEXT, PRIMARY KEY(header_id, asset))') then
		m_Logger:Error('Could not create the authoring tables: ' .. tostring(SQL:Error()))
		return false
	end

	self.m_AuthoringTablesReady = true

	return true
end

---The authoring workspace record of a header id (0: unsaved), or nil.
---@param p_HeaderId integer
---@return string|nil
function DataBaseManager:GetAuthoring(p_HeaderId)
	local s_Rows = SQL:Query('SELECT record FROM authoring_workspace WHERE header_id = ?', math.floor(p_HeaderId))

	return s_Rows and s_Rows[1] and s_Rows[1].record or nil
end

---Store (or with nil delete) the authoring workspace record of a header id.
---@param p_HeaderId integer
---@param p_Record string|nil
---@return boolean
function DataBaseManager:SetAuthoring(p_HeaderId, p_Record)
	if p_Record == nil then
		return SQL:Query('DELETE FROM authoring_workspace WHERE header_id = ?', math.floor(p_HeaderId)) and true or false
	end

	return self:InsertWithFiles('INSERT OR REPLACE INTO authoring_workspace (header_id, record) VALUES (?, ?)', math.floor(p_HeaderId), p_Record) and true or false
end

---@param p_HeaderId integer
---@param p_Asset string
---@return string|nil
function DataBaseManager:GetAuthoringEditor(p_HeaderId, p_Asset)
	local s_Rows = SQL:Query('SELECT editor FROM authoring_editor WHERE header_id = ? AND asset = ?', math.floor(p_HeaderId), p_Asset)

	return s_Rows and s_Rows[1] and s_Rows[1].editor or nil
end

---Store (or with nil delete) one asset's editor document in a header id's workspace.
---@param p_HeaderId integer
---@param p_Asset string
---@param p_Editor string|nil
---@return boolean
function DataBaseManager:SetAuthoringEditor(p_HeaderId, p_Asset, p_Editor)
	if p_Editor == nil then
		return SQL:Query('DELETE FROM authoring_editor WHERE header_id = ? AND asset = ?', math.floor(p_HeaderId), p_Asset) and true or false
	end

	return SQL:Query('INSERT OR REPLACE INTO authoring_editor (header_id, asset, editor) VALUES (?, ?, ?)',
		math.floor(p_HeaderId), p_Asset, p_Editor) and true or false
end

---Replace the authoring rows of header id p_To with those of p_From (both tables).
---@param p_From integer
---@param p_To integer
---@return boolean
function DataBaseManager:MoveAuthoring(p_From, p_To)
	for _, l_Table in ipairs(m_Authoring_Tables) do
		if not SQL:Query('DELETE FROM ' .. l_Table .. ' WHERE header_id = ?', math.floor(p_To)) or
			not SQL:Query('UPDATE ' .. l_Table .. ' SET header_id = ? WHERE header_id = ?', math.floor(p_To), math.floor(p_From)) then
			m_Logger:Error('Could not move the authoring rows of ' .. tostring(p_From) .. ' to ' .. tostring(p_To) .. ': ' .. tostring(SQL:Error()))
			return false
		end
	end

	return true
end

---Replace the editor documents of header id p_To with copies of those of p_From.
---@param p_From integer
---@param p_To integer
---@return boolean
function DataBaseManager:CopyAuthoringEditors(p_From, p_To)
	if not SQL:Query('DELETE FROM authoring_editor WHERE header_id = ?', math.floor(p_To)) or
		not SQL:Query('INSERT INTO authoring_editor (header_id, asset, editor) SELECT ?, asset, editor FROM authoring_editor WHERE header_id = ?',
			math.floor(p_To), math.floor(p_From)) then
		m_Logger:Error('Could not copy the authoring editors of ' .. tostring(p_From) .. ' to ' .. tostring(p_To) .. ': ' .. tostring(SQL:Error()))
		return false
	end

	return true
end

---True when a saved project other than p_CurrentId has the name p_ProjectName.
---@param p_ProjectName string
---@param p_CurrentId integer|nil
---@return boolean
function DataBaseManager:ProjectNameTaken(p_ProjectName, p_CurrentId)
	local s_Rows = SQL:Query('SELECT id FROM ' .. m_DB_Header_Table_Name .. ' WHERE ' .. m_ProjectName_Text_Column_Name .. ' = ?', p_ProjectName) or {}

	for _, l_Row in ipairs(s_Rows) do
		if l_Row.id == p_CurrentId then
			return false
		end
	end

	return s_Rows[1] ~= nil
end

---@param p_ProjectId number
---@return boolean success
function DataBaseManager:DeleteProject(p_ProjectId)
	m_Logger:Write("DeleteProject()" .. p_ProjectId)

	local s_ProjectHeader = self:GetProjectHeader(p_ProjectId)

	if not s_ProjectHeader then
		m_Logger:Error("Invalid project id")
		return false
	end

	DeleteProjectRows(s_ProjectHeader.id)

	for _, l_Table in ipairs(m_Authoring_Tables) do
		SQL:Query('DELETE FROM ' .. l_Table .. ' WHERE header_id = ?', s_ProjectHeader.id)
	end

	SQL:Query('DELETE FROM ' .. m_DB_Header_Table_Name .. ' WHERE id = ?', s_ProjectHeader.id)

	return true
end

---Inserts a row that can name files in the store of AssetCompiler. Every such row has to go through here: a new file is
---deleted at the end of the session when no row names it. Call it inside a transaction: it raises when a file cannot be kept.
---@param p_Query string
---@param ... any the values of the row
function DataBaseManager:InsertWithFiles(p_Query, ...)
	-- An older VU has no KeepOutputs and keeps every file.
	if AssetCompiler ~= nil and AssetCompiler.KeepOutputs ~= nil then
		for _, l_Value in ipairs({ ... }) do
			if type(l_Value) == 'string' and not AssetCompiler:KeepOutputs(l_Value) then
				error('A new file cannot be kept, so the row that names it is not saved')
			end
		end
	end

	return SQL:Query(p_Query, ...)
end

---Run p_Fn inside one SQLite transaction and return what it returns. Committed when its first result
---is true, rolled back when that is false or p_Fn raises. Also much faster for a save's many inserts
---(one sync instead of one per row).
---@param p_Fn function
---@return boolean success, any ...
function DataBaseManager:Transaction(p_Fn)
	local s_DatabaseError = 'Internal database error, check server output for more info'

	if not SQL:Query('BEGIN') then
		m_Logger:Error('Could not begin a transaction: ' .. tostring(SQL:Error()))
		return false, s_DatabaseError
	end

	local s_Results = table.pack(pcall(p_Fn))

	if not s_Results[1] then
		m_Logger:Error('Transaction failed: ' .. tostring(s_Results[2]))
		SQL:Query('ROLLBACK')
		return false, s_DatabaseError
	end

	if not s_Results[2] then
		SQL:Query('ROLLBACK')
		return table.unpack(s_Results, 2, s_Results.n)
	end

	if not SQL:Query('COMMIT') then
		m_Logger:Error('Could not commit a transaction: ' .. tostring(SQL:Error()))
		SQL:Query('ROLLBACK')
		return false, s_DatabaseError
	end

	return table.unpack(s_Results, 2, s_Results.n)
end

DataBaseManager = DataBaseManager()

return DataBaseManager
