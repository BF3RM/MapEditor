-- Offline test of a BUILT content mod (tools/content_mod.py) under real Lua 5.4, no game. Driven by
-- content_mod_test.py, which builds the mod and passes its folder:
--
--     lua5.4 tools/e2e/server/content_mod_test.lua <built content mod>
--
-- Loads the mod's ext/Shared/__init__.lua against stubs of the VEXT globals it touches, then calls its
-- ResourceManager:LoadBundles hook the way the engine does on a level load and checks the bundle list it
-- passes on, the superbundles it mounts and what it unmounts at Level:Destroy.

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

ResourceCompartment = { ResourceCompartment_Frontend = 1, ResourceCompartment_Game = 3 }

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

-- ---- the level with a mount -----------------------------------------------------------------------
print('MP_001 ConquestLarge0 (mount of levels/sp_tank)')
local s_List = LoadLevel('MP_001', 'ConquestLarge0')
Check('hook installed', s_Hooks['ResourceManager:LoadBundles'] ~= nil)
Check('bundles added', s_List ~= nil)
Check('the mount\'s bundle loads (as its terrain-free clone when the pack has one)',
	Has(s_List, 'mapeditor/realitymod_refs/sp_tank_sp_tank') or Has(s_List, 'levels/sp_tank/sp_tank'), table.concat(s_List or {}, ','))
Check('the level\'s own bundle is still in the list, after the added ones',
	Index(s_List, 'Levels/MP_001/MP_001') == #(s_List or {}), table.concat(s_List or {}, ','))
Check('the mount\'s superbundle is mounted', Has(s_Mounted, 'levels/sp_tank/sp_tank'), table.concat(s_Mounted, ','))
Fire('Level:Destroy')
Check('it is unmounted at Level:Destroy', Has(s_Unmounted, 'levels/sp_tank/sp_tank'), table.concat(s_Unmounted, ','))

-- ---- a level served through gamemode_map.json ---------------------------------------------------------
print('XP1_002 AdvanceAndSecureStd (the RealityMod pack, the save is ConquestLarge0, gamemode_map serves it here)')
s_List = LoadLevel('XP1_002', 'AdvanceAndSecureStd')
Check('the pack\'s bundles load', s_List ~= nil and #s_List > 1, table.concat(s_List or {}, ','))
Check('another level\'s bundle loads as its terrain-free clone (Refs.lua)',
	Has(s_List, 'mapeditor/realitymod_refs/sp_tank_sp_tank') and not Has(s_List, 'Levels/SP_Tank/SP_Tank'),
	table.concat(s_List or {}, ','))
-- mounted once per session, by the first level that needed a clone
Check('the clones\' superbundle is mounted', Has(s_EverMounted, 'mapeditor/realitymod_refs'), table.concat(s_EverMounted, ','))
Fire('Level:Destroy')

s_List = LoadLevel('XP1_002', 'ConquestLarge0')
Check('and in the save\'s own mode', s_List ~= nil and Has(s_List, 'mapeditor/realitymod_refs/sp_tank_sp_tank'))
Fire('Level:Destroy')

-- ---- another loader got there first ---------------------------------------------------------------
print('XP1_002 ConquestLarge0 with RMBundles (higher priority) having added the originals')
s_Level, s_Mode = 'Levels/XP1_002/XP1_002', 'ConquestLarge0'
s_List = LoadBundles({ 'Levels/SP_Tank/SP_Tank', 'Levels/XP1_002/XP1_002' }, GAME)
Check('no clone of a bundle whose original is already loading (it would load twice)',
	not Has(s_List or {}, 'mapeditor/realitymod_refs/sp_tank_sp_tank'), table.concat(s_List or {}, ','))
Fire('Level:Destroy')

-- ---- a level no save loads content for -------------------------------------------------------------
print('MP_003 ConquestLarge0 (no save)')
s_List = LoadLevel('MP_003', 'ConquestLarge0')
Check('nothing added', s_List == nil, table.concat(s_List or {}, ','))
Check('nothing mounted', #s_Mounted == 0, table.concat(s_Mounted, ','))
Fire('Level:Destroy')

print(string.format('%d passed, %d failed', s_Passed, s_Failed))
if s_Failed > 0 then
	for _, l_Line in ipairs(s_Printed) do print('  (mod) ' .. l_Line) end
	os.exit(1)
end
