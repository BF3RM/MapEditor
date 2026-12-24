---@class ProjectManager
ProjectManager = class 'ProjectManager'

local m_Logger = Logger("ProjectManager", false)
local ShaderEditServer = require "ShaderEditServer"
require "GameplayProject"
local SaveConverter = require "SaveConverter"
local BuildLevel = require "BuildLevel"
local AuthoringProject = require "AuthoringProject"

-- Record rows of editor modules in project_edits, saved, exported and imported the same way (GameplayProject.lua).
local PROJECT_RECORDS = { GameplayProject, LevelConnectionsProject, BlueprintRecordsProject, VehiclePartsProject, WeaponModelsProject,
	WeaponMotionsProject, MapProjectRecords, ProjectObjectsRecords }

-- 0.1.3: object order is now guaranteed by unique, strictly-increasing creation timestamps.
-- Saves written before this can contain COLLIDING timestamps (bulk spawns landed in the same
-- millisecond), so upgrading re-spaces them once — see RespaceDuplicateTimestamps.
-- 0.2.0: edits are EbxEdits records in project_edits; older saves are converted when read (SaveConverter).
-- 0.3.0: the uses of the first prefabs are placed assets (SaveConverter).
local SAVE_VERSION = "0.3.0"

-- One row: the project this server loads with its FIRST level the next time it starts (one-shot).
-- VU's TerrainEditing changes the terrain on a process's first level only (TerrainEdits.lua), so a
-- project's terrain becomes editable again only through a server start with that project loaded then.
local BOOT_TABLE = 'mapeditor_boot_project'

function ProjectManager:__init()
	m_Logger:Write("Initializing ProjectManager")

	self.m_CurrentProjectHeader = nil -- dont reset this, is required info for map restart
	self.m_ProjectLoadingState = ProjectLoadingState.Loaded
	-- the project armed for the next server start (GetBootProject), and the one this start is loading
	self.m_BootProject = nil
	self.m_BootLoading = nil
	-- the name of the player who loaded the project, until the level runs for that player
	self.m_EditorPlayer = nil

	-- Object guid -> its record in the project, for the objects of a new map (MapProject). The level loads with these changes
	-- in its data (MapProject:UseChanges). The running level does not have the objects of other game modes.
	self.m_MapChanges = {}

	self:RegisterVars()
	self:RegisterEvents()
	-- TakeBootProject runs from MapEditorServer:__init, once DataBaseManager exists
end

-- ---------------------------------------------------------------------------------------------
-- The project a server start loads with its first level

function ProjectManager:BootTable()
	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. BOOT_TABLE .. ' (id INTEGER PRIMARY KEY, project_id INTEGER)') then
		m_Logger:Error('Failed to create ' .. BOOT_TABLE .. ': ' .. tostring(SQL:Error()))
		return false
	end

	return true
end

---Arm (p_ProjectId) or disarm (nil) the project the next server start loads with its first level.
---@return table|nil header of the armed project, string|nil error
function ProjectManager:ArmBootProject(p_ProjectId)
	if not self:BootTable() then
		return nil, 'database'
	end

	SQL:Query('DELETE FROM ' .. BOOT_TABLE)
	self.m_BootProject = nil

	if p_ProjectId == nil then
		m_Logger:Write('No project armed for the next server start')
		return nil
	end

	local s_Id = math.tointeger(tonumber(p_ProjectId)) or math.floor(tonumber(p_ProjectId) or -1)
	local s_Header = DataBaseManager:GetProjectHeader(s_Id)

	if s_Header == nil then
		return nil, 'no project ' .. tostring(p_ProjectId)
	end

	SQL:Query('INSERT INTO ' .. BOOT_TABLE .. ' (id, project_id) VALUES (1, ?)', s_Id)
	self.m_BootProject = { id = s_Id, projectName = s_Header.projectName, mapName = s_Header.mapName }
	m_Logger:Write('Project ' .. tostring(s_Header.projectName) .. ' (' .. s_Id .. ') armed for the next server start')

	return s_Header
end

---{ id, projectName, mapName } of the armed project, or nil.
function ProjectManager:GetBootProject()
	return self.m_BootProject
end

---Server start: take the armed project (and disarm it: one start only, so a project that fails to
---load cannot take every later start down with it) and load it with this first level -- the only
---level on which its terrain can be applied and edited. The header is set before the level's
---bundles load, so EditorCommon mounts the bundles it needs, exactly as a reload would.
function ProjectManager:TakeBootProject()
	if not self:BootTable() then
		return
	end

	local s_Rows = SQL:Query('SELECT project_id FROM ' .. BOOT_TABLE .. ' WHERE id = 1') or {}
	local s_Id = s_Rows[1] and tonumber(s_Rows[1].project_id)

	if s_Id == nil then
		return
	end

	if SharedUtils:GetLevelName() ~= nil then
		-- an extension reload in a running level, not a server start: the project stays armed for the start
		local s_Header = DataBaseManager:GetProjectHeader(s_Id)
		self.m_BootProject = s_Header and { id = s_Id, projectName = s_Header.projectName, mapName = s_Header.mapName } or nil
		return
	end

	SQL:Query('DELETE FROM ' .. BOOT_TABLE)

	local s_Project = DataBaseManager:GetProjectByProjectId(s_Id)

	if s_Project == nil or s_Project.header == nil then
		m_Logger:Error('The project armed for this server start (' .. tostring(s_Id) .. ') is not in the database')
		return
	end

	self:SetCurrentProjectHeader(s_Project.header)
	self.m_ProjectLoadingState = ProjectLoadingState.PendingLevelLoad
	self.m_BootLoading = s_Id
	ProjectDependencies:Set(DataBaseManager:GetProjectDependencies(s_Id))
	m_Logger:Write('Server start: loading project ' .. tostring(s_Project.header.projectName) .. ' (' .. s_Id .. ') with the first level')
end

---Level:LoadResources: the first level of a start that loads a project gets that project's vehicle parts
---before its partitions load (what OnRequestProjectLoad does before a reload).
function ProjectManager:OnLoadResources()
	if self.m_BootLoading ~= nil then
		local s_Project = self:ExportProject(self.m_BootLoading) or {}
		VehiclePartsProject:Restore(s_Project)
		StagedBundles:Restore(s_Project)
		MapProjectRecords:Restore(s_Project)
		ProjectObjectsRecords:Restore(s_Project)
		self.m_BootLoading = nil
	end
end

function ProjectManager:RegisterVars()
	self.m_MapName = nil
	self.m_GameMode = nil
	self.m_LoadedBundles = {}
	self.m_GUID_To_Timestamps = {}
	-- The last edit stamp handed out (NextEditSeq).
	self.m_EditSeq = 0
end

---A stamp for an edit made now, larger than every stamp the loaded project holds. Shared blueprint records and
---gameplay edits carry it as `seq`, and the build applies its records in stamp order, so of two edits to one field the
---later one wins whichever feature made it.
function ProjectManager:NextEditSeq()
	self.m_EditSeq = self.m_EditSeq + 1
	return self.m_EditSeq
end

