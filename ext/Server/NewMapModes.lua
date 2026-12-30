-- The game modes of a new map. The game's prefabs hold their logic, teams, score, UI and voices. A mode of a map is a sub-world
-- that gives these prefabs their settings and links them to spawns and areas of the map (PrefabBuilder).
--
-- Rime reads the prefabs from the game (GamePartitions). So Build runs in a coroutine.
local NewMapModes = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local ModePrefabs = require 'ModePrefabs'
local NewMapPlaces = require 'NewMapPlaces'
local PrefabBuilder = require 'PrefabBuilder'
local ReadyPrefabs = require 'ReadyPrefabs'
local ReadySpawns = require 'ReadySpawns'
local RushRules = require 'RushRules'
local Transforms = require 'Transforms'

local Float, Int, Output = PrefabBuilder.Float, PrefabBuilder.Int, PrefabBuilder.Output
local TEAMS = { 'us', 'ru' }

-- The height of the ground of a new map before the author changes it.
NewMapModes.GROUND = 64

---A setting of the score rule, or the value of a new map without that rule.
local function Score(p_Map, p_Key, p_Start)
	for _, l_Object in ipairs(p_Map.build.ready) do
		if l_Object.type == 'score' then
			return l_Object.v[p_Key]
		end
	end

	return p_Start
end

---Adds a combat area, and what shows it on the minimap.
---@param p_Corners number[][] its corners without a ready-made border
---@param p_Field number the link of the logic to the shape, one of ModePrefabs.AREAS
local function Area(p_Map, p_Name, p_Corners, p_Logic, p_Field)
	local s_Area, s_Borders = ModePrefabs.AREAS[p_Field], p_Map.build.borders
	local s_Border = s_Borders:For(s_Area)
	local s_Corners = s_Border ~= nil and s_Borders.Corners(s_Border.points) or p_Corners

	for _, l_Base in ipairs(p_Map.build.ready) do
		if l_Base.type == 'base' and l_Base.v.enemies and s_Area.team ~= 'any' and s_Area.team ~= l_Base.v.team and
			(s_Area.stage == nil or RushRules.StageOf(l_Base) == s_Area.stage) then
			ReadyPrefabs.Protect(p_Map, l_Base, s_Corners, p_Logic)
		end
	end

	local s_Picture = s_Borders:Picture(s_Corners)
	p_Map:Link(p_Logic, p_Field, p_Map:Shape(p_Name, s_Corners))
	p_Map:Link(p_Logic, s_Area.picture, p_Map:Add(p_Name .. ' picture', {
		['$type'] = 'UICombatAreaEntityData', Asset = PrefabBuilder.Ref(s_Picture.partition, s_Picture.instance)
	}))
end

local function TeamAreas(p_Map, p_Corners, p_Logic)
	for _, l_Team in ipairs(TEAMS) do
		Area(p_Map, 'area ' .. l_Team, p_Corners, p_Logic, ModePrefabs.TEAM_AREAS[l_Team])
	end
end

-- ---------------------------------------------------------------------------------------------
-- Conquest

local function Conquest(p_Map, p_Request, p_Options)
	local s_Places = NewMapPlaces.WithFlags(p_Request.width, p_Request.length, p_Options.flags)
	local s_Logic = p_Map:Prefab('logic', 'gameplay/gamemodes/conquest')
	p_Map:Prefab('teams', ModePrefabs.COMPONENTS .. p_Options.teams)
	TeamAreas(p_Map, s_Places.area, s_Logic)
	p_Map:Set(s_Logic, ModePrefabs.TICKETS_US, Int(Score(p_Map, 'us', p_Options.tickets)))
	p_Map:Set(s_Logic, ModePrefabs.TICKETS_RU, Int(Score(p_Map, 'ru', p_Options.tickets)))

	for _, l_Team in ipairs(TEAMS) do
		ReadyPrefabs.Base(p_Map, 'base ' .. l_Team, l_Team, s_Places.bases[l_Team].at, s_Places.bases[l_Team].spawns)
	end

	p_Map.build.flags = p_Options.flags + ReadyPrefabs.FlagsOf(p_Map.build.ready)

	for l_Index, l_Flag in ipairs(s_Places.flags) do
		local s_Letter = string.char(('A'):byte() + l_Index - 1)

		p_Map:Group('flag ' .. s_Letter, l_Flag.at, function(p_Group)
			local s_Flag = p_Group:Prefab('flag', ModePrefabs.LetterPrefab(s_Letter))
			ReadyPrefabs.FlagSettings(p_Group, s_Flag, s_Letter, ModePrefabs.FlagValue(p_Map.build.flags), l_Flag.radius)
			p_Group:Spawns('spawn', l_Flag.spawns, { { s_Flag, ModePrefabs.FLAG_SPAWNS.us }, { s_Flag, ModePrefabs.FLAG_SPAWNS.ru } })
		end)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Deathmatch

