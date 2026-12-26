-- Offline test of the list of objects that are placed as markers (no game).
--
--     ~/Projects/vu-devenv/tools/lua54 tools/e2e/server/placeholders_test.lua

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Object = setmetatable({}, p_Self)
		s_Object:__init(...)
		return s_Object
	end })
end

function Logger()
	return {}
end

local s_Placeholders = dofile(ROOT .. '/ext/Shared/Modules/Placeholders.lua')

local s_Expected = {
	-- Each of these killed the client or the server when it was built.
	['Gameplay/Level_Setups/Components/CapturePointPrefab_HQ'] = true,
	['XP5/Gameplay/GameModes/Flags/FlagConquestRussia'] = true,
	['Objects/FlagpoleMobile_01/FlagConquestRussia'] = true,
	-- The same flag, smaller.
	['Objects/FlagpoleMobile_01/FlagSmallConquestRussia'] = true,
	['Objects/FlagpoleMobile_01/FlagSmallConquestUSA'] = true,
	['Objects/FlagpoleMobile_01/FlagSmallConquestNeutral'] = true,
	-- The same capture point, in another folder.
	['XP5/Gameplay/CapturePointPrefab_HQ_US_CTF'] = true,
	['XP5/Gameplay/CapturePointPrefab_HQ_RU_CTF'] = true,
	-- These place a FlagConquest.
	['XP5/Gameplay/CTF_US_Base'] = true,
	['XP5/Gameplay/CTF_RU_Base'] = true,
	['XP5/Gameplay/CTF_Flag_Team1_ProgressReturn'] = true,
	['XP5/Gameplay/CTF_Flag_Team2_ProgressReturn'] = true,
	-- Props with a similar name are built.
	['Objects/FlagpoleMobile_01/FlagpoleMobile_01'] = false,
	['Props/StreetProps/Flagpole_01/Flagpole_01'] = false,
	['Props/MilitaryProps/CapturePoint_01/CapturePointComputer_01'] = false,
	['XP5/Gameplay/CTF_Music'] = false,
}

local s_Failures = 0

for l_Name, l_IsMarker in pairs(s_Expected) do
	if s_Placeholders:IsPlaceholderBlueprint(l_Name) ~= l_IsMarker then
		s_Failures = s_Failures + 1
		print('FAIL ' .. l_Name .. (l_IsMarker and ' is built' or ' is a marker'))
	end
end

print(s_Failures == 0 and 'ok' or s_Failures .. ' failed')
os.exit(s_Failures == 0 and 0 or 1)
