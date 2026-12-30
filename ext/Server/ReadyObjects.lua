---@class ReadyObjects
---The ready-made objects of the project, such as a spawn, a flag or a lamp. The editor only shows their symbols. A build
---places them in the level: Rime makes prefabs of them, and edits of the level's own data.
---
---An object is { id, type, name, parent, modes, v, x, y, z, rot, points, links, waterId }. v has the settings that
---ReadyDefinitions.ts of the page lists. rot is the direction in degrees from 0 to 360, and 0 looks along z. points has the
---corners { x, z } of a border or a flag. A spawn, vehicle or gun of a flag or base has its id as parent, and moves and goes
---with it. links has { output, target, action, delay } with the target id and delay in seconds.
---waterId is the water of LevelWater that a water object made.
ReadyObjects = class 'ReadyObjects'

local AssetFactory = require '__shared/Modules/AssetFactory'
local BuildLevel = require 'BuildLevel'
local ASSETS = require 'ReadyAssets'
local EbxEdits = require '__shared/EbxEdits'

-- The settings that a new object starts with.
local DEFAULTS = {
	spawn = { team = 'any', enabled = true },
	vehicle = { vehicle = 't90', team = 'any', delay = 60, first = 0, same = 1, round = 0, empty = 10, near = 20, enemy = 30 },
	gun = { gun = 'kornet', team = 'any', delay = 30, first = 0 },
	flag = {
		team = 'any', shape = 'circle', radius = 15, take = 20, lose = 20, need = 1, extra = 34, count = 4,
		empty = true, value = 1, icon = 50
	},
	base = { team = 'us', stage = '1', enemies = true, time = 10, radius = 40 },
	station = { stage = '1', letter = 'A', arm = 2.5, defuse = 5 },
	ctf = { team = 'us' },
	score = { us = 300, ru = 250, lives = 75, lives2 = 20, kills = 100, kills2 = 50, captures = 3, minutes = 20 },
	border = { team = 'any', stage = '1', time = 10, height = 0 },
	water = {},
	sound = { sound = 'hum', auto = true },
	fire = { effect = 'smoke', size = 'm', hurts = false, auto = true },
	lamp = { kind = 'point', color = { 0.95, 0.84, 0.57 }, bright = 3, radius = 4, angle = 60, shadow = false, enabled = true },
	ladder = { style = 'l2', height = '5' },
	trigger = {
		shape = 'box', radius = 4, w = 5, d = 5, h = 5, who = 'players', team = 'any', often = 'always', enabled = true
	},
	damage = {
		shape = 'box', radius = 4, w = 5, d = 5, h = 3, kill = false, dps = 20, vehicles = true, after = 2, enabled = true
	},
	switch = {
		label = 'Open the gate', hold = 0, radius = 1.5, team = 'any', often = 'always', enabled = true
	},
	door = { door = 'wire', opens = 'near', radius = 3, close = 5 },
	zone = { room = 'store', w = 10, d = 8, h = 4, fade = 2, gain = -12 },
	fog = { look = 'mist', from = 20, to = 250, w = 60, d = 60, h = 40, fade = 2 },
	camera = { use = 'link', fov = 55, time = 5 },
	target = { again = true, delay = 3 },
	explosive = {
		prop = 'barrel', health = 100, explodes = true, blast = 100, radius = 7, inner = 3
	},
	pickup = { kind = 'ammo', refill = 10, radius = 1.7, again = 15, reach = 2.5, marker = true }
}

-- Spawn protection.
for _, l_Type in ipairs({ 'flag', 'base', 'score' }) do
	local s_Values = DEFAULTS[l_Type]
	s_Values.protect = false
	s_Values.enemy = 20
	s_Values.deaths = 3
	s_Values.deathTime = 30
	s_Values.allTeams = false
end

-- What each type can start, and what a connection can make it do. ReadyDefinitions.ts has the texts.
local OUTPUTS = {
	station = { 'armed', 'defused', 'destroyed' },
	vehicle = { 'entered' }, gun = { 'entered' }, flag = { 'taken', 'lost' },
	trigger = { 'enter', 'leave' }, switch = { 'use' }, door = { 'open' },
	target = { 'fall' }, explosive = { 'break' }
}

local ACTIONS = {
	vehicle = { 'spawn', 'on', 'off' }, gun = { 'spawn', 'on', 'off' }, flag = { 'on', 'off' },
	sound = { 'start', 'stop' }, fire = { 'start', 'stop' }, lamp = { 'on', 'off' },
	trigger = { 'on', 'off' }, damage = { 'on', 'off' }, switch = { 'on', 'off' }, door = { 'open', 'close' },
	target = { 'stand' }, camera = { 'show', 'back' }, explosive = { 'explode' }
}

local NAMES = {
	spawn = 'Soldier spawn',
	vehicle = 'Vehicle spawner',
	gun = 'Fixed gun',
	score = 'Score rule',
	border = 'Border',
	water = 'Water',
	sound = 'Sound',
	fire = 'Smoke or fire',
	lamp = 'Lamp',
	ladder = 'Ladder',
	trigger = 'Area trigger',
	damage = 'Damage zone',
	switch = 'Use switch',
	door = 'Door',
	zone = 'Sound zone',
	fog = 'Fog zone',
	camera = 'Camera',
	target = 'Target',
	explosive = 'Explosive prop',
	pickup = 'Ammo and weapon pickup'
}

local COMPONENTS = 'gameplay/level_setups/components/'

-- The assets that a setting chooses. The names of ladders and of some effects go on with their height or size.
local CHOICES = {
	prop = {
		barrel = 'objects/oilbarrel_01/oilbarrel_01',
		gas = 'props/streetprops/propanetube_02/propanetube_02',
		tank = 'objects/fueltank_01/fueltank_01',
		crate = 'objects/crate_01/crate_01'
	},
	kind = {
		ammo = 'gameplay/gamemodes/xp4/scavenger_ammocrate',
		t1 = 'gameplay/gamemodes/xp4/scavengerweaponpickup_tier1',
		t2 = 'gameplay/gamemodes/xp4/scavengerweaponpickup_tier2',
		t3 = 'gameplay/gamemodes/xp4/scavengerweaponpickup_tier3'
	},
	door = {
		wire = 'levels/mp_012/props/shoothouse/shoothousewiredoor',
		gate = 'objects/subwaygate_01/subwaygate_nongroupable_autogen',
		narrow = 'objects/subwaygate_01/subwaygatenarrow'
	},
	room = {
		store = 'sound/levels/shared/object_interiors/shared_ambients_object_int_securitybooth_01',
		house = 'sound/levels/shared/object_interiors/shared_ambients_object_int_mehouse_01_garage_01',
		office = 'sound/levels/shared/object_interiors/shared_ambients_object_int_officeannex_01',
		warehouse = 'sound/levels/shared/object_interiors/shared_ambients_object_int_warehouse_02',
		container = 'sound/levels/shared/object_interiors/shared_ambients_object_int_container03_open_01'
	},
	vehicle = {
		t90 = 'vehicles/t90/t90',
		m1 = 'vehicles/m1a2/m1abrams',
		bmp = 'vehicles/bmp2/bmp2',
		lav = 'vehicles/lav25/lav25',
		quad = 'vehicles/xp3/quadbike/quadbike',
		vdv = 'vehicles/vdv_buggy/vdv_buggy',
		growler = 'vehicles/growleritv/growleritv',
		ah1z = 'vehicles/ah1z/ah1z',
		mi28 = 'vehicles/mi28/mi28'
	},
	gun = {
		kornet = 'vehicles/kornet/kornet',
		tow = 'vehicles/tow2/tow2',
		cram = 'vehicles/centurion_c-ram/centurion_c-ram',
		pantsir = 'vehicles/pantsir/pantsir-s1'
	},
	sound = {
		alarm = 'sound/gamesounds/gamemode/rush_alarm_01',
		hum = 'sound/levels/shared/props/machinehums/shared_ambients_object_machine_objective_01',
		lighthum = 'sound/levels/shared/props/lights/shared_ambients_objects_light_hum_01',
		aircon = 'sound/levels/shared/props/aircon/shared_ambients_objects_aircon_01_01',
		drip = 'sound/levels/shared/rain/shared_ambients_spot_waterdrip_floor_05',
		fire = 'sound/levels/mp11/ambients/mp11_afx_fire_disaster_01',
		wreck = 'sound/levels/xp3_shield/sfx/xp3_ambients_spot_burningwreck_01',
		radar = 'sound/objects/military/radardish_rotating'
	},
	effect = {
		smoke = 'fx/ambient/warfare/battlesmoke/fx_waramb_battlesmoke_',
		fire = 'fx/ambient/generic/firesmoke/fire/generic/fx_amb_generic_fire_',
		area = 'fx/ambient/generic/firesmoke/fire/generic/fx_amb_generic_fire_area_s_01',
		dust = 'fx/ambient/levelspecific/mp_013/fx_amb_mp_013_wind_sand_slow_m_01'
	},
	ladder = {
		l2 = 'objects/ladder_02/ladder02_',
		l3 = 'objects/ladder_03/ladder_03_',
		l4 = 'objects/ladder_04/ladder_04_',
		l4xp = 'xp_raw/props/ladder_04/ladder_04_'
	}
}

