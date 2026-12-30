---@class BuildTest
-- Test Build: plays the latest successful level build on its level inside the editor session, then reloads the saved
-- project. The build's own template (ext/Shared/ProjectLevel.lua) runs with the build's data on the server and every
-- client, and the build's superbundle is staged natively (AssetCompiler:StageTestBuild on the server,
-- ResourceManager:StageTestBuild on clients). Both directions reload the level through the map list, so the level
-- partitions load again: the test patches LevelData, and only a new load of it reverts that.
--
-- The build of a new map (MapProject) has a level that this server does not know yet. So the test does not use that build:
-- Rime makes the map under the name of the editor's level, and the files go to the clients as those of the project do
-- (StagedBundles).
BuildTest = class 'BuildTest'

local ProjectLevel = require "__shared/ProjectLevel"

BuildTest.RUNNING_ERROR = 'A Test Build is running. Choose File > Return to Editing first.'

---@type Logger
local m_Logger = Logger("BuildTest", false)

function BuildTest:__init()
	m_Logger:Write("Initializing BuildTest")

	-- The latest successful build: { id, data, projectId, timeStamp, map, mode, levelLoad, transactions, changes,
	-- request, light }. id names the saved revision as text, the same on every client. request is Rime's for a new map.
	-- light is that of SetLight.
	self.m_Build = nil
	-- '' | 'preparing' (the compiler reads the build) | 'starting' (clients stage the build) | 'loading' | 'testing' |
	-- 'returning'
	self.m_State = ''
	-- The name of the player who started the test
	self.m_Author = nil
	-- Counts successful project edits outside transactions, see Changed
	self.m_Changes = 0
	-- What clients stage: { id, data, name, toc, sb }. toc and sb are the bundle files.
	self.m_Payload = nil
	-- Player name -> true until the player reports that it staged the build
	self.m_Waiting = {}
	-- Counts level loads, so a build knows whether its transaction count still applies
	self.m_LevelLoad = 0

	-- The native stage outlives an extension reload. A running level may use it, so it goes with that level.
	self.m_ClearOnDestroy = false
	if AssetCompiler ~= nil then
		if SharedUtils:GetLevelName() == nil then
			AssetCompiler:ClearTestBuild()
		else
			self.m_ClearOnDestroy = true
		end
	end

	-- After an extension reload a client still holds the build of a test that this script does not know.
	NetEvents:BroadcastRetainedLocal('BuildTest:Payload', false)

	NetEvents:Subscribe('BuildTest:Start', self, self.OnStart)
	NetEvents:Subscribe('BuildTest:Return', self, self.OnReturn)
	NetEvents:Subscribe('BuildTest:Staged', self, self.OnStaged)
	NetEvents:Subscribe('ClientTransactionManager:ClientReady', self, self.OnClientReady)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

---True from Test Build until the saved project is back: no edit, save, build or project load may run.
function BuildTest:IsActive()
	return self.m_State ~= ''
end

---The level that loads or runs is the one of the build.
function BuildTest:IsLevelRunning()
	return self.m_State == 'loading' or self.m_State == 'testing'
end

---A successful project edit that no transaction records, such as a gameplay edit, a shader edit or a dependency
---change. Restoring a saved project does not count, see ProjectLoaded.
function BuildTest:Changed()
	self.m_Changes = self.m_Changes + 1
end

---The build of a new map (BuildLevel.Prepare) under the name of the editor's level.
---@return table request for Rime's create_level
function BuildTest.UseEditorMap(p_Build, p_MapName)
	local s_Build = AssetFactory.ShallowCopy(p_Build)
	s_Build.level, s_Build.data = AssetFactory.ShallowCopy(p_Build.level), AssetFactory.ShallowCopy(p_Build.data)
	s_Build.partitions = AssetFactory.ShallowCopy(p_Build.partitions)
	s_Build.level.level = p_MapName
	s_Build.data.map = p_MapName
	s_Build.data.superbundle = nil
	s_Build.data.menuBundle = s_Build.data.menuBundle and 'Chunks/' .. p_MapName .. '_menu'
	s_Build.data.shaderBundle = s_Build.data.shaderBundle and 'Chunks/' .. p_MapName .. '_shaders'
	s_Build.data.level = nil

	return s_Build
end

---Names the saved revision that a build came from.
function BuildTest.BuildId(p_Header)
	return tostring(math.tointeger(p_Header.timeStamp) or p_Header.timeStamp)
end

---The data of a build with the identifiers that Rime's report gives the placed objects.
function BuildTest.WithWorld(p_Data, p_Report)
	local s_World = p_Report and AssetCompiler:JsonFields(p_Report, { 'world' }).world
	return s_World and s_World ~= 'null' and AssetCompiler:JsonWith(p_Data, { world = s_World }) or p_Data
