---@class ProjectManager
ProjectManager = class 'ProjectManager'

local m_Logger = Logger("ProjectManager", false)

-- 0.1.3: object order is now guaranteed by unique, strictly-increasing creation timestamps.
-- Saves written before this can contain COLLIDING timestamps (bulk spawns landed in the same
-- millisecond), so upgrading re-spaces them once — see RespaceDuplicateTimestamps.
local SAVE_VERSION = "0.1.3"

-- Guid+timestamp pairs per NetEvent. A guid string plus a number is ~50 bytes, so 100 keeps each
-- message around 5KB — inside the reliable-channel limit that a whole-table broadcast blew past.
local TIMESTAMP_CHUNK_SIZE = 100

-- One row: the project this server loads with its FIRST level the next time it starts (one-shot).
-- (Once needed because terrain edits were thought to take on a process's first level only; a full level
-- load now does the same, TerrainEdits.lua. Kept: a server that starts straight into a project.)
local BOOT_TABLE = 'mapeditor_boot_project'

function ProjectManager:__init()
	m_Logger:Write("Initializing ProjectManager")

	self.m_CurrentProjectHeader = nil -- dont reset this, is required info for map restart
	self.m_ProjectLoadingState = ProjectLoadingState.Loaded
	-- the project armed for the next server start (GetBootProject), and the one this start is loading
	self.m_BootProject = nil
	self.m_BootLoading = nil
	self.m_HeadlessLoad = false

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

	local s_Error = self:SelectProjectHeader(s_Project)
	if s_Error then
		m_Logger:Error('Not loading project ' .. tostring(s_Project.header.projectName) .. ': ' .. s_Error)
		return
	end

	self.m_HeadlessLoad = false
	self.m_ProjectLoadingState = ProjectLoadingState.PendingLevelLoad
	self.m_BootLoading = s_Id
	-- Its packs and mounts load with this first level (no client is connected yet).
	BundleSync:SetFromProject(s_Project.header)
	m_Logger:Write('Server start: loading project ' .. tostring(s_Project.header.projectName) .. ' (' .. s_Id .. ') with the first level')
end

---Level:LoadResources: the first level of a start that loads a project gets that project's vehicle parts
---before its partitions load (what OnRequestProjectLoad does before a reload).
function ProjectManager:OnLoadResources()
	if self.m_BootLoading ~= nil then
		VehiclePartManager:LoadForProject(self.m_BootLoading)
		self.m_BootLoading = nil
	end
end

-- Rime gives a duplicate blueprint a separate identity inside the editor
-- bundle. Only the running level uses those GUIDs. The project keeps BF3's
-- original references so it can be reopened or exported on another host.
function ProjectManager:TranslateProjectRefs(p_Records, p_ForSave)
	local s_Project = ContentPacks.m_Project
	if not s_Project or not next(s_Project.forks) then return end
	local s_Map = s_Project.forks
	if p_ForSave then
		s_Map = {}
		for original, fork in pairs(s_Project.forks) do s_Map[fork] = original end
	end
	for _, record in ipairs(p_Records) do
		-- A child ROD in a fork has its own remapped identity. Only translate
		-- it when its owning partition is mapped. Other prefabs may reuse
		-- the same instance GUID, and editor object GUIDs are independent.
		local original = record.originalRef
		if type(original) == 'table' then
			local partition = s_Map[tostring(original.partitionGuid):lower()]
			if partition then
				original.partitionGuid = partition:upper()
				local instance = s_Map[tostring(original.instanceGuid):lower()]
				if instance then original.instanceGuid = instance:upper() end
			end
		end
		for _, field in ipairs({'blueprintCtrRef', 'parentData'}) do
			local ref = record[field]
			if type(ref) == 'table' then
				for _, key in ipairs({'partitionGuid', 'instanceGuid', 'guid', 'primaryInstanceGuid'}) do
					local new = s_Map[tostring(ref[key]):lower()]
					if new then ref[key] = new:upper() end
				end
			end
		end
	end
end

-- Projects already in mod.db predate bundle manifests. Resolve them on selection,
-- without changing the stored project until the mapper saves it.
---@return string|nil error why the project's level cannot load with its content; nothing is selected then
function ProjectManager:SelectProjectHeader(p_Project)
	local s_Header = p_Project.header
	-- A prepared project may need its own bundle on another host. Keep manual choices explicit.
	local s_Manifest = s_Header.bundleManifest
	local s_Providers = s_Manifest and s_Manifest.packBundles or {}
	-- Older generated manifests named the local slice directly. A mapper's mounts always win.
	local s_Legacy = #s_Providers == 1 and type(s_Providers[1]) == 'string'
		and s_Providers[1]:match('^mapeditor/mapeditor_slice/') and not next(s_Manifest.mounts or {})
	if not s_Manifest or s_Manifest.resolveProject or s_Legacy then
		local s_Resolved = ContentPacks:InferManifest(s_Header, p_Project.data)
		-- Only the generated providers are host-specific. Keep the mapper's extra mounts.
		if s_Manifest and next(s_Manifest.mounts or {}) then
			s_Resolved = s_Resolved or { packs = {}, resolveProject = true }
			s_Resolved.mounts = s_Manifest.mounts
		end
		s_Header.bundleManifest = s_Resolved
	end
	local s_Error = ContentPacks:CheckCopies(s_Header.mapName or '', s_Header.gameModeName or '',
		BundleManager:Normalize(s_Header.bundleManifest or { packs = ME_CONFIG.DEFAULT_CONTENT_PACKS or {} }))
	if s_Error then return s_Error end
	self.m_CurrentProjectHeader = s_Header
end

function ProjectManager:RegisterVars()
	self.m_MapName = nil
	self.m_GameMode = nil
	self.m_LoadedBundles = {}
	self.m_ProjectBundles = {}
	self.m_GUID_To_Timestamps = {}
	self.m_PartRecords = {}
end

function ProjectManager:RegisterEvents()
	NetEvents:Subscribe('ProjectManager:RequestProjectHeaders', self, self.OnRequestProjectHeaders)
	NetEvents:Subscribe('ProjectManager:RequestProjectHeaderUpdate', self, self.UpdateClientProjectHeader)
	NetEvents:Subscribe('ProjectManager:RequestProjectData', self, self.OnRequestProjectData)
	NetEvents:Subscribe('ProjectManager:RequestProjectSave', self, self.OnRequestProjectSave)
	NetEvents:Subscribe('ProjectManager:RequestProjectLoad', self, self.OnRequestProjectLoad)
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

---What a save records as requiredBundles: the bundles THIS level loaded (reset at Level:Destroy;
---it used to collect every bundle since the server started).
function ProjectManager:OnLevelDestroy()
	self.m_LoadedBundles = {}
	self.m_ProjectBundles = {}
end

