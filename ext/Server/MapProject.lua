---@class MapProject
---The level of a project that began with New map. ModeBuild makes its partitions, and Rime the ground and the files (create_level).
---While the author edits it, the level is always Levels/EditorMap/EditorMap, because the server takes only the levels
---that were in its list when it started. Build gives the level the name that the author chose.
---
---Making the level again keeps the ids of its objects, so the edits of the project stay valid.
MapProject = class 'MapProject'

local ProjectLevel = require '__shared/ProjectLevel'
local BuildLevel = require 'BuildLevel'
local ModeBuild = require 'ModeBuild'

---@type Logger
local m_Logger = Logger("MapProject", false)

local EDITOR_MAP = 'EditorMap'
local MAKING_ERROR = 'The server is already making a map. Wait until it\'s done.'

function MapProject:__init()
	-- The level of the current project, or nil: { id, level, title, width, length, modes, files }. level is the name that
	-- the built map gets. width (x) and length (z) are metres around the centre 0, 0. files are the outputs of
	-- create_level in the AssetCompiler store: { toc, sb, chunksToc, chunksSb }.
	self.m_Map = nil
	self.m_IsMaking = false
	-- Whether ProjectLevel has the changes of the project (UseChanges).
	self.m_HasChanges = false

	StagedBundles:AddSource(function(p_Save)
		local s_Map = MapProject.InSave(p_Save)

		if s_Map == nil then
			return {}
		end

		return MapProject.Superbundles(s_Map.files, 'the map')
	end)

	local s_Modes = {}

	for _, l_GameMode in ipairs(Maps[EDITOR_MAP].GameModes) do
		table.insert(s_Modes, l_GameMode.GameModeName)
	end

	ProjectLevel.AddLevel({ name = 'Levels/EditorMap/EditorMap', title = Maps[EDITOR_MAP].DisplayName, modes = s_Modes })

	NetEvents:Subscribe('MapProject:Create', self, self.OnCreate)
	NetEvents:Subscribe('MapProject:Change', self, self.OnChange)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

---The map of a project save, or nil.
function MapProject.InSave(p_Save)
	return (p_Save[MapProjectRecords.EXPORT_KEY] or {})[1]
end

---The superbundles of a map for StagedBundles: the level, and the chunks of its terrain.
---@param p_Files table the outputs of create_level
function MapProject.Superbundles(p_Files, p_Label)
	local s_Name = 'map_' .. p_Files.toc

	return {
		{ name = s_Name, toc = p_Files.toc, sb = p_Files.sb, label = p_Label },
		{ name = s_Name .. '_chunks', toc = p_Files.chunksToc, sb = p_Files.chunksSb, label = p_Label }
	}
end

---Rime's request for the level. ModeBuild adds what it is made from.
---@param p_Level string the name of the level
function MapProject:Request(p_Map, p_Level)
	return {
		level = p_Level,
		width = p_Map.width,
		length = p_Map.length
	}
end

---What ModeBuild.Make needs for the level.
---@param p_Level string the name of the level
---@param p_Placements table[] its placed objects
---@param p_Objects table[] its ready-made objects
function MapProject.ModeRequest(p_Map, p_Level, p_Placements, p_Objects, p_Data)
	return {
		id = p_Map.id, level = p_Level, title = p_Map.title, width = p_Map.width, length = p_Map.length, modes = p_Map.modes,
		placements = p_Placements, objects = p_Objects, data = p_Data
	}
end

---The record of a project that is about to load.
function MapProject:Restore(p_Records)
	self.m_Map = p_Records[1]
	NetEvents:BroadcastRetainedLocal('MapProject:Map', self.m_Map or false)

	return #p_Records
end

---The changes of the map's own objects that the next load of the level puts into its data, on the server and on every client.
---Clients do not follow a flag that moves or goes in a running level.
---@param p_Objects table[]|nil the objects of the project save, or nil when a Test Build brings its own changes
function MapProject:UseChanges(p_Objects)
	local s_Changes = {}

	for _, l_Saved in ipairs(p_Objects or {}) do
		local s_Placement = l_Saved.placement

		if s_Placement ~= nil and s_Placement.steps ~= nil and #s_Placement.steps == 0 then
			table.insert(s_Changes, BuildLevel.PlacementChange(s_Placement, l_Saved.isDeleted == true))
		end
	end

	local s_Data = p_Objects ~= nil and self.m_Map ~= nil and json.encode({ map = EDITOR_MAP, objects = {}, vanilla = s_Changes })

	NetEvents:BroadcastRetainedLocal('MapProject:Changes', s_Data)

	if s_Data then
		ProjectLevel.Start(json.decode(s_Data))
	elseif self.m_HasChanges then
		ProjectLevel.Stop()
	end

	self.m_HasChanges = s_Data ~= false
end

---Whether the running level is the map of the current project. Another level can run when somebody changed the map with a
---server command.
function MapProject:IsLoaded()
	return self.m_Map ~= nil and GameObjectManager:IsNewMap()