-- By team, the field of its first spawn and the link to all of them.
local TWO_TEAMS = { { spawn = -1778952511, spawns = -1404628591 }, { spawn = 63923224, spawns = -890967278 } }
local FOUR_SQUADS = {
	{ spawn = -784098885, spawns = -1404628591 }, { spawn = -627497996, spawns = -890967278 },
	{ spawn = -280716104, spawns = 465180179 }, { spawn = -1268468718, spawns = 1475647380 }
}
local FRIEND_ZONES = 698556373

local function Deathmatch(p_Map, p_Request, p_Options)
	local s_Places = NewMapPlaces.WithZones(p_Request.width, p_Request.length)
	local s_Logic = ReadySpawns.Prefab(p_Map, 'logic', ModePrefabs.SETUPS .. p_Options.setup, ReadySpawns.BOTH)
	p_Map.build.hasSpawnLinks = true
	Area(p_Map, 'area', s_Places.area, s_Logic, Id('CombatAreaGeometry'))
	p_Map:Set(s_Logic, p_Options.view, Transforms.Text(ReadySpawns.View(p_Map, ReadySpawns.BOTH, PrefabBuilder.MIDDLE)))
	local s_All = {}

	for l_Index, l_Team in ipairs(p_Options.teams) do
		p_Map:Set(s_Logic, l_Team.spawn, Transforms.Text(p_Map:At(s_Places.zones[l_Index].spawns[1])))
		s_All[l_Index] = { s_Logic, l_Team.spawns }
	end

	for l_Index, l_Zone in ipairs(s_Places.zones) do
		p_Map:Link(s_Logic, FRIEND_ZONES, p_Map:Shape('zone ' .. l_Index, l_Zone.corners))
		p_Map:Spawns(('zone %d spawn'):format(l_Index), l_Zone.spawns, s_All)
	end

	for _, l_Spawn in ipairs(ReadyPrefabs.SpawnsOf(p_Map)) do
		local s_Team = ModePrefabs.TeamOf(l_Spawn)
		local s_Links = s_Team == ModePrefabs.NEUTRAL and s_All or { s_All[ModePrefabs.TEAM_NUMBERS[s_Team]] }
		p_Map:Spawns(l_Spawn.id, { l_Spawn }, s_Links, s_Team)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Rush

-- In meters. Steps that are not played leave their stations where the prefab is.
local BELOW = 50

local SQUAD_RUSH = 842789575

---@param p_Team string 'us' for the attackers, 'ru' for the defenders
local function RushSpawner(p_Map, p_Logic, p_Name, p_Team, p_Stage, p_Spawns)
	local s_Active, s_Fields = ModePrefabs.STAGES[p_Stage].active[p_Team], ModePrefabs.SPAWNER[p_Team]
	local s_Bases, s_Protected = {}, nil

	for _, l_Object in ipairs(p_Map.build.ready) do
		if l_Object.type == 'base' and RushRules.ActiveField(l_Object) == s_Active then
			table.insert(s_Bases, l_Object)
			s_Protected = s_Protected or l_Object.v.protect and l_Object or nil
		end
	end

	local s_Spawner = ReadySpawns.Prefab(p_Map, p_Name, ModePrefabs.SETUPS .. 'rush_mainspawner_for_v3_prefab', ReadySpawns.BOTH,
		{ set = s_Protected, at = p_Spawns[1] })
	local s_Gate = p_Map:Add(p_Name .. ' active', { ['$type'] = 'SyncedBoolEntityData' })
	p_Map:Feed(p_Logic, s_Active, s_Gate, Id('In'))
	p_Map:Feed(s_Gate, Id('Out'), s_Spawner, s_Fields.enabled)

	for _, l_Team in ipairs(TEAMS) do
		p_Map:Set(s_Spawner, ModePrefabs.SPAWNER[l_Team].view, Transforms.Text(ReadySpawns.View(p_Map, l_Team, p_Spawns[1])))
	end

	-- The spawner takes the same fields as the logic for its first stage.
	for _, l_Field in ipairs(ModePrefabs.STAGES[1].icons) do
		p_Map:Set(s_Spawner, l_Field, Transforms.Text(Transforms.New(0, ModePrefabs.ICON_HEIGHT, 0, 0)))
	end

	p_Map:Spawns(p_Name .. ' spawn', p_Spawns, { { s_Spawner, s_Fields.spawns } })

	for _, l_Base in ipairs(s_Bases) do
		p_Map:Spawns(l_Base.id, ReadyPrefabs.SpawnsOf(p_Map, l_Base.id), { { s_Spawner, s_Fields.spawns } }, ModePrefabs.TeamOf(l_Base))
		ReadyPrefabs.LinkVehicles(p_Map, l_Base.id, s_Spawner)
	end