-- Keep gameplay dependencies available for in-place checks without writing them to the save.
function ProjectManager:OnLoadBundles(p_Bundles, p_Engine, p_Incoming)
	local s_External = {}
	for _, l_Name in ipairs(p_Incoming) do
		if not p_Engine[l_Name:lower()] then
			s_External[l_Name:lower()] = true
		end
	end
	for _, l_Bundle in ipairs(p_Bundles) do
		self.m_LoadedBundles[l_Bundle] = true
		-- Cache names are specific to the local game catalog. Record the
		-- original bundle, omitting resource-only companions.
		local s_Name = (ContentPacks.m_ProjectBundleNames or {})[l_Bundle]
		if s_Name == nil then s_Name = l_Bundle end
		if s_Name and not s_External[l_Bundle:lower()] then
			self.m_LoadedBundles[s_Name] = true
			self.m_ProjectBundles[s_Name] = true
		end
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

---@param p_Player Player|nil
function ProjectManager:UpdateClientProjectHeader(p_Player)
	if self.m_CurrentProjectHeader == nil then
		self.m_CurrentProjectHeader = {
			projectName = 'Untitled Project',
			mapName = self.m_MapName,
			gameModeName = ContentPacks:LayoutMode(self.m_MapName, self.m_GameMode),
			requiredBundles = self.m_ProjectBundles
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

	local s_ProjectData = DataBaseManager:GetProjectByProjectId(p_ProjectId)
	-- The project's terrain strokes travel with the export ("terrainEdits"; absent when there are none).
	s_ProjectData = TerrainEditManager:AddToExport(s_ProjectData, p_ProjectId)
	-- ...and so do the cloned blueprints of overridden instances ("ebx") and the blueprint layer
	-- ("blueprintLayer"): the same file tools/export_save.py writes, so an export is a complete
	-- LevelLoaderGen input and an import of it is the same project.
	s_ProjectData = self:AddEbxToExport(s_ProjectData, p_ProjectId)
	-- ...and what else an import needs to be the same project: asset recipes ("assets") and vehicle parts ("vehicleParts").
	s_ProjectData = AssetManager:AddToExport(s_ProjectData, p_ProjectId)
	s_ProjectData = VehiclePartManager:AddToExport(s_ProjectData, p_ProjectId)

	NetEvents:SendToLocal("MapEditorClient:ReceiveProjectData", p_Player, s_ProjectData)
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
	end
end

---@param p_ProjectSave ProjectSave
---@return ProjectSave|nil projectSave, string|nil errorMessage
function ProjectManager:UpgradeSaveStructure(p_ProjectSave)
	local s_SaveVersion = p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion

	if s_SaveVersion == nil then -- Save from before versioning was implemented, try to upgrade to current version
		local s_Data = p_ProjectSave[DataBaseManager.m_ExportDataName]
		self:InsertTimestampsIntoObjects(s_Data)

		-- Some pre-versioning save files had an isVanilla flag
		for _, l_DataEntry in pairs(s_Data) do
			if l_DataEntry.isVanilla ~= nil then
				l_DataEntry.origin = GameObjectOriginType.Vanilla and l_DataEntry.isVanilla or GameObjectOriginType.Custom
				l_DataEntry.isVanilla = nil
			end
		end

		p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion = SAVE_VERSION

		return p_ProjectSave
	elseif s_SaveVersion > SAVE_VERSION then
		return nil, 'Importing save with a higher save format version than supported, please update MapEditor before importing'
	elseif s_SaveVersion < SAVE_VERSION then
		-- New version updates are handled here
		local s_Data = p_ProjectSave[DataBaseManager.m_ExportDataName]
		self:InsertTimestampsIntoObjects(s_Data)
		self:RespaceDuplicateTimestamps(s_Data)

		-- Update save version
		p_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion = SAVE_VERSION
		return p_ProjectSave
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

	local s_Layer = {}

	for l_BpGuid, l_Entry in pairs(DataBaseManager:GetProjectBlueprintLayer(p_HeaderId)) do
		table.insert(s_Layer, { blueprintGuid = l_BpGuid, name = l_Entry.name, overrides = l_Entry.overrides })
	end

	if #s_Layer > 0 then
		p_ProjectSave.blueprintLayer = s_Layer
	end

	return p_ProjectSave
end

--- Stores an imported file's cloned blueprints and blueprint layer under its new header id (both
--- absent on files exported before they travelled with the export: the editor rebuilds the clones
--- from the objects' overrides on load and rewrites project_ebx on the next save).
---@param p_HeaderId integer
---@param p_ProjectSave ProjectSave
function ProjectManager:ImportEbxInto(p_HeaderId, p_ProjectSave)
	local s_Ebx, s_Layer, s_N = p_ProjectSave.ebx, p_ProjectSave.blueprintLayer, 0

	if type(s_Ebx) == 'table' then
		for _, l_Entry in ipairs(s_Ebx) do
			local s_Ok, s_Json = pcall(function() return json.encode(l_Entry.partition) end)

			if s_Ok and s_Json ~= nil and DataBaseManager:SaveProjectEbx(p_HeaderId, tostring(l_Entry.objectGuid or ''),
					tostring(l_Entry.name or ''), s_Json) then
				s_N = s_N + 1
			end
		end
	end

	if type(s_Layer) == 'table' then
		for _, l_Entry in ipairs(s_Layer) do
			local s_Ok, s_Json = pcall(function() return json.encode(l_Entry.overrides) end)

			if s_Ok and s_Json ~= nil and l_Entry.blueprintGuid ~= nil then
				DataBaseManager:SaveProjectBlueprintLayer(p_HeaderId, l_Entry.blueprintGuid, l_Entry.name, s_Json)
			end
		end
	end

	if s_N > 0 then
		m_Logger:Write("Imported " .. tostring(s_N) .. " cloned blueprint(s)")
	end
end

---@param p_Player Player
---@param p_ProjectSaveJSON string
function ProjectManager:OnRequestProjectImport(p_Player, p_ProjectSaveJSON)
	m_Logger:Write("Import requested")

	local _, s_Msg = self:ImportProjectJSON(p_ProjectSaveJSON)

	NetEvents:SendToLocal("MapEditorClient:ProjectImportFinished", p_Player, s_Msg)
end

---Parse, upgrade and store a save file as a project. Used by the paste import and the RealityMod
---level import (RealityModLevels.lua).
---@param p_ProjectSaveJSON string
---@param p_ProjectName string|nil overrides the name in the save's header
---@return boolean success, string message, integer|nil headerId
function ProjectManager:ImportProjectJSON(p_ProjectSaveJSON, p_ProjectName)
	local s_ProjectSave, s_Msg = self:ParseJSONProject(p_ProjectSaveJSON)
	local s_Success = s_ProjectSave ~= nil
	local s_HeaderId

	-- Update save structure to newest save version
	if s_ProjectSave then
		if not s_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion or s_ProjectSave[DataBaseManager.m_ExportHeaderName].saveVersion ~= SAVE_VERSION then
			m_Logger:Write('Older save version found, updating to newest save structure..')

			s_ProjectSave, s_Msg = self:UpgradeSaveStructure(s_ProjectSave)
			s_Success = s_ProjectSave ~= nil
		end
	end

	-- Attempt saving the project
	if s_ProjectSave then
		local s_Header = s_ProjectSave[DataBaseManager.m_ExportHeaderName]
		local s_Data = s_ProjectSave[DataBaseManager.m_ExportDataName]

		if p_ProjectName ~= nil then
			s_Header.projectName = p_ProjectName
		end

		s_Success, s_Msg, s_HeaderId = DataBaseManager:SaveProject(s_Header.projectName, s_Header.mapName, s_Header.gameModeName, s_Header.requiredBundles, s_Data, s_Header.saveVersion, s_Header.timeStamp)

		if s_Success then
			local s_Manifest = s_Header.bundleManifest or ContentPacks:InferManifest(s_Header, s_Data)
			DataBaseManager:SetProjectBundleManifest(s_HeaderId, s_Manifest and BundleManager:Normalize(s_Manifest) or nil)
			TerrainEditManager:ImportInto(s_HeaderId, s_ProjectSave)
			self:ImportEbxInto(s_HeaderId, s_ProjectSave)
			AssetManager:ImportInto(s_HeaderId, s_ProjectSave)
			VehiclePartManager:ImportInto(s_HeaderId, s_ProjectSave)
		end
	end

	if s_Success then
		m_Logger:Write('Correctly imported save file')
		-- Update clients with new save.
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())
	else
		m_Logger:Write('Error importing save file: ' .. tostring(s_Msg))
	end

	return s_Success, s_Msg or 'Successfully imported save file.', s_HeaderId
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

	-- Keep the terrain strokes ("terrainEdits"), the cloned blueprints ("ebx"), the blueprint layer
	-- ("blueprintLayer"), the assets and the vehicle parts: dropping them here imported every project without them.
	return {
		[DataBaseManager.m_ExportHeaderName] = s_Header,
		[DataBaseManager.m_ExportDataName] = s_Data,
		[TerrainEditManager.EXPORT_KEY] = s_ProjectSave[TerrainEditManager.EXPORT_KEY],
		ebx = s_ProjectSave.ebx,
		blueprintLayer = s_ProjectSave.blueprintLayer,
		assets = s_ProjectSave.assets,
		vehicleParts = s_ProjectSave.vehicleParts,
	}
