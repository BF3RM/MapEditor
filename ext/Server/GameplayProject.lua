---@class ProjectRecords
---The record rows of one editor module in table project_edits: one row per record, in apply order, tagged with the
---module. A record is stored as the module's export function returns it and handed back unchanged to its restore
---function. The project export carries the same records under the instance's EXPORT_KEY, BuildLevel reads them from
---there, and a load restores them from there (ProjectManager:ExportProject converts an older save first).
ProjectRecords = class 'ProjectRecords'

local m_Logger = Logger('GameplayProject', true)

local TABLE = 'project_edits'
local m_TableReady = false

---@param p_Module string the module column
---@param p_ExportKey string
---@param p_Label string what one record is, for messages
---@param p_Export fun(): table records in apply order
---@param p_Restore fun(p_Records: table): integer, table|nil count, errors
function ProjectRecords:__init(p_Module, p_ExportKey, p_Label, p_Export, p_Restore)
	self.m_Module = p_Module
	self.m_Label = p_Label
	self.m_Export = p_Export
	self.m_Restore = p_Restore
	self.EXPORT_KEY = p_ExportKey
end

function ProjectRecords:CreateTable()
	if m_TableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. TABLE .. ' (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		'header_id INTEGER, module TEXT, ordinal INTEGER, data TEXT);') then
		m_Logger:Error('Failed to create ' .. TABLE .. ': ' .. tostring(SQL:Error()))
		return false
	end

	m_TableReady = true

	return true
end

---@return boolean ok, string|nil error
function ProjectRecords:WriteProject(p_HeaderId, p_Records)
	if not self:CreateTable() then
		return false, 'Couldn\'t create the ' .. TABLE .. ' table'
	end

	SQL:Query('DELETE FROM ' .. TABLE .. ' WHERE header_id = ? AND module = ?', p_HeaderId, self.m_Module)

	for l_Index, l_Record in ipairs(p_Records) do
		local s_Ok, s_Error = self:Insert(p_HeaderId, l_Index, l_Record)

		if not s_Ok then
			return false, s_Error
		end
	end

	return true
end

---@return boolean ok, string|nil error
function ProjectRecords:Insert(p_HeaderId, p_Ordinal, p_Record)
	if DataBaseManager:InsertWithFiles('INSERT INTO ' .. TABLE .. ' (header_id, module, ordinal, data) VALUES (?, ?, ?, ?)',
		p_HeaderId, self.m_Module, p_Ordinal, json.encode(p_Record)) then
		return true
	end

	return false, 'Couldn\'t save ' .. self.m_Label .. ' ' .. tostring(p_Record.label or p_Ordinal) .. ': ' .. tostring(SQL:Error())
end

---Replaces one record that WriteProject or this function wrote. No record removes the row.
---@return boolean ok, string|nil error
function ProjectRecords:WriteRecord(p_HeaderId, p_Ordinal, p_Record)
	SQL:Query('DELETE FROM ' .. TABLE .. ' WHERE header_id = ? AND module = ? AND ordinal = ?', p_HeaderId, self.m_Module, p_Ordinal)

	return p_Record == nil or self:Insert(p_HeaderId, p_Ordinal, p_Record)
end

---@return boolean ok, string|nil error
function ProjectRecords:SaveIntoProject(p_HeaderId)
	return self:WriteProject(p_HeaderId, self.m_Export() or {})
end

function ProjectRecords:ReadProject(p_HeaderId)
	local s_Records = {}

	if not self:CreateTable() then
		return s_Records
	end

	local s_Rows = SQL:Query('SELECT ordinal, data FROM ' .. TABLE .. ' WHERE header_id = ? AND module = ? ORDER BY ordinal',
		p_HeaderId, self.m_Module) or {}

	for _, l_Row in ipairs(s_Rows) do
		local s_Ok, s_Record = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Record) == 'table' then
			table.insert(s_Records, s_Record)
		else
			m_Logger:Error(self.m_Label .. ' ' .. tostring(l_Row.ordinal) .. ' of project ' .. tostring(p_HeaderId) .. ' does not decode')
		end
	end

	return s_Records
end

---A project has loaded: the records of its export replace the live ones, also when it has none.
function ProjectRecords:Restore(p_ProjectSave)
	-- A stored record that no longer applies must not stop the rest of the project from loading.
	local s_Ok, s_Count, s_Errors = pcall(self.m_Restore, p_ProjectSave[self.EXPORT_KEY] or {})

	if not s_Ok then
		m_Logger:Error('Could not restore the ' .. self.m_Label .. 's: ' .. tostring(s_Count))
		return 0
	end

	for _, l_Error in ipairs(s_Errors or {}) do
		m_Logger:Error(l_Error)
	end

	return s_Count
