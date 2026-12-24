-- Offline test of a BUILT content mod (tools/content_mod.py) under real Lua 5.4, no game. Driven by
-- content_mod_test.py, which builds the mod and passes its folder:
--
--     lua5.4 tools/e2e/server/content_mod_test.lua <built content mod> [sub-world|main]
--
-- Loads the mod's ext/Shared/__init__.lua against stubs of the VEXT globals it touches, then calls its
-- ResourceManager:LoadBundles hook the way the engine does on a level load (the main bundle, then one call per
-- sub-world: the game-mode bundles, then the level loader's CustomLevels/... last) and checks the bundle list it
-- passes on and the superbundle it mounts. The second argument is the load position the mod was built with.

local MOD = assert(arg and arg[1], 'usage: content_mod_test.lua <built content mod> [sub-world|main]')
local LOAD = arg[2] or 'sub-world'

-- ---- stubs ----------------------------------------------------------------------------------------
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Obj = setmetatable({}, p_Self)
		if s_Obj.__init then s_Obj:__init(...) end
		return s_Obj
	end })
	return s_Class
end

ResourceCompartment = { ResourceCompartment_Frontend = 1, ResourceCompartment_Game = 3, ResourceCompartment_Dynamic_Begin_ = 4 }

local s_Hooks, s_Events = {}, {}
Hooks = { Install = function(_, p_Name, p_Priority, p_A, p_B)
	s_Hooks[p_Name] = s_Hooks[p_Name] or {}
	table.insert(s_Hooks[p_Name], { priority = p_Priority, fn = p_B and function(...) return p_B(p_A, ...) end or p_A })
end }
Events = { Subscribe = function(_, p_Name, p_A, p_B)
	s_Events[p_Name] = s_Events[p_Name] or {}
	table.insert(s_Events[p_Name], p_B and function(...) return p_B(p_A, ...) end or p_A)
end }

local s_Mounted, s_Unmounted, s_EverMounted = {}, {}, {}
ResourceManager = {
	MountSuperBundle = function(_, p_Name) table.insert(s_Mounted, p_Name); table.insert(s_EverMounted, p_Name) end,
	UnmountSuperBundle = function(_, p_Name) table.insert(s_Unmounted, p_Name) end,
	SearchForDataContainer = function() return nil end,
	AddRegistry = function() end,
}

local s_Level, s_Mode = '', ''
SharedUtils = {
	GetLevelName = function() return s_Level end,
	GetCurrentGameMode = function() return s_Mode end,
	IsClientModule = function() return false end,
}

-- VEXT's require: "__shared/X" is ext/Shared/X.lua of the mod
table.insert(package.searchers, 2, function(p_Name)
	local s_Rel = p_Name:match('^__shared/(.*)$')
	if not s_Rel then return nil end
	local s_Path = MOD .. '/ext/Shared/' .. s_Rel .. '.lua'
	local s_File = io.open(s_Path)
	if not s_File then return '\n\tno ' .. s_Path end
	s_File:close()
	return assert(loadfile(s_Path)), s_Path
end)

local s_Printed = {}
local s_Print = print
print = function(...) table.insert(s_Printed, table.concat({ ... }, ' ')) end
dofile(MOD .. '/ext/Shared/__init__.lua')
-- the mod's own prints stay captured (the hook logs every call); the harness writes with Say
local Say = s_Print

-- ---- harness --------------------------------------------------------------------------------------
local s_Passed, s_Failed = 0, 0

local function Check(p_Name, p_Ok, p_Detail)
	if p_Ok then
		s_Passed = s_Passed + 1
		Say('  PASS ' .. p_Name)
	else
		s_Failed = s_Failed + 1
		Say('  FAIL ' .. p_Name .. (p_Detail and (': ' .. tostring(p_Detail)) or ''))
	end
end

local function Has(p_List, p_Value)
	for _, l_Value in ipairs(p_List or {}) do
		if l_Value:lower() == p_Value:lower() then return true end
	end
	return false
end

local function Index(p_List, p_Value)
	for l_Index, l_Value in ipairs(p_List or {}) do
		if l_Value:lower() == p_Value:lower() then return l_Index end
	end
end

---Run the LoadBundles hooks of this mod like the engine: returns the list passed on (nil: unchanged).
local function LoadBundles(p_Bundles, p_Compartment)
	local s_Out = nil
	for _, l_Hook in ipairs(s_Hooks['ResourceManager:LoadBundles'] or {}) do
		local s_Ctx = { Pass = function(_, p_List) s_Out = p_List end }
		l_Hook.fn(s_Ctx, s_Out or p_Bundles, p_Compartment)
	end
	return s_Out
end

local function Fire(p_Event, ...)
	for _, l_Fn in ipairs(s_Events[p_Event] or {}) do l_Fn(...) end
end

local function LoadLevel(p_Level, p_Mode)
	s_Level, s_Mode = 'Levels/' .. p_Level .. '/' .. p_Level, p_Mode
	s_Mounted = {}
	return LoadBundles({ 'Levels/' .. p_Level .. '/' .. p_Level }, ResourceCompartment.ResourceCompartment_Game)
end

local GAME = ResourceCompartment.ResourceCompartment_Game