end

---AssetServer: the saved project is built, or it is a new map, which the test makes itself. p_Transactions and p_Changes
---are the transaction count and m_Changes right after the save the build came from. p_Request is from UseEditorMap, or
---nil. p_Superbundles are the files { name, toc, sb } of the finished bundles that the build carries.
function BuildTest:SetBuild(p_Data, p_Header, p_Transactions, p_Changes, p_Request, p_Superbundles)
	self.m_Build = {
		id = BuildTest.BuildId(p_Header),
		data = p_Data,
		projectId = p_Header.id,
		timeStamp = p_Header.timeStamp,
		map = p_Header.mapName,
		mode = p_Header.gameModeName,
		levelLoad = self.m_LevelLoad,
		transactions = p_Transactions,
		changes = p_Changes,
		request = p_Request,
		superbundles = p_Superbundles or {}
	}
end

---LevelLight: the light of the build is baked. A test that runs goes on without it.
---@param p_Light table|nil { record, toc, sb } of AssetCompiler:PollLight, nil takes it away
function BuildTest:SetLight(p_BuildId, p_Light)
	if self.m_Build ~= nil and self.m_Build.id == p_BuildId then
		self.m_Build.light = p_Light
	end
end

---Stages bundles for the test. The light goes with them, when it is baked by now.
---@return string data the data of the build for the test
function BuildTest:UseBundles(p_Bundles)
	local s_Data = self.m_Build.data
	local s_Light = self.m_Build.light
	local s_Bundles = { table.unpack(p_Bundles) }

	if s_Light ~= nil then
		s_Data = AssetCompiler:JsonWith(s_Data, { light = s_Light.record })
		table.insert(s_Bundles, { name = json.decode(s_Light.record).superbundle, toc = s_Light.toc, sb = s_Light.sb, label = 'the light' })
	end

	StagedBundles:Use(s_Bundles)

	return s_Data
end

---ProjectManager: a saved project finished loading, so every edit outside transactions was replaced by the save. When
---it is the revision that was built, the edits counted before the load no longer stand between it and a test.
function BuildTest:ProjectLoaded(p_Header)
	local s_Build = self.m_Build

	if s_Build ~= nil and p_Header.id == s_Build.projectId and p_Header.timeStamp == s_Build.timeStamp then
		s_Build.changes = self.m_Changes
	end
end

local function Lower(p_Name)
	return tostring(p_Name):gsub('.*/', ''):lower()
end

---Why the latest build cannot be tested now, or nil. The second result says whether a new build changes that.
---@return string|nil reason, boolean|nil needsBuild
function BuildTest:Refusal()
	local s_Build = self.m_Build
	local s_Header = ProjectManager.m_CurrentProjectHeader

	if self.m_ClearOnDestroy then
		return 'MapEditor was reloaded. Load the level again before you test.'
	end
	if s_Build == nil then
		return 'Build the project first.', true
	end
	if s_Header == nil or s_Header.id ~= s_Build.projectId or s_Header.timeStamp ~= s_Build.timeStamp then
		return 'The project isn\'t the version that was built. Save and build again.', true
	end
	if ProjectManager:IsLoading() then
		return 'Wait for the project to finish loading.'
	end
	if Lower(ProjectManager.m_MapName) ~= Lower(s_Build.map) or Lower(ProjectManager.m_GameMode) ~= Lower(s_Build.mode) then
		return 'The build is for ' .. tostring(s_Build.map) .. ' ' .. tostring(s_Build.mode) .. '. Load that level first.'
	end

	-- Return to Editing reloads the saved project, so an edit after the save would be lost.
	local s_Baseline = s_Build.transactions
	if s_Build.levelLoad ~= self.m_LevelLoad then
		s_Baseline = ServerTransactionManager.m_LoadingProjectLastTransactionId or 0
	end
	if #ServerTransactionManager.m_Transactions + #ServerTransactionManager.m_Queue > s_Baseline or self.m_Changes ~= s_Build.changes then
		return 'You changed the level after the build. Save and build again, or Return to Editing loses the changes.', true
	end

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		-- A bot has onlineId 0 and no client.
		if l_Player.onlineId ~= 0 and not ServerTransactionManager:IsPlayerReady(l_Player) then
			return 'Wait for every player to finish loading.'
		end
	end

	return nil
end

---@param p_Player Player|nil nil sends to everyone
function BuildTest:SendStatus(p_Player, p_Status, p_Message)
	local s_Result = {
		status = p_Status,
		message = p_Message or '',
		canReturn = self:IsLevelRunning()
	}
	if p_Player == nil then
		NetEvents:BroadcastLocal('BuildTest:Status', s_Result)
	else
		NetEvents:SendToLocal('BuildTest:Status', p_Player, s_Result)
	end