function ProjectManager:RegisterEvents()
	NetEvents:Subscribe('ProjectManager:RequestProjectHeaders', self, self.OnRequestProjectHeaders)
	NetEvents:Subscribe('ProjectManager:RequestProjectHeaderUpdate', self, self.UpdateClientProjectHeader)
	NetEvents:Subscribe('ProjectManager:RequestProjectData', self, self.OnRequestProjectData)
	NetEvents:Subscribe('ProjectManager:RequestProjectSave', self, self.OnRequestProjectSave)
	NetEvents:Subscribe('ProjectManager:RequestProjectSaveAndLoad', self, self.OnRequestProjectSaveAndLoad)
	NetEvents:Subscribe('ProjectManager:RequestProjectLoad', self, self.OnRequestProjectLoad)
	NetEvents:Subscribe('ClientTransactionManager:ClientReady', self, self.OnClientReady)
	NetEvents:Subscribe('ProjectManager:RequestProjectDelete', self, self.OnRequestProjectDelete)
	NetEvents:Subscribe('ProjectManager:RequestProjectImport', self, self.OnRequestProjectImport)
	NetEvents:Subscribe('ProjectManager:RequestBootProject', self, self.OnRequestBootProject)
end

---A player arms (projectId) or disarms (nil / -1) the project the next server start loads.
function ProjectManager:OnRequestBootProject(p_Player, p_ProjectId)
	local s_Id = tonumber(p_ProjectId)

	if s_Id ~= nil and s_Id < 0 then
		s_Id = nil
	end

	local _, s_Err = self:ArmBootProject(s_Id)

	if s_Err ~= nil then
		m_Logger:Error('Arming project ' .. tostring(p_ProjectId) .. ' for the next server start: ' .. s_Err)
	end

	TerrainEditManager:SendStatus(nil)
end

function ProjectManager:OnLoadBundles(p_Bundles, p_Compartment)
	for _, l_Bundle in pairs(p_Bundles) do
		self.m_LoadedBundles[l_Bundle] = true
	end
end

---@param p_Player Player
function ProjectManager:OnRequestProjectHeaders(p_Player)
	if p_Player == nil then -- update all players
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())
		self:UpdateClientProjectHeader(nil)
	else
		NetEvents:SendToLocal("MapEditorClient:ReceiveProjectHeaders", p_Player, DataBaseManager:GetProjectHeaders())
		self:UpdateClientProjectHeader(p_Player)
	end
end

---Every change of the current project goes through here, so the authoring workspace follows it.
---@param p_Header ProjectHeader|nil
function ProjectManager:SetCurrentProjectHeader(p_Header)
	local s_PreviousId = self.m_CurrentProjectHeader and self.m_CurrentProjectHeader.id
	self.m_CurrentProjectHeader = p_Header

	local s_Id = p_Header and p_Header.id

	if s_Id ~= s_PreviousId then
		AuthoringProject:ProjectChanged(s_Id)
	end
end

---@param p_Player Player|nil
function ProjectManager:UpdateClientProjectHeader(p_Player)
	if self.m_CurrentProjectHeader == nil then
		self.m_CurrentProjectHeader = {
			projectName = 'Untitled Project',
			mapName = self.m_MapName,
			gameModeName = self.m_GameMode,
			requiredBundles = self.m_LoadedBundles
		}
	end

	if p_Player == nil then -- update all players
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveCurrentProjectHeader", self.m_CurrentProjectHeader)
	else
		NetEvents:SendToLocal("MapEditorClient:ReceiveCurrentProjectHeader", p_Player, self.m_CurrentProjectHeader)
	end
end

---@param p_Player Player
---@param p_ProjectId integer
function ProjectManager:OnRequestProjectData(p_Player, p_ProjectId)
	m_Logger:Write("Data requested: " .. p_ProjectId)
	local s_ProjectData = self:ExportProject(p_ProjectId)
	NetEvents:SendToLocal("MapEditorClient:ReceiveProjectData", p_Player, s_ProjectData)
end

---The whole project in the current save format (an older save is converted), or nil. Loading, building and
---downloading a project all read it from here.
function ProjectManager:ExportProject(p_ProjectId)
	local s_ProjectData = DataBaseManager:GetProjectByProjectId(p_ProjectId)

	if s_ProjectData == nil then
		return nil
	end

	-- The project's terrain strokes travel with the export ("terrainEdits"; absent when there are none).
	s_ProjectData = TerrainEditManager:AddToExport(s_ProjectData, p_ProjectId)
	for _, l_Records in ipairs(PROJECT_RECORDS) do
		s_ProjectData = l_Records:AddToExport(s_ProjectData, p_ProjectId)
	end
	-- ...and so do the cloned blueprints an older MapEditor saved ("ebx"): the same file tools/export_save.py
	-- writes, so an export is a complete LevelLoaderGen input and an import of it is the same project.
	s_ProjectData = self:AddEbxToExport(s_ProjectData, p_ProjectId)
	s_ProjectData = self:AddAssetsToExport(s_ProjectData, p_ProjectId)
	s_ProjectData = self:AddDependenciesToExport(s_ProjectData, p_ProjectId)
	s_ProjectData.shaders = DataBaseManager:GetProjectShaders(p_ProjectId)

	if (s_ProjectData[DataBaseManager.m_ExportHeaderName].saveVersion or '') < SAVE_VERSION then
		SaveConverter.ReadOldTables(s_ProjectData, p_ProjectId)
	end

	local s_Upgraded, s_Msg = self:UpgradeSaveStructure(s_ProjectData)

	if s_Upgraded == nil then
		m_Logger:Error('Project ' .. tostring(p_ProjectId) .. ': ' .. tostring(s_Msg))
	end

	return s_Upgraded
end

---@param p_Player Player
---@param p_ProjectId integer
function ProjectManager:OnRequestProjectDelete(p_Player, p_ProjectId)
	m_Logger:Write("Delete requested: " .. p_ProjectId)

	--TODO: if the project that gets deleted is the currently loaded project, we need to clear all data and reload an empty map.
	local s_Success = DataBaseManager:DeleteProject(p_ProjectId)

	if s_Success then
		TerrainEditManager:DeleteProject(p_ProjectId)
	end

	if s_Success then
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())

		-- The level keeps its objects, but they belong to no saved project any more.
		if self.m_CurrentProjectHeader ~= nil and self.m_CurrentProjectHeader.id == p_ProjectId then
			self:SetCurrentProjectHeader(nil)
			self:UpdateClientProjectHeader(nil)
		end
	end
end

---@param p_ProjectSave ProjectSave
---@return ProjectSave|nil projectSave, string|nil message the error, or a note for the author
function ProjectManager:UpgradeSaveStructure(p_ProjectSave)
	local s_SaveVersion = p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion

	if s_SaveVersion == nil then -- Save from before versioning was implemented, try to upgrade to current version
		local s_Data = p_ProjectSave[DataBaseManager.m_ExportDataName]
		self:InsertTimestampsIntoObjects(s_Data)

		-- Some pre-versioning save files had an isVanilla flag
		for _, l_DataEntry in pairs(s_Data) do
			if l_DataEntry.isVanilla ~= nil then
				l_DataEntry.origin = l_DataEntry.isVanilla and GameObjectOriginType.Vanilla or GameObjectOriginType.Custom
				l_DataEntry.isVanilla = nil
			end
		end

		SaveConverter.Upgrade(p_ProjectSave)
		p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion = SAVE_VERSION

		return p_ProjectSave, SaveConverter.Prefabs(p_ProjectSave)
	elseif s_SaveVersion > SAVE_VERSION then
		return nil, 'Importing save with a higher save format version than supported, please update MapEditor before importing'
	elseif s_SaveVersion < SAVE_VERSION then
		-- New version updates are handled here
		local s_Data = p_ProjectSave[DataBaseManager.m_ExportDataName]
		self:InsertTimestampsIntoObjects(s_Data)
		self:RespaceDuplicateTimestamps(s_Data)

		if s_SaveVersion < '0.2.0' then
			SaveConverter.Upgrade(p_ProjectSave)
		end

		-- Update save version
		p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion = SAVE_VERSION
		local s_Lost = SaveConverter.LostSettings(p_ProjectSave)
		local s_Note = SaveConverter.Prefabs(p_ProjectSave)

		return p_ProjectSave, s_Lost and s_Note and s_Lost .. ' ' .. s_Note or s_Lost or s_Note
	elseif s_SaveVersion == SAVE_VERSION then
		return p_ProjectSave
	end
