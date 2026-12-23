---@class DataBaseManager
DataBaseManager = class 'DataBaseManager'

local m_Logger = Logger("DataBaseManager", false)

local m_DB_Header_Table_Name = "project_header"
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
-- Blueprint LAYER side table (structural ops Applied to Blueprint), keyed by header id like
-- project_ebx: additive, old saves load unchanged, SAVE_VERSION does not move. One row per blueprint:
-- blueprint_guid, blueprint_name, layer_json = { "<path>": <override chain>, ... }.
local m_DB_Layer_Table_Name = "project_blueprint_layer"
-- Bundle manifest side table (BundleManager): which content packs and extra bundles a project's level
-- loads. One row per header id; additive like the tables above, so SAVE_VERSION does not move.
local m_DB_Bundles_Table_Name = "project_bundle_manifest"
local m_ObjectGuid_Text_Column_Name = "object_guid"
local m_PartitionName_Text_Column_Name = "partition_name"
local m_PartitionJson_Text_Column_Name = "partition_json"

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

	-- A header ID identifies one revision. Never replace an earlier save.
	if not SQL:Query('SAVEPOINT editor_snapshot') then
		return false, SQL:Error()
	end
	local ok, err, id = self:SaveProjectHeader(p_ProjectName, p_MapName, p_GameModeName, s_RequiredBundlesJson, p_SaveVersion, s_TimeStamp)
	if ok then
		ok, err = self:SaveProjectData(id, s_GameObjectSaveDatasJson)
	end
	if not ok then
		SQL:Query('ROLLBACK TO editor_snapshot')
	end
	if not SQL:Query('RELEASE editor_snapshot') then
		local reason = SQL:Error()
		SQL:Query('ROLLBACK TO editor_snapshot')
		SQL:Query('RELEASE editor_snapshot')
		return false, reason
	end
	return ok, err, id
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
	]]

	-- m_Logger:Write(createProjectHeaderTableQuery)

	-- VU prepares one statement per call. Migrate the old unique index
	-- separately even if the header table was already present.
	if not SQL:Query(s_CreateProjectHeaderTableQuery)
		or not SQL:Query('DROP INDEX IF EXISTS idx_project_name')
		or not SQL:Query('CREATE INDEX IF NOT EXISTS idx_project_history ON project_header(project_name, id)') then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return
	end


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

	self:EnsureLayerTable()

	m_Logger:Write("Successfully created database!")
end

--- Create the blueprint-layer table if missing, and verify it exists on THIS connection.
---
--- Lazy and idempotent, called before every access (the prefab table taught this: a CREATE at init
--- "succeeded" and the first write still reported "no such table"). SQL:Open() returns false when the
--- connection is already open, so its result is not the verdict; the sqlite_master check is.
---@return boolean
function DataBaseManager:EnsureLayerTable()
	if self.m_LayerTableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	local s_Query = [[
		CREATE TABLE IF NOT EXISTS ]] .. m_DB_Layer_Table_Name .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			]] .. m_ProjectHeader_Id_Column_Name .. [[ INTEGER REFERENCES ]] .. m_DB_Header_Table_Name .. [[(id) ON DELETE CASCADE,
			blueprint_guid TEXT,
			blueprint_name TEXT,
			layer_json TEXT
		);
	]]

	if not SQL:Query(s_Query) then
		m_Logger:Error('Failed to create the blueprint layer table: ' .. tostring(SQL:Error()))
		return false
	end

	local s_Check = SQL:Query("SELECT name FROM sqlite_master WHERE type='table' AND name='" .. m_DB_Layer_Table_Name .. "'")

	if not s_Check or s_Check[1] == nil then
		m_Logger:Error('Blueprint layer table still missing after CREATE (' .. tostring(SQL:Error()) .. ')')
		return false
	end

	self.m_LayerTableReady = true

	return true
end

---Store one blueprint's structural layer for a saved project.
---@param p_HeaderId number
---@param p_BlueprintGuid string
---@param p_BlueprintName string|nil
---@param p_LayerJson string path -> override chain, JSON
---@return boolean
function DataBaseManager:SaveProjectBlueprintLayer(p_HeaderId, p_BlueprintGuid, p_BlueprintName, p_LayerJson)
	if not self:EnsureLayerTable() then
		return false
	end

	local s_Query = 'INSERT INTO ' .. m_DB_Layer_Table_Name .. ' (' .. m_ProjectHeader_Id_Column_Name ..
		', blueprint_guid, blueprint_name, layer_json) VALUES (?, ?, ?, ?)'

	if not SQL:Query(s_Query, p_HeaderId, tostring(p_BlueprintGuid), tostring(p_BlueprintName or ''), p_LayerJson) then
		m_Logger:Error('Failed to store the blueprint layer: ' .. tostring(SQL:Error()))
		return false
	end

	return true
end

