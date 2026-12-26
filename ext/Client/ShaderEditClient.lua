-- Loads the server's edited surfaces into this client's renderer and removes them. An edited surface replaces the
-- level's surface of the same key for every draw in the loaded level.

-- The server's edited surfaces by key, with the edits by the program they were made on and the surface the programs
-- belong to. name is the surface of the one material that names it, when the edits apply to that material only.
local live = {}

local function status(text)
	WebUpdater:AddUpdate('AssetEvent', {kind = 'status', data = text})
end

-- The WebUI shows and reverts these edits in any shader view, so it gets the whole set after each change.
local function publishLive()
	local list = {}
	for target, entry in pairs(live) do
		list[#list + 1] = {target = target, programs = entry.programs, surface = entry.surface, name = entry.name}
	end
	WebUpdater:AddUpdate('ShaderLive', list)
end

-- The WebUI boots on the first F1, which can be after the edits arrived.
Events:Subscribe('MapEditor:UIReady', publishLive)
Events:Subscribe('MapEditor:UIReloaded', publishLive)

-- Only an edit the renderer accepted is published. A rejected edit leaves the previous one active.
NetEvents:Subscribe('MapEditor:ShaderEdit', function(entry)
	if not ClientUtils:SetSurfaceDatabase(entry.surfaceKey, entry.data) then
		print('[MapEditor] Could not load the edited surface ' .. tostring(entry.surfaceKey))
		status('Could not apply the shader edit: the database is invalid or has no programs for this render path.')
		return
	end
	live[entry.surfaceKey] = {programs = entry.programs, surface = entry.surface, name = entry.name}
	publishLive()
end)

NetEvents:Subscribe('MapEditor:PrivateSurface', function(name, surface)
	-- The server sends them again once the level is loaded.
	if not Gameplay.m_IsLevelLoaded then return end

	local asset, problem = PrivateSurfaces.Create(name, surface)
	if not asset then print('[MapEditor] Could not create the surface ' .. name .. ': ' .. problem) end
end)

NetEvents:Subscribe('MapEditor:ShaderEditRevert', function(surfaceKey)
	ClientUtils:ClearSurfaceDatabase(surfaceKey)
	live[surfaceKey] = nil
	publishLive()
end)

-- The server sends the edited surfaces once the level's shader databases are loaded.
Events:Subscribe('Level:Loaded', function()
	NetEvents:SendLocal('MapEditor:ShaderEditReady')
end)

Events:Subscribe('Level:Destroy', function()
	ClientUtils:ClearSurfaceDatabases()
	live = {}
	publishLive()
end)