-- New ones belong to the open game mode only, all others to every mode of the map.
local ONE_MODE = { spawn = true, vehicle = true, gun = true, flag = true, base = true, station = true, ctf = true, score = true }
-- What a flag or base can have.
local CAN_JOIN = { spawn = true, vehicle = true, gun = true }

local TEAMS = { [TeamId.Team1] = 'us', [TeamId.Team2] = 'ru' }

-- Meters to a flag or base that a new object joins, and to the selected one.
local JOIN_DISTANCE = 40
local JOIN_DISTANCE_SELECTED = 70

local SPAWNS = 8
-- Between two spawns of a set, and of the first one, in degrees.
local SPAWN_STEP = 45
local SPAWN_START = 20
local BASE_SPAWN_DISTANCE = 9
-- Meters between two spawns of a set.
local SPAWN_GAP = 1.5
local SPAWN_FLAGS = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms

-- The field of a Rush sub-world for the number of its stages.
local BASE_COUNT = AssetFactory.NameHash('BaseCount')

local NO_STATION = 'All stations in use.'
local NO_TEAM = 'Both teams have a flag.'
local NO_LETTER = 'A map has seven flags at most.'
local CHANGED = 'Someone else changed these objects.'

function ReadyObjects:__init()
	self.m_Objects = {}

	GameplayEdits:AddOp('readyObjects', function() return self:Read() end, true)
	GameplayEdits:AddOp('readyMode', function(_, p_Args, p_Player) return self:OpenMode(p_Args.mode, p_Player) end, true)
	GameplayEdits:AddOp('editReadyObject', function(_, p_Args) return self:Edit(p_Args) end)
	GameplayEdits:AddOp('restoreReadyObjects', function(_, p_Args) return self:Replace(p_Args.before, p_Args.after) end)

	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
end

---The objects of the last level go. Those of a project come a moment later (ProjectManager:RestoreOntoLevel).
function ReadyObjects:OnLevelLoaded()
	self.m_LevelStages = nil
	self.m_Objects = {}
end

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function Copy(p_Value)
	if type(p_Value) ~= 'table' then
		return p_Value
	end

	local s_Copy = {}

	for l_Key, l_Value in pairs(p_Value) do
		s_Copy[l_Key] = Copy(l_Value)
	end

	return s_Copy
end

local function Has(p_List, p_Value)
	for _, l_Value in ipairs(p_List) do
		if l_Value == p_Value then
			return true
		end
	end

	return false
end

local function Find(p_List, p_Id)
	for _, l_Item in ipairs(p_List) do
		if l_Item.id == p_Id then
			return l_Item
		end
	end

	return nil
end

local function ById(p_Objects)
	local s_ById = {}

	for _, l_Object in ipairs(p_Objects) do
		s_ById[l_Object.id] = l_Object
	end

	return s_ById
end

local function IsRush(p_Mode)
	return p_Mode == 'RushLarge0' or p_Mode == 'SquadRush0'
end

local function IsCtf()
	return ProjectManager.m_GameMode == 'CaptureTheFlag0'
end

local function IsInMode(p_Object)
	return Has(p_Object.modes, ProjectManager.m_GameMode)
end

local function HasSet(p_Object)
	return p_Object.type == 'flag' or p_Object.type == 'base'
end

---Whether a camera is the view of a team on the spawn screen.
local function IsDeploymentCamera(p_Object)
	return p_Object.type == 'camera' and p_Object.v.use ~= 'link'
end

---The game modes of the map.
local function Modes()
	if MapProject:IsLoaded() then
		return MapProject.m_Map.modes
	end

	local s_Modes = {}
	-- Nil for a map that a mod brings.
	local s_Map = Maps[ProjectManager.m_MapName]

	if s_Map == nil then
		return { ProjectManager.m_GameMode }
	end

	for _, l_Mode in ipairs(s_Map.GameModes) do
		table.insert(s_Modes, l_Mode.GameModeName)
	end

	return s_Modes
end

---Whether an object is in all of these modes and has to be in a new one too. A new spawn, vehicle or gun has just the open
---mode, so on a map with one mode that does not mean all modes.
local function IsForAllModes(p_Object, p_Modes)
	if ONE_MODE[p_Object.type] and (not CAN_JOIN[p_Object.type] or p_Object.parent ~= nil or #p_Modes == 1) then
		return false
	end

	for _, l_Mode in ipairs(p_Modes) do
		if not Has(p_Object.modes, l_Mode) then
			return false
		end
	end

	return true
end

---Gives the new modes of a map to the objects that are in all of its old ones.
function ReadyObjects:ChangeModes(p_Old, p_New)
	local s_Objects = Copy(self.m_Objects)

	for _, l_Object in ipairs(s_Objects) do
		if IsForAllModes(l_Object, p_Old) then
			for _, l_Mode in ipairs(p_New) do
				if not Has(l_Object.modes, l_Mode) then
					table.insert(l_Object.modes, l_Mode)
				end
			end
		end
	end

	self.m_Objects = s_Objects
end

---The name of the asset that an object uses, or nil.
local function AssetOf(p_Type, p_Values)
	if p_Type == 'target' then
		return 'levels/mp_012/props/targets/poppertarget_figure'
	elseif p_Type == 'explosive' then
		return CHOICES.prop[p_Values.prop]
	elseif p_Type == 'pickup' then
		return CHOICES.kind[p_Values.kind]
	elseif p_Type == 'zone' then
		return CHOICES.room[p_Values.room]
	elseif p_Type == 'flag' then
		return COMPONENTS .. 'capturepointprefabflagpole'
	elseif p_Type == 'base' then
		return COMPONENTS .. 'capturepointprefab_hq_' .. p_Values.team .. '_xp'
	elseif p_Type == 'ladder' then
		return CHOICES.ladder[p_Values.style] .. p_Values.height .. (p_Values.style == 'l4xp' and 'm_xp' or 'm')
	elseif p_Type == 'fire' then
		local s_Name = CHOICES.effect[p_Values.effect]

		if p_Values.effect == 'smoke' then
			return s_Name .. p_Values.size
		elseif p_Values.effect == 'fire' then
			return s_Name .. p_Values.size .. '_01'
		end

		return s_Name
	end

	return CHOICES[p_Type] and CHOICES[p_Type][p_Values[p_Type]]
end

---The assets whose pictures the page shows.
local function Pictures()
	local s_Pictures = {}

	for l_Type, l_Values in pairs(DEFAULTS) do
		s_Pictures[l_Type] = AssetOf(l_Type, l_Values)
	end

	s_Pictures.flag = COMPONENTS .. 'capturepointprefab_a'

	return s_Pictures
end

---A direction from 0 to under 360 degrees, with two decimals.
local function Direction(p_Degrees)
	return math.floor(p_Degrees * 100 + 0.5) % 36000 / 100
end

-- ---------------------------------------------------------------------------------------------
-- What the page shows

---The letters of the level's own flags, and the teams that have a base in the level.
local function LevelPoints()
	local s_Letters, s_Bases = {}, {}

	for _, l_Entity in ipairs(EntitiesOfType('ServerCapturePointEntity')) do
		local s_Point = CapturePointEntity(l_Entity)
		local s_Data = CapturePointEntityData(l_Entity.data)
		local s_Team = TEAMS[s_Point.team]

		if s_Data.capturableType == CapturableType.CTUnableToChangeTeam then
			if s_Team ~= nil then
				s_Bases[s_Team] = true
			end
		else
			local s_Letter = s_Point.name:upper():match('([A-G])$')

			if s_Letter ~= nil then
				s_Letters[s_Letter] = true
			end
		end
	end

	return s_Letters, s_Bases
end

---The first letter that no flag of the open mode has, or nil.
local function FreeLetter(p_Objects)
	local s_Used = LevelPoints()

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'flag' and IsInMode(l_Object) then
			s_Used[l_Object.v.letter] = true
		end
	end

	for l_Letter in ('ABCDEFG'):gmatch('.') do
		if not s_Used[l_Letter] then
			return l_Letter
		end
	end

	return nil
end

---The number of stages that the level itself has in the open mode, 0 for a new map.
local function StageCount()
	if not IsRush(ProjectManager.m_GameMode) or MapProject:IsLoaded() then
		return 0
	end

	local s_Worlds = { LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())) }

	for _, l_World in ipairs(s_Worlds) do
		for _, l_Child in ipairs(BuildLevel.SubWorldsIn(l_World)) do
			table.insert(s_Worlds, l_Child)

			for _, l_Field in ipairs(l_Child.descriptor and l_Child.descriptor.fields or {}) do
				if l_Field.id == BASE_COUNT then
					return tonumber(l_Field.value:match('^Int32 (%d+)$')) or 0
				end
			end
		end
	end

	return 0
