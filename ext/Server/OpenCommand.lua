-- mapeditor.open opens the editor for the next player who enters the level, for example when it is in Startup.txt:
--   mapeditor.open               with the level of the server
--   mapeditor.open project NAME  with a saved project
--   mapeditor.open map JSON      with a new map { name, width, length, modes }, see MapProject:OnCreate
local m_Logger = Logger("OpenCommand", false)

local request = nil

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