-- sub-world: the save's own mode has its own bundle (built against CQ_L too, the custom level nested under it),
-- the modes gamemode_map adds another; main: one bundle for every mode
local OWN = LOAD == 'main' and 'mapeditor/xp1_002_b/xp1_002' or 'mapeditor/xp1_002_b/xp1_002_conquestlarge0'
local OTHER = LOAD == 'main' and OWN or 'mapeditor/xp1_002_b/xp1_002_advanceandsecurestd'
local SUB = 'CustomLevels/XP1_002/ConquestLarge0'
local DYN = ResourceCompartment.ResourceCompartment_Dynamic_Begin_

local function Diagnosed(p_Bundles)
	for _, l_Line in ipairs(s_Printed) do
		if l_Line == '[Content] LoadBundles c=' .. tostring(DYN) .. ': ' .. table.concat(p_Bundles, ',') then return true end
	end
	return false
end

---A whole level load: the main bundle, its game-mode sub-worlds, the level loader's sub-world. Returns the list
---each call passed on (false: unchanged).
local function LoadAll(p_Level, p_Mode, p_Modes)
	local s_Calls = { LoadLevel(p_Level, p_Mode) or false }
	for _, l_Bundle in ipairs(p_Modes) do
		table.insert(s_Calls, LoadBundles({ l_Bundle }, DYN) or false)
	end
	table.insert(s_Calls, LoadBundles({ SUB }, DYN) or false)
	return s_Calls
end

for _, l_Case in ipairs({ { 'ConquestLarge0', { 'Levels/XP1_002/Conquest', 'Levels/XP1_002/CQ_L' }, 'the save\'s own mode', OWN },
		{ 'AdvanceAndSecureStd', {}, 'gamemode_map serves the ConquestLarge0 save here', OTHER } }) do
	local BUNDLE = l_Case[4]
	Say('XP1_002 ' .. l_Case[1] .. ' (' .. l_Case[3] .. '), load ' .. LOAD)
	local s_Calls = LoadAll('XP1_002', l_Case[1], l_Case[2])
	Check('hook installed', s_Hooks['ResourceManager:LoadBundles'] ~= nil)
	local s_Main, s_Sub = s_Calls[1], s_Calls[#s_Calls]
	if LOAD == 'main' then
		Check('in the main bundle\'s call, right after it', s_Main and s_Main[1] == 'Levels/XP1_002/XP1_002'
			and s_Main[2] == BUNDLE and #s_Main == 2, table.concat(s_Main or {}, ','))
		Check('not in the sub-world\'s call', s_Sub == false, table.concat(s_Sub or {}, ','))
	else
		Check('not in the main bundle\'s call', s_Main == false, table.concat(s_Main or {}, ','))
		Check('in the sub-world\'s call, just ahead of it', s_Sub and s_Sub[1] == BUNDLE and s_Sub[2] == SUB and #s_Sub == 2,
			table.concat(s_Sub or {}, ','))
	end
	for l_Index = 2, #s_Calls - 1 do
		Check('never in a game-mode bundle\'s call (a compartment the sub-world does not see)', s_Calls[l_Index] == false,
			table.concat(s_Calls[l_Index] or {}, ','))
	end
	Check('every call logged as the engine made it', Diagnosed({ SUB }), table.concat(s_Printed, ' | '))
	local s_Warned = false
	for _, l_Line in ipairs(s_Printed) do s_Warned = s_Warned or l_Line:find('WARNING', 1, true) ~= nil end
	Check('no warning: what it was built against had loaded', not s_Warned, table.concat(s_Printed, ' | '))
	Check('nothing added to a call of another kind', LoadBundles({ 'UI/Flow/Bundle/LoadingBundleMp' }, ResourceCompartment.ResourceCompartment_Frontend) == nil)
	Fire('Level:Destroy')
end
Check('the superbundle is mounted once per session', #s_EverMounted == 1 and s_EverMounted[1] == 'mapeditor/xp1_002_b',
	table.concat(s_EverMounted, ','))

-- ---- another loader got there first ---------------------------------------------------------------
Say('XP1_002 ConquestLarge0 with the bundle already in the list')
s_Level, s_Mode = 'Levels/XP1_002/XP1_002', 'ConquestLarge0'
local s_List = LoadBundles({ 'Levels/XP1_002/XP1_002', 'Levels/XP1_002/Conquest', 'Levels/XP1_002/CQ_L', OWN, SUB }, GAME)
Check('not added twice', s_List == nil, table.concat(s_List or {}, ','))
Fire('Level:Destroy')

-- ---- a level no save places content on ------------------------------------------------------------
Say('MP_003 ConquestLarge0 (nothing placed from other levels)')
s_List = LoadLevel('MP_003', 'ConquestLarge0')
Check('nothing added', s_List == nil, table.concat(s_List or {}, ','))
Check('nothing mounted', #s_Mounted == 0, table.concat(s_Mounted, ','))
Fire('Level:Destroy')

Say(string.format('%d passed, %d failed', s_Passed, s_Failed))
if s_Failed > 0 then
	for _, l_Line in ipairs(s_Printed) do Say('  (mod) ' .. l_Line) end
	os.exit(1)
end