end

function MapProject:ExportForProject()
	return self:IsLoaded() and { self.m_Map } or {}
end

function MapProject:OnLevelDestroy()
	self.m_IsMaking = false
end

---@param p_Status 'making'|'loading'|'error'
function MapProject:Tell(p_Player, p_Status, p_Message)
	-- A server command has no player, and a player can leave before his map is ready.
	if p_Player == nil then
		return
	end

	NetEvents:SendToLocal('MapProject:Status', p_Player, { status = p_Status, message = p_Message or '' })
end

---Why the level cannot be made now, or nil.
function MapProject:Refusal(p_Player)
	if self.m_IsMaking or StagedBundles:IsSending() then
		return MAKING_ERROR
	elseif BuildTest:IsActive() then
		return BuildTest.RUNNING_ERROR
	elseif not ServerTransactionManager:IsPlayerReady(p_Player) then
		return 'Wait for the level to finish loading.'
	end

	return nil
end

---The name of the built map: Levels/NAME/NAME. The server finds a map by a part of its path.
---@return string|nil problem
local function _LevelProblem(p_Level)
	if not p_Level:find('^%a[%w_]+$') or #p_Level < 3 or #p_Level > 32 then
		return 'The file name needs 3 to 32 letters, digits or _. The first is a letter.'
	elseif p_Level:lower():find('^xp%d_') then
		return 'A file name can\'t begin with ' .. p_Level:sub(1, 4) .. ', because the game uses that for expansion packs.'
	end

	for l_Map, _ in pairs(Maps) do
		if ('levels/' .. l_Map .. '/' .. l_Map):lower():find(p_Level:lower(), 1, true) then
			return 'The game has a map with the file name ' .. l_Map .. '. Choose another file name.'
		end
	end

	return nil
end

---@return string|nil problem
local function _SizeProblem(p_Request)
	local s_Map = Maps[EDITOR_MAP]

	for _, l_Size in ipairs({ p_Request.width or 0, p_Request.length or 0 }) do
		if type(l_Size) ~= 'number' or l_Size % 1 ~= 0 or l_Size < s_Map.MinSize or l_Size > s_Map.MaxSize then
			return 'Width and length are whole numbers from ' .. s_Map.MinSize .. ' to ' .. s_Map.MaxSize .. ' meters.'
		end
	end

	return nil
end

---@return string|nil problem
local function _ModesProblem(p_Modes)
	if type(p_Modes) ~= 'table' or #p_Modes == 0 then
		return 'Choose at least one game mode.'
	end

	for _, l_Mode in ipairs(p_Modes) do
		if GameModes[l_Mode] == nil then
			return 'The editor doesn\'t know the game mode ' .. tostring(l_Mode) .. '.'
		end
	end

	return nil
end

local function _Has(p_List, p_Value)
	for _, l_Value in ipairs(p_List) do
		if l_Value == p_Value then
			return true
		end
	end

	return false
end

---@return table map the settings of the request, without the id and files
---@return string|nil problem
local function _Settings(p_Request)
	local s_Map = {
		title = tostring(p_Request.name or ''):match('^%s*(.-)%s*$'),
		level = tostring(p_Request.level or ''),
		width = p_Request.width,
		length = p_Request.length,
		modes = p_Request.modes
	}

	if s_Map.title == '' then
		return s_Map, 'Enter a name.'
	end

	local s_Problem = _LevelProblem(s_Map.level) or _SizeProblem(s_Map) or _ModesProblem(s_Map.modes)

	if s_Problem == nil then
		-- Rime reads whole numbers only from text without a decimal point.
		s_Map.width = math.floor(s_Map.width)
		s_Map.length = math.floor(s_Map.length)
	end

	return s_Map, s_Problem
end

---@param p_Request table { name, level, width, length, modes }
function MapProject:OnCreate(p_Player, p_Request)
	local s_Problem = self:Refusal(p_Player)

	if s_Problem ~= nil then
		self:Tell(p_Player, 'error', s_Problem)
		return
	end

	self:Create(p_Player, p_Request)
end

---@param p_Done nil|fun(p_Id: integer|nil, p_Error: string|nil) see Make
function MapProject:Create(p_Player, p_Request, p_Done)
	p_Done = p_Done or self:LoadFor(p_Player)
	local s_Map, s_Problem = _Settings(p_Request)

	if s_Problem == nil and DataBaseManager:ProjectNameTaken(s_Map.title) then
		s_Problem = 'A project named ' .. s_Map.title .. ' already exists. Choose another name.'
	end

	if s_Problem ~= nil then
		p_Done(nil, s_Problem)
		return
	end

	s_Map.id = tostring(MathUtils:RandomGuid()):lower()

	self:Make(p_Player, s_Map, function()
		return ProjectManager:SaveNewMap(s_Map.title, EDITOR_MAP, s_Map)
	end, p_Done)
end