end

---Tells a player which part of a Test Build runs.
function BuildTest:SendState(p_Player)
	if self.m_State == 'testing' then
		self:SendStatus(p_Player, 'testing', 'Close the editor to spawn. You can\'t edit, save or build until you choose Return to Editing.')
	else
		self:SendStatus(p_Player, self.m_State == 'returning' and 'returning' or 'starting')
	end
end

function BuildTest:OnStart(p_Player)
	-- Two authors can press at the same time. An error would end the start for the client of the second one.
	if self.m_State ~= '' then
		self:SendState(p_Player)
		return
	end

	local s_Refusal, s_NeedsBuild = self:Refusal()
	if s_Refusal then
		self:SendStatus(p_Player, s_NeedsBuild and 'unbuilt' or 'error', s_Refusal)
		return
	end

	local s_Reason
	if self.m_Build.request ~= nil then
		local _, s_Refused = CompilerJobs:Submit('create_level', self.m_Build.request, function(p_Result)
			self:SendMap(p_Result)
		end)
		s_Reason = s_Refused
	else
		s_Reason = AssetCompiler:PrepareTestBuild()
	end

	if s_Reason ~= nil then
		self:SendStatus(p_Player, 'error', 'Couldn\'t load the build: ' .. s_Reason)
		return
	end

	self.m_State = 'preparing'
	self.m_Author = p_Player.name
	m_Logger:Write(p_Player.name .. ' started a Test Build of revision ' .. self.m_Build.id)
	self:SendStatus(nil, 'starting', 'Reading the mod.')
end

---Stages the map that Rime made for the test, then sends it to every player.
function BuildTest:SendMap(p_Result)
	if p_Result.status ~= 200 then
		self.m_State = ''
		self:SendStatus(nil, 'error', 'Couldn\'t make the map for the test: ' .. tostring(p_Result.message))
		return
	end

	-- The identifiers come from the name of the map, so those of the build do not fit here.
	self.m_Build.data = BuildTest.WithWorld(self.m_Build.data, p_Result.report)

	local s_Files = p_Result.outputs
	local s_Data = self:UseBundles(MapProject.Superbundles(s_Files, 'the build'))

	for _, l_File in pairs(s_Files) do
		AssetCompiler:Discard(l_File)
	end

	self:SendToEveryone(s_Data, '', '', '')
end

---Stages the build once the compiler has read it, then sends it to every player.
function BuildTest:SendWhenPrepared()
	local s_Name, s_Toc, s_Sb = AssetCompiler:StageTestBuild()
	if s_Name == nil and s_Toc == nil then
		return
	end
	if s_Name == nil then
		self.m_State = ''
		self:SendStatus(nil, 'error', 'Couldn\'t load the build: ' .. tostring(s_Toc))
		return
	end

	self:SendToEveryone(self:UseBundles(self.m_Build.superbundles), s_Name, s_Toc, s_Sb)
end

function BuildTest:SendToEveryone(p_Data, p_Name, p_Toc, p_Sb)
	self.m_State = 'starting'
	MapProject:UseChanges(nil)
	self.m_Payload = { id = self.m_Build.id, data = p_Data, name = p_Name, toc = p_Toc, sb = p_Sb }
	self.m_Waiting = {}

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		if l_Player.onlineId ~= 0 then
			self.m_Waiting[l_Player.name] = true
			NetEvents:SendToLocal('BuildTest:Payload', l_Player, self.m_Payload)
		end
	end

	self:SendStatus(nil, 'starting', 'Sending the mod to every player.')
end

---A client staged the payload (p_Ok) or could not.
function BuildTest:OnStaged(p_Player, p_Ok)
	if self.m_State == 'starting' and self.m_Waiting[p_Player.name] then
		self.m_Waiting[p_Player.name] = nil
		if not p_Ok then
			self:Abort(p_Player.name .. ' couldn\'t load the mod. The level wasn\'t changed.')
			return
		end
		self:EnterWhenStaged()
	elseif not p_Ok then
		m_Logger:Warning(p_Player.name .. ' could not stage the running Test Build')
	end
end

-- Leaves 'starting' before the level changed: nothing loaded the build, so clearing it is safe.
function BuildTest:Abort(p_Reason)
	m_Logger:Warning('Test Build cancelled: ' .. p_Reason)
	self.m_State = ''
	self.m_Payload = nil
	self.m_Waiting = {}
	AssetCompiler:ClearTestBuild()
	NetEvents:BroadcastRetainedLocal('BuildTest:Payload', false)
	local s_Project = ProjectManager:ExportProject(self.m_Build.projectId) or {}
	StagedBundles:Restore(s_Project)
	MapProject:UseChanges(s_Project.data)
	self:SendStatus(nil, 'error', p_Reason)
