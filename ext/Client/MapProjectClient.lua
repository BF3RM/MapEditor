-- Client side of New map (ext/Server/MapProject.lua): passes the requests of the editor on, and shows the answers.
local ProjectLevel = require "__shared/ProjectLevel"

local map = false
local lastStatus
local newMap
local hasChanges = false

local offered = {}
for _, gameMode in ipairs(Maps.EditorMap.GameModes) do
	table.insert(offered, { name = gameMode.GameModeName, label = gameMode.DisplayName })
end

local function showMap()
	WebUpdater:AddUpdate('ProjectMap', {
		map = map,
		offered = offered,
		minSize = Maps.EditorMap.MinSize,
		maxSize = Maps.EditorMap.MaxSize
	})
	if lastStatus then
		WebUpdater:AddUpdate('MapStatus', lastStatus)
	end
end

-- The map that a server command asked for. The New map window makes it as soon as the page runs.
local function showNewMap()
	if newMap and UIManager.m_WebUIBooted then
		WebUpdater:AddUpdate('NewMap', newMap)
		newMap = nil
	end
end

Events:Subscribe('MapEditor:UIReady', function()
	showMap()
	showNewMap()
end)

NetEvents:Subscribe('MapProject:NewMap', function(p_Map)
	newMap = p_Map
	showNewMap()
end)

Events:Subscribe('MapEditor:NewMap', function(p_Request)
	NetEvents:SendLocal('MapProject:Create', json.decode(p_Request))
end)

Events:Subscribe('MapEditor:ChangeMap', function(p_Request)
	NetEvents:SendLocal('MapProject:Change', json.decode(p_Request))
end)

local function showStatus(p_Status)
	lastStatus = p_Status
	WebUpdater:AddUpdate('MapStatus', lastStatus)
end

NetEvents:Subscribe('MapProject:Status', showStatus)

Events:Subscribe('Level:Loaded', function()
	showStatus({ status = 'loaded', message = '' })
end)

-- The changes of the map's own objects as the data of ProjectLevel, or false.
NetEvents:Subscribe('MapProject:Changes', function(p_Data)
	if p_Data then
		ProjectLevel.Start(json.decode(p_Data))
		hasChanges = true
	elseif hasChanges then
		ProjectLevel.Stop()
		hasChanges = false
	end
end)

-- The map of the current project, or false. The loading screen shows its title.
NetEvents:Subscribe('MapProject:Map', function(p_Map)
	map = p_Map
	if map then
		ProjectLevel.AddLevel({ name = 'Levels/EditorMap/EditorMap', title = map.title, modes = map.modes })
	end
	showMap()
end)

---@class MapProjectClient
MapProjectClient = {}

---The title of the project's own map, or nil on a level of the game.
function MapProjectClient.Title()
	return map and map.title or nil
end

---The id of the project's own map, or nil on a level of the game.
function MapProjectClient.Id()
	return map and map.id or nil
end