---Saves the project with other settings of its map, and loads it in gameMode.
---@param p_Request table { name, level, width, length, modes, gameMode }
function MapProject:OnChange(p_Player, p_Request)
	local s_Map, s_Problem = _Settings(p_Request)
	s_Problem = self:Refusal(p_Player) or s_Problem

	if s_Problem == nil then
		if not self:IsLoaded() then
			s_Problem = 'This project has no map of its own.'
		elseif not _Has(p_Request.modes, p_Request.gameMode) then
			s_Problem = 'Choose one of the game modes to edit in.'
		end
	end

	if s_Problem ~= nil then
		self:Tell(p_Player, 'error', s_Problem)
		return
	end

	local s_Old = self.m_Map
	s_Map.id = s_Old.id

	self:Make(p_Player, s_Map, function()
		local s_Objects = ReadyObjects.m_Objects
		ReadyObjects:ChangeModes(s_Old.modes, s_Map.modes)
		self.m_Map = s_Map
		local s_Saved, s_Error = ProjectManager:SaveProjectCoroutine(ProjectManager.m_CurrentProjectHeader, p_Request.gameMode)

		if not s_Saved then
			self.m_Map = s_Old
			ReadyObjects.m_Objects = s_Objects
			return nil, s_Error
		end

		return ProjectManager.m_CurrentProjectHeader.id
	end)
end

---Makes the map of a saved project again when its files are not on this server, for example after an import, and then
---loads the project.
---@return boolean whether it began
function MapProject:MakeMissing(p_Player, p_ProjectId, p_Save)
	local s_Map = MapProject.InSave(p_Save)

	if s_Map == nil then
		return false
	end

	local s_HasFiles = true

	for _, l_File in pairs(s_Map.files) do
		s_HasFiles = s_HasFiles and AssetCompiler:HasFile(l_File)
	end

	if s_HasFiles then
		return false
	end

	if self.m_IsMaking then
		self:Tell(p_Player, 'error', MAKING_ERROR)
		return true
	end

	self:Make(p_Player, s_Map, function()
		local s_Ok, s_Error = MapProjectRecords:WriteProject(p_ProjectId, { s_Map })
		return s_Ok and p_ProjectId or nil, s_Error
	end)

	return true
end

---Loads the project of a new map in the running level, and tells the player how it goes.
---@return fun(p_Id: integer|nil, p_Error: string|nil)
function MapProject:LoadFor(p_Player)
	local s_Name = p_Player and p_Player.name

	return function(p_Id, p_Error)
		local s_Player = s_Name and PlayerManager:GetPlayerByName(s_Name)

		if p_Id == nil then
			self:Tell(s_Player, 'error', p_Error)
		elseif ProjectManager:OnRequestProjectLoad(s_Player, p_Id) then
			self:Tell(s_Player, 'loading')
		else
			self:Tell(s_Player, 'error', 'The map was saved but didn\'t load. Check the server log.')
		end
	end
end

---Has Rime make the level, then saves it with p_Save.
---@param p_Save fun(): integer|nil, string|nil the id of the saved project, or nil and why not
---@param p_Done nil|fun(p_Id: integer|nil, p_Error: string|nil) gets what p_Save returns. Without it, the project loads.
function MapProject:Make(p_Player, p_Map, p_Save, p_Done)
	p_Done = p_Done or self:LoadFor(p_Player)

	self.m_IsMaking = true
	self:Tell(p_Player, 'making')
	local s_Start = SharedUtils:GetTimeMS()

	local function Fail(p_Problem)
		self.m_IsMaking = false
		m_Logger:Error('Could not make the map: ' .. tostring(p_Problem))
		p_Done(nil, p_Problem)
	end

	CompilerJobs:RunWithGame(function(p_Game)
		return ModeBuild.Make(p_Game, MapProject.ModeRequest(p_Map, EDITOR_MAP, {}, {}))
	end, function(p_Problem, p_Modes)
		if p_Problem ~= nil then
			Fail(p_Problem)
			return
		end

		local s_Request = { name = p_Map.title, data = {}, partitions = {}, level = self:Request(p_Map, EDITOR_MAP) }
		ModeBuild.Add(s_Request, p_Modes)

		local s_Ok, s_Reason = CompilerJobs:Submit('create_level', json.encode(s_Request), function(p_Result)
			if p_Result.status ~= 200 then
				Fail(p_Result.message)
				return
			end

			self.m_IsMaking = false
			m_Logger:Write('Made the map in ' .. tostring(SharedUtils:GetTimeMS() - s_Start) .. ' ms')
			p_Map.files = p_Result.outputs

			p_Done(p_Save())
		end)

		if not s_Ok then
			Fail(s_Reason)
		end
	end)
end

---The names of the superbundles of the current project's map while that map is the running level, else none.
function MapProject:LoadedSuperbundles()
	local s_Names = {}

	if self:IsLoaded() then
		for _, l_Superbundle in ipairs(MapProject.Superbundles(self.m_Map.files)) do
			table.insert(s_Names, l_Superbundle.name)
		end
	end

	return s_Names
end

MapProject = MapProject()

return MapProject
