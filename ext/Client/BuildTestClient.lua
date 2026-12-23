-- Client side of Test Build (ext/Server/BuildTest.lua). The client VM reloads with the level, so the staged build
-- lives natively (ResourceManager:StageTestBuild) and every new VM starts ProjectLevel from it before the level loads.
local ProjectLevel = require "__shared/ProjectLevel"

local staged = ''
-- Level:LoadResources ran in this VM, so a build staged now misses this load.
local levelLoading = false
local lastStatus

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
NetEvents:SendLocal('BuildTest:Request', staged)

Events:Subscribe('Level:LoadResources', function()
	levelLoading = true
end)

Events:Subscribe('MapEditor:TestBuild', function(p_Action)
	NetEvents:SendLocal(json.decode(p_Action) == 'return' and 'BuildTest:Return' or 'BuildTest:Start')
end)

Events:Subscribe('MapEditor:UIReady', showStatus)

NetEvents:Subscribe('BuildTest:Status', function(p_Status)
	lastStatus = p_Status
	showStatus()
end)

NetEvents:Subscribe('BuildTest:Clear', clear)

-- { id, data, name, toc, sb, late }. toc and sb are the bundle files.
NetEvents:Subscribe('BuildTest:Payload', function(payload)
	local data = json.encode({ id = payload.id, data = payload.data })
	local ok = ResourceManager:StageTestBuild(data, payload.name, payload.toc, payload.sb)
	if ok then
		start(data)
	end
	NetEvents:SendLocal('BuildTest:Staged', ok)

	-- late: the test level is already running. The build applies here only if it arrived before this VM's
	-- level began to load.
	if ok and payload.late and levelLoading then
		lastStatus = {
			status = 'error',
			message = 'This level runs a Test Build that reached this client too late. Rejoin to play it.',
			canReturn = true
		}
		showStatus()
	end
end)