end

--- Give every object a UNIQUE timestamp, preserving the save's current order.
--- Pre-0.1.3 saves can hold many objects sharing one millisecond (bulk spawns), which the
--- non-stable sort then reshuffled on each load. Freezing the order once, here, makes such a save
--- permanently stable from its next write onwards. The order we freeze is the save's own
--- (timestamp, guid) order — the same total order the save path now uses — so nothing moves for a
--- file that was already collision-free.
---@param p_Data table
function ProjectManager:RespaceDuplicateTimestamps(p_Data)
	local s_HasDuplicate = false
	local s_Seen = {}

	for _, l_DataEntry in ipairs(p_Data) do
		local s_Stamp = l_DataEntry.timeStamp or 0

		if s_Seen[s_Stamp] then
			s_HasDuplicate = true
			break
		end

		s_Seen[s_Stamp] = true
	end

	if not s_HasDuplicate then
		return
	end

	table.sort(p_Data, function(a, b)
		local s_A = a.timeStamp or 0
		local s_B = b.timeStamp or 0

		if s_A == s_B then
			return tostring(a.guid) < tostring(b.guid)
		end

		return s_A < s_B
	end)

	for l_Index, l_DataEntry in ipairs(p_Data) do
		l_DataEntry.timeStamp = 1000000000000 + l_Index
	end

	m_Logger:Write('Re-spaced ' .. tostring(#p_Data) .. ' colliding save timestamps (order frozen)')
end

---@param p_Data table
function ProjectManager:InsertTimestampsIntoObjects(p_Data)
	for l_Index, l_DataEntry in ipairs(p_Data) do
		if not l_DataEntry.timeStamp then
			l_DataEntry.timeStamp = 1000000000000 + l_Index
		end
	end
end

---@param p_ProjectSave ProjectSave|nil
---@param p_HeaderId integer
---@return ProjectSave|nil
function ProjectManager:AddEbxToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil then
		return p_ProjectSave
	end

	local s_Ebx = DataBaseManager:GetProjectEbx(p_HeaderId)

	if #s_Ebx > 0 then
		p_ProjectSave.ebx = s_Ebx
	end

	return p_ProjectSave
end

--- Stores an imported file's cloned blueprints (an older MapEditor's) under its new header id.
---@param p_HeaderId integer
---@param p_ProjectSave ProjectSave
function ProjectManager:ImportEbxInto(p_HeaderId, p_ProjectSave)
	local s_Ebx, s_N = p_ProjectSave.ebx, 0

	if type(s_Ebx) == 'table' then
		for _, l_Entry in ipairs(s_Ebx) do
			local s_Ok, s_Json = pcall(function() return json.encode(l_Entry.partition) end)

			if s_Ok and s_Json ~= nil and DataBaseManager:SaveProjectEbx(p_HeaderId, tostring(l_Entry.objectGuid or ''),
					tostring(l_Entry.name or ''), s_Json) then
				s_N = s_N + 1
			end
		end
	end

	if s_N > 0 then
		m_Logger:Write("Imported " .. tostring(s_N) .. " cloned blueprint(s)")
	end
end

---Adds the asset recipes that the project needs from the library ("assets"), in tools/export_save.py's shape, so the
---project keeps working on another server.
---@param p_ProjectSave ProjectSave|nil
---@param p_HeaderId integer
---@return ProjectSave|nil
function ProjectManager:AddAssetsToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil then
		return p_ProjectSave
	end

	local s_Assets = DataBaseManager:GetProjectAssets(p_HeaderId)

	if #s_Assets > 0 then
		p_ProjectSave.assets = s_Assets
	end

	return p_ProjectSave
end

---Adds the project's dependency records ("dependencies"), each with the plan that loads it from the installed
---superbundles ("load": { superBundles, bundles, registry }; absent when nothing installed provides it).
---@param p_ProjectSave ProjectSave|nil
---@param p_HeaderId integer
---@return ProjectSave|nil
function ProjectManager:AddDependenciesToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil then
		return p_ProjectSave
	end

	local s_Dependencies = DataBaseManager:GetProjectDependencies(p_HeaderId)

	for _, l_Dependency in ipairs(s_Dependencies) do
		l_Dependency.load = ProjectDependencies:Plan(l_Dependency)
	end

	if #s_Dependencies > 0 then
		p_ProjectSave.dependencies = s_Dependencies
	end

	return p_ProjectSave
end

---Create every project table now, outside a transaction: each manager remembers that its table exists,
---and a CREATE inside a transaction that then rolls back would leave it believing that wrongly.
function ProjectManager:EnsureProjectTables()
	DataBaseManager:EnsureDependenciesTable()
	DataBaseManager:EnsureProjectAssetsTable()
	DataBaseManager:EnsureAuthoringTables()
	TerrainEditManager:CreateTable()
	for _, l_Records in ipairs(PROJECT_RECORDS) do
		l_Records:CreateTable()
	end
end

---The imported file's edited surfaces that this server made itself: each must match, key and database, one that is
---active now or saved in a project here. A client can send any database, and the server would pass its programs to
---every player's GPU, so the rest are refused. The stored copy is the server's own.
---@param p_Shaders table[]|nil
---@return table[] kept, integer refused
function ProjectManager:TrustedImportShaders(p_Shaders)
	local s_Kept = {}

	if type(p_Shaders) ~= 'table' or #p_Shaders == 0 then
		return s_Kept, 0
	end

	local s_Trusted = {}

	local function l_Trust(p_Entries)
		for _, l_Entry in ipairs(p_Entries or {}) do
			s_Trusted[tostring(l_Entry.surfaceKey) .. ':' .. tostring(l_Entry.data)] = l_Entry
		end
	end

	l_Trust(ShaderEditServer:Snapshot())

	for _, l_Header in ipairs(DataBaseManager:GetProjectHeaders() or {}) do
		l_Trust(DataBaseManager:GetProjectShaders(l_Header.id))
	end

	for _, l_Entry in ipairs(p_Shaders) do
		local s_Entry = type(l_Entry) == 'table' and s_Trusted[tostring(l_Entry.surfaceKey) .. ':' .. tostring(l_Entry.data)]

		if s_Entry then
			table.insert(s_Kept, s_Entry)
		end
	end

	return s_Kept, #p_Shaders - #s_Kept
end

---@param p_Player Player
---@param p_ProjectSaveJSON string
function ProjectManager:OnRequestProjectImport(p_Player, p_ProjectSaveJSON)
	m_Logger:Write("Import requested")

	local s_ProjectSave, s_Msg = self:ParseJSONProject(p_ProjectSaveJSON)
	local s_Success = s_ProjectSave ~= nil
	local s_Note = nil

	-- Update save structure to newest save version
	if s_ProjectSave then
		if not s_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion or s_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion ~= SAVE_VERSION then
			m_Logger:Write('Older save version found, updating to newest save structure..')

			s_ProjectSave, s_Msg = self:UpgradeSaveStructure(s_ProjectSave)
			s_Success = s_ProjectSave ~= nil
			s_Note = s_Msg
		end
	end

	-- Attempt saving the project, all of it or nothing
	local s_ShadersRefused = 0

	if s_ProjectSave then
		local s_Header = s_ProjectSave[DataBaseManager.m_ExportHeaderName]
		local s_Data = s_ProjectSave[DataBaseManager.m_ExportDataName]
		-- Before the save: a project this import replaces still vouches for its own shaders.
		local s_Shaders
		s_Shaders, s_ShadersRefused = self:TrustedImportShaders(s_ProjectSave.shaders)

		self:EnsureProjectTables()

		s_Success, s_Msg = DataBaseManager:Transaction(function()
			local s_Ok, s_Err, s_HeaderId = DataBaseManager:SaveProject(s_Header.projectName, s_Header.mapName, s_Header.gameModeName, s_Header.requiredBundles, s_Data, s_Header.saveVersion, s_Header.timeStamp)

			if not s_Ok then
				return false, s_Err
			end

			local s_TerrainOk, s_TerrainErr = TerrainEditManager:ImportInto(s_HeaderId, s_ProjectSave)

			if not s_TerrainOk then
				return false, s_TerrainErr
			end

			self:ImportEbxInto(s_HeaderId, s_ProjectSave)

			for _, l_Records in ipairs(PROJECT_RECORDS) do
				local s_RecordsOk, s_RecordsErr = l_Records:ImportInto(s_HeaderId, s_ProjectSave)

				if not s_RecordsOk then
					return false, s_RecordsErr
				end
			end

			if not DataBaseManager:SaveProjectDependencies(s_HeaderId, s_ProjectSave.dependencies) then
				return false, 'Could not store the project dependencies'
			end

			if not DataBaseManager:SaveProjectShaders(s_HeaderId, s_Shaders) then
				return false, 'Could not store the shader edits'
			end

			return DataBaseManager:SaveProjectAssets(s_HeaderId, s_ProjectSave.assets)
		end)
	end

	if s_Success then
		m_Logger:Write('Correctly imported save file')
		-- Update clients with new save.
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())

		if s_ShadersRefused > 0 then
			s_Msg = 'Imported save file without ' .. tostring(s_ShadersRefused) ..
				' shader edit(s) this server did not make. Apply them again in the shader editor.'
		end
	else
		m_Logger:Write('Error importing save file: ' .. tostring(s_Msg))
	end

	s_Msg = s_Msg or 'Successfully imported save file.'

	if s_Success and s_Note ~= nil then
		s_Msg = s_Msg .. ' ' .. s_Note
	end

	NetEvents:SendToLocal("MapEditorClient:ProjectImportFinished", p_Player, s_Msg)
