-- Client side of Test Build (ext/Server/BuildTest.lua). The client VM reloads with the level, so the staged build
-- lives natively (ResourceManager:StageTestBuild) and every new VM starts ProjectLevel from it before the level loads.
local ProjectLevel = require "__shared/ProjectLevel"

local staged = ''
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

Events:Subscribe('MapEditor:TestBuild', function(p_Action)
	NetEvents:SendLocal(json.decode(p_Action) == 'return' and 'BuildTest:Return' or 'BuildTest:Start')
end)

Events:Subscribe('MapEditor:UIReady', showStatus)

NetEvents:Subscribe('BuildTest:Status', function(p_Status)
	lastStatus = p_Status
	showStatus()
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
