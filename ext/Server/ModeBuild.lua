-- What the game modes of a project add to its build: prefabs of the ready-made objects, the modes of a new map, the changes of the
-- game's own data and the pictures of the borders. Rime only writes the partitions.
--
-- It uses tables only, so it also runs outside of the game. The functions read partitions of the game, so they run in a
-- coroutine (GamePartitions.Run).
local ModeBuild = {}

local ModeBorders = require 'ModeBorders'
local ModeRules = require 'ModeRules'
local NewMapModes = require 'NewMapModes'
local ReadyPrefabs = require 'ReadyPrefabs'

-- In meters. The minimap shows this much ground on each side of a new map, because the game repeats the last texels outside of it.
local MARGIN = 64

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
---@param p_Request table { level, mode, rules, levelObjects, objects, name, center, size }. levelObjects are the ready-made objects that
---load with the level, objects those of the open mode, and rules the borders, score rules and cameras of all modes. name is that of
---the superbundle. The others are for ModeRules.OfLevel.
---@return table { rules, borders, level, mode }. level and mode are lists of partitions, the last one the prefab with all objects.
local function OfLevel(p_Game, p_Request)
	local s_Rules, s_Borders = {}, {}

	if #p_Request.rules > 0 or #p_Request.objects > 0 then
		s_Rules, s_Borders = ModeRules.OfLevel(p_Game, p_Request)
	end

	local function PrefabOf(p_Name, p_Objects)
		return #p_Objects > 0 and ReadyPrefabs.OfLevel(p_Game, p_Name, p_Objects) or {}
	end

	return {
		rules = s_Rules, borders = s_Borders, level = PrefabOf(p_Request.name, p_Request.levelObjects),
		mode = PrefabOf(p_Request.name .. '_mode', p_Request.objects)
	}
end

---Puts a prefab of OfLevel into a request for build_level_bundle.
---@param p_World table gets the object that places it
local function AddPrefab(p_Request, p_World, p_Partitions)
	local s_Prefab = p_Partitions[#p_Partitions]
	Append(p_Request, 'partitions', p_Partitions)
	Append(p_World, 'placements', { {
		-- ModeEdits finds the object by this id.
		id = 'ready', transform = { 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0 },
		blueprint = {
			partition = s_Prefab.PartitionGuid, instance = s_Prefab.PrimaryInstanceGuid,
			type = s_Prefab.Instances[s_Prefab.PrimaryInstanceGuid]['$type']
		}
	} })
end

---Puts the result of OfLevel into a request for build_level_bundle.
local function AddToLevel(p_Request, p_Made)
	p_Request.borders = #p_Made.borders > 0 and p_Made.borders or nil

	if #p_Made.level + #p_Made.mode == 0 then
		return
	end

	p_Request.world = p_Request.world or {}

	if #p_Made.level > 0 then
		AddPrefab(p_Request, p_Request.world, p_Made.level)
	end

	if #p_Made.mode > 0 then
		local s_Mode = p_Request.world.mode or {}
		p_Request.world.mode = s_Mode
		AddPrefab(p_Request, s_Mode, p_Made.mode)
		Append(s_Mode, 'partitions', NamesOf(p_Made.mode))
	end
end

---The modes of a new map.
---@param p_Request table { id, level, width, length, modes, objects, data }. level is the name of the map, objects are all ready-made
---ones, and data is what the level has as its data: { partition, instance }.
---@return table { rules, borders, partitions, subWorlds }. The last ones are in the form of create_level.
local function OfNewMap(p_Game, p_Request)
	local s_Folder, s_Id = 'Levels/' .. p_Request.level, p_Request.id:lower()
	local s_Pictures = ModeBorders.Pictures(s_Id, s_Folder, { 0, 0 }, math.max(p_Request.width, p_Request.length) + 2 * MARGIN)
	local s_Partitions, s_SubWorlds = {}, {}

	for _, l_Mode in ipairs(p_Request.modes) do
		local s_Name = l_Mode:gsub('0+$', '')
		local s_Made = NewMapModes.Build(p_Game,
			{ id = s_Id, name = s_Folder .. '/' .. s_Name, width = p_Request.width, length = p_Request.length }, l_Mode,
			ModeRules.OfMode(p_Request.objects, l_Mode), ModeBorders.New(ModeRules.Select(p_Request.objects, 'border', l_Mode), s_Pictures))

		table.move(s_Made, 1, #s_Made, #s_Partitions + 1, s_Partitions)
		table.insert(s_SubWorlds, { name = s_Name, mode = l_Mode, partitions = NamesOf(s_Made) })
	end

	return {
		rules = #p_Request.objects > 0 and ModeRules.OfNewMap(p_Game, p_Request.data, p_Request.objects) or {},
		borders = s_Pictures.requests, partitions = s_Partitions, subWorlds = s_SubWorlds
	}
end

---Puts the result of OfNewMap into a request for create_level.
local function AddToNewMap(p_Request, p_Made)
	Append(p_Request, 'partitions', p_Made.partitions)
	p_Request.level.subWorlds, p_Request.borders = p_Made.subWorlds, p_Made.borders
end

---What the game modes add to a build.
---@param p_Request table that of OfNewMap, which has modes, or that of OfLevel
---@return table made for Add. Its rules are the changes of the game's own data by mode.
function ModeBuild.Make(p_Game, p_Request)
	return (p_Request.modes and OfNewMap or OfLevel)(p_Game, p_Request)
end

---Puts the result of Make into the request for Rime.
function ModeBuild.Add(p_Request, p_Made)
	(p_Made.subWorlds and AddToNewMap or AddToLevel)(p_Request, p_Made)
end

return ModeBuild