end

---@param p_ProjectSaveJSON string
---@return ProjectSave|nil projectSave, string|nil errorMessage
function ProjectManager:ParseJSONProject(p_ProjectSaveJSON)
	local s_ProjectSave = json.decode(p_ProjectSaveJSON)

	if s_ProjectSave == nil then
		return nil, 'Incorrect save format'
	end

	local s_Header = s_ProjectSave[DataBaseManager.m_ExportHeaderName]
	local s_Data = s_ProjectSave[DataBaseManager.m_ExportDataName]

	if s_Header == nil then
		return nil, 'Save file is missing header '
	end

	if s_Data == nil then
		return nil, 'Save file is missing data'
	end

	if s_Header.projectName == nil or
		s_Header.mapName == nil or
		s_Header.gameModeName == nil or
		-- s_Header.saveVersion == nil or -- not required, old saves didn't have it
		s_Header.requiredBundles == nil then
		return nil, 'Save header missing necessary field(s)'
	end

	-- Old saves keyed their objects by guid. Everything after this walks the list with ipairs.
	if type(s_Data) == 'table' and s_Data[1] == nil and next(s_Data) ~= nil then
		local s_List = {}

		for _, l_Entry in pairs(s_Data) do
			table.insert(s_List, l_Entry)
		end

		s_Data = s_List
	end

	-- Keep every section next to header and data (terrain strokes, cloned blueprints, the blueprint layer of an older
	-- save, assets, prefabs, dependencies, shaders, the record sections): dropping one here imported every project
	-- without it.
	local s_Kept = {
		[DataBaseManager.m_ExportHeaderName] = s_Header,
		[DataBaseManager.m_ExportDataName] = s_Data,
		[TerrainEditManager.EXPORT_KEY] = s_ProjectSave[TerrainEditManager.EXPORT_KEY],
		ebx = s_ProjectSave.ebx,
		blueprintLayer = s_ProjectSave.blueprintLayer,
		assets = s_ProjectSave.assets,
		prefabs = s_ProjectSave.prefabs,
		dependencies = s_ProjectSave.dependencies,
		shaders = s_ProjectSave.shaders,
	}

	for _, l_Records in ipairs(PROJECT_RECORDS) do
		s_Kept[l_Records.EXPORT_KEY] = s_ProjectSave[l_Records.EXPORT_KEY]
	end

	return s_Kept
end

---@param p_Map string
---@param p_GameMode string
---@param p_Round integer
function ProjectManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	if self.m_ProjectLoadingState == ProjectLoadingState.PendingLevelLoad then
		self.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
	end

	self.m_MapName = p_Map:gsub(".*/", "")
	self.m_GameMode = p_GameMode:gsub(".*/", "")
	self.m_MapChanges = {}
end

---Whether the level does not have all objects of the current project yet.
function ProjectManager:IsLoading()
	return self.m_ProjectLoadingState ~= ProjectLoadingState.Loaded or ServerTransactionManager.m_LoadingInProgress
end

---The server also loads the level by itself, for example for a new round. The saved project then loads again with it.
function ProjectManager:OnLevelDestroy()
	local s_Header = self.m_CurrentProjectHeader

	if self.m_ProjectLoadingState ~= ProjectLoadingState.Loaded or BuildTest:IsActive() or s_Header == nil or s_Header.id == nil then
		return
	end

	local s_Project = self:ExportProject(s_Header.id)

	if s_Project ~= nil then
		self.m_ProjectLoadingState = ProjectLoadingState.PendingLevelLoad
		MapProject:UseChanges(s_Project.data)
	end
end

