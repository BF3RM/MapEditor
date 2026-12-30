-- mapeditor.open opens the editor for the next player who enters the level, for example when it is in Startup.txt:
--   mapeditor.open               with the level of the server
--   mapeditor.open project NAME  with a saved project
--   mapeditor.open map JSON      with a new map { name, width, length, modes }, see MapProject:OnCreate
--
-- mapeditor.prepareLevel gets the first level of a listen server ready before it loads. mapeditor.open then opens the editor:
--   mapeditor.prepareLevel project NAME MODE  with a saved project
--   mapeditor.prepareLevel map JSON MODE      with a new map
--   mapeditor.prepareLevel                    asks again for a new map after the answer Making
-- It answers OK MAP MODE, Making, or an error and its text.
local m_Logger = Logger("OpenCommand", false)

local request = nil

-- The answer for a new map, when it is done.
local result = nil

---@param p_OwnMap table|nil the settings of a project with its own map
local function _HasMode(p_Map, p_OwnMap, p_Mode)
	for _, l_Mode in ipairs(p_OwnMap and p_OwnMap.modes or p_Map.GameModes) do
		if (p_OwnMap and l_Mode or l_Mode.GameModeName) == p_Mode then
			return true
		end
	end

	return false
end

local function _PrepareProject(p_Id, p_Mode)
	if p_Id == nil then
		return { 'MissingProject', 'The project could not be found.' }
	end

	local s_Project, s_Error = ProjectManager:ExportProject(p_Id)

	if s_Project == nil then
		return { 'InvalidProject', s_Error or 'The project could not be read.' }
	end

	local s_Name = s_Project.header.mapName
	local s_Map = Maps[s_Name]

	if s_Map == nil then
		return { 'MissingMap', 'The map of this project is missing.' }
	end

	local s_OwnMap = MapProject.InSave(s_Project)

	if s_Name == 'EditorMap' and s_OwnMap == nil then
		return { 'MissingMap', 'The project has no map settings.' }
	end

	if not _HasMode(s_Map, s_OwnMap, p_Mode) then
		return { 'InvalidMode', 'Choose a game mode that this map has.' }
	end

	s_Project.header.gameModeName = p_Mode
	ProjectManager:SelectProject(s_Project)
	ProjectManager:StageProject(s_Project)

	local s_Problem = StagedBundles:MissingProblem()

	if s_Problem ~= nil then
		return { 'MissingFiles', s_Problem }
	end

	return { 'OK', s_Name, p_Mode }
end

local function _Start(p_Args)
	if p_Args[1] == 'project' then
		return _PrepareProject(DataBaseManager:FindProject(p_Args[2]), p_Args[3])
	end

	if p_Args[1] == 'map' then
		local s_Map = json.decode(p_Args[2])
		local s_Mode = p_Args[3]

		-- MapProject saves the project with the first mode.
		for i, l_Mode in ipairs(s_Map.modes) do
			if l_Mode == s_Mode then
				s_Map.modes[1], s_Map.modes[i] = l_Mode, s_Map.modes[1]
				break
			end
		end

		MapProject:Create(nil, s_Map, function(p_Id, p_Error)
			if p_Id == nil then
				result = { 'MapError', p_Error }
			else
				result = _PrepareProject(p_Id, s_Mode)
			end
		end)
	else
		CompilerJobs:OnEngineUpdate()
	end

	return result or { 'Making' }
end

RCON:RegisterCommand('mapeditor.prepareLevel', RemoteCommandFlag.RequiresLogin, function(p_Command, p_Args)
	if not SharedUtils:IsListenServer() or SharedUtils:GetLevelName() ~= nil then
		return { 'InvalidArguments' }
	end

	local s_Ok, s_Result = pcall(_Start, p_Args)

	if not s_Ok then
		m_Logger:Error(tostring(s_Result))
		return { 'InvalidProject', 'The project could not be read. Check the server log.' }
	end

	return s_Result
end)

RCON:RegisterCommand('mapeditor.open', RemoteCommandFlag.RequiresLogin, function(p_Command, p_Args)
	local s_Kind, s_Value = p_Args[1], p_Args[2]
	local s_Map = s_Kind == 'map' and json.decode(s_Value or '')

	if s_Kind == nil then
		request = {}
	elseif s_Kind == 'project' and s_Value ~= nil then
		request = { project = s_Value }
	elseif type(s_Map) == 'table' then
		request = { map = s_Map }
	else
		return { 'InvalidArguments' }
	end

	return { 'OK' }
end)

NetEvents:Subscribe('ClientTransactionManager:ClientReady', function(p_Player)
	if request == nil then
		return
	end

	local s_Request = request
	request = nil
	NetEvents:SendToLocal('UIManager:RequestEditor', p_Player)

	if s_Request.map ~= nil then
		NetEvents:SendToLocal('MapProject:NewMap', p_Player, s_Request.map)
	elseif s_Request.project ~= nil then
		local s_Id = DataBaseManager:FindProject(s_Request.project)

		if s_Id == nil or not ProjectManager:OnRequestProjectLoad(p_Player, s_Id) then
			local s_Text = 'The project \'' .. s_Request.project .. '\' could not be loaded.'
			m_Logger:Error(s_Text)
			LeftOutObjects:TellNow(s_Text)
		end
	end
end)