end

function ProjectRecords:AddToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil then
		return p_ProjectSave
	end

	local s_Records = self:ReadProject(p_HeaderId)

	if #s_Records > 0 then
		p_ProjectSave[self.EXPORT_KEY] = s_Records
	end

	return p_ProjectSave
end

---@return boolean ok, string|nil error
function ProjectRecords:ImportInto(p_HeaderId, p_ProjectSave)
	local s_Records = p_ProjectSave[self.EXPORT_KEY]

	if type(s_Records) ~= 'table' then
		return true
	end

	return self:WriteProject(p_HeaderId, s_Records)
end

---Gameplay field edits and duplicates (GameplayEdits).
GameplayProject = ProjectRecords('gameplay', 'gameplayEdits', 'gameplay edit',
	function() return GameplayEdits:ExportForProject() end,
	function(p_Records) return GameplayEdits:RestoreFromProject(p_Records) end)

---Edits of level and subworld connection arrays (LevelConnections), one record per owner.
LevelConnectionsProject = ProjectRecords('connections', 'levelConnections', 'level connection edit',
	function() return LevelConnections:ExportForProject() end,
	function(p_Records) return LevelConnections:RestoreFromProject(p_Records) end)

---Shared records of blueprints (Apply to Blueprint), each with its blueprint as target.
BlueprintRecordsProject = ProjectRecords('blueprint', 'blueprintRecords', 'shared blueprint record',
	function() return BlueprintRecords:ExportBlueprintLayer() end,
	function(p_Records) return BlueprintRecords:RestoreBlueprintLayer(p_Records) end)

---How the authors arranged the graphs of blueprints (BlueprintLayouts), one record per graph.
BlueprintLayoutsProject = ProjectRecords('layouts', 'blueprintLayouts', 'graph layout',
	function() return BlueprintLayouts:ExportForProject() end,
	function(p_Records) return BlueprintLayouts:RestoreFromProject(p_Records) end)

---Imported weapon models (WeaponModels). Their files load with the level (StagedBundles:Restore).
WeaponModelsProject = ProjectRecords('models', 'weaponModels', 'weapon model',
	function() return WeaponModels:ExportForProject() end,
	function(p_Records) return WeaponModels:RestoreFromProject(p_Records) end)

---Motions received from Blender (WeaponMotions). The builds that weapons use are in the notes of the gameplay edits.
WeaponMotionsProject = ProjectRecords('motions', 'weaponMotions', 'weapon motion',
	function() return WeaponMotions:ExportForProject() end,
	function(p_Records) return WeaponMotions:RestoreFromProject(p_Records) end)

---Built sounds that the project uses (WeaponSounds). Their files load with the level (StagedBundles:Restore).
OwnSoundsProject = ProjectRecords('sounds', 'ownSounds', 'sound',
	function() return WeaponSounds:ExportForProject() end,
	function(p_Records) return WeaponSounds:RestoreFromProject(p_Records) end)

---The level of a project that began with New map (MapProject), one row. Its files load with the level
---(StagedBundles:Restore).
MapProjectRecords = ProjectRecords('map', 'map', 'map',
	function() return MapProject:ExportForProject() end,
	function(p_Records) return MapProject:Restore(p_Records) end)

---Objects of the game that the level does not have and the project places (ProjectObjects). Their files load with the level
---(StagedBundles:Restore).
ProjectObjectsRecords = ProjectRecords('objects', 'projectObjects', 'object',
	function() return ProjectObjects:ExportForProject() end,
	function(p_Records) return ProjectObjects:RestoreFromProject(p_Records) end)

---The water of the level (LevelWater), one row. Its files load with the level (StagedBundles:Restore).
WaterRecords = ProjectRecords('water', 'water', 'water',
	function() return LevelWater:ExportForProject() end,
	function(p_Records) return LevelWater:RestoreFromProject(p_Records) end)

---The ready-made objects of the level (ReadyObjects), one row each.
ReadyRecords = ProjectRecords('ready', 'readyObjects', 'ready-made object',
	function() return ReadyObjects:ExportForProject() end,
	function(p_Records) return ReadyObjects:RestoreFromProject(p_Records) end)

return GameplayProject