end

---The same, without a search each time.
local function LevelStages()
	if ReadyObjects.m_LevelStages == nil then
		ReadyObjects.m_LevelStages = StageCount()
	end

	return ReadyObjects.m_LevelStages
end

---The first stage and letter that no station has in any of the modes, such as "5 A", or nil. Those after the last stage of
---the level come first.
local function FreeStation(p_Objects, p_Modes)
	local s_Used = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'station' then
			for _, l_Mode in ipairs(p_Modes) do
				if Has(l_Object.modes, l_Mode) then
					s_Used[l_Object.v.stage .. ' ' .. l_Object.v.letter] = true
				end
			end
		end
	end

	local s_Letters = Has(p_Modes, 'SquadRush0') and { 'A' } or { 'A', 'B' }

	for i = 1, 5 do
		local s_Stage = (LevelStages() + i - 1) % 5 + 1

		for _, l_Letter in ipairs(s_Letters) do
			local s_Name = s_Stage .. ' ' .. l_Letter

			if not s_Used[s_Name] then
				return s_Name
			end
		end
	end

	return nil
end

---Gives a station a free stage and letter.
---@return boolean whether there was one
local function AssignStation(p_Objects, p_Object)
	local s_Name = FreeStation(p_Objects, p_Object.modes)

	if s_Name == nil then
		return false
	end

	p_Object.v.stage, p_Object.v.letter = s_Name:match('(%d) (%a)')
	return true
end

---The team without a flag in Capture the Flag, or nil.
local function FreeTeam(p_Objects)
	local s_Used = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'ctf' and IsInMode(l_Object) then
			s_Used[l_Object.v.team] = true
		end
	end

	return not s_Used.us and 'us' or not s_Used.ru and 'ru' or nil
end

---The flag or base of the open mode that an object at this place joins: the nearest one, or the selected one also when it
---is farther away.
local function NearestSet(p_Objects, p_X, p_Z, p_Selected)
	local s_Nearest = nil
	local s_Distance = JOIN_DISTANCE

	for _, l_Object in ipairs(p_Objects) do
		if HasSet(l_Object) and IsInMode(l_Object) then
			local s_ToObject = math.sqrt((p_X - l_Object.x) ^ 2 + (p_Z - l_Object.z) ^ 2)

			if l_Object.id == p_Selected and s_ToObject < JOIN_DISTANCE_SELECTED then
				return l_Object
			elseif s_ToObject < s_Distance then
				s_Nearest = l_Object
				s_Distance = s_ToObject
			end
		end
	end

	return s_Nearest
end

---The flag or base for a spawn that has none: one near it, or else the first flag of the open mode.
local function SetForSpawn(p_Objects, p_Spawn)
	local s_Set = NearestSet(p_Objects, p_Spawn.x, p_Spawn.z)

	if s_Set ~= nil then
		return s_Set
	end

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'flag' and IsInMode(l_Object) then
			return l_Object
		end
	end

	return nil
end

local function SharesMode(p_Source, p_Target)
	for _, l_Mode in ipairs(p_Source.modes) do
		if Has(p_Target.modes, l_Mode) then
			return true
		end
	end

	return false
end

---Whether the teams have one view on the spawn screen of the open mode.
local function TeamsShareView()
	local s_Mode = ProjectManager.m_GameMode:lower()

	return s_Mode:find('deathmatch', 1, true) ~= nil or s_Mode == 'gunmaster0' or s_Mode == 'domination0' or s_Mode == 'scavenger0'
end

---What is wrong with the connections of an object, or nil.
---@return string|nil text, string|nil fix, string|nil action
local function LinkProblem(p_Object, p_ById)
	local s_HasTarget = false

	for _, l_Link in ipairs(p_Object.links or {}) do
		local s_Target = p_ById[l_Link.target]

		if s_Target == nil then
			return 'The connected object was deleted.', 'Remove', 'links'
		elseif not SharesMode(p_Object, s_Target) then
			return 'The connected object is not in the same game modes.', 'Remove', 'links'
		end

		s_HasTarget = s_HasTarget or IsInMode(s_Target)
	end

	if not s_HasTarget and (p_Object.type == 'trigger' or p_Object.type == 'switch') then
		return 'Nothing is connected in this mode.', 'Connect', 'connect'
	end
end

---What is missing of the two teams: p_None without both, else p_One with the name of the team.
local function MissingTeams(p_Missing, p_Us, p_Ru, p_None, p_One)
	if not p_Us and not p_Ru then
		table.insert(p_Missing, p_None)
	elseif not p_Us or not p_Ru then
		table.insert(p_Missing, p_One:format(p_Us and 'RU' or 'US'))
	end
end

