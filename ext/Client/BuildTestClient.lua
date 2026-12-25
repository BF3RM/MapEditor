-- Client side of Test Build (ext/Server/BuildTest.lua). The staged build lives natively (ResourceManager:StageTestBuild),
-- so a VM that starts during a test, such as after an extension reload, starts ProjectLevel from it.
local ProjectLevel = require "__shared/ProjectLevel"

local staged = ''
local lastStatus
-- The title of the loading view while a Test Build starts or returns, or nil. It stays until the client's level is loaded:
-- the server can finish its load, and say so, before the client leaves the old level.
local loadingTitle

local function showStatus()
	if lastStatus then
		WebUpdater:AddUpdate('ProjectTest', lastStatus)
	end
end

local function start(p_Stored)
	local stored = json.decode(p_Stored)
	staged = stored.id
	ProjectLevel.Start(json.decode(stored.data))
end

local function clear()
	ProjectLevel.Stop()
	ResourceManager:ClearTestBuild()
	staged = ''
end

local stored = ResourceManager:GetTestBuild()
if stored then
	start(stored)
end

Events:Subscribe('MapEditor:TestBuild', function(p_Action)
	NetEvents:SendLocal(json.decode(p_Action) == 'return' and 'BuildTest:Return' or 'BuildTest:Start')
end)

Events:Subscribe('MapEditor:UIReady', showStatus)

NetEvents:Subscribe('BuildTest:Status', function(p_Status)
	lastStatus = p_Status

	if p_Status.status == 'starting' then
		loadingTitle = 'Starting the test build'
	elseif p_Status.status == 'returning' then
		loadingTitle = 'Returning to the editor'
	elseif p_Status.status == 'error' then
		loadingTitle = nil
	elseif p_Status.status == 'testing' then
		UIManager:ShowTestHint()
	end

	showStatus()
end)

Events:Subscribe('Level:Loaded', function()
	loadingTitle = nil
end)

-- { id, data, name, toc, sb }, or false when no Test Build runs any more. toc and sb are the bundle files.
NetEvents:Subscribe('BuildTest:Payload', function(payload)
	if (payload and payload.id or '') == staged then
		return
	end

	if not payload then
		clear()
		return
	end

	local data = json.encode({ id = payload.id, data = payload.data })
	local ok = ResourceManager:StageTestBuild(data, payload.name, payload.toc, payload.sb)
	if ok then
		start(data)
	end
	NetEvents:SendLocal('BuildTest:Staged', ok)
end)

---@class BuildTestClient
BuildTestClient = {}

---Whether the level runs a Test Build.
function BuildTestClient.IsRunning()
	return lastStatus ~= nil and lastStatus.canReturn
end

---The title of the loading view when the next level load starts a Test Build or returns from one, or nil.
function BuildTestClient.LoadingTitle()
	return loadingTitle
end