function ProjectManager:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass ~= UpdatePass.UpdatePass_PreSim then
		return
	end

	if self.m_ProjectLoadingState == ProjectLoadingState.PendingProjectLoad then
		if self.m_CurrentProjectHeader == nil or self.m_CurrentProjectHeader.id == nil or self.m_CurrentProjectHeader.projectName == nil then
			self.m_ProjectLoadingState = ProjectLoadingState.Loaded
			m_Logger:Warning('Pending load of project cancelled due to missing project data')
			return
		end

		self.m_ProjectLoadingState = ProjectLoadingState.Loaded

		local s_Level = self.m_MapName .. ' ' .. self.m_GameMode
		local s_ProjectLevel = self.m_CurrentProjectHeader.mapName:gsub(".*/", "") .. ' ' .. self.m_CurrentProjectHeader.gameModeName:gsub(".*/", "")

		if s_Level ~= s_ProjectLevel then
			m_Logger:Error("Can't load project that is not built for the same map and mode as current one. Current: " .. s_Level .. ", target: " .. s_ProjectLevel)
			return
		end

		m_Logger:Write('Loading project save')

		local s_ProjectSave = self:ExportProject(self.m_CurrentProjectHeader.id)

		if s_ProjectSave == nil then
			m_Logger:Error("Can't load project " .. tostring(self.m_CurrentProjectHeader.id))
			return
		end

		local s_Objects = {}

		if s_ProjectSave.data ~= nil then
			for l_Index, l_Value in ipairs(s_ProjectSave.data) do
				-- store the timestamps to reference later
				self.m_GUID_To_Timestamps[l_Value.guid] = l_Value.timeStamp
				-- print(l_Value.timeStamp)

				local s_Partition = l_Value.placement and l_Value.placement.partition

				if MapProject.InSave(s_ProjectSave) == nil or s_Partition == nil then
					table.insert(s_Objects, l_Value)
				else
					self.m_MapChanges[l_Value.guid] = l_Value

					-- The level loaded without the deleted objects of a new map and those of its other modes. The server does not
					-- have the light yet, so a missing object does not tell.
					if not l_Value.isDeleted and ResourceManager:FindDatabasePartition(Guid(s_Partition)) ~= nil then
						table.insert(s_Objects, l_Value)
					end
				end
			end
		end

		-- The assets the project uses, then the shared blueprint records: the spawns queued below build from both.
		-- Vehicle parts were restored before the level loaded (OnRequestProjectLoad).
		self.m_EditSeq = 0
		for _, l_Key in ipairs({ BlueprintRecordsProject.EXPORT_KEY, GameplayProject.EXPORT_KEY }) do
			for _, l_Record in ipairs(s_ProjectSave[l_Key] or {}) do
				self.m_EditSeq = math.max(self.m_EditSeq, tonumber(l_Record.seq) or 0)
			end
		end

		ShaderEditServer:Restore(s_ProjectSave.shaders)

		for _, l_Problem in ipairs(AssetManager:RestoreFromProject(s_ProjectSave.assets, s_ProjectSave.ebx)) do
			m_Logger:Error(l_Problem)
		end

		AuthoringProject:ProjectRestored(self.m_CurrentProjectHeader.id)
		BlueprintRecordsProject:Restore(s_ProjectSave)
		-- The terrain first: objects are placed by absolute transform, but anything that settles on
		-- the ground (physics, a spawn's raycast) should meet the edited surface.
		TerrainEditManager:LoadForProject(self.m_CurrentProjectHeader.id)
		WeaponModelsProject:Restore(s_ProjectSave)
		WeaponMotionsProject:Restore(s_ProjectSave)
		GameplayProject:Restore(s_ProjectSave)
		LevelConnectionsProject:Restore(s_ProjectSave)

		self:CreateAndExecuteImitationCommands(AssetParts:GatherSaved(s_Objects), s_Objects)
		BuildTest:ProjectLoaded(self.m_CurrentProjectHeader)
	end
end

---The scripts of a client start again with each level. The author who loaded the project comes from the editor.
function ProjectManager:OnClientReady(p_Player)
	if p_Player.name == self.m_EditorPlayer then
		self.m_EditorPlayer = nil
		NetEvents:SendToLocal('UIManager:RequestEditor', p_Player)
	end
end

---@param p_Player Player
---@param p_ProjectId integer
---p_FreshLevel: the level must load again from its partitions, never in place or with restartRound. Test Build
---needs this, because the test patched the loaded LevelData.
---@return boolean whether the load started
function ProjectManager:OnRequestProjectLoad(p_Player, p_ProjectId, p_FreshLevel)
	m_Logger:Write("Load requested: " .. p_ProjectId)
	-- TODO: check player's permission once that is implemented

	if BuildTest:IsActive() and not p_FreshLevel then
		m_Logger:Warning('Project load refused: a Test Build is running')
		return false
	end

	local s_Project = self:ExportProject(p_ProjectId)

	if s_Project == nil then
		m_Logger:Error('Failed to get project with id ' .. tostring(p_ProjectId))
		return false
	end

	if MapProject:MakeMissing(p_Player, p_ProjectId, s_Project) or ProjectObjects:MakeMissing(p_Player, p_ProjectId, s_Project) then
		return true
	end

	local s_MapName = s_Project.header.mapName
	local s_GameModeName = s_Project.header.gameModeName

	if s_MapName == nil or
		Maps[s_MapName] == nil or
		s_GameModeName == nil or
		GameModes[s_GameModeName] == nil then
		m_Logger:Error("Failed to load project, one or more fields of the project header are not set: " .. s_MapName .. " | " .. s_GameModeName)
		return false
	end

	self.m_ProjectLoadingState = ProjectLoadingState.PendingLevelLoad
	self:SetCurrentProjectHeader(s_Project.header)
	-- Before the reload: clients need the list before their level's bundles are requested.
	ProjectDependencies:Set(DataBaseManager:GetProjectDependencies(p_ProjectId))

	self:UpdateClientProjectHeader(nil)

	local s_InPlace, s_Why = false, 'the level must load again'

	if not p_FreshLevel then
		s_InPlace, s_Why = self:CanLoadInPlace(s_Project)
	end

	if s_InPlace then
		-- Nothing has been edited on this level and the project is for it: load onto it as it is, the
		-- way a reload ends (PendingProjectLoad, next PreSim). No level load means this server and every
		-- client keep editable terrain (VU: TerrainEditing works on a process's first level only).
		m_Logger:Write('Loading project ' .. tostring(s_Project.header.projectName) .. ' onto the current level ' ..
			'(nothing edited on it yet): no reload')
		self.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
		return true
	end

	m_Logger:Write('Loading project ' .. tostring(s_Project.header.projectName) .. ' with a level reload: ' .. tostring(s_Why))
	self.m_EditorPlayer = p_Player and p_Player.name

	-- Vehicle parts become the layer BEFORE the reload, so each vehicle partition gets them at load,
	-- before anything is built from it (VehicleParts:OnPartitionLoaded).
	VehiclePartsProject:Restore(s_Project)
	StagedBundles:Restore(s_Project)
	MapProjectRecords:Restore(s_Project)
	ProjectObjectsRecords:Restore(s_Project)
	MapProject:UseChanges(s_Project.data)

	-- Terrain edits too: VU only carries terrain edits that exist when a level goes down into the
	-- next one (TerrainEdits.lua), so the project's layer goes in before the restart.
	TerrainEditManager:CarryForProject(p_ProjectId)

	if MapProject.InSave(s_Project) ~= nil then
		-- Every client needs the files of the map before its level loads.
		StagedBundles:WhenSent(function(p_Error)
			local s_Reloaded = false

			if p_Error == nil then
				s_Reloaded, p_Error = self:ReloadLevelThroughMapList(s_MapName, s_GameModeName)
			end

			if not s_Reloaded then
				self.m_ProjectLoadingState = ProjectLoadingState.Loaded
				MapProject:Tell(p_Player, 'error', p_Error)
			end
		end)

		return true
	end

	-- TODO: Check if we need to delay the restart to ensure all clients have properly updated headers. Would be nice to show a 'Loading Project' screen too (?)
	-- Invoke Restart
	local s_Restarted = false

	if self.m_MapName == s_MapName and not p_FreshLevel then
		--Events:Dispatch('MapLoader:LoadLevel', { header = s_Project.header, data = s_Project.data, vanillaOnly = true })
		-- With nobody connected the round has not started and restartRound answers "NoRuningLevel":
		-- the load then did nothing (measured on the dedicated server, 2026-12-09) while the loading
		-- state stayed armed and the NEXT level load, whatever caused it, loaded the project. Fall
		-- through to the full reload below in that case.
		local s_Response = RCON:SendCommand('mapList.restartRound')
		s_Restarted = s_Response ~= nil and s_Response[1] == 'OK'

		if not s_Restarted then
			m_Logger:Warning('mapList.restartRound refused (' .. tostring(s_Response and s_Response[1]) ..
				'); reloading the level through the map list instead')
		end
	end

	if not s_Restarted then
		return (self:ReloadLevelThroughMapList(s_MapName, s_GameModeName))
	end

	return true
end

---Loads the map again through the map list (in memory, not saved), which loads its partitions again.
---@return boolean, string|nil why not
function ProjectManager:ReloadLevelThroughMapList(p_MapName, p_GameModeName)
	local s_Response = RCON:SendCommand('mapList.clear')
	if s_Response[1] ~= 'OK' then
		m_Logger:Error('Couldn\'t clear maplist. ' .. s_Response[1])
		return false, 'mapList.clear: ' .. tostring(s_Response[1])
	end

	s_Response = RCON:SendCommand('mapList.add', { p_MapName, p_GameModeName, '1' }) -- TODO: add proper map / gameplay support
	if s_Response[1] ~= 'OK' then
		m_Logger:Error('Couldn\'t add map to maplist. ' .. s_Response[1])
	end

	s_Response = RCON:SendCommand('mapList.runNextRound')
	if s_Response[1] ~= 'OK' then
		m_Logger:Error('Couldn\'t run next round. ' .. s_Response[1])
		return false, 'mapList.runNextRound: ' .. tostring(s_Response[1])
	end

	return true
end

---Whether a project can load onto the level that is running, without the reload: the same map and
---mode, nothing edited on this level yet (no command has run, no blueprint, gameplay, connection or
---weapon records, vehicle parts, terrain strokes or surfaces in effect), every bundle it needs
---mounted, no vehicle parts in the project (they go into vehicle partitions as those load).
---@return boolean, string|nil why not
---@param p_Project ProjectSave as ExportProject gives it
function ProjectManager:CanLoadInPlace(p_Project)
	local p_Header = p_Project.header

	if self.m_MapName == nil or p_Header.mapName == nil or
		self.m_MapName:gsub(".*/", "") ~= p_Header.mapName:gsub(".*/", "") or
		tostring(self.m_GameMode):gsub(".*/", "") ~= tostring(p_Header.gameModeName):gsub(".*/", "") then
		return false, 'another map or mode'
	end

	if #ServerTransactionManager.m_Transactions > 0 or #ServerTransactionManager.m_Queue > 0 then
		return false, 'this level has been edited'
	end

	for _, l_Records in ipairs({ BlueprintRecordsProject, GameplayProject, LevelConnectionsProject, WeaponModelsProject, WeaponMotionsProject }) do
		if #l_Records.m_Export() > 0 then
			return false, 'a ' .. l_Records.m_Label .. ' is in effect'
		end
	end

	if GetLength(VehicleParts:Entries() or {}) > 0 or p_Project.vehicleParts ~= nil then
		return false, 'vehicle parts'
	end

	if #StagedBundles:InSave(p_Project) > 0 then
		return false, 'imported files load with the level'
	end

	if TerrainEdits:Count() > 0 then
		return false, 'terrain strokes are in effect'
	end

	if #ShaderEditServer:Snapshot() > 0 then
		return false, 'edited surfaces are in effect'
	end

	for l_Bundle, _ in pairs(p_Header.requiredBundles or {}) do
		if type(l_Bundle) == 'string' and not self.m_LoadedBundles[l_Bundle] then
			return false, 'bundle ' .. l_Bundle .. ' is not mounted'
		end
	end

	if not ProjectDependencies:AllLoaded() then
		return false, 'a dependency loads with the level'
	end

	return true
end

function ProjectManager:OnRequestProjectSave(p_Player, p_ProjectHeader)
	-- TODO: check player's permission once that is implemented
	local s_Saved, s_Msg = self:SaveProjectCoroutine(p_ProjectHeader)
	if not s_Saved and p_Player then
		ProjectDependencies:Answer(p_Player, 'save', nil, s_Msg or 'The save failed.')
	end
	return s_Saved, s_Msg
end

---Save, then load the saved revision with a level reload, so dependencies added since the last load are mounted.
---Nothing loads when the save fails. A failure is answered as ProjectDependencies:Result with op 'reload'.
function ProjectManager:OnRequestProjectSaveAndLoad(p_Player, p_ProjectHeader)
	local s_Saved, s_Msg = self:SaveProjectCoroutine(p_ProjectHeader)
	local s_Reason = nil

	if not s_Saved then
		s_Reason = 'Nothing was saved or reloaded: ' .. tostring(s_Msg or 'the save failed')
	elseif not self:OnRequestProjectLoad(p_Player, self.m_CurrentProjectHeader.id) then
		s_Reason = 'The project was saved, but the level did not reload. Load it from File > Open Project.'
	end

	if s_Reason ~= nil and p_Player ~= nil then
		ProjectDependencies:Answer(p_Player, 'reload', nil, s_Reason)
	end
end

---Saves the project of a new map, which has no edits yet.
---@return integer|nil id, string|nil error
function ProjectManager:SaveNewMap(p_ProjectName, p_MapName, p_Map)
	self:EnsureProjectTables()

	local s_Success, s_Msg, s_HeaderId = DataBaseManager:Transaction(function()
		local s_Ok, s_Err, s_Id = DataBaseManager:SaveProject(p_ProjectName, p_MapName, p_Map.modes[1], {}, {}, SAVE_VERSION)

		if not s_Ok then
			return false, s_Err
		end

		s_Ok, s_Err = MapProjectRecords:WriteProject(s_Id, { p_Map })

		return s_Ok, s_Err, s_Id
	end)

	if not s_Success then
		return nil, s_Msg
	end

	NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())

	return s_HeaderId
end

---BuildLevel.PlacementOf for the save. An object that the level loaded with its changes keeps the rest of the placement that
---these came from.
function ProjectManager:PlacementOf(p_GameObject)
	local s_Placement = BuildLevel.PlacementOf(p_GameObject)
	local s_Change = self.m_MapChanges[tostring(p_GameObject.guid)]

	if s_Change == nil then
		return s_Placement
	end

	if s_Placement ~= nil and s_Placement.transform ~= nil then
		s_Change.placement.transform = s_Placement.transform
	end

	return s_Change.placement
end

---What a save holds for a live object.
---@return ProjectDataEntry
function ProjectManager:RecordOf(p_GameObject)
	local s_Guid = tostring(p_GameObject.guid)

	-- check the old values that are stored
	if self.m_GUID_To_Timestamps[s_Guid] ~= nil then
		p_GameObject.timeStamp = self.m_GUID_To_Timestamps[s_Guid]
	else
		self.m_GUID_To_Timestamps[s_Guid] = p_GameObject.timeStamp
	end

	local s_Saved = GameObjectSaveData(p_GameObject):GetAsTable()
	s_Saved.placement = self:PlacementOf(p_GameObject)

	local s_IsOfLevel = p_GameObject.origin == GameObjectOriginType.Vanilla or p_GameObject.origin == GameObjectOriginType.NoHavok
	local s_Change = self.m_MapChanges[s_Guid]

	if s_IsOfLevel and not p_GameObject.isDeleted and p_GameObject:HasOwnSelectable() and not p_GameObject:HasModifiedField() and
		not p_GameObject:HasOverrides() and (s_Change == nil or s_Change.isEditorOnly) then
		s_Saved.isEditorOnly = true
	end

	return s_Saved
end

---@param p_ProjectHeader ProjectHeader
---@param p_GameModeName string|nil the mode that the project loads with, when it is not the running one
function ProjectManager:SaveProjectCoroutine(p_ProjectHeader, p_GameModeName)
	m_Logger:Write("Save requested: " .. p_ProjectHeader.projectName)

	-- The test level holds the build, not the editor's objects: saving it would replace the project.
	if BuildTest:IsActive() then
		m_Logger:Warning('Save refused: a Test Build is running')
		return false, BuildTest.RUNNING_ERROR
	end

	if self:IsLoading() then
		return false, 'Wait for the project to finish loading.'
	end

	local s_GameObjectSaveDatas = {}
	local s_GameObjects = GameObjectManager:GetDeletedParts()

	-- TODO: get the GameObjectSaveDatas not from the transferdatas array, but from the GO array of the GOManager. (remove the GOTD array)
	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		local s_Change = self.m_MapChanges[tostring(l_GameObject.guid)]

		if l_GameObject:IsUserModified() == true or l_GameObject:HasOverrides() or
			s_Change ~= nil and not s_Change.isEditorOnly then
			table.insert(s_GameObjects, l_GameObject)
		end
	end

	for _, l_GameObject in ipairs(s_GameObjects) do
		table.insert(s_GameObjectSaveDatas, self:RecordOf(l_GameObject))
	end

	for l_Guid, l_Saved in pairs(self.m_MapChanges) do
		if GameObjectManager:GetGameObject(l_Guid) == nil then
			table.insert(s_GameObjectSaveDatas, l_Saved)
		end
	end

	-- The objects that the project load could not place or change stay in the project as they were saved, also when the level
	-- has something else in their place.
	local s_Unplaced = ServerTransactionManager:GetUnplacedRecords()

	if #s_Unplaced > 0 then
		local s_IsUnplaced = {}
		local s_Placed = s_GameObjectSaveDatas

		for _, l_Saved in ipairs(s_Unplaced) do
			s_IsUnplaced[l_Saved.guid:upper()] = true
		end

		s_GameObjectSaveDatas = s_Unplaced

		for _, l_Saved in ipairs(s_Placed) do
			if not s_IsUnplaced[l_Saved.guid:upper()] then
				table.insert(s_GameObjectSaveDatas, l_Saved)
			end
		end
	end

	-- Restore creation order from the guid-keyed (i.e. unordered) walk above. Lua's table.sort is
	-- NOT stable, so equal timestamps would come out in an arbitrary — and differently arbitrary
	-- each run — order, which is what made the Scene Instances list reshuffle on every reload.
	-- Tie-breaking on the guid makes this a TOTAL order, so the result is deterministic even for
	-- legacy saves that still contain colliding timestamps. (New saves can't collide: see
	-- GameObjectManager:NextTimeStamp.) The `or 0` guards a save missing a timestamp entirely,
	-- which would otherwise throw inside the comparator.
	table.sort(s_GameObjectSaveDatas, function(a, b)
		local s_A = a.timeStamp or 0
		local s_B = b.timeStamp or 0

		if s_A == s_B then
			return tostring(a.guid) < tostring(b.guid)
		end

		return s_A < s_B
	end)

	-- m_Logger:Write("vvvvvvvvvvvvvvvvv")
	-- m_Logger:Write("GameObjectSaveDatas: " .. count)
	-- for _, gameObjectSaveData in pairs(s_GameObjectSaveDatas) do
	-- 	m_Logger:Write(tostring(gameObjectSaveData.guid) .. " | " .. gameObjectSaveData.name)
	-- end
	-- m_Logger:Write(json.encode(s_GameObjectSaveDatas))
	-- m_Logger:Write("^^^^^^^^^^^^^^^^^")
	local s_Header = {
		projectName = p_ProjectHeader.projectName,
		mapName = self.m_MapName,
		gameModeName = p_GameModeName or self.m_GameMode,
		requiredBundles = self.m_LoadedBundles
	}
	self:EnsureProjectTables()

	local s_CurrentId = self.m_CurrentProjectHeader and self.m_CurrentProjectHeader.id

	if DataBaseManager:ProjectNameTaken(s_Header.projectName, s_CurrentId) then
		m_Logger:Warning('Save refused: a project named ' .. s_Header.projectName .. ' already exists')
		return false, 'A project named ' .. s_Header.projectName .. ' already exists. Choose another name.'
	end

	local s_Unbaked = {}
	-- The authoring files copied for a Save As, discarded again when the save fails.
	local s_Copies = {}

	-- One transaction: a save that fails part-way leaves no header without its data in the save list.
	local s_Success, s_Msg, s_HeaderId = DataBaseManager:Transaction(function()
		local s_Ok, s_Err, s_HeaderId = DataBaseManager:SaveProject(s_Header.projectName, s_Header.mapName, s_Header.gameModeName, s_Header.requiredBundles, s_GameObjectSaveDatas, SAVE_VERSION)

		if not s_Ok or s_HeaderId == nil then
			return false, s_Err
		end

		if not DataBaseManager:SaveProjectShaders(s_HeaderId, ShaderEditServer:Snapshot()) then
			return false, 'Could not save shader edits'
		end
		if not DataBaseManager:SaveProjectDependencies(s_HeaderId, ProjectDependencies:Get()) then
			return false, 'Could not store the project dependencies'
		end

		-- Editor-authored assets the project's objects are instances of: recipes + baked partitions.
		local s_AssetsOk, s_AssetsErr
		s_AssetsOk, s_AssetsErr, s_Unbaked = AssetManager:SaveIntoProject(s_HeaderId)

		if not s_AssetsOk then
			return false, s_AssetsErr
		end

		-- The unsaved authoring workspace becomes this project's. A Save As gives the new project a copy.
		if s_CurrentId == nil then
			local s_AssociateOk, s_AssociateErr = AuthoringProject:Associate(s_HeaderId)

			if not s_AssociateOk then
				return false, s_AssociateErr
			end
		elseif s_HeaderId ~= s_CurrentId then
			local s_CopyOk, s_CopyErr = AuthoringProject:CopyTo(s_HeaderId, s_Copies)

			if not s_CopyOk then
				return false, s_CopyErr
			end
		end

		local s_TerrainOk, s_TerrainErr = TerrainEditManager:SaveIntoProject(s_HeaderId)

		if not s_TerrainOk then
			return false, s_TerrainErr
		end

		for _, l_Records in ipairs(PROJECT_RECORDS) do
			local s_RecordsOk, s_RecordsErr = l_Records:SaveIntoProject(s_HeaderId)

			if not s_RecordsOk then
				return false, s_RecordsErr
			end
		end

		return true, nil, s_HeaderId
	end)

	if s_Success then
		-- The saved header as the database has it (id, timeStamp): the project list marks it current,
		-- and the terrain status can offer it for the next server start.
		s_Header.id = s_HeaderId
		self:SetCurrentProjectHeader(DataBaseManager:GetProjectHeader(s_HeaderId) or s_Header)

		-- A Save As switched to the copied workspace: show its preview again.
		if s_CurrentId ~= nil and s_HeaderId ~= s_CurrentId then
			AuthoringProject:Refresh()
		end

		if #s_Unbaked > 0 then
			m_Logger:Warning('Saved, but these assets have no bake and the project cannot be built until they bake: ' ..
				table.concat(s_Unbaked, ', '))
		end

		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveCurrentProjectHeader", self.m_CurrentProjectHeader)
	else
		AuthoringProject:SaveFailed(s_Copies)
		m_Logger:Error(s_Msg)
	end
	return s_Success, s_Msg
end

---The author gives up the objects that the project load could not place or change (GetUnplaced).
function ProjectManager:DropUnplaced()
	for _, l_Record in ipairs(ServerTransactionManager:GetUnplacedRecords()) do
		self.m_MapChanges[l_Record.guid:upper()] = nil
	end

	ServerTransactionManager:DropUnplaced()
	BuildTest:Changed()
end

---The records of each object that a project load spawns: its own and those of the parts that it makes.
---@param p_Spawned ProjectDataEntry[] (AssetParts:GatherSaved)
---@param p_Records ProjectDataEntry[] all records of the save
---@return table<string, ProjectDataEntry[]> by the guid of the object
local function RecordsOfSpawns(p_Spawned, p_Records)
	local s_ByGuid = {}
	local s_Out = {}

	for _, l_Record in ipairs(p_Records) do
		s_ByGuid[l_Record.guid:upper()] = l_Record
	end

	for _, l_Record in ipairs(p_Spawned) do
		if l_Record.origin == GameObjectOriginType.Custom and not l_Record.isDeleted then
			-- GatherSaved adds the parts to the record of the object. In a save they are records of their own.
			local s_Record = AssetFactory.ShallowCopy(l_Record)
			s_Record.parts = nil
			s_Out[l_Record.guid:upper()] = { s_Record }
		end
	end

	for _, l_Record in ipairs(p_Records) do
		local s_Object = l_Record

		while s_Object ~= nil and s_Out[s_Object.guid:upper()] == nil do
			s_Object = s_Object.parentData and s_Object.parentData.guid and s_ByGuid[s_Object.parentData.guid:upper()]
		end

		if s_Object ~= nil and s_Object ~= l_Record then
			table.insert(s_Out[s_Object.guid:upper()], l_Record)
		end
	end

	return s_Out
end

---We're creating commands from the savefile, basically imitating every step that has been undertaken
---@param p_ProjectSaveData ProjectDataEntry[] (AssetParts:GatherSaved)
---@param p_Records ProjectDataEntry[] all records of the save
function ProjectManager:CreateAndExecuteImitationCommands(p_ProjectSaveData, p_Records)
	local s_SaveFileCommands = {}
	local s_Records = RecordsOfSpawns(p_ProjectSaveData, p_Records)
	ServerTransactionManager.m_SavedObjects = {}
	ServerTransactionManager.m_Unplaced = {}
	ServerTransactionManager.m_UnplacedByGuid = {}
	ServerTransactionManager.m_WaitingForObject = {}

	-- ipairs, not pairs: the save array is written in sorted creation order and the commands are
	-- queued/executed in the order we build them here, so iteration order IS the load order that
	-- the Scene Instances tree ends up showing. pairs() gives no ordering guarantee.
	for _, l_GameObjectSaveData in ipairs(p_ProjectSaveData) do
		local s_Guid = l_GameObjectSaveData.guid:upper()

		--if (GameObjectManager.m_GameObjects[l_Guid] == nil) then
		--	m_Logger:Error("GameObject with Guid " .. tostring(l_Guid) .. " not found in GameObjectManager.")
		--end

		local s_Command
		local s_FirstCommand = #s_SaveFileCommands + 1
		local s_TimeStamp = self.m_GUID_To_Timestamps[s_Guid]
		local s_Change = self.m_MapChanges[s_Guid]

		if l_GameObjectSaveData.isEditorOnly then
			table.insert(s_SaveFileCommands, {
				guid = s_Guid,
				sender = "LoadingSaveFile",
				type = CommandActionType.SetSelectableCommand,
				gameObjectTransferData = { guid = s_Guid, isSelectable = l_GameObjectSaveData.isSelectable }
			})
		-- Vanilla and nohavok objects are handled in levelloader
		elseif l_GameObjectSaveData.isDeleted or l_GameObjectSaveData.origin == GameObjectOriginType.Vanilla or
			l_GameObjectSaveData.origin == GameObjectOriginType.NoHavok or
			s_Change ~= nil and s_Change.placement.new ~= nil then
			if l_GameObjectSaveData.isDeleted then
				s_Command = {
					guid = s_Guid,
					sender = "LoadingSaveFile",
					type = CommandActionType.DeleteGameObjectCommand,
					gameObjectTransferData = {
						guid = s_Guid,
						timeStamp = s_TimeStamp
					}
				}
			elseif s_Change == nil or #s_Change.placement.steps > 0 then
				s_Command = {
					guid = s_Guid,
					sender = "LoadingSaveFile",
					type = CommandActionType.SetTransformCommand,
					gameObjectTransferData = {
						guid = s_Guid,
						transform = l_GameObjectSaveData.transform,
						timeStamp = s_TimeStamp
					}
				}
			end

			table.insert(s_SaveFileCommands, s_Command)

			-- A vanilla object is not spawned from the save, so its records (kept as Vanilla where no runtime copy is
			-- built: a networked or placeholder blueprint) come back as the edit that made them.
			if not l_GameObjectSaveData.isDeleted and next(l_GameObjectSaveData.overrides or {}) ~= nil then
				local s_Edits = {}

				for l_Id, l_Record in pairs(l_GameObjectSaveData.overrides) do
					table.insert(s_Edits, { id = l_Id, record = l_Record })
				end

				table.insert(s_SaveFileCommands, {
					guid = s_Guid,
					sender = "LoadingSaveFile",
					type = CommandActionType.SetEBXFieldCommand,
					gameObjectTransferData = { guid = s_Guid, edits = s_Edits }
				})
			end

			if not l_GameObjectSaveData.isDeleted then
				local s_BlueprintName = l_GameObjectSaveData.blueprintCtrRef and l_GameObjectSaveData.blueprintCtrRef.name

				if l_GameObjectSaveData.name ~= nil and l_GameObjectSaveData.name ~= s_BlueprintName then
					table.insert(s_SaveFileCommands, {
						guid = s_Guid,
						sender = "LoadingSaveFile",
						type = CommandActionType.SetObjectNameCommand,
						gameObjectTransferData = { guid = s_Guid, name = l_GameObjectSaveData.name }
					})
				end

				if l_GameObjectSaveData.isEnabled == false then
					table.insert(s_SaveFileCommands, {
						guid = s_Guid,
						sender = "LoadingSaveFile",
						type = CommandActionType.DisableGameObjectCommand,
						gameObjectTransferData = { guid = s_Guid }
					})
				end

				if l_GameObjectSaveData.isSelectable ~= nil then
					table.insert(s_SaveFileCommands, {
						guid = s_Guid,
						sender = "LoadingSaveFile",
						type = CommandActionType.SetSelectableCommand,
						gameObjectTransferData = { guid = s_Guid, isSelectable = l_GameObjectSaveData.isSelectable }
					})
				end
			end
		elseif l_GameObjectSaveData.origin == GameObjectOriginType.CustomChild then
			-- TODO Fool: Handle custom objects' children, they should be handled after the parent is spawned
		else
			s_Command = {
				guid = s_Guid,
				sender = "LoadingSaveFile",
				type = CommandActionType.SpawnGameObjectCommand,
				gameObjectTransferData = { -- We're not using the actual type, i think its because of json serialization fuckups
					guid = s_Guid,
					name = l_GameObjectSaveData.name,
					blueprintCtrRef = l_GameObjectSaveData.blueprintCtrRef,
					parentData = l_GameObjectSaveData.parentData or GameObjectParentData:GetRootParentData(),
					timeStamp = s_TimeStamp,
					transform = l_GameObjectSaveData.transform,
					variation = l_GameObjectSaveData.variation or 0,
					gameEntities = {},
					-- not `isEnabled or true`: false or true is true, so a disabled object came back enabled
					isEnabled = l_GameObjectSaveData.isEnabled ~= false,
					isSelectable = l_GameObjectSaveData.isSelectable,
					isDeleted = l_GameObjectSaveData.isDeleted or false,
					overrides = l_GameObjectSaveData.overrides,
					parts = l_GameObjectSaveData.parts
				}
			}

			table.insert(s_SaveFileCommands, s_Command)
		end

		local s_Saved = { records = s_Records[s_Guid] or { l_GameObjectSaveData } }

		for l_Index = s_FirstCommand, #s_SaveFileCommands do
			ServerTransactionManager.m_SavedObjects[s_SaveFileCommands[l_Index]] = s_Saved
		end

		::continue::
	end

	ServerTransactionManager:QueueCommands(s_SaveFileCommands)
	ServerTransactionManager:SetLoadingProjectLastTransactionId(#s_SaveFileCommands)
end

ProjectManager = ProjectManager()

return ProjectManager