---What is wrong with the stations of Rush, and what the added stages do not have.
---@param p_Add fun(p_Object: table|nil, p_Text: string, p_Fix: string|nil, p_Action: string|nil)
local function StageProblems(p_Objects, p_Add)
	local s_IsSquad = ProjectManager.m_GameMode == 'SquadRush0'
	-- Stations by stage and letter, the others by stage and team.
	local s_Stations, s_Bases, s_Borders = {}, {}, {}
	local s_LastStage = 0

	for _, l_Object in ipairs(p_Objects) do
		if IsInMode(l_Object) then
			if l_Object.type == 'base' then
				s_Bases[l_Object.v.stage .. l_Object.v.team] = true
			elseif l_Object.type == 'border' then
				s_Borders[l_Object.v.stage .. l_Object.v.team] = true
			elseif l_Object.type == 'station' then
				local s_Key = l_Object.v.stage .. ' ' .. l_Object.v.letter
				local s_Free = FreeStation(p_Objects, l_Object.modes)

				if s_IsSquad and l_Object.v.letter == 'B' then
					p_Add(l_Object, 'Squad Rush uses only A.', s_Free and 'Use ' .. s_Free, 'station')
				elseif s_Stations[s_Key] then
					p_Add(l_Object, 'Another station uses ' .. s_Key .. '.', s_Free and 'Use ' .. s_Free, 'station')
				end

				s_Stations[s_Key] = l_Object
				s_LastStage = math.max(s_LastStage, tonumber(l_Object.v.stage))
			end
		end
	end

	for l_Stage = LevelStages() + 1, s_LastStage do
		local s_A, s_B = s_Stations[l_Stage .. ' A'], s_Stations[l_Stage .. ' B']
		local s_Missing = {}

		if s_A == nil and s_B == nil then
			table.insert(s_Missing, 'a station')
		elseif s_A == nil then
			table.insert(s_Missing, 'station A')
		elseif s_B == nil and not s_IsSquad then
			table.insert(s_Missing, 'station B')
		end

		-- A new map brings bases and borders for each stage.
		if not MapProject:IsLoaded() then
			MissingTeams(s_Missing, s_Bases[l_Stage .. 'us'], s_Bases[l_Stage .. 'ru'],
				'a base with spawns for each team', 'a %s base with spawns')

			if not s_Borders[l_Stage .. 'any'] then
				MissingTeams(s_Missing, s_Borders[l_Stage .. 'us'], s_Borders[l_Stage .. 'ru'],
					'a border for each team', 'a border for %s')
			end
		end

		if #s_Missing > 0 then
			local s_Last = table.remove(s_Missing)
			local s_Others = #s_Missing > 0 and table.concat(s_Missing, ', ') .. ' and ' or ''
			p_Add(s_A or s_B, 'Stage ' .. l_Stage .. ' needs ' .. s_Others .. s_Last .. '.')
		end
	end
end

---What is wrong with the flags and bases of Capture the Flag.
---@param p_Add fun(p_Object: table, p_Text: string, p_Fix: string|nil, p_Action: string|nil)
local function TeamFlagProblems(p_Objects, p_Add)
	if not IsCtf() then
		return
	end

	local s_Flags, s_Bases = {}, {}
	local s_Free = FreeTeam(p_Objects)
	local s_HasTwo = false

	for _, l_Object in ipairs(p_Objects) do
		local s_Found = l_Object.type == 'ctf' and s_Flags or l_Object.type == 'base' and s_Bases or nil

		if s_Found ~= nil and IsInMode(l_Object) then
			local s_Team = l_Object.v.team

			if s_Found[s_Team] == nil then
				s_Found[s_Team] = l_Object
			elseif s_Found == s_Bases then
				p_Add(l_Object, s_Team:upper() .. ' already has a base.')
			else
				p_Add(l_Object, s_Team:upper() .. ' already has a flag.', s_Free and 'Use ' .. s_Free:upper(), 'team')
				s_HasTwo = true
			end
		end
	end

	local s_Only = s_Flags.us or s_Flags.ru

	if s_Only ~= nil and s_Free ~= nil and not s_HasTwo then
		p_Add(s_Only, s_Free:upper() .. ' has no flag.', 'Add flag', 'flag')
	end

	for _, l_Team in ipairs({ 'us', 'ru' }) do
		local s_Flag, s_Base = s_Flags[l_Team], s_Bases[l_Team]

		if s_Flag ~= nil and s_Base ~= nil and s_Base.v.enemies and
			math.sqrt((s_Flag.x - s_Base.x) ^ 2 + (s_Flag.z - s_Base.z) ^ 2) < s_Base.v.radius then
			p_Add(s_Base, 'Enemies cannot reach the ' .. l_Team:upper() .. ' flag.', 'Let them in', 'enemies')
		end
	end
end

---What does not work in the open mode: { id, text, fix, action }. fix is the text of the button that sends action, both are
---nil when the author has to repair it himself.
local function Problems(p_Objects)
	local s_Problems = {}
	local s_Letters, s_Bases = LevelPoints()
	local s_HasSpawns = {}
	local s_ById = ById(p_Objects)
	local s_HasFlag = false
	-- The deployment camera of each team, or of 'both'.
	local s_Cameras = {}

	local function Add(p_Object, p_Text, p_Fix, p_Action)
		table.insert(s_Problems, { id = p_Object and p_Object.id, text = p_Text, fix = p_Fix, action = p_Fix and p_Action })
	end

	local function CheckCamera(p_Object)
		local s_View = TeamsShareView() and 'both' or p_Object.v.use

		if s_Cameras[s_View] ~= nil then
			Add(p_Object, s_View == 'both' and 'Both teams share this view. Keep one deployment camera in this mode.' or
				'This team already has a deployment camera in this mode.')
		end

		s_Cameras[s_View] = p_Object

		-- The bases of these maps are one prefab for both teams, with one camera.
		local s_Map = ProjectManager.m_MapName
		local s_HasOldBases = not MapProject:IsLoaded() and (s_Map:match('^MP_') or s_Map:match('^XP1_')) and
			ProjectManager.m_GameMode:find('Conquest')
		local s_Us, s_Ru = s_Cameras.us, s_Cameras.ru

		if s_HasOldBases and s_Us ~= nil and s_Ru ~= nil and s_Us.v.fov ~= s_Ru.v.fov then
			Add(p_Object, 'Both teams share the field of view on this map.')
		end
	end

	for _, l_Object in ipairs(p_Objects) do
		if IsInMode(l_Object) then
			if l_Object.type == 'spawn' and l_Object.parent ~= nil and l_Object.v.enabled then
				s_HasSpawns[l_Object.parent] = true
			elseif l_Object.type == 'base' then
				s_Bases[l_Object.v.team] = true
			elseif l_Object.type == 'flag' then
				s_HasFlag = true
			end
		end
	end

	for _, l_Object in ipairs(p_Objects) do
		if IsInMode(l_Object) then
			local s_Set = Find(p_Objects, l_Object.parent)

			local s_Text, s_Fix, s_Action = LinkProblem(l_Object, s_ById)

			if s_Text ~= nil then
				Add(l_Object, s_Text, s_Fix, s_Action)
			end

			if IsDeploymentCamera(l_Object) then
				CheckCamera(l_Object)
			end

			if HasSet(l_Object) and not s_HasSpawns[l_Object.id] then
				Add(l_Object, 'Nobody can spawn at this ' .. l_Object.type .. '.', 'Add spawns', 'spawns')
			end

			if l_Object.type == 'flag' then
				local s_Letter = l_Object.v.letter

				if s_Letters[s_Letter] then
					local s_Free = FreeLetter(p_Objects)
					Add(l_Object, 'Another flag has the letter ' .. s_Letter .. '.', s_Free and 'Use ' .. s_Free, 'letter')
				end

				s_Letters[s_Letter] = true
			elseif s_Set ~= nil and not IsInMode(s_Set) then
				local s_CanLeave = #l_Object.modes > 1
				Add(l_Object, s_Set.name .. ' is not in this mode.', s_CanLeave and 'Take it out of this mode' or nil, 'mode')
			elseif l_Object.type == 'spawn' and s_Set == nil and (ProjectManager.m_GameMode:find('Conquest') or IsCtf()) then
				local s_New = SetForSpawn(p_Objects, l_Object)
				Add(l_Object, 'No flag or base uses this spawn.', s_New and 'Give it to ' .. s_New.name, 'parent')
			end
		end
	end

	StageProblems(p_Objects, Add)

	for _, l_Team in ipairs({ 'us', 'ru' }) do
		if s_HasFlag and not s_Bases[l_Team] then
			Add(nil, l_Team:upper() .. ' has no base.')
		end
	end

	TeamFlagProblems(p_Objects, Add)

	return s_Problems
end