end

function BuildTest:EnterWhenStaged()
	if next(self.m_Waiting) ~= nil then
		return
	end

	local s_Build = self.m_Build
	local s_Header = ProjectManager.m_CurrentProjectHeader

	-- The editor's dependency bundles stay out of the test level. The build carries its own.
	ProjectDependencies:Set({})
	TerrainEditManager:CarryEmptyForTestBuild()
	ProjectLevel.Start(json.decode(self.m_Payload.data))
	-- Retained, so a client that joins has the build before its level loads.
	NetEvents:BroadcastRetainedLocal('BuildTest:Payload', self.m_Payload)
	self.m_State = 'loading'

	local s_Reloaded, s_Reason = ProjectManager:ReloadLevelThroughMapList(s_Header.mapName, s_Header.gameModeName)
	if not s_Reloaded then
		ProjectLevel.Stop()
		ProjectDependencies:Set(DataBaseManager:GetProjectDependencies(s_Build.projectId))
		TerrainEditManager:CarryForProject(s_Build.projectId)
		self:Abort('Couldn\'t reload the level: ' .. tostring(s_Reason) .. '. The level wasn\'t changed.')
		return
	end

	self:SendStatus(nil, 'starting', 'Loading the level with your mod.')
end

function BuildTest:OnReturn(p_Player)
	if not self:IsLevelRunning() then
		self:SendStatus(p_Player, self.m_State, self.m_State == '' and 'No Test Build is running.' or nil)
		return
	end

	-- Clients drop the build before the map change starts, so their next VM does not start it again.
	m_Logger:Write(p_Player.name .. ' returned to editing')
	self.m_State = 'returning'
	ProjectLevel.Stop()
	NetEvents:BroadcastRetainedLocal('BuildTest:Payload', false)

	if not ProjectManager:OnRequestProjectLoad(p_Player, self.m_Build.projectId, true) then
		-- The test level keeps running. Give everyone the build again, so Return to Editing can be tried again.
		self.m_State = 'testing'
		ProjectLevel.Start(json.decode(self.m_Payload.data))
		NetEvents:BroadcastRetainedLocal('BuildTest:Payload', self.m_Payload)
		self:SendStatus(nil, 'error', 'Couldn\'t load the saved project. Check the server log.')
		return
	end

	self:SendStatus(nil, 'returning', 'Loading the saved project.')
end

---Puts the author on a side that can choose a weapon of the build.
function BuildTest:ChooseSide(p_Player)
	local s_Teams = WeaponLoadouts:TeamsWith(json.decode(self.m_Build.data).loadouts or {})

	if next(s_Teams) ~= nil and not s_Teams[p_Player.teamId] then
		p_Player.teamId = next(s_Teams)
	end
end

---A client is in the level: after each level load, and when a player joins during the test.
function BuildTest:OnClientReady(p_Player)
	if self.m_State == 'testing' and p_Player.name == self.m_Author then
		self:ChooseSide(p_Player)
	end
	if self.m_State ~= '' then
		self:SendState(p_Player)
	end
end

function BuildTest:OnEngineUpdate()
	if self.m_State == 'preparing' and self.m_Build.request == nil then
		self:SendWhenPrepared()
	end
end

function BuildTest:OnPlayerLeft(p_Player)
	if self.m_State == 'starting' and self.m_Waiting[p_Player.name] then
		self.m_Waiting[p_Player.name] = nil
		self:EnterWhenStaged()
	end
end

function BuildTest:OnLevelLoaded()
	self.m_LevelLoad = self.m_LevelLoad + 1

	if self.m_State == 'loading' then
		self.m_State = 'testing'
	elseif self.m_State == 'returning' then
		self.m_State = ''
		self.m_Payload = nil
		self:SendStatus(nil, '', 'The saved project is loading.')
	end
end

function BuildTest:OnLevelDestroy()
	-- The compiler drops a build it read for this level.
	if self.m_State == 'preparing' then
		self.m_State = ''
		self:SendStatus(nil, 'error', 'The level changed. Start Test Build again.')
	elseif self.m_State == 'starting' then
		self:Abort('The level changed. Start Test Build again.')
	end

	-- The test level is gone, so nothing uses the staged bundle any more.
	if self.m_State == 'returning' or self.m_ClearOnDestroy then
		self.m_ClearOnDestroy = false
		AssetCompiler:ClearTestBuild()
	end
end

BuildTest = BuildTest()

return BuildTest
