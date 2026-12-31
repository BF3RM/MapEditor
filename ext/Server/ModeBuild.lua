-- What a build has of a project's level: its placed objects, prefabs of the ready-made ones, a new map with its modes, the changes of
-- the game's own data and the pictures of the borders. Rime only writes the partitions.
--
-- It uses tables only, so it also runs outside of the game. The functions read partitions of the game, so they run in a
-- coroutine (GamePartitions.Run).
local ModeBuild = {}

local GamePartitions = require 'GamePartitions'
local ModeBorders = require 'ModeBorders'
local ModeEdits = require 'ModeEdits'
local ModeRules = require 'ModeRules'
local NewMapLevel = require 'NewMapLevel'
local NewMapModes = require 'NewMapModes'
local PlacedObjects = require 'PlacedObjects'
local ReadyPrefabs = require 'ReadyPrefabs'

---The names of partitions, for the lists of a request.
local function NamesOf(p_Partitions)
	local s_Names = {}

	for l_Index, l_Partition in ipairs(p_Partitions) do
		s_Names[l_Index] = l_Partition.Name
	end

	return s_Names
end

---Appends a list to one of a request, which can have none.
local function Append(p_Request, p_List, p_New)
	local s_List = p_Request[p_List] or {}
	p_Request[p_List] = table.move(p_New, 1, #p_New, #s_List + 1, s_List)
end

---The additions to a map of the game.
---@param p_Game GamePartitions
---@param p_Request table { level, mode, rules, placements, modePlacements, levelObjects, objects, name, center, size }. placements (for
---PlacedObjects) and the ready-made levelObjects load with the level, modePlacements and objects with the open mode. rules are the
---borders, score rules and cameras of all modes, and name is that of the superbundle. The others are for ModeRules.OfLevel.
---@return table { rules, borders, level, mode }. level and mode are { prefabs, placed, world }: the partitions of the ready-made objects,
---and what PlacedObjects.Build returns.
local function OfLevel(p_Game, p_Request)
	local s_Rules, s_Borders = {}, {}

	if #p_Request.rules > 0 or #p_Request.objects > 0 then
		s_Rules, s_Borders = ModeRules.OfLevel(p_Game, p_Request)
	end

	local function Content(p_Name, p_Objects, p_Placements)
		local s_Prefabs = #p_Objects > 0 and ReadyPrefabs.OfLevel(p_Game, p_Name, p_Objects) or {}
		local s_Prefab = s_Prefabs[#s_Prefabs]

		if s_Prefab ~= nil then
			table.insert(p_Placements, {
				id = ModeEdits.READY.object, transform = { 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0 },
				blueprint = {
					partition = s_Prefab.PartitionGuid, instance = s_Prefab.PrimaryInstanceGuid,
					type = GamePartitions.Root(s_Prefab)['$type']
				}
			})
		end

		local s_Placed, s_World = PlacedObjects.Build(p_Name, p_Placements)

		return { prefabs = s_Prefabs, placed = s_Placed, world = s_World }
	end

	return {
		rules = s_Rules, borders = s_Borders, level = Content(p_Request.name, p_Request.levelObjects, p_Request.placements),
		mode = Content(p_Request.name .. '_mode', p_Request.objects, p_Request.modePlacements)
	}
end

---Puts the result of OfLevel into a request for build_level_bundle. The first of its subBundles is that of the mode.
local function AddToLevel(p_Request, p_Made)
	p_Request.borders = #p_Made.borders > 0 and p_Made.borders or nil

	for _, l_Content in ipairs({ p_Made.level, p_Made.mode }) do
		Append(p_Request, 'partitions', l_Content.prefabs)
		Append(p_Request, 'partitions', { l_Content.placed })
	end

	local s_World = p_Made.level.world
	local s_Mode = p_Made.mode

	if s_Mode.world ~= nil then
		s_World = s_World or { parts = {}, objects = {} }
		s_World.mode = s_Mode.world
		Append(p_Request.subBundles[1], 'partitions', NamesOf(s_Mode.prefabs))
		Append(p_Request.subBundles[1], 'partitions', { s_Mode.placed.Name })
	end

	p_Request.data.world = s_World
end

---A new map.
---@param p_Request table { id, level, title, width, length, modes, placements, objects, data }. level is the name of the map, placements
---are for PlacedObjects, objects are all ready-made ones, and data is what the level has as its data: { partition, instance }.
---@return table { rules, borders, partitions, subBundles, blackTextures, world }. rules and world are for the mod, the others for
---create_level.
local function OfNewMap(p_Game, p_Request)
	local s_Folder, s_Id = 'Levels/' .. p_Request.level, p_Request.id:lower()
	local s_Pictures = ModeBorders.Pictures(s_Id, s_Folder, { 0, 0 }, NewMapLevel.MinimapSize(p_Request))
	local s_Partitions, s_SubWorlds, s_SubBundles = {}, {}, {}

	for _, l_Mode in ipairs(p_Request.modes) do
		local s_Name = l_Mode:gsub('0+$', '')
		local s_Made = NewMapModes.Build(p_Game,
			{ id = s_Id, name = s_Folder .. '/' .. s_Name, width = p_Request.width, length = p_Request.length }, l_Mode,
			ModeRules.OfMode(p_Request.objects, l_Mode), ModeBorders.New(ModeRules.Select(p_Request.objects, 'border', l_Mode), s_Pictures))

		table.move(s_Made, 1, #s_Made, #s_Partitions + 1, s_Partitions)
		table.insert(s_SubWorlds, { name = s_Name, mode = l_Mode })
		table.insert(s_SubBundles, { name = 'Win32/' .. s_Folder .. '/' .. s_Name, partitions = NamesOf(s_Made) })
	end

	local s_Placed, s_World = PlacedObjects.Build(s_Folder, p_Request.placements)
	local s_Level, s_BlackTextures = NewMapLevel.Build(p_Game, p_Request, s_SubWorlds, s_Placed, s_World)
	table.move(s_Level, 1, #s_Level, #s_Partitions + 1, s_Partitions)
	table.insert(s_Partitions, s_Placed)

	return {
		rules = #p_Request.objects > 0 and ModeRules.OfNewMap(p_Game, p_Request.data, p_Request.objects) or {},
		borders = s_Pictures.requests, partitions = s_Partitions, subBundles = s_SubBundles, blackTextures = s_BlackTextures, world = s_World
	}
end

---Puts the result of OfNewMap into a request for create_level.
local function AddToNewMap(p_Request, p_Made)
	Append(p_Request, 'partitions', p_Made.partitions)
	p_Request.subBundles, p_Request.borders = p_Made.subBundles, p_Made.borders
	p_Request.level.template, p_Request.level.blackTextures = NewMapLevel.TEMPLATE, p_Made.blackTextures
	p_Request.data.world = p_Made.world
end

---What a build has of the level.
---@param p_Request table that of OfNewMap, which has modes, or that of OfLevel
---@return table made for Add. Its rules are the changes of the game's own data by mode.
function ModeBuild.Make(p_Game, p_Request)
	return (p_Request.modes and OfNewMap or OfLevel)(p_Game, p_Request)
end

---Puts the result of Make into the request for Rime.
---@param p_Request table with data, that of ProjectLevel
function ModeBuild.Add(p_Request, p_Made)
	(p_Made.subBundles and AddToNewMap or AddToLevel)(p_Request, p_Made)
end

return ModeBuild
