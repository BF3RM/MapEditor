-- Offline test of a BUILT content mod (tools/content_mod.py) under real Lua 5.4, no game. Driven by
-- content_mod_test.py, which builds the mod and passes its folder:
--
--     lua5.4 tools/e2e/server/content_mod_test.lua <built content mod>
--
-- Loads the mod's ext/Shared/__init__.lua against stubs of the VEXT globals it touches, then calls its
-- ResourceManager:LoadBundles hook the way the engine does on a level load and checks the bundle list it
-- passes on and the superbundle it mounts.

local MOD = assert(arg and arg[1], 'usage: content_mod_test.lua <built content mod>')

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
print = s_Print

-- ---- harness --------------------------------------------------------------------------------------
local s_Passed, s_Failed = 0, 0

local function Check(p_Name, p_Ok, p_Detail)
	if p_Ok then
		s_Passed = s_Passed + 1
		print('  PASS ' .. p_Name)
	else
		s_Failed = s_Failed + 1
		print('  FAIL ' .. p_Name .. (p_Detail and (': ' .. tostring(p_Detail)) or ''))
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

-- ---- the save's own mode ----------------------------------------------------------------------------
local OWN = 'mapeditor/xp1_002_b/xp1_002_conquestlarge0'
local OTHER = 'mapeditor/xp1_002_b/xp1_002'

print('XP1_002 ConquestLarge0 (the save\'s own mode)')
local s_List = LoadLevel('XP1_002', 'ConquestLarge0')
Check('hook installed', s_Hooks['ResourceManager:LoadBundles'] ~= nil)
-- built against the game-mode bundle too, so not with the main bundle: that call does not load CQ_L yet
Check('not in the main bundle\'s call (its game-mode bundle loads later)', s_List == nil, table.concat(s_List or {}, ','))
s_List = LoadBundles({ 'Levels/XP1_002/CQ_L' }, ResourceCompartment.ResourceCompartment_Dynamic_Begin_)
Check('the closure bundle of the save\'s mode loads', Has(s_List, OWN) and not Has(s_List, OTHER), table.concat(s_List or {}, ','))
Check('right after its game-mode bundle, in that call\'s compartment', Index(s_List, OWN) == #(s_List or {}) and
	Index(s_List, 'Levels/XP1_002/CQ_L') == 1, table.concat(s_List or {}, ','))
Check('its superbundle is mounted', Has(s_Mounted, 'mapeditor/xp1_002_b'), table.concat(s_Mounted, ','))
Check('nothing added to a call without its bundle', LoadBundles({ 'UI/Flow/Bundle/LoadingBundleMp' }, ResourceCompartment.ResourceCompartment_Frontend) == nil)
Fire('Level:Destroy')

-- ---- a mode gamemode_map.json serves the save in --------------------------------------------------------
print('XP1_002 AdvanceAndSecureStd (gamemode_map serves the ConquestLarge0 save here)')
s_List = LoadLevel('XP1_002', 'AdvanceAndSecureStd')
Check('the other modes\' closure bundle loads with the main bundle (only that one is the level\'s there)',
	Has(s_List, OTHER) and not Has(s_List, OWN) and Index(s_List, OTHER) == 2, table.concat(s_List or {}, ','))
Check('the superbundle is mounted once per session', #s_Mounted == 0 and #s_EverMounted == 1, table.concat(s_EverMounted, ','))
Fire('Level:Destroy')

-- ---- another loader got there first ---------------------------------------------------------------
print('XP1_002 ConquestLarge0 with the bundle already in the list')
s_Level, s_Mode = 'Levels/XP1_002/XP1_002', 'ConquestLarge0'
s_List = LoadBundles({ 'Levels/XP1_002/CQ_L', OWN }, GAME)
Check('not added twice', s_List == nil, table.concat(s_List or {}, ','))
Fire('Level:Destroy')

-- ---- a level no save places content on ------------------------------------------------------------
print('MP_003 ConquestLarge0 (nothing placed from other levels)')
s_List = LoadLevel('MP_003', 'ConquestLarge0')
Check('nothing added', s_List == nil, table.concat(s_List or {}, ','))
Check('nothing mounted', #s_Mounted == 0, table.concat(s_Mounted, ','))
Fire('Level:Destroy')

print(string.format('%d passed, %d failed', s_Passed, s_Failed))
if s_Failed > 0 then
	for _, l_Line in ipairs(s_Printed) do print('  (mod) ' .. l_Line) end
	os.exit(1)
end
