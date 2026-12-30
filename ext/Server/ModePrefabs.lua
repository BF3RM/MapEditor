-- The game's prefabs of the game modes: their names, and the fields and links that a map gives them. The fields that are
-- written as numbers have no known name.
local ModePrefabs = {}

local Id = require('__shared/Modules/AssetFactory').NameHash

ModePrefabs.COMPONENTS = 'gameplay/level_setups/components/'
ModePrefabs.SETUPS = 'gameplay/level_setups/complete_setup/'

-- The barrel with the explosion for props that have none, and the room that a sound zone sounds like.
ModePrefabs.BARREL = 'objects/oilbarrel_01/oilbarrel_01'
ModePrefabs.ROOM = 'sound/impulse_responses/ir_indoor_big_room'

-- TeamId by the team of a ready-made object.
ModePrefabs.NEUTRAL = 'TeamNeutral'
ModePrefabs.TEAMS = { us = 'Team1', ru = 'Team2' }
ModePrefabs.TEAM_NUMBERS = { TeamNeutral = 0, Team1 = 1, Team2 = 2 }

ModePrefabs.TICKETS_US = 998329935
ModePrefabs.TICKETS_RU = 998329932
ModePrefabs.TICKETS_ATTACKERS = 1037616691

-- The links to the spawns of a base, and those of the prefab that has both spawners of a Rush stage.
ModePrefabs.BASE_SPAWNS = Id('AlternativeSpawnPoints')
ModePrefabs.SPAWNER = {
	us = { enabled = -1672568064, spawns = -477309074, view = -1444155747 },
	ru = { enabled = -1923891201, spawns = 667688558, view = 505337988 },
}

-- The fields of a base for its camera, for the name of that, and for the text on the spawn screen.
ModePrefabs.BASE_VIEW = -1904173158
ModePrefabs.BASE_CAMERA = -1728866392
ModePrefabs.BASE_TEXT = -2028039524

-- The links of a flag to the spawns of each team, and its fields for its name for each team, a text of the game. Its icon and
-- the minimap show the text.
ModePrefabs.FLAG_SPAWNS = { us = 1751730141, ru = 1879290430 }
ModePrefabs.FLAG_NAMES = { us = -1917953749, ru = -1917953752 }

-- By flag, the fields for the camera through which each team sees it on the spawn screen.
ModePrefabs.FLAG_VIEWS = {
	A = { us = -1620870938, ru = -859046986 }, B = { us = -964378725, ru = 418496624 }, C = { us = 1771456954, ru = -264291758 },
	D = { us = -1582430560, ru = 1603853985 }, E = { us = -1904173158, ru = -820471404 }, F = { us = -1904173158, ru = -820471404 },
	G = { us = -1904173158, ru = -820471404 }
}

-- The prefab of a stage of Rush has a camera for each team, with one of these names.
ModePrefabs.RUSH_CAMERAS = { AttackerSpawn = 'us', DefenderSpawn = 'ru' }

-- In meters above the place of a base of Rush.
ModePrefabs.ICON_HEIGHT = 2

-- The fields for the seconds that a player holds the key at a station.
ModePrefabs.ARM_TIME = -1787899064
ModePrefabs.DEFUSE_TIME = 1576431478

-- The event of the Rush logic that ends the black screen.
ModePrefabs.FADE_IN = 293085142

-- What the Rush logic has for each stage: the places of its stations, the outputs that are on while it is played, the links to
-- the borders of each team and to their pictures, and the places of the icon that shows each team where the attackers spawn.
-- Only the older logic has those icons.
ModePrefabs.STAGES = {
	{
		stations = { A = 899162963, B = -1873377488 }, active = { us = 1362204031, ru = 1378385663 },
		areas = { us = -364345660, ru = 214003652 }, pictures = { us = -469454969, ru = 1157769991 },
		icons = { 1044685312, 1850230188 }
	},
	{
		stations = { A = 135508460, B = 1300424208 }, active = { us = 1362204028, ru = 1378385660 },
		areas = { us = -216942297, ru = 77721383 }, pictures = { us = -469454972, ru = 1157769988 },
		icons = { -892853806, 1819423344 }
	},
	{
		stations = { A = 2103255131, B = 389154932 }, active = { us = 1362204029, ru = 1378385661 },
		areas = { us = -1223928058, ru = -1508233082 }, pictures = { us = -469454971, ru = 1157769989 },
		icons = { 1807994641, 985376950 }
	},
	{
		stations = { A = -1084077342, B = 595758028 }, active = { us = 1362204026, ru = 1378385658 },
		areas = { us = -363018399, ru = -79647519 }, pictures = { us = -469454974, ru = 1157769986 },
		icons = { 1370286440, -1195932302 }
	},
	{
		stations = { A = 297423601, B = -584385859 }, active = { us = 1362204027, ru = 1378385659 },
		areas = { us = 1955227456, ru = -737120704 }, pictures = { us = -469454973, ru = 1157769987 },
		icons = { -795976055, -2139001875 }
	},
}

-- The links from the prefab of a mode to the shapes of its borders: { picture, team, stage }. picture is the link to what shows
-- the border on the minimap. team is 'any' for a border of all teams. Only Rush has stages.
ModePrefabs.TEAM_AREAS = { us = -1793770131, ru = -1793770130 }
ModePrefabs.AREAS = {
	[Id('CombatAreaGeometry')] = { picture = Id('VisualRepresentation'), team = 'any' },
	[ModePrefabs.TEAM_AREAS.us] = { picture = 768077347, team = 'us' },
	[ModePrefabs.TEAM_AREAS.ru] = { picture = 768077344, team = 'ru' },
}

for l_Stage, l_Fields in ipairs(ModePrefabs.STAGES) do
	for l_Team, l_Field in pairs(l_Fields.areas) do
		ModePrefabs.AREAS[l_Field] = { picture = l_Fields.pictures[l_Team], team = l_Team, stage = l_Stage }
	end
end

---The team of a ready-made object, neutral for one that has none.
function ModePrefabs.TeamOf(p_Object)
	return ModePrefabs.TEAMS[p_Object.v.team] or ModePrefabs.NEUTRAL
end

function ModePrefabs.LetterPrefab(p_Letter)
	return ModePrefabs.COMPONENTS .. 'capturepointprefab_' .. p_Letter:lower()
end

function ModePrefabs.IsRush(p_Mode)
	return p_Mode:lower():find('rush', 1, true) ~= nil
end

function ModePrefabs.IsDeathmatch(p_Mode)
	return p_Mode:lower():find('deathmatch', 1, true) ~= nil
end

function ModePrefabs.IsSquad(p_Mode)
	return p_Mode:lower():sub(1, #'squad') == 'squad'
end

---What one flag counts. A team that holds more than half of the flags makes the other lose tickets, which starts above 100.
---@param p_Flags number the flags of the mode
function ModePrefabs.FlagValue(p_Flags)
	return 100 // (p_Flags // 2 + 1) + 1
end

return ModePrefabs