function ReadyObjects:Read()
	local s_Modes = Modes()
	local s_ModeNames = {}
	local s_NextStation = ''

	if IsRush(ProjectManager.m_GameMode) then
		s_NextStation = FreeStation(self.m_Objects, { ProjectManager.m_GameMode }) or ''
	end

	for _, l_Mode in ipairs(s_Modes) do
		s_ModeNames[l_Mode] = GameModes[l_Mode] and GameModes[l_Mode].DisplayName or l_Mode
	end

	local s_Objects = {}

	for i, l_Object in ipairs(self.m_Objects) do
		s_Objects[i] = l_Object

		if IsDeploymentCamera(l_Object) and IsInMode(l_Object) and TeamsShareView() then
			s_Objects[i] = Copy(l_Object)
			s_Objects[i].hint = 'Both teams share this view in this mode.'
		elseif l_Object.type == 'station' and IsInMode(l_Object) and tonumber(l_Object.v.stage) <= LevelStages() then
			s_Objects[i] = Copy(l_Object)
			s_Objects[i].hint = 'Replaces station ' .. l_Object.v.stage .. ' ' .. l_Object.v.letter .. ' of this map.'
		end
	end

	return {
		mode = ProjectManager.m_GameMode,
		newMap = MapProject:IsLoaded(),
		modes = s_Modes,
		modeNames = s_ModeNames,
		objects = s_Objects,
		problems = Problems(self.m_Objects),
		nextStation = s_NextStation,
		nextLetter = FreeLetter(self.m_Objects) or '',
		pictures = Pictures()
	}
end

function ReadyObjects:Push()
	local s_Push = self:Read()
	s_Push.event = 'readyObjects'
	GameplayCatalog:Push(nil, s_Push)
end

---Saves the project and loads it in another game mode of its map.
function ReadyObjects:OpenMode(p_Mode, p_Player)
	local s_Header = ProjectManager.m_CurrentProjectHeader

	if s_Header == nil or s_Header.id == nil then
		return nil, 'Save the project before changing modes.'
	elseif not Has(Modes(), p_Mode) then
		return nil, 'Choose a mode of this map.'
	end

	local s_Ok, s_Error = ProjectManager:SaveProjectCoroutine(s_Header, p_Mode)

	if not s_Ok then
		return nil, s_Error
	elseif not ProjectManager:OnRequestProjectLoad(p_Player, ProjectManager.m_CurrentProjectHeader.id) then
		return nil, 'The map was saved. Open the project to load the mode.'
	end

	return {}
end

-- ---------------------------------------------------------------------------------------------
-- Changes. They work on a copy of the objects, which Edit then puts in place.

---A flag has the name of its letter and a base that of its team. All others, and further bases, get the next free number.
local function SetName(p_Objects, p_Object)
	if p_Object.type == 'flag' then
		p_Object.name = 'Flag ' .. p_Object.v.letter
		return
	elseif p_Object.type == 'station' then
		p_Object.name = 'Rush ' .. p_Object.v.stage .. ' ' .. p_Object.v.letter
		return
	elseif p_Object.type == 'ctf' then
		p_Object.name = p_Object.v.team:upper() .. ' flag'
		return
	end

	local s_Used = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object ~= p_Object and IsInMode(l_Object) then
			s_Used[l_Object.name] = true
		end
	end

	local s_Name = NAMES[p_Object.type]
	local s_Number = 1

	if p_Object.type == 'base' then
		local _, s_Bases = LevelPoints()
		s_Name = p_Object.v.team:upper() .. ' base'

		-- A new Conquest map gets a base of each team at build time.
		local s_HasBase = s_Bases[p_Object.v.team] or (MapProject:IsLoaded() and ProjectManager.m_GameMode:find('Conquest'))
		if not s_HasBase and not s_Used[s_Name] then
			p_Object.name = s_Name
			return
		end

		s_Number = 2
	end

	while s_Used[s_Name .. ' ' .. s_Number] do
		s_Number = s_Number + 1
	end

	p_Object.name = s_Name .. ' ' .. s_Number
end

---Adds an object with a new id and name.
local function Insert(p_Objects, p_Object)
	p_Object.id = tostring(MathUtils:RandomGuid()):lower()
	SetName(p_Objects, p_Object)
	table.insert(p_Objects, p_Object)

	return p_Object
end

---Gives an object to a flag or base, or to none.
local function Join(p_Object, p_Set)
	p_Object.parent = p_Set and p_Set.id

	if p_Set ~= nil then
		p_Object.modes = Copy(p_Set.modes)

		if p_Set.type == 'base' then
			p_Object.v.team = p_Set.v.team
		end
	end
end