end

local function Rush(p_Map, p_Request, p_Options)
	RushRules.Check(p_Map.build.ready, p_Options.isSquad, 0, true)
	local s_Stations = RushRules.Stations(p_Map.build.ready)
	local s_Places = NewMapPlaces.WithStages(p_Request.width, p_Request.length,
		#s_Stations > 0 and RushRules.LastStage(s_Stations) or p_Options.stages)
	p_Map.build.isRush = true

	local s_Logic = p_Map:Prefab('logic', ModePrefabs.SETUPS .. 'full_rush_level_v3', PrefabBuilder.MIDDLE, -BELOW)
	p_Map:Set(s_Logic, Id('BaseCount'), Int(#s_Places.stages))
	p_Map:Set(s_Logic, ModePrefabs.TICKETS_ATTACKERS, Int(Score(p_Map, p_Options.isSquad and 'lives2' or 'lives', p_Options.lives)))
	p_Map:Set(s_Logic, ModePrefabs.ARM_TIME, Float(p_Options.isSquad and 5 or 2.5))

	if p_Options.isSquad then
		local s_IsSquad = p_Map:Add('squad rush', { ['$type'] = 'BoolEntityData', Realm = 'Realm_ClientAndServer', DefaultValue = true })
		p_Map:Feed(s_IsSquad, Id('Value'), s_Logic, SQUAD_RUSH)
	end

	---The place of a station in the logic, which stands below the ground.
	local function InLogic(p_Place)
		local s_At = p_Map:At(p_Place)
		s_At.trans.y = s_At.trans.y - (p_Map.ground - BELOW)

		return Transforms.Text(s_At)
	end

	for _, l_Station in ipairs(s_Stations) do
		p_Map:Set(s_Logic, l_Station.field, InLogic(l_Station.object))
		p_Map:StationOutputs(l_Station.object, s_Logic)
	end

	for l_Stage, l_Places in ipairs(s_Places.stages) do
		local s_Name, s_Fields = 'stage ' .. l_Stage, ModePrefabs.STAGES[l_Stage]

		if #s_Stations == 0 then
			for _, l_Letter in ipairs({ 'A', 'B' }) do
				local s_Place = l_Places.stations[l_Letter]
				p_Map:Set(s_Logic, s_Fields.stations[l_Letter], InLogic(s_Place),
					p_Map:Group(('%s station %s'):format(s_Name, l_Letter), s_Place, function() end))
			end
		end

		for _, l_Side in ipairs({ { 'us', 'attackers' }, { 'ru', 'defenders' } }) do
			Area(p_Map, ('%s %s area'):format(s_Name, l_Side[2]), s_Places.area, s_Logic, s_Fields.areas[l_Side[1]])
		end

		RushSpawner(p_Map, s_Logic, s_Name .. ' attackers', 'us', l_Stage, l_Places.us)
		RushSpawner(p_Map, s_Logic, s_Name .. ' defenders', 'ru', l_Stage, l_Places.ru)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Capture the Flag. Its logic and the prefabs of its flags are from the expansion that has the mode.

local CAPTURES = -989936236
local ROUND_TIME = -1887631159

-- The fields and events of the logic for the flag of each team, and those of the prefab of a flag for the same.
--   carrier             the transform of the player who carries the flag
--   home, now           the places of the flag in its base and where it is
--   taken               a player takes the flag
--   carried             the logic knows the carrier
--   captured            the carrier brought the flag to the other base
--   killed, left        the carrier died or left the game, and drops the flag
--   entered             somebody enters the area of the base
--   enteredWithoutFlag  somebody enters it while the flag is away
--   noSquadSpawn        the area around the base where nobody spawns at a squad member
local FLAG_LOGIC = {
	us = {
		carrier = 630047623, home = -976951632, now = 1147285225, taken = -1917953078, carried = -755148629, captured = 2065311536,
		killed = -199583127, left = 17868616, returned = -819020687, entered = -516790446, enteredWithoutFlag = -1792580511,
		noSquadSpawn = -1656231491
	},
	ru = {
		carrier = -1124265884, home = -718953965, now = 1021083082, taken = -1550566455, carried = -268461912, captured = 1332957811,
		killed = -1474911638, left = 1720745323, returned = 1658362802, entered = 535387281, enteredWithoutFlag = -678193502,
		noSquadSpawn = -1656231490
	}
}
local FLAG = {
	carrier = 1015636629, home = -1224218045, now = 1750810138, taken = 2071203444, carried = -818852299, dropped = 1751632697,
	entered = 403811572, enteredWithoutFlag = 332644057
}

-- In meters from the flag to the sides of its area without squad spawns.
local NO_SQUAD_SPAWN = 12

---The first object of a type and team.
local function Find(p_Map, p_Type, p_Team)
	for _, l_Object in ipairs(p_Map.build.ready) do
		if l_Object.type == p_Type and l_Object.v.team == p_Team then
			return l_Object
		end
	end
end

---The flag of a team with its spawns and vehicles, connected as in the levels of the game that have the mode.
local function FlagBase(p_Map, p_Logic, p_Team, p_Start)
	local s_Flag, s_Base = Find(p_Map, 'ctf', p_Team), Find(p_Map, 'base', p_Team)
	local s_At = s_Flag or p_Start.at
	local s_Spawns = s_Base == nil and p_Start.spawns or ReadyPrefabs.SpawnsOf(p_Map, s_Base.id)
	local s_Links = FLAG_LOGIC[p_Team]

	local s_Owner = ReadySpawns.Prefab(p_Map, 'flag ' .. p_Team, ('xp5/gameplay/ctf_%s_base'):format(p_Team), p_Team,
		{ set = s_Base, at = s_At, spawner = ('xp5/gameplay/capturepointprefab_hq_%s_ctf'):format(p_Team) })
	p_Map:Set(s_Owner, ModePrefabs.BASE_VIEW, Transforms.Text(ReadySpawns.View(p_Map, p_Team, s_Spawns[1] or s_At)))
	p_Map:Spawns('spawn ' .. p_Team, s_Spawns, { { s_Owner, ModePrefabs.BASE_SPAWNS } }, ModePrefabs.TEAMS[p_Team])

	-- The prefab has no link for vehicles, so they stand alone.
	if s_Base ~= nil then
		ReadyPrefabs.Vehicles(p_Map, s_Base.id)
	end

	local s_Corners = {}

	for l_Index, l_Corner in ipairs({ { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } }) do
		s_Corners[l_Index] = { s_At.x + l_Corner[1] * NO_SQUAD_SPAWN, s_At.z + l_Corner[2] * NO_SQUAD_SPAWN }
	end

	p_Map:Link(p_Logic, s_Links.noSquadSpawn, p_Map:Shape('no squad spawn ' .. p_Team, s_Corners))

	p_Map:Feed(p_Logic, s_Links.carrier, s_Owner, FLAG.carrier)
	p_Map:Feed(s_Owner, FLAG.home, p_Logic, s_Links.home)
	p_Map:Feed(s_Owner, FLAG.now, p_Logic, s_Links.now)

	local function ToFlag(p_Event, p_Action, p_Side)
		p_Map:Connect({ source = p_Logic, event = p_Event }, s_Owner, p_Action, p_Side)
	end

	local function ToLogic(p_Event, p_Action, p_Side)
		p_Map:Connect({ source = s_Owner, event = p_Event }, p_Logic, p_Action, p_Side)
	end

	ToFlag(Id('OnRoundStarts'), Id('OnRoundStarts'))
	ToFlag(s_Links.carried, FLAG.carried)
	ToFlag(s_Links.captured, Id('OnSameTrackedPlayer'), PrefabBuilder.TO_BOTH)
	ToFlag(s_Links.killed, FLAG.dropped, PrefabBuilder.TO_BOTH)
	ToFlag(s_Links.left, FLAG.dropped, PrefabBuilder.TO_BOTH)
	ToLogic(FLAG.taken, s_Links.taken, PrefabBuilder.TO_BOTH)
	ToLogic(Id('FlagReturned'), s_Links.returned)
	ToLogic(FLAG.entered, s_Links.entered, PrefabBuilder.TO_NETWORKED)
	ToLogic(FLAG.enteredWithoutFlag, s_Links.enteredWithoutFlag)
end

local function CaptureTheFlag(p_Map, p_Request)
	local s_Places = NewMapPlaces.WithFlags(p_Request.width, p_Request.length, 0)
	p_Map.build.isCaptureTheFlag = true
	local s_Logic = p_Map:Prefab('logic', ModePrefabs.SETUPS .. 'full_ctf_prototype')
	TeamAreas(p_Map, s_Places.area, s_Logic)
	p_Map:Set(s_Logic, CAPTURES, Int(Score(p_Map, 'captures', 3)))
	p_Map:Set(s_Logic, ROUND_TIME, Float(60 * Score(p_Map, 'minutes', 20)))

	for _, l_Team in ipairs(TEAMS) do
		FlagBase(p_Map, s_Logic, l_Team, s_Places.bases[l_Team])
	end
end

-- ---------------------------------------------------------------------------------------------
-- All modes

-- The fields for the camera that all teams share.
local TEAM_VIEW, SQUAD_VIEW = -953859148, 2102295583

-- What each mode has at the start. fill makes its sub-world, and areas is the prefab of the game with its combat areas.
local MODES = {
	ConquestLarge0 = {
		fill = Conquest, areas = 'gameplay/gamemodes/conquest', teams = 'conquestteamslarge', flags = 5, tickets = 300
	},
	ConquestSmall0 = {
		fill = Conquest, areas = 'gameplay/gamemodes/conquest', teams = 'conquestteamssmall', flags = 3, tickets = 250
	},
	TeamDeathMatch0 = {
		fill = Deathmatch, areas = 'gameplay/gamemodes/deathmatch', setup = 'full_teamdeathmatch', view = TEAM_VIEW, teams = TWO_TEAMS
	},
	GunMaster0 = {
		fill = Deathmatch, areas = 'gameplay/gamemodes/deathmatch', setup = 'full_gunmaster', view = TEAM_VIEW, teams = TWO_TEAMS
	},
	SquadDeathMatch0 = {
		fill = Deathmatch, areas = 'gameplay/gamemodes/deathmatch', setup = 'full_squaddeathmatch_novehicles', view = SQUAD_VIEW,
		teams = FOUR_SQUADS
	},
	RushLarge0 = { fill = Rush, areas = ModePrefabs.COMPONENTS .. 'base_rush', stages = 4, lives = 75 },
	SquadRush0 = { fill = Rush, areas = ModePrefabs.COMPONENTS .. 'base_rush', stages = 2, lives = 20, isSquad = true },
	CaptureTheFlag0 = { fill = CaptureTheFlag, areas = 'xp5/gameplay/gamemodes/sng_2teams' }
}

local function ModeOf(p_Mode)
	return MODES[p_Mode] or error({ problem = 'A new map can\'t have the game mode ' .. p_Mode .. ' yet.' }, 0)
end

---The prefab of the game with the combat areas of a mode.
function NewMapModes.AreaPrefab(p_Mode)
	return ModeOf(p_Mode).areas
end

---@param p_Game GamePartitions
---@param p_Request table { id, name, width, length }. id is that of the map, and name the one of the sub-world.
---@param p_Mode string
---@param p_Objects table[] the ready-made objects of the mode
---@param p_Borders ModeBorders those of the mode
---@return table[] partitions the first one is the sub-world
function NewMapModes.Build(p_Game, p_Request, p_Mode, p_Objects, p_Borders)
	local s_Mode = ModeOf(p_Mode)
	ReadyPrefabs.Load(p_Game, p_Objects)

	local s_Build = {
		game = p_Game, seed = p_Request.id .. '/' .. p_Mode, name = p_Request.name, ready = p_Objects, partitions = {}, borders = p_Borders,
		flags = ReadyPrefabs.FlagsOf(p_Objects)
	}
	local s_Map = PrefabBuilder.SubWorld(s_Build, NewMapModes.GROUND)
	s_Mode.fill(s_Map, p_Request, s_Mode)
	ReadyPrefabs.Place(s_Map)
	s_Map:Connections()

	local s_World, s_Objects = s_Map:Finish()

	return { s_World, s_Objects, table.unpack(s_Build.partitions) }
end

return NewMapModes