end

---@param p_Map string
---@param p_GameMode string
---@param p_Round integer
function ProjectManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	self.m_MapName = p_Map:gsub(".*/", "")
	self.m_GameMode = p_GameMode:gsub(".*/", "")

	local s_Header = self.m_CurrentProjectHeader

	-- The open project also comes back when the level restarts on its own (the round ended). It used to stay
	-- open with none of its objects placed, and a save from there would have been a save without them.
	if self.m_ProjectLoadingState == ProjectLoadingState.PendingLevelLoad or
		(s_Header ~= nil and s_Header.id ~= nil and self:IsForRunningLevel(s_Header)) then
		self.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
	end
end

---Whether a project was made for the map and mode that are running.
---@return boolean
function ProjectManager:IsForRunningLevel(p_Header)
	return self.m_MapName ~= nil and p_Header.mapName ~= nil and
		self.m_MapName:gsub(".*/", "") == p_Header.mapName:gsub(".*/", "") and
		tostring(ContentPacks:LayoutMode(self.m_MapName, self.m_GameMode)):gsub(".*/", "") == tostring(p_Header.gameModeName):gsub(".*/", "")
end

function ProjectManager:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass ~= UpdatePass.UpdatePass_PreSim then
		return
	end

	if self.m_ProjectLoadingState == ProjectLoadingState.PendingProjectLoad then
		-- A populated networked scene can drop a joining client before its first
		-- LoadBundles. Mount with the level, then place objects in acknowledged
		-- batches once the first client has supplied its vanilla objects.
		if not self.m_HeadlessLoad and not ServerTransactionManager.m_ReadyToProcess then
			return
		end
		self.m_HeadlessLoad = false
		if self.m_CurrentProjectHeader == nil or self.m_CurrentProjectHeader.id == nil or self.m_CurrentProjectHeader.projectName == nil then
			self.m_ProjectLoadingState = ProjectLoadingState.Loaded
			m_Logger:Warning('Pending load of project cancelled due to missing project data')
			return
		end

		self.m_ProjectLoadingState = ProjectLoadingState.Loaded

		if self.m_MapName:gsub(".*/", "") ~= self.m_CurrentProjectHeader.mapName:gsub(".*/", "") then
			m_Logger:Error("Can't load project that is not built for the same map as current one. Current: " .. tostring(self.m_MapName) .. ", target: " .. tostring(self.m_CurrentProjectHeader.mapName))
			return
		end

		local s_ProjectSave = DataBaseManager:GetProjectByProjectId(self.m_CurrentProjectHeader.id)

		if s_ProjectSave == nil then
			m_Logger:Error("Can't load project, not found in database.")
			return
		end

		m_Logger:Write('Loading project save')

		-- Upgrade if necessary
		local s_Msg
		s_ProjectSave, s_Msg = self:UpgradeSaveStructure(s_ProjectSave)


		if s_ProjectSave == nil then
			m_Logger:Error("Can't load project. Error: " .. tostring(s_Msg))
			return
		end

		if s_ProjectSave.data ~= nil then
			for l_Index, l_Value in ipairs(s_ProjectSave.data) do
				-- store the timestamps to reference later
				self.m_GUID_To_Timestamps[l_Value.guid] = l_Value.timeStamp
				-- print(l_Value.timeStamp)
			end
			self:BroadcastTimeStamps(self.m_GUID_To_Timestamps)
		end

		-- The assets the project uses, then the blueprint layer: the spawns queued below build from both.
		AssetManager:RestoreFromProject(self.m_CurrentProjectHeader.id)
		self:RestoreBlueprintLayer(self.m_CurrentProjectHeader.id)
		-- The terrain first: objects are placed by absolute transform, but anything that settles on
		-- the ground (physics, a spawn's raycast) should meet the edited surface.
		TerrainEditManager:LoadForProject(self.m_CurrentProjectHeader.id)

		self:CreateAndExecuteImitationCommands(s_ProjectSave[DataBaseManager.m_ExportDataName])
	end
end

--- Send the guid -> timestamp table to clients in chunks.
---
--- This used to be one BroadcastLocal of the whole table. A 624-object save makes that a 33.5KB
--- reliable NetEvent — over four times the 8000-byte payload PartitionSerializer already chunks
--- for, and the same limit LevelInjector ran into. The client was dropped mid-load and the load
--- aborted before CreateAndExecuteImitationCommands ever ran, so neither the client NOR the server
--- ended up with the project: loading a large save simply did nothing and kicked you.
---
--- Small saves fit in one event, which is why this only ever showed up on big ones.
---@param p_TimeStamps table guid -> timestamp
function ProjectManager:BroadcastTimeStamps(p_TimeStamps)
	local s_Chunk = {}
	local s_Count = 0
	local s_Sent = 0

	for l_Guid, l_TimeStamp in pairs(p_TimeStamps) do
		s_Chunk[l_Guid] = l_TimeStamp
		s_Count = s_Count + 1

		if s_Count >= TIMESTAMP_CHUNK_SIZE then
			NetEvents:BroadcastLocal("Shared:StoreTimeStamps", s_Chunk)
			s_Sent = s_Sent + s_Count
			s_Chunk = {}
			s_Count = 0
		end
	end

	if s_Count > 0 then
		NetEvents:BroadcastLocal("Shared:StoreTimeStamps", s_Chunk)
		s_Sent = s_Sent + s_Count
	end

	m_Logger:Write("Broadcast " .. tostring(s_Sent) .. " timestamps in chunks")
end

---@param p_Player Player
---@param p_ProjectId integer
function ProjectManager:OnRequestProjectLoad(p_Player, p_ProjectId)
	m_Logger:Write("Load requested: " .. p_ProjectId)
	-- TODO: check player's permission once that is implemented

	local s_Project = DataBaseManager:GetProjectByProjectId(p_ProjectId)

	if s_Project == nil then
		m_Logger:Error('Failed to get project with id ' .. tostring(p_ProjectId))
		return
	end

	local s_MapName = s_Project.header.mapName
	local s_GameModeName = s_Project.header.gameModeName

	if type(s_MapName) ~= "string" or s_MapName == "" or type(s_GameModeName) ~= "string" or s_GameModeName == "" then
		m_Logger:Error("Failed to load project, the header names no map or game mode: " .. tostring(s_MapName) .. " | " .. tostring(s_GameModeName))
		return
	end

	local s_RuntimeMode = ContentPacks:RuntimeMode(s_MapName, s_GameModeName, self.m_GameMode, self.m_MapName)
	if not s_RuntimeMode then
		m_Logger:Error("No compatible gameplay mode registered for " .. s_MapName .. " / " .. s_GameModeName)
		return
	end

	local s_Error = self:SelectProjectHeader(s_Project)
	if s_Error then
		m_Logger:Error('Not loading project ' .. tostring(s_Project.header.projectName) .. ': ' .. s_Error)
		BundleSync:SendStatus(p_Player, { error = s_Error })
		return s_Error
	end

	-- Only the explicit server harness runs a project without a game client.
	self.m_HeadlessLoad = p_Player == nil and ME_CONFIG.DEV_RCON_HARNESS and not ServerTransactionManager:_HasConnectedPlayers()
	self.m_ProjectLoadingState = ProjectLoadingState.PendingLevelLoad

	-- A level that is not one of the 29 vanilla maps (a custom level from another mod) still loads:
	-- the server's map list decides whether it exists, and its answer is logged below.
	if Maps[s_MapName] == nil or GameModes[s_GameModeName] == nil then
		m_Logger:Warning("Project is for a level or game mode MapEditor does not list: " .. s_MapName .. " | " .. s_GameModeName)
	end

	self:UpdateClientProjectHeader(nil)

	-- The project's packs and mounts (Bundle Manager) load with the level; every client is sent them
	-- now, and again as the level changes, before its own level load.
	BundleSync:SetFromProject(s_Project.header)

	local s_InPlace, s_Why = self:CanLoadInPlace(s_Project.header, p_ProjectId)

	if s_InPlace then
		-- Nothing has been edited on this level and the project is for it: load onto it as it is, the
		-- way a reload ends (PendingProjectLoad, next PreSim). No level load means this server and every
		-- client keep editable terrain (a reload that keeps resources freezes it, TerrainEdits.lua).
		m_Logger:Write('Loading project ' .. tostring(s_Project.header.projectName) .. ' onto the current level ' ..
			'(nothing edited on it yet): no reload')
		self.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
		return
	end

	m_Logger:Write('Loading project ' .. tostring(s_Project.header.projectName) .. ' with a level reload: ' .. tostring(s_Why))

	-- Vehicle parts become the layer BEFORE the reload, so each vehicle partition gets them at load,
	-- before anything is built from it (VehicleParts:OnPartitionLoaded).
	VehiclePartManager:LoadForProject(p_ProjectId)

	-- Terrain edits too: VU carries the edits that exist when a level goes down into the next one
	-- (TerrainEdits.lua), so the project's layer goes in before the restart, which is then a full one
	-- when terrain is involved (a reload that keeps resources would leave the terrain frozen).
	TerrainEditManager:CarryForProject(p_ProjectId)

	-- Arm the level injector so the project's objects load NATIVELY during the loading screen
	-- (no post-load popping). Set on the server (persists through the restart) and push to
	-- connected clients CHUNKED over frames (a single NetEvent with a 2500+ object save is too big
	-- for the reliable channel → the client times out / gets kicked). A client whose VM reloads on
	-- a map change re-requests it (LevelInjector).
	if ME_CONFIG.LOAD_INJECTION then
		LevelInjector:SetData({ header = s_Project.header, data = s_Project.data })
		LevelInjector:SendChunked(nil)
	end

	-- TODO: Check if we need to delay the restart to ensure all clients have properly updated headers. Would be nice to show a 'Loading Project' screen too (?)
	-- Invoke Restart
	-- With load-screen injection we can NOT use restartRound on the same map: the LevelData
	-- partition stays mounted, Partition:Loaded doesn't re-fire, and the level is never re-patched.
	-- A full clear/add/runNextRound re-mounts the level so injection sees a fresh LevelData.
	local s_Restarted = false

	-- A full reload (BundleManager) goes through the map list: restartRound repeats the current level's
	-- setup, which does not carry the request to the clients.
	if self.m_MapName == s_MapName and self.m_GameMode == s_RuntimeMode and not ME_CONFIG.LOAD_INJECTION and not BundleManager:FullReloadPending() then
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
		local s_Response = RCON:SendCommand('mapList.clear')
		if s_Response[1] ~= 'OK' then
			m_Logger:Error('Couldn\'t clear maplist. ' .. s_Response[1])
			return
		end

		s_Response = RCON:SendCommand('mapList.add', { s_MapName, s_RuntimeMode, '1' })
		if s_Response[1] ~= 'OK' then
			m_Logger:Error('Couldn\'t add map to maplist. ' .. s_Response[1])
		end

		s_Response = RCON:SendCommand('mapList.runNextRound')
		if s_Response[1] ~= 'OK' then
			m_Logger:Error('Couldn\'t run next round. ' .. s_Response[1])
		end
	end
end

---Whether a project can load onto the level that is running, without the reload: the same map and
---mode, nothing edited on this level yet (no command has run, no blueprint layer, vehicle parts or
---terrain strokes in effect), every bundle it needs mounted, no vehicle parts in the project (they
---go into vehicle partitions as those load) and no load-screen injection.
---@return boolean, string|nil why not
function ProjectManager:CanLoadInPlace(p_Header, p_ProjectId)
	if ME_CONFIG.LOAD_INJECTION then
		return false, 'load-screen injection is on'
	end

	if not self:IsForRunningLevel(p_Header) then
		return false, 'another map or mode'
	end

	if #ServerTransactionManager.m_Transactions > 0 or #ServerTransactionManager.m_Queue > 0 then
		return false, 'this level has been edited'
	end

	if GetLength(GameObjectManager.m_AppliedBlueprints or {}) > 0 then
		return false, 'a blueprint layer is in effect'
	end

	if GetLength(VehicleParts:Entries() or {}) > 0 or GetLength(VehiclePartManager:ReadProject(p_ProjectId)) > 0 then
		return false, 'vehicle parts'
	end

	if TerrainEdits:Count() > 0 then
		return false, 'terrain strokes are in effect'
	end

	if not BundleSync:MatchesLevel(p_Header) then
		return false, 'it loads other content packs or bundles than this level'
	end

	for l_Bundle, _ in pairs(p_Header.requiredBundles or {}) do
		if type(l_Bundle) == 'string' and not self.m_LoadedBundles[l_Bundle] then
			return false, 'bundle ' .. l_Bundle .. ' is not mounted'
		end
	end

	return true
end

function ProjectManager:OnRequestProjectSave(p_Player, p_ProjectHeader)
	-- TODO: check player's permission once that is implemented
	return self:SaveProjectCoroutine(p_ProjectHeader)
end

---@param p_ProjectHeader ProjectHeader
function ProjectManager:SaveProjectCoroutine(p_ProjectHeader, p_Manifest)
	if self.m_ProjectLoadingState ~= ProjectLoadingState.Loaded or ServerTransactionManager.m_LoadingInProgress then
		return false, 'Wait for the project to finish loading before saving'
	end
	m_Logger:Write("Save requested: " .. p_ProjectHeader.projectName)

	local s_GameObjectSaveDatas = {}
	local s_Count = 0

	-- TODO: get the GameObjectSaveDatas not from the transferdatas array, but from the GO array of the GOManager. (remove the GOTD array)
	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		if l_GameObject:IsUserModified() == true or l_GameObject:HasOverrides() then
			-- check the old values that are stored
			local s_Guid = tostring(l_GameObject.guid)
			if self.m_GUID_To_Timestamps[s_Guid] ~= nil then
				l_GameObject.timeStamp = self.m_GUID_To_Timestamps[s_Guid]
			else
				self.m_GUID_To_Timestamps[s_Guid] = l_GameObject.timeStamp
			end
			s_Count = s_Count + 1
			table.insert(s_GameObjectSaveDatas, GameObjectSaveData(l_GameObject):GetAsTable())
		end
	end

	-- Deleted parts of placed prefabs are no objects any more, but the prefab builds them again on every load.
	for _, l_Record in ipairs(GameObjectManager:GetDeletedParts()) do
		-- A copy: TranslateProjectRefs below changes the references in it.
		local s_Record = {}

		for l_Key, l_Value in pairs(l_Record) do
			s_Record[l_Key] = l_Value
		end

		for _, l_Key in ipairs({ 'blueprintCtrRef', 'parentData', 'originalRef' }) do
			if s_Record[l_Key] ~= nil then
				s_Record[l_Key] = {}

				for l_Field, l_Value in pairs(l_Record[l_Key]) do
					s_Record[l_Key][l_Field] = l_Value
				end
			end
		end

		s_Record.timeStamp = self.m_GUID_To_Timestamps[s_Record.guid] or s_Record.timeStamp
		self.m_GUID_To_Timestamps[s_Record.guid] = s_Record.timeStamp
		table.insert(s_GameObjectSaveDatas, s_Record)
	end

	-- Missing bundles can leave valid RealityMod objects out of the live scene.
	-- Preserve their full records on save, with any live replacement taking precedence.
	-- Their edited blueprints cannot be made here either: carry over the ones the open project holds.
	local s_KeptGuids, s_KeptEbx = {}, {}
	local s_RequiredBundles = {}
	for l_Name, l_Value in pairs(self.m_ProjectBundles) do
		s_RequiredBundles[l_Name] = l_Value
	end
	if next(ServerTransactionManager.m_PendingProjectRecords) then
		local s_Present = {}
		for _, l_Record in ipairs(s_GameObjectSaveDatas) do
			s_Present[tostring(l_Record.guid):upper()] = true
		end
		for _, l_Record in pairs(ServerTransactionManager.m_PendingProjectRecords) do
			local s_Guid = tostring(l_Record.guid):upper()
			if not s_Present[s_Guid] then
				table.insert(s_GameObjectSaveDatas, l_Record)
				s_Present[s_Guid] = true
				s_KeptGuids[s_Guid] = true
			end
		end
		if self.m_CurrentProjectHeader.id ~= nil and next(s_KeptGuids) ~= nil then
			for _, l_Entry in ipairs(DataBaseManager:GetProjectEbx(self.m_CurrentProjectHeader.id)) do
				if s_KeptGuids[tostring(l_Entry.objectGuid):upper()] then
					table.insert(s_KeptEbx, l_Entry)
				end
			end
		end
		for l_Name, l_Value in pairs(self.m_CurrentProjectHeader.requiredBundles or {}) do
			s_RequiredBundles[l_Name] = l_Value
		end
	end

	self:KeepMarkerParts(s_GameObjectSaveDatas)

	self:TranslateProjectRefs(s_GameObjectSaveDatas, true)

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
	local s_NewHeader = {
		projectName = p_ProjectHeader.projectName,
		mapName = self.m_MapName,
		gameModeName = ContentPacks:LayoutMode(self.m_MapName, self.m_GameMode),
		requiredBundles = s_RequiredBundles
	}
	local s_Success, s_Msg, s_HeaderId = DataBaseManager:SaveProject(p_ProjectHeader.projectName, s_NewHeader.mapName, s_NewHeader.gameModeName, s_RequiredBundles, s_GameObjectSaveDatas, SAVE_VERSION)

	if s_Success then self.m_CurrentProjectHeader = s_NewHeader end
	if s_Success and s_HeaderId ~= nil then
		-- What this level was loaded with (packs + mounts) is part of the project.
		local s_Manifest = p_Manifest or BundleManager:GetApplied() or BundleManager:GetManifest()
		DataBaseManager:SetProjectBundleManifest(s_HeaderId, s_Manifest)
		-- The saved header as the database has it (id, timeStamp): the project list marks it current,
		-- and the terrain status can offer it for the next server start.
		self.m_CurrentProjectHeader = DataBaseManager:GetProjectHeader(s_HeaderId) or self.m_CurrentProjectHeader
		self:SaveClonedBlueprints(s_HeaderId, s_KeptEbx)
		self:SaveBlueprintLayer(s_HeaderId)
		-- Editor-authored assets the project's objects are instances of: recipes + baked partitions.
		AssetManager:SaveIntoProject(s_HeaderId)
		VehiclePartManager:SaveIntoProject(s_HeaderId)
		TerrainEditManager:SaveIntoProject(s_HeaderId)
	end

	if s_Success then
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveProjectHeaders", DataBaseManager:GetProjectHeaders())
		NetEvents:BroadcastLocal("MapEditorClient:ReceiveCurrentProjectHeader", self.m_CurrentProjectHeader)
	else
		m_Logger:Error(s_Msg)
	end
	return s_Success, s_Msg, s_HeaderId
end

--- Persist every per-instance blueprint clone as a standalone EBX partition (GH #396).
---
--- An EBX override means "this instance uses a MODIFIED blueprint". The modification lives in a
--- runtime DeepClone that exists only in this process, so a save that records the override deltas
--- alone cannot be baked: the level generator has no blueprint to point at. Serializing the clone
--- subtree here gives it one — the generator compiles these as real partitions and repoints the
--- object's ReferenceObjectData at its own blueprint instead of the stock one.
---
--- Failures are logged and skipped rather than aborting the save: losing an override in the bake is
--- bad, losing the whole project save is worse.
---@param p_HeaderId number
---@param p_Kept table[]|nil rows of the project that was open, for objects this level could not place
function ProjectManager:SaveClonedBlueprints(p_HeaderId, p_Kept)
	if PartitionSerializer == nil or GameObjectManager.m_InstanceClones == nil then
		return
	end

	local s_Saved = 0

	for _, l_Entry in ipairs(p_Kept or {}) do
		local s_JsonOk, s_Json = pcall(function() return json.encode(l_Entry.partition) end)

		if s_JsonOk and s_Json ~= nil and DataBaseManager:SaveProjectEbx(p_HeaderId, l_Entry.objectGuid, l_Entry.name, s_Json) then
			s_Saved = s_Saved + 1
		end
	end

	local s_Clones = {}

	for l_Guid, l_Entry in pairs(GameObjectManager.m_InstanceClones) do
		s_Clones[tostring(l_Guid)] = l_Entry
	end

	-- An edited object that was not built from a clone: a placeholder (a capture point) is never built, and
	-- the edits of a loaded project are applied a few objects per frame. Copy its blueprint for the save.
	for l_Guid, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		if l_GameObject:HasOverrides() and (s_Clones[l_Guid] == nil or s_Clones[l_Guid].dc == nil) then
			local s_Dc, s_Error = l_GameObject:CopyBlueprintWithOverrides()

			if s_Dc ~= nil then
				s_Clones[l_Guid] = { dc = s_Dc, originalRef = l_GameObject.blueprintCtrRef:GetTable() }
			else
				m_Logger:Error("The edits of '" .. tostring(l_GameObject.name) .. "' (" .. l_Guid ..
					") will be missing in a built level: " .. tostring(s_Error))
			end
		end
	end

	-- A placed prefab with changes on its parts: the built level gets it as one object, and its blueprint is
	-- shared with every other instance. So this one gets its own, with the changes in it.
	for l_Guid, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		local s_Changed = l_GameObject.origin == GameObjectOriginType.Custom and GameObjectManager:GetChangedParts(l_GameObject) or {}

		if #s_Changed > 0 then
			local s_Dc, s_Parts = GameObjectManager:CopyPrefabWithParts(l_GameObject, s_Changed)

			if s_Dc ~= nil then
				s_Clones[l_Guid] = { dc = s_Dc, originalRef = l_GameObject.blueprintCtrRef:GetTable(), parts = s_Parts }
			else
				m_Logger:Error("The changes on parts of '" .. tostring(l_GameObject.name) .. "' (" .. l_Guid ..
					") cannot be built into a level: " .. tostring(s_Parts))
			end
		end
	end

	for l_Guid, l_Entry in pairs(s_Clones) do
		local s_Dc = l_Entry ~= nil and l_Entry.dc or nil

		-- A clone with no overrides behind it is byte-identical to the blueprint it came from, so
		-- baking it would pin the instance to today's blueprint for no benefit. This is not
		-- hypothetical: Apply-to-Blueprint clears the applier's overrides and then rebuilds it,
		-- and the rebuild path re-clones unconditionally — so the applying instance ended up with
		-- its own baked partition instead of sharing the blueprint it had just written.
		local s_GameObject = GameObjectManager.m_GameObjects[tostring(l_Guid)]
		local s_HasOverrides = s_GameObject ~= nil and s_GameObject.overrides ~= nil
			and next(s_GameObject.overrides) ~= nil

		-- An instance of a blueprint whose LAYER carries structural ops differs from the blueprint by
		-- exactly those components, even with no overrides of its own: Apply moved the applier's adds
		-- onto the layer and emptied its overrides, and a stock sibling gets the layer with none. The
		-- bake reads only the per-instance overlay rows (project_ebx; project_blueprint_layer is the
		-- editor's reload table), so without this the baked level drops every Applied component.
		local s_HasLayer = s_GameObject ~= nil and s_GameObject.blueprintCtrRef ~= nil and
			GameObjectManager:BlueprintHasLayer(s_GameObject.blueprintCtrRef.instanceGuid)

		if s_Dc ~= nil and (s_HasOverrides or s_HasLayer or l_Entry.parts ~= nil) then
			-- Partition names must be unique within the bundle and stable across saves, so key it
			-- on the editor guid rather than the blueprint name (several instances of one prefab
			-- can each carry different overrides).
			local s_Name = "CustomBlueprints/" .. tostring(l_Guid):lower()

			-- Copy-on-write against the blueprint this clone came from: emit only what actually
			-- changed and reference stock content for the rest. A full copy takes the whole render
			-- chain with it under fresh guids, and the baked object then references meshes the
			-- level has never seen — it is placed correctly and draws nothing.
			local s_Original = nil

			if l_Entry.originalRef ~= nil then
				pcall(function() s_Original = CtrRef(l_Entry.originalRef):Get() end)
			end

			local s_Ok, s_Partition, s_Emitted, s_Total

			if s_Original ~= nil then
				s_Ok, s_Partition, s_Emitted, s_Total = pcall(function()
					return PartitionSerializer:SerializeOverlayPartition(s_Dc, s_Original, s_Name,
						l_Entry.originalRef and l_Entry.originalRef.partitionGuid or nil)
				end)
			end

			if s_Ok and s_Partition ~= nil then
				m_Logger:Write("Overlay for " .. tostring(l_Guid) .. ": emitted " ..
					tostring(s_Emitted) .. " of " .. tostring(s_Total) .. " containers")
			else
				-- No resolvable original (or the pairing failed): fall back to the full copy, which
				-- at least preserves the data even though such an object may not render.
				m_Logger:Warning("Overlay failed for " .. tostring(l_Guid) .. "; emitting full clone")
				s_Ok, s_Partition = pcall(function()
					return PartitionSerializer:SerializeCloneSubtree(s_Dc, s_Name)
				end)
			end

			if s_Ok and s_Partition ~= nil then
				-- Which reference in here is which part, for LevelLoaderGen.
				s_Partition["$parts"] = l_Entry.parts

				local s_JsonOk, s_Json = pcall(function() return json.encode(s_Partition) end)

				if s_JsonOk and s_Json ~= nil then
					if DataBaseManager:SaveProjectEbx(p_HeaderId, tostring(l_Guid), s_Name, s_Json) then
						s_Saved = s_Saved + 1
					end
				else
					m_Logger:Error("Could not encode cloned blueprint for " .. tostring(l_Guid) .. ": " .. tostring(s_Json))
				end
			else
				m_Logger:Error("Could not serialize cloned blueprint for " .. tostring(l_Guid) .. ": " .. tostring(s_Partition))
			end
		end
	end

	-- Blueprints permanently modified via Apply-to-Blueprint. These are stock, partition-resident
	-- containers rather than runtime clones, so the whole ORIGINAL partition is serialized and
	-- stored under its own name. The generator emits it under that same name so the custom bundle
	-- SHADOWS the stock partition — which is what makes an applied change reach every instance,
	-- including vanilla ReferenceObjectDatas the editor never tracked and therefore cannot repoint.
	-- Marked by an empty object_guid: these belong to a blueprint, not to one instance.
	for l_BpGuid, l_Info in pairs(GameObjectManager.m_AppliedBlueprints or {}) do
		local s_Ok, s_Partition = pcall(function()
			return PartitionSerializer:SerializePartition(l_Info.partitionGuid, l_Info.name)
		end)

		if s_Ok and s_Partition ~= nil then
			local s_JsonOk, s_Json = pcall(function() return json.encode(s_Partition) end)

			if s_JsonOk and s_Json ~= nil then
				if DataBaseManager:SaveProjectEbx(p_HeaderId, '', l_Info.name, s_Json) then
					s_Saved = s_Saved + 1
				end
			end
		else
			m_Logger:Error("Could not serialize applied blueprint " .. tostring(l_BpGuid) ..
				": " .. tostring(s_Partition))
		end
	end

	if s_Saved > 0 then
		m_Logger:Write("Stored " .. tostring(s_Saved) .. " cloned blueprint partition(s)")
	end
end

--- Persist the blueprint LAYER's structural ops (component add/remove Applied to Blueprint), one row
--- per blueprint (DataBaseManager.project_blueprint_layer). These live in no instance's overrides --
--- Apply moved them off the applier -- and in no shared container, so without this row a reload
--- would bring every instance back stock. Restored by RestoreBlueprintLayer before the project's
--- objects are spawned. Value-layer overrides are not persisted here (unchanged: they reach the
--- bake through m_AppliedBlueprints and were never restored into the editor on load).
---@param p_HeaderId number
function ProjectManager:SaveBlueprintLayer(p_HeaderId)
	local s_Layer = GameObjectManager:ExportBlueprintLayer()
	local s_Saved = 0

	for l_BpGuid, l_Entry in pairs(s_Layer) do
		local s_Ok, s_Json = pcall(function() return json.encode(l_Entry.overrides) end)

		if s_Ok and s_Json ~= nil then
			if DataBaseManager:SaveProjectBlueprintLayer(p_HeaderId, l_BpGuid, l_Entry.name, s_Json) then
				s_Saved = s_Saved + 1
			end
		else
			m_Logger:Error("Could not encode the blueprint layer of " .. tostring(l_BpGuid) .. ": " .. tostring(s_Json))
		end
	end

	if s_Saved > 0 then
		m_Logger:Write("Stored the structural layer of " .. tostring(s_Saved) .. " blueprint(s)")
	end
end

--- Put a loaded project's blueprint layer back BEFORE its objects are spawned, so every spawn's clone
--- carries the applied components (GameObjectManager:RestoreBlueprintLayer publishes it to clients).
---@param p_HeaderId number
function ProjectManager:RestoreBlueprintLayer(p_HeaderId)
	local s_Ok, s_Layer = pcall(function() return DataBaseManager:GetProjectBlueprintLayer(p_HeaderId) end)

	if not s_Ok or type(s_Layer) ~= 'table' then
		m_Logger:Error("Could not read the blueprint layer: " .. tostring(s_Layer))
		return 0
	end

	local s_Count = GameObjectManager:RestoreBlueprintLayer(s_Layer)

	if s_Count > 0 then
		m_Logger:Write("Restored the structural layer of " .. tostring(s_Count) .. " blueprint(s)")
	end

	return s_Count
end

--- A prefab over the entity limit is a marker without parts, so the edits of its parts are not in the
--- scene. Save them as they were loaded, for as long as the marker is there.
---@param p_SaveDatas table[]
function ProjectManager:KeepMarkerParts(p_SaveDatas)
	local s_Present = {}
	for _, l_Record in ipairs(p_SaveDatas) do
		s_Present[tostring(l_Record.guid):upper()] = true
	end

	for l_Guid, l_Record in pairs(self.m_PartRecords) do
		local s_Root = l_Record
		while self.m_PartRecords[s_Root.parentData.guid:upper()] ~= nil do
			s_Root = self.m_PartRecords[s_Root.parentData.guid:upper()]
		end

		if not s_Present[l_Guid] and GameObjectManager.m_Placeholders[s_Root.parentData.guid:upper()] ~= nil then
			table.insert(p_SaveDatas, l_Record)
		end
	end
end

---We're creating commands from the savefile, basically imitating every step that has been undertaken
---@param p_ProjectSaveData ProjectDataEntry[]
function ProjectManager:CreateAndExecuteImitationCommands(p_ProjectSaveData)
	self:TranslateProjectRefs(p_ProjectSaveData, false)
	local s_SaveFileCommands = {}
	-- Key by the server-created command, never by client-supplied sender or guid.
	-- Keep the original record only until its spawn succeeds, including across queued retries.
	ServerTransactionManager.m_PendingProjectRecords = {}
	ServerTransactionManager.m_RealmEdits = {}

	-- Preserve detached prefab metadata on resave. Only a prefab can instantiate
	-- its children. Never turn stale child records into independent placements.
	self.m_PartRecords = {}
	local saved = {}
	for _, record in ipairs(p_ProjectSaveData) do
		saved[record.guid:upper()] = true
	end
	for _, record in ipairs(p_ProjectSaveData) do
		if record.origin == GameObjectOriginType.CustomChild then
			local parent = record.parentData and record.parentData.guid
			if not parent or not saved[parent:upper()] then
				ServerTransactionManager.m_PendingProjectRecords[record] = record
			else
				self.m_PartRecords[record.guid:upper()] = record
			end
		end
	end

	-- ipairs, not pairs: the save array is written in sorted creation order and the commands are
	-- queued/executed in the order we build them here, so iteration order IS the load order that
	-- the Scene Instances tree ends up showing. pairs() gives no ordering guarantee.
	for _, l_GameObjectSaveData in ipairs(p_ProjectSaveData) do
		-- With load-screen injection, Vanilla/Custom/NoHavok are placed natively during load and
		-- CustomChild isn't command-driven yet, so there's nothing to queue post-load.
		if ME_CONFIG.LOAD_INJECTION then
			goto continue
		end

		local s_Guid = l_GameObjectSaveData.guid:upper()

		--if (GameObjectManager.m_GameObjects[l_Guid] == nil) then
		--	m_Logger:Error("GameObject with Guid " .. tostring(l_Guid) .. " not found in GameObjectManager.")
		--end

		local s_Command
		local s_TimeStamp = self.m_GUID_To_Timestamps[s_Guid]

		-- Vanilla and nohavok objects are handled in levelloader
		if l_GameObjectSaveData.origin == GameObjectOriginType.Vanilla or
			l_GameObjectSaveData.origin == GameObjectOriginType.NoHavok then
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
			else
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

			ServerTransactionManager.m_PendingProjectRecords[s_Command] = l_GameObjectSaveData
			table.insert(s_SaveFileCommands, s_Command)
		elseif l_GameObjectSaveData.origin == GameObjectOriginType.CustomChild then
			-- Its prefab builds it. What the author changed on it follows below, after all spawns.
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
					isDeleted = l_GameObjectSaveData.isDeleted or false,
					overrides = l_GameObjectSaveData.overrides,
					prefab = l_GameObjectSaveData.prefab
				}
			}

			GameObjectManager:KeepOriginalRef(s_Guid, l_GameObjectSaveData.originalRef)
			ServerTransactionManager.m_PendingProjectRecords[s_Command] = l_GameObjectSaveData
			table.insert(s_SaveFileCommands, s_Command)
		end

		::continue::
	end

	-- State the spawn itself does not restore, as the same commands the editor sends for it. Neither the
	-- spawn command above (the GameObject takes its blueprint's name; it was never disabled) nor load-screen
	-- injection carries the name or the enabled flag: a renamed object came back with its blueprint's name
	-- and a disabled one came back enabled (vu-devenv mapeditor_check, "reload project matches (server)").
	for _, l_GameObjectSaveData in ipairs(p_ProjectSaveData) do
		-- A part of a placed prefab: only what the author changed on the part itself. A disabled prefab, for
		-- example, disables its parts with it. Saves from before `changedFields` do not say, their parts stay as
		-- the prefab builds them.
		local s_IsPart = l_GameObjectSaveData.origin == GameObjectOriginType.CustomChild
		local s_Changed = {}

		for _, l_Field in ipairs(s_IsPart and l_GameObjectSaveData.changedFields or {}) do
			s_Changed[l_Field] = true
		end

		-- Detached parts (see above) have no prefab that builds them.
		if s_IsPart and ServerTransactionManager.m_PendingProjectRecords[l_GameObjectSaveData] ~= nil then
			-- only kept for the next save
		elseif s_IsPart and l_GameObjectSaveData.isDeleted == true then
			local s_Command = {
				guid = l_GameObjectSaveData.guid:upper(),
				sender = "LoadingSaveFile",
				type = CommandActionType.DeleteGameObjectCommand,
				gameObjectTransferData = { guid = l_GameObjectSaveData.guid:upper() }
			}

			-- Saved again when it fails, for example because the bundle of the prefab is missing.
			ServerTransactionManager.m_PendingProjectRecords[s_Command] = l_GameObjectSaveData
			table.insert(s_SaveFileCommands, s_Command)
		elseif l_GameObjectSaveData.isDeleted ~= true and (not s_IsPart or next(s_Changed) ~= nil) then
			local s_Guid = l_GameObjectSaveData.guid:upper()
			local s_BpName = l_GameObjectSaveData.blueprintCtrRef and l_GameObjectSaveData.blueprintCtrRef.name

			local function AddCommand(p_Type, p_TransferData)
				local s_Command = {
					guid = s_Guid,
					sender = "LoadingSaveFile",
					type = p_Type,
					gameObjectTransferData = p_TransferData
				}

				-- The server may not have a vanilla object before the first client joins: a command with a
				-- record waits for that (ServerTransactionManager:QueueCommands), without one it fails.
				-- A part's record is kept for the next save when its prefab could not be built.
				if s_IsPart or l_GameObjectSaveData.origin == GameObjectOriginType.Vanilla or
					l_GameObjectSaveData.origin == GameObjectOriginType.NoHavok then
					ServerTransactionManager.m_PendingProjectRecords[s_Command] = l_GameObjectSaveData
				end

				table.insert(s_SaveFileCommands, s_Command)
			end

			if s_Changed.transform then
				AddCommand(CommandActionType.SetTransformCommand, { guid = s_Guid, transform = l_GameObjectSaveData.transform })
			end

			if l_GameObjectSaveData.name ~= nil and l_GameObjectSaveData.name ~= s_BpName and (not s_IsPart or s_Changed.name) then
				AddCommand(CommandActionType.SetObjectNameCommand, { guid = s_Guid, name = l_GameObjectSaveData.name })
			end

			if l_GameObjectSaveData.isEnabled == false and (not s_IsPart or s_Changed.isEnabled) then
				AddCommand(CommandActionType.DisableGameObjectCommand, { guid = s_Guid })
			end

			if l_GameObjectSaveData.isSelectable == false and (not s_IsPart or s_Changed.isSelectable) then
				AddCommand(CommandActionType.SetSelectableCommand, { guid = s_Guid, isSelectable = false })
			end
		end
	end

	ServerTransactionManager:QueueCommands(s_SaveFileCommands)
	-- IMPORTANT: pass nil (not 0) when there are no commands. The client's OnSyncClientContext
	-- does `if p_ProjectLastTransactionId then` and 0 is TRUTHY in Lua, so it would enter syncing
	-- mode with target 0, and 'LoadingComplete' (only fired while processing a command batch)
	-- would NEVER dispatch -> client stuck in Loading, editor UI dead. With injection there are
	-- usually 0 commands, so this is essential.
	local s_CommandCount = #s_SaveFileCommands
	ServerTransactionManager:SetLoadingProjectLastTransactionId(s_CommandCount > 0 and s_CommandCount or nil)
end

ProjectManager = ProjectManager()

return ProjectManager