---The height of the ground near p_Y where a soldier has room to stand, or nil.
local function SpawnGround(p_X, p_Y, p_Z)
	local s_Top = Vec3(p_X, p_Y + 2, p_Z)
	local s_Bottom = Vec3(p_X, p_Y - 10, p_Z)
	local s_Hit = RaycastManager:CollisionRaycast(s_Top, s_Bottom, 1, 0, SPAWN_FLAGS)[1]

	if s_Hit == nil or s_Hit.normal.y < 0.8 then
		return nil
	end

	local s_Feet = s_Hit.position
	local s_Head = s_Feet + Vec3(0, 1.9, 0)

	-- A ray that starts inside a wall can reach the ground underneath it.
	for _, l_Corner in ipairs({ { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
		local s_Start = s_Feet + Vec3(l_Corner[1] * 0.45, 0.2, l_Corner[2] * 0.45)

		if RaycastManager:CollisionRaycast(s_Start, s_Head, 1, 0, SPAWN_FLAGS)[1] then
			return nil
		end
	end

	return s_Feet.y
end

---Gives a flag or base spawns in a circle around it, fewer than SPAWNS when it has no room for all.
local function AddSpawns(p_Objects, p_Set)
	local s_Spawns = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'spawn' and l_Object.parent == p_Set.id then
			table.insert(s_Spawns, l_Object)
		end
	end

	local function Try(p_Degrees, p_Distance)
		local s_Angle = math.rad(p_Degrees)
		local s_X = p_Set.x + math.sin(s_Angle) * p_Distance
		local s_Z = p_Set.z + math.cos(s_Angle) * p_Distance

		for _, l_Spawn in ipairs(s_Spawns) do
			if (l_Spawn.x - s_X) ^ 2 + (l_Spawn.z - s_Z) ^ 2 < SPAWN_GAP ^ 2 then
				return false
			end
		end

		local s_Y = SpawnGround(s_X, p_Set.y, s_Z)

		if s_Y == nil then
			return false
		end

		local s_Spawn = { type = 'spawn', v = Copy(DEFAULTS.spawn), rot = Direction(p_Degrees), x = s_X, z = s_Z, y = s_Y }
		Join(s_Spawn, p_Set)
		Insert(p_Objects, s_Spawn)
		table.insert(s_Spawns, s_Spawn)

		return true
	end

	local s_Radius = p_Set.type == 'flag' and math.max(5, p_Set.v.radius * 0.72) or BASE_SPAWN_DISTANCE
	local s_Count = #s_Spawns + SPAWNS

	for i = 1, SPAWNS do
		local s_Degrees = p_Set.rot + SPAWN_START + i * SPAWN_STEP
		-- Every other one stands farther out.
		local s_Distance = s_Radius + i % 2 * 2.4

		for l_Attempt = 0, 24 do
			local s_Angle = s_Degrees + l_Attempt % 5 * 7
			local s_Range = s_Distance - math.floor(l_Attempt / 5) * 0.8

			if Try(s_Angle, s_Range) then
				break
			end
		end
	end

	-- When a whole sector is blocked, search the rest of the area once for all missing places.
	local s_Step = p_Set.v.radius / 8

	for l_Ring = 1, 8 do
		for l_Angle = 0, 345, 15 do
			if #s_Spawns == s_Count then
				return
			end

			Try(p_Set.rot + l_Angle + l_Ring * 7, l_Ring * s_Step)
		end
	end
end

---The flag of the other team, on the other side of the center of the map.
local function AddTeamFlag(p_Objects, p_Flag)
	local s_X, s_Z = -p_Flag.x, -p_Flag.z

	return Insert(p_Objects, { type = 'ctf', v = { team = FreeTeam(p_Objects) }, modes = Copy(p_Flag.modes),
		x = s_X, y = SpawnGround(s_X, p_Flag.y, s_Z) or p_Flag.y, z = s_Z, rot = Direction(p_Flag.rot + 180) })
end

---@return table|nil object, string|nil error
local function Place(p_Objects, p_Args)
	local s_Type = p_Args.type

	if DEFAULTS[s_Type] == nil then
		return nil, 'Choose an object to place.'
	elseif s_Type == 'score' or s_Type == 'water' then
		for _, l_Object in ipairs(p_Objects) do
			if l_Object.type == s_Type and IsInMode(l_Object) then
				return l_Object
			end
		end
	end

	local s_Object = { type = s_Type, v = Copy(DEFAULTS[s_Type]), x = p_Args.x or 0, y = p_Args.y or 0, z = p_Args.z or 0,
		rot = Direction(p_Args.rot or 0), modes = ONE_MODE[s_Type] and { ProjectManager.m_GameMode } or Copy(Modes()) }

	if s_Type == 'station' then
		if not IsRush(ProjectManager.m_GameMode) then
			return nil, 'Open Rush or Squad Rush to place a station.'
		elseif not AssignStation(p_Objects, s_Object) then
			return nil, NO_STATION
		end
	elseif s_Type == 'flag' then
		s_Object.v.letter = FreeLetter(p_Objects)

		if s_Object.v.letter == nil then
			return nil, NO_LETTER
		end
	elseif s_Type == 'ctf' then
		if not IsCtf() or not MapProject:IsLoaded() then
			return nil, 'Open Capture the Flag on a new map to place a flag.'
		end

		s_Object.v.team = FreeTeam(p_Objects)

		if s_Object.v.team == nil then
			return nil, NO_TEAM
		end
	elseif s_Type == 'base' then
		for _, l_Object in ipairs(p_Objects) do
			if l_Object.type == 'base' and l_Object.v.team == 'us' and IsInMode(l_Object) then
				s_Object.v.team = 'ru'
			end
		end

		-- The enemies have to reach the flag of the base.
		s_Object.v.enemies = not IsCtf()
	elseif s_Type == 'water' then
		s_Object.y = p_Args.y or LevelWater:FittingHeight()
		s_Object.v.height = s_Object.y
	elseif CAN_JOIN[s_Type] and p_Args.parent ~= '' then
		Join(s_Object, NearestSet(p_Objects, s_Object.x, s_Object.z, p_Args.parent))
	end

	for l_Key, l_Value in pairs(p_Args.v or {}) do
		s_Object.v[l_Key] = l_Value
	end

	if s_Type == 'border' or s_Type == 'flag' or s_Type == 'trigger' or s_Type == 'damage' then
		local s_Radius = s_Object.v.radius or 50
		s_Object.points = {}

		for _, l_Corner in ipairs({ { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } }) do
			table.insert(s_Object.points, { x = s_Object.x + l_Corner[1] * s_Radius, z = s_Object.z + l_Corner[2] * s_Radius })
		end
	end

	if s_Type == 'water' then
		s_Object.y = s_Object.v.height
	end

	Insert(p_Objects, s_Object)

	if HasSet(s_Object) then
		AddSpawns(p_Objects, s_Object)
	end

	return s_Object
end

---Moves and turns an object as p_From goes to p_To, both { x, y, z, rot }.
local function Move(p_Object, p_From, p_To)
	local s_Angle = math.rad(p_To.rot - p_From.rot)
	local s_Sin, s_Cos = math.sin(s_Angle), math.cos(s_Angle)

	local function MovePoint(p_Point)
		local s_X, s_Z = p_Point.x - p_From.x, p_Point.z - p_From.z
		p_Point.x = p_To.x + s_X * s_Cos + s_Z * s_Sin
		p_Point.z = p_To.z - s_X * s_Sin + s_Z * s_Cos
	end

	MovePoint(p_Object)
	p_Object.y = p_Object.y + p_To.y - p_From.y
	p_Object.rot = Direction(p_Object.rot + p_To.rot - p_From.rot)

	for _, l_Point in ipairs(p_Object.points or {}) do
		MovePoint(l_Point)
	end
end

---Moves an object with all that belongs to it. A coordinate that p_To does not have stays.
local function MoveSet(p_Objects, p_Object, p_To)
	local s_From = { x = p_Object.x, y = p_Object.y, z = p_Object.z, rot = p_Object.rot }
	local s_To = { x = p_To.x or s_From.x, y = p_To.y or s_From.y, z = p_To.z or s_From.z, rot = p_To.rot or s_From.rot }

	if s_To.x == s_From.x and s_To.y == s_From.y and s_To.z == s_From.z and s_To.rot == s_From.rot then
		return
	end

	for _, l_Object in ipairs(p_Objects) do
		if l_Object == p_Object or l_Object.parent == p_Object.id then
			Move(l_Object, s_From, s_To)

			if l_Object.type == 'spawn' and l_Object ~= p_Object then
				l_Object.y = SpawnGround(l_Object.x, s_To.y, l_Object.z) or l_Object.y
			end
		end
	end
end

---@return table|nil object, string|nil error
local function CopySet(p_Objects, p_Object, p_To)
	if p_Object.type == 'water' or p_Object.type == 'score' then
		return nil, 'There is only one ' .. NAMES[p_Object.type] .. '.'
	end

	local s_Copy = Copy(p_Object)

	if s_Copy.type == 'station' and not AssignStation(p_Objects, s_Copy) then
		return nil, NO_STATION
	elseif s_Copy.type == 'flag' then
		s_Copy.v.letter = FreeLetter(p_Objects)

		if s_Copy.v.letter == nil then
			return nil, NO_LETTER
		end
	elseif s_Copy.type == 'ctf' then
		s_Copy.v.team = FreeTeam(p_Objects)

		if s_Copy.v.team == nil then
			return nil, NO_TEAM
		end
	end

	Insert(p_Objects, s_Copy)

	-- By the id of the original.
	local s_Copies = { [p_Object.id] = s_Copy }

	for i = 1, #p_Objects do
		if p_Objects[i].parent == p_Object.id then
			local s_Member = Copy(p_Objects[i])
			s_Member.parent = s_Copy.id
			Insert(p_Objects, s_Member)
			s_Copies[p_Objects[i].id] = s_Member
		end
	end

	-- Connections inside the set stay inside the copy.
	for _, l_Copy in pairs(s_Copies) do
		for _, l_Link in ipairs(l_Copy.links or {}) do
			local s_Target = s_Copies[l_Link.target]
			l_Link.target = s_Target and s_Target.id or l_Link.target
		end
	end

	MoveSet(p_Objects, s_Copy, p_To)

	return s_Copy
end

---@return table|nil object, string|nil error
local function Change(p_Objects, p_Object, p_Args)
	local s_Values = p_Args.v or {}

	if p_Args.links ~= nil then
		for _, l_Link in ipairs(p_Args.links) do
			local s_Target = Find(p_Objects, l_Link.target)

			if s_Target == nil then
				return nil, 'Choose an object to connect.'
			elseif not Has(OUTPUTS[p_Object.type] or {}, l_Link.output) or not Has(ACTIONS[s_Target.type] or {}, l_Link.action) then
				return nil, 'Choose an output and an action.'
			elseif type(l_Link.delay) ~= 'number' or l_Link.delay < 0 then
				return nil, 'Choose a delay of zero seconds or more.'
			end
		end

		p_Object.links = #p_Args.links > 0 and p_Args.links or nil
	end

	if p_Args.modes ~= nil and #p_Args.modes == 0 then
		return nil, 'Choose at least one mode.'
	elseif p_Object.type == 'station' then
		if s_Values.stage ~= nil and not tostring(s_Values.stage):match('^[1-5]$') then
			return nil, 'Choose a stage from 1 to 5.'
		elseif s_Values.letter ~= nil and s_Values.letter ~= 'A' and s_Values.letter ~= 'B' then
			return nil, 'Choose A or B.'
		end

		for _, l_Key in ipairs({ 'arm', 'defuse' }) do
			local s_Time = s_Values[l_Key]

			if s_Time ~= nil and (type(s_Time) ~= 'number' or s_Time < 0.1 or s_Time > 60) then
				return nil, 'Choose a time from 0.1 to 60 seconds.'
			end
		end

		for _, l_Mode in ipairs(p_Args.modes or {}) do
			if not IsRush(l_Mode) then
				return nil, 'Choose Rush or Squad Rush.'
			end
		end
	elseif s_Values.letter ~= nil and not s_Values.letter:match('^[A-G]$') then
		return nil, 'Choose a letter from A to G.'
	elseif p_Object.type == 'score' and p_Args.modes ~= nil then
		for _, l_Object in ipairs(p_Objects) do
			for _, l_Mode in ipairs(p_Args.modes) do
				if l_Object.type == 'score' and l_Object ~= p_Object and Has(l_Object.modes, l_Mode) then
					return nil, 'That mode already has a score rule.'
				end
			end
		end
	end

	if p_Args.parent ~= nil then
		local s_Set = Find(p_Objects, p_Args.parent)

		if s_Set ~= nil and not HasSet(s_Set) then
			return nil, 'Choose a flag or a base.'
		end

		Join(p_Object, s_Set)
	end

	for l_Key, l_Value in pairs(s_Values) do
		p_Object.v[l_Key] = l_Value
	end

	MoveSet(p_Objects, p_Object, p_Args)
	p_Object.points = p_Args.points or p_Object.points
	p_Object.modes = p_Args.modes or p_Object.modes

	if p_Object.type == 'station' and (s_Values.stage ~= nil or s_Values.letter ~= nil) then
		SetName(p_Objects, p_Object)
	elseif (HasSet(p_Object) or p_Object.type == 'ctf') and (s_Values.letter ~= nil or s_Values.team ~= nil) then
		SetName(p_Objects, p_Object)
	elseif p_Object.type == 'water' then
		p_Object.v.height = s_Values.height or p_Object.y
		p_Object.y = p_Object.v.height
	end

	p_Object.name = p_Args.name or p_Object.name

	for _, l_Member in ipairs(p_Objects) do
		if l_Member.parent == p_Object.id then
			l_Member.modes = p_Args.modes and Copy(p_Args.modes) or l_Member.modes

			if p_Object.type == 'base' and s_Values.team ~= nil then
				l_Member.v.team = s_Values.team
			end
		end
	end

	return p_Object
end

---Repairs one of Problems.
---@return table|nil object, string|nil error
local function Fix(p_Objects, p_Object, p_Action)
	local s_IsProblem = false

	for _, l_Problem in ipairs(Problems(p_Objects)) do
		s_IsProblem = s_IsProblem or l_Problem.id == p_Object.id and l_Problem.action == p_Action
	end

	if not s_IsProblem then
		return nil, 'This problem has already changed.'
	elseif p_Action == 'spawns' then
		AddSpawns(p_Objects, p_Object)
	elseif p_Action == 'station' then
		AssignStation(p_Objects, p_Object)
		SetName(p_Objects, p_Object)
	elseif p_Action == 'team' then
		p_Object.v.team = FreeTeam(p_Objects)
		SetName(p_Objects, p_Object)
	elseif p_Action == 'flag' then
		return AddTeamFlag(p_Objects, p_Object)
	elseif p_Action == 'enemies' then
		p_Object.v.enemies = false
	elseif p_Action == 'letter' then
		p_Object.v.letter = FreeLetter(p_Objects)
		SetName(p_Objects, p_Object)
	elseif p_Action == 'parent' then
		Join(p_Object, SetForSpawn(p_Objects, p_Object))
	elseif p_Action == 'links' then
		for i = #p_Object.links, 1, -1 do
			local s_Target = Find(p_Objects, p_Object.links[i].target)

			if s_Target == nil or not SharesMode(p_Object, s_Target) then
				table.remove(p_Object.links, i)
			end
		end

		if #p_Object.links == 0 then
			p_Object.links = nil
		end
	elseif p_Action == 'mode' then
		for i, l_Mode in ipairs(p_Object.modes) do
			if l_Mode == ProjectManager.m_GameMode then
				table.remove(p_Object.modes, i)
				break
			end
		end
	end

	return p_Object
end

---@return table|nil object, string|nil error
local function Run(p_Objects, p_Args)
	if p_Args.action == 'place' then
		return Place(p_Objects, p_Args)
	end

	local s_Object = Find(p_Objects, p_Args.objectId)

	if s_Object == nil then
		return nil, 'Someone else removed this object.'
	elseif p_Args.action == 'edit' then
		return Change(p_Objects, s_Object, p_Args)
	elseif p_Args.action == 'copy' then
		return CopySet(p_Objects, s_Object, p_Args)
	elseif p_Args.action == 'fix' then
		return Fix(p_Objects, s_Object, p_Args.fix)
	elseif p_Args.action == 'spawns' then
		AddSpawns(p_Objects, s_Object)
	elseif p_Args.action == 'delete' then
		for i = #p_Objects, 1, -1 do
			if p_Objects[i] == s_Object or p_Objects[i].parent == s_Object.id then
				table.remove(p_Objects, i)
			end
		end
	else
		return nil, 'Choose what to change.'
	end

	return s_Object
end

---The objects of a list that another list does not have or has in another state.
local function Differing(p_Objects, p_Others)
	local s_Others = ById(p_Others)
	local s_Differing = {}

	for _, l_Object in ipairs(p_Objects) do
		if not EbxEdits.SameValue(l_Object, s_Others[l_Object.id]) then
			table.insert(s_Differing, l_Object)
		end
	end

	return s_Differing
end

local function WaterIn(p_Objects)
	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'water' then
			return l_Object
		end
	end

	return nil
end

---Takes over a height that the author sets in the Water window.
function ReadyObjects:SyncWater()
	local s_Object = WaterIn(self.m_Objects)
	local s_Water = s_Object and Find(LevelWater.m_State.waters, s_Object.waterId)

	if s_Water ~= nil and s_Water.height ~= s_Object.v.height then
		s_Object.v.height = s_Water.height
		s_Object.y = s_Water.height
		self:Push()
	end
end

---Gives the level the water of a changed object. The rest of the water stays as the author made it in the Water window, where
---he can have removed it too.
---@return table|nil result, string|nil error
local function SetWater(p_Before, p_After)
	local s_Id = (p_Before or p_After).waterId
	local s_Before = p_Before and Find(LevelWater.m_State.waters, s_Id)
	local s_After = nil

	if p_After ~= nil then
		s_After = Copy(s_Before or { id = s_Id, look = 'sea' })
		s_After.height = p_After.v.height
	elseif s_Before == nil then
		return {}
	end

	local s_Set, s_Error = LevelWater:OnSet({ before = s_Before, after = s_After })

	if s_Set ~= nil and p_After ~= nil then
		p_After.waterId = s_Set.after.id
	end

	return s_Set, s_Error
end

---Puts changed objects in place, unless somebody else changed the same ones meanwhile. Undo and redo call it too.
---@param p_Before table[] the objects before the change. A new one is not in it.
---@param p_After table[] the same objects after it. A removed one is not in it.
---@return table|nil result { before, after }, string|nil error
function ReadyObjects:Replace(p_Before, p_After)
	local s_Before, s_After = ById(p_Before), ById(p_After)
	local s_Objects = {}
	local s_Found = 0

	for _, l_Object in ipairs(self.m_Objects) do
		local s_Old, s_New = s_Before[l_Object.id], s_After[l_Object.id]

		if s_Old == nil and s_New == nil then
			table.insert(s_Objects, l_Object)
		elseif not EbxEdits.SameValue(l_Object, s_Old) then
			return nil, CHANGED
		else
			s_Found = s_Found + 1
			table.insert(s_Objects, s_New)
		end
	end

	if s_Found < #p_Before then
		return nil, CHANGED
	end

	for _, l_Object in ipairs(p_After) do
		if s_Before[l_Object.id] == nil then
			table.insert(s_Objects, l_Object)
		end
	end

	-- Another author can have given something to a flag that goes now, or removed the flag of an object that comes back.
	local s_ById = ById(s_Objects)

	for _, l_Object in ipairs(s_Objects) do
		if l_Object.parent ~= nil and s_ById[l_Object.parent] == nil then
			return nil, CHANGED
		end
	end

	local s_OldWater, s_NewWater = WaterIn(p_Before), WaterIn(p_After)

	if s_OldWater ~= nil or s_NewWater ~= nil then
		local s_Set, s_Error = SetWater(s_OldWater, s_NewWater)

		if s_Set == nil then
			return nil, s_Error
		end
	end

	self.m_Objects = s_Objects
	self:Push()

	return { before = p_Before, after = p_After }
end

---Gives the time of a border to those of the other stages, because Rush has one trigger for all stages of a team. A border
---for both teams gives them one time.
---@param p_IsNew boolean the border takes the time of the others instead
local function ShareRushTime(p_Objects, p_Border, p_IsNew)
	for _, l_Mode in ipairs(p_Border.modes) do
		if IsRush(l_Mode) then
			local s_Objects = {}
			local s_Team = p_Border.v.team

			for _, l_Object in ipairs(p_Objects) do
				if l_Object ~= p_Border and l_Object.type == 'border' and Has(l_Object.modes, l_Mode) then
					table.insert(s_Objects, l_Object)

					if l_Object.v.team == 'any' then
						s_Team = 'any'
					end
				end
			end

			for _, l_Border in ipairs(s_Objects) do
				if s_Team == 'any' or l_Border.v.team == s_Team then
					if p_IsNew then
						p_Border.v.time = l_Border.v.time
						return
					end

					l_Border.v.time = p_Border.v.time
				end
			end
		end
	end
end

---@param p_Args table { action, objectId, ... } the page sends only what changes
---@return table|nil result { id, before, after } what Replace takes, and the object to select, string|nil error
function ReadyObjects:Edit(p_Args)
	local s_Objects = Copy(self.m_Objects)
	local s_Object, s_Error = Run(s_Objects, p_Args)

	if s_Object == nil then
		return nil, s_Error
	end

	if s_Object.type == 'border' and p_Args.action ~= 'delete' then
		ShareRushTime(s_Objects, s_Object, p_Args.action ~= 'edit')
	end

	local s_Result, s_Problem = self:Replace(Differing(self.m_Objects, s_Objects), Differing(s_Objects, self.m_Objects))

	if s_Result ~= nil then
		s_Result.id = s_Object.id
	end

	return s_Result, s_Problem
end

-- ---------------------------------------------------------------------------------------------
-- The build

---Whether new flags and bases take something from an object: spawn protection or the view on the spawn screen.
local function IsForSets(p_Object)
	return p_Object.type == 'score' or IsDeploymentCamera(p_Object)
end

---The objects of a project save that a build needs, with their assets. LevelWater builds the water.
---@param p_Mode string|nil the open mode of a map of the game. A new map has all objects of all modes in the first list.
---@return table[] objects, table[] rules the borders, score rules and deployment cameras of a map of the game, for all modes
function ReadyObjects.ForBuild(p_Save, p_Mode)
	local s_Objects, s_Rules = {}, {}
	-- The score rule and the deployment cameras of the open mode.
	local s_ForSets = {}
	local s_HasSet, s_IsTarget = false, {}

	for _, l_Object in ipairs(p_Save[ReadyRecords.EXPORT_KEY] or {}) do
		local s_IsInMode = p_Mode == nil or Has(l_Object.modes, p_Mode)

		if p_Mode ~= nil and (l_Object.type == 'border' or IsForSets(l_Object)) then
			table.insert(s_Rules, l_Object)

			if s_IsInMode and IsForSets(l_Object) then
				table.insert(s_ForSets, l_Object)
			end
		elseif l_Object.type ~= 'water' and s_IsInMode then
			l_Object.asset = AssetOf(l_Object.type, l_Object.v)
			table.insert(s_Objects, l_Object)
			s_HasSet = s_HasSet or HasSet(l_Object)

			for _, l_Link in ipairs(l_Object.links or {}) do
				s_IsTarget[l_Link.target] = true
			end
		end
	end

	for _, l_Object in ipairs(s_ForSets) do
		if s_HasSet or s_IsTarget[l_Object.id] then
			table.insert(s_Objects, l_Object)
		end
	end

	return s_Objects, s_Rules
end

---Splits the objects of a map of the game into those that load with the level and those that load with the game mode.
---Connected objects have to be in the same prefab, so all of them load with the mode when one does.
---@param p_ModeCount number the game modes of the map
---@return table[] level, table[] mode
function ReadyObjects.SplitByMode(p_Objects, p_ModeCount)
	local s_Neighbors, s_InMode = {}, {}

	for _, l_Object in ipairs(p_Objects) do
		s_Neighbors[l_Object.id] = {}
	end

	for _, l_Object in ipairs(p_Objects) do
		for _, l_Link in ipairs(l_Object.links or {}) do
			if s_Neighbors[l_Link.target] ~= nil then
				table.insert(s_Neighbors[l_Object.id], l_Link.target)
				table.insert(s_Neighbors[l_Link.target], l_Object.id)
			end
		end
	end

	local function LoadWithMode(p_Id)
		if s_InMode[p_Id] then
			return
		end

		s_InMode[p_Id] = true

		for _, l_Id in ipairs(s_Neighbors[p_Id]) do
			LoadWithMode(l_Id)
		end
	end

	for _, l_Object in ipairs(p_Objects) do
		if HasSet(l_Object) or l_Object.type == 'station' or IsForSets(l_Object) or
			l_Object.parent ~= nil or #l_Object.modes < p_ModeCount then
			LoadWithMode(l_Object.id)
		end
	end

	local s_Level, s_Mode = {}, {}

	for _, l_Object in ipairs(p_Objects) do
		table.insert(s_InMode[l_Object.id] and s_Mode or s_Level, l_Object)
	end

	return s_Level, s_Mode
end

---Adds the assets that the level does not have to the objects of a build (ObjectBundle in BuildLevel).
function ReadyObjects.AddAssets(p_Objects, p_GameObjects)
	local s_IsAdded = {}

	for _, l_Record in ipairs(p_GameObjects) do
		s_IsAdded[l_Record.item.id] = true
	end

	local function Add(p_Name)
		local s_Item = ASSETS[p_Name]

		if s_Item ~= nil and not s_IsAdded[s_Item.id] then
			s_IsAdded[s_Item.id] = true

			-- What the project imported is only in the editor's level.
			if ProjectObjects:Find(s_Item.id) ~= nil or ResourceManager:FindDatabasePartition(Guid(s_Item.id)) == nil then
				table.insert(p_GameObjects, { item = s_Item })
			end
		end
	end

	for _, l_Object in ipairs(p_Objects) do
		Add(l_Object.asset)

		if l_Object.type == 'explosive' and l_Object.v.prop == 'crate' and l_Object.v.explodes then
			-- The crate has no explosion of its own.
			Add(CHOICES.prop.barrel)
		elseif l_Object.type == 'zone' then
			Add('sound/impulse_responses/ir_indoor_big_room')
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- The project

function ReadyObjects:ExportForProject()
	return self.m_Objects
end

function ReadyObjects:RestoreFromProject(p_Records)
	self.m_Objects = p_Records
	self:SyncWater()
	self:Push()

	return #p_Records
end

ReadyObjects = ReadyObjects()

return ReadyObjects
