-- A build does not take objects of the project in silence that the level could not take, and the author can remove them.
-- The build request, AssetServer and BuildLevel are the real ones. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })
for _, l_Name in ipairs({ 'Events', 'Hooks', 'MapProject', 'WeaponLoadouts', 'WeaponSounds', 'WeaponEffects', 'ScopeLens', 'GameObjectManager',
	'AuthoringProject', 'ShaderEditServer', 'ProjectObjectsRecords', 'RCON', 'Net' }) do
	_G[l_Name] = s_Noop
end
EventConnectionTargetType = setmetatable({}, { __index = function(_, p_Name) return p_Name end })
MapProject = { InSave = function() end }
WeaponLoadouts = { Menu = function() return nil, {} end, Choices = function() return {}, {} end }
WeaponEffects, ScopeLens = { ImpactList = function() return {} end }, { Lenses = function() return {} end }
WeaponSounds = { MarkList = function() return {} end }
StagedBundles = { ForBuild = function() return {} end, InSave = function() return {} end }
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
json = { encode = function() return '{}' end, decode = function() return {} end }
package.preload['TerrainBuild'] = function() return { Prepare = function() end } end
SeatPoses = { List = function() return {} end }
VehicleRecords = { Statistics = function() return {} end, Starts = function() return {} end }
MotionSounds = { Records = function() return {} end }
package.preload['__shared/EbxEdits'] = function() return dofile('ext/Shared/EbxEdits.lua') end
package.preload['BuildLevel'] = function() return dofile('ext/Server/BuildLevel.lua') end
setmetatable(package.preload, { __index = function(_, p_Name)
	if p_Name:find('^Weapon') or p_Name:find('^Authoring') or p_Name:find('^Shader') then return function() return s_Noop end end
end })

local m_Handlers, m_Results = {}, {}
NetEvents = { Subscribe = function(_, p_Name, p_Handler) m_Handlers[p_Name] = p_Handler end,
	SendToLocal = function(_, p_Name, _, p_Result) if p_Name == 'MapEditorClient:ProjectBuild' then table.insert(m_Results, p_Result) end end }

local m_Unplaced = {}
for i = 1, 25 do
	m_Unplaced[i] = { records = { { name = 'Barrel ' .. i, guid = 'GUID' .. i } }, isChange = false }
end
m_Unplaced[26] = { records = { { name = 'Gate', guid = 'GATE' } }, isChange = true }

ServerTransactionManager = { m_Transactions = {}, IsPlayerReady = function() return true end, GetUnplaced = function() return m_Unplaced end }
BuildTest = { IsActive = function() return false end }
local s_Header = { id = 1, projectName = 'Test', mapName = 'MAP', gameModeName = 'MODE' }
local s_SavedAfterDrop = nil
ProjectManager = { m_CurrentProjectHeader = s_Header, IsLoading = function() return false end,
	SaveProjectCoroutine = function() s_SavedAfterDrop = #m_Unplaced == 0 return true end,
	ExportProject = function() return { header = s_Header, data = {} } end, DropUnplaced = function() m_Unplaced = {} end }

local BuildLevel = require 'BuildLevel'
local s_Build, s_Problems = BuildLevel.Prepare({ header = s_Header, data = {} }, m_Unplaced)
local s_Text = table.concat(s_Problems or {}, '\n')
assert(s_Build == nil, 'unplaced objects stop the build')
assert(s_Text:find('25 objects not in the level', 1, true) and s_Text:find('Barrel 20 (GUID20) and 5 more', 1, true), s_Text)
assert(s_Text:find('1 object of the level not as the project has it', 1, true) and s_Text:find('Gate (GATE)', 1, true), s_Text)
_, s_Problems = BuildLevel.Prepare({ header = s_Header, data = {} }, {})
assert(not table.concat(s_Problems, '\n'):find('not in the level', 1, true), 'a project with all objects has no such problem')

-- The game places this one, and a build cannot change it.
local function Flagpole(p_IsEditorOnly)
	return { guid = 'G1', name = 'flagpole', origin = GameObjectOriginType.Vanilla, isSelectable = false, isEditorOnly = p_IsEditorOnly,
		transform = {}, blueprintCtrRef = {}, placement = { problem = 'spawned by game logic' } }
end
GameObject = { RecordsWithLayer = function() return {}, {} end }
_, s_Problems = BuildLevel.Prepare({ header = s_Header, data = { Flagpole() } }, {})
assert(table.concat(s_Problems, '\n'):find('flagpole', 1, true), 'a change that it cannot make stops it')
_, s_Problems = BuildLevel.Prepare({ header = s_Header, data = { Flagpole(true) } }, { { records = { Flagpole(true) }, isChange = true } })
assert(not table.concat(s_Problems or {}, '\n'):find('flagpole', 1, true), 'whether a click can select an object does not')

-- The compiler is there and has nothing to do.
AssetCompiler = setmetatable({ Start = function() return true end }, { __index = function() return function() end end })
CompilerJobs = s_Noop
dofile('ext/Server/AssetServer.lua')
local Build = m_Handlers['ProjectManager:Build']
Build({ name = 'ALICE' }, 'Test')
local s_Result = m_Results[#m_Results]
assert(s_Result.status == 'error' and s_Result.unplaced == true and s_Result.message:find('Barrel 1 ', 1, true), s_Result.message)
Build({ name = 'ALICE' }, 'Test', true)
assert(m_Results[#m_Results].unplaced == true and #m_Unplaced > 0, 'a test build does not remove them')
Build({ name = 'ALICE' }, 'Test', false, true)
s_Result = m_Results[#m_Results]
assert(s_SavedAfterDrop, 'they are removed before the save')
assert(not s_Result.unplaced and not s_Result.message:find('Barrel', 1, true), s_Result.message)
print('unplaced build: all checks passed')