---The saved structural layer of a project: blueprintGuid -> { name, overrides = path -> chain }.
---Empty for saves written before the table existed.
---@param p_HeaderId number
---@return table
function DataBaseManager:GetProjectBlueprintLayer(p_HeaderId)
	local s_Out = {}

	if not self:EnsureLayerTable() then
		return s_Out
	end

	local s_Rows = SQL:Query('SELECT blueprint_guid, blueprint_name, layer_json FROM ' .. m_DB_Layer_Table_Name ..
		' WHERE ' .. m_ProjectHeader_Id_Column_Name .. ' = ?', math.floor(p_HeaderId))

	if not s_Rows then
		m_Logger:Error('Failed to read the blueprint layer: ' .. tostring(SQL:Error()))
		return s_Out
	end

	for _, l_Row in ipairs(s_Rows) do
		local s_Ok, s_Layer = pcall(function() return json.decode(l_Row.layer_json) end)

		if s_Ok and type(s_Layer) == 'table' then
			s_Out[tostring(l_Row.blueprint_guid)] = { name = l_Row.blueprint_name, overrides = s_Layer }
		else
			m_Logger:Error('Blueprint layer row for ' .. tostring(l_Row.blueprint_guid) .. ' does not decode: ' .. tostring(s_Layer))
		end
	end

	return s_Out
end

---Create the bundle manifest table if missing (lazy and idempotent, like EnsureLayerTable).
---@return boolean
function DataBaseManager:EnsureBundleTable()
	if self.m_BundleTableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. m_DB_Bundles_Table_Name .. ' (' ..
		m_ProjectHeader_Id_Column_Name .. ' INTEGER PRIMARY KEY, manifest_json TEXT);') then
		m_Logger:Error('Failed to create the bundle manifest table: ' .. tostring(SQL:Error()))
		return false
	end

	self.m_BundleTableReady = true

	return true
end

---@param p_HeaderId number
---@param p_Manifest table|nil nil removes it (the project then loads only its level's own bundles)
---@return boolean
function DataBaseManager:SetProjectBundleManifest(p_HeaderId, p_Manifest)
	if p_HeaderId == nil or not self:EnsureBundleTable() then
		return false
	end

	local s_Id = math.floor(p_HeaderId)

	if p_Manifest == nil then
		return SQL:Query('DELETE FROM ' .. m_DB_Bundles_Table_Name .. ' WHERE ' .. m_ProjectHeader_Id_Column_Name .. ' = ?', s_Id) ~= nil
	end

	if not SQL:Query('INSERT OR REPLACE INTO ' .. m_DB_Bundles_Table_Name .. ' (' .. m_ProjectHeader_Id_Column_Name ..
		', manifest_json) VALUES (?, ?)', s_Id, json.encode(p_Manifest)) then
		m_Logger:Error('Failed to save the bundle manifest: ' .. tostring(SQL:Error()))
		return false
	end

	return true
end

---@param p_HeaderId number
---@return table|nil
function DataBaseManager:GetProjectBundleManifest(p_HeaderId)
	if p_HeaderId == nil or not self:EnsureBundleTable() then
		return nil
	end

	local s_Rows = SQL:Query('SELECT manifest_json FROM ' .. m_DB_Bundles_Table_Name .. ' WHERE ' ..
		m_ProjectHeader_Id_Column_Name .. ' = ? LIMIT 1', math.floor(p_HeaderId))

	if not s_Rows or s_Rows[1] == nil then
		return nil
	end

	local s_Ok, s_Manifest = pcall(function() return json.decode(s_Rows[1].manifest_json) end)

	return s_Ok and type(s_Manifest) == 'table' and s_Manifest or nil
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

	local s_Query = [[INSERT INTO project_header (project_name, map_name, gamemode_name, required_bundles,
		save_version, timestamp) VALUES (?, ?, ?, ?, ?, ?)]]

	m_Logger:Write("Inserting values:")
	m_Logger:Write(p_ProjectName .. " | " .. p_MapName .. " | " .. p_GameModeName .. " | " .. p_RequiredBundlesJson .. " | " .. p_SaveVersion .. " | " .. tostring(p_TimeStamp))

	if not SQL:Query(s_Query, p_ProjectName, p_MapName, p_GameModeName, p_RequiredBundlesJson, p_SaveVersion, p_TimeStamp) then
		m_Logger:Error('Failed to execute query: ' .. SQL:Error())
		return false, 'Internal database error, check server output for more info'
	end

	m_Logger:Write('Inserted header. Insert ID: ' .. tostring(SQL:LastInsertId()) .. '. Rows affected: ' .. tostring(SQL:AffectedRows()))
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
		s_Header.bundleManifest = self:GetProjectBundleManifest(s_Header.id)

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

	if not s_ProjectHeaderRow[1] then return nil end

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
	s_Header.bundleManifest = self:GetProjectBundleManifest(s_Header.id)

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

---@param p_ProjectId number
---@return boolean success
function DataBaseManager:DeleteProject(p_ProjectId)
	m_Logger:Write("DeleteProject()" .. p_ProjectId)

	local s_ProjectHeader = self:GetProjectHeader(p_ProjectId)

	if not s_ProjectHeader then
		m_Logger:Error("Invalid project id")
		return false
	end

	SQL:Query('DELETE FROM ' .. m_DB_Header_Table_Name .. ' WHERE id = ' .. s_ProjectHeader.id) -- this should cascade delete the according data table
	SQL:Query('DELETE FROM ' .. m_DB_Data_Table_Name .. ' WHERE '.. m_ProjectHeader_Id_Column_Name .. ' = ' .. s_ProjectHeader.id)

	if self:EnsureLayerTable() then
		SQL:Query('DELETE FROM ' .. m_DB_Layer_Table_Name .. ' WHERE ' .. m_ProjectHeader_Id_Column_Name .. ' = ' .. s_ProjectHeader.id)
	end

	self:SetProjectBundleManifest(s_ProjectHeader.id, nil)

	return true
end

DataBaseManager = DataBaseManager()

return DataBaseManager
