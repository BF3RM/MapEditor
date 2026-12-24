-- Objects that a project load could not place stay in the project when it is saved. Run from the repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
Logger = function() return s_Noop end
NetEvents, Events, Hooks, TerrainEditManager = s_Noop, s_Noop, s_Noop, { SaveIntoProject = function() return true end }
SharedUtils = { IsClientModule = function() return false end, GetTimeMS = function() return 0 end }
ProjectLoadingState = { Loaded = 0 }
ME_CONFIG = {}
PlayerManager = { GetPlayerByName = function() end }
json = { encode = function() return '{}' end }
dofile('ext/Shared/Enums/Enums.lua')

package.preload['ShaderEditServer'] = function() return { Snapshot = function() end } end
package.preload['GameplayProject'] = function() return true end
package.preload['SaveConverter'] = function() return {} end
package.preload['BuildLevel'] = function() return { PlacementOf = function() end } end
package.preload['AuthoringProject'] = function() return { Associate = function() return true end } end
package.preload['__shared/EbxEdits'] = function() return {} end
BuildTest = { IsActive = function() return false end }
AssetManager = { SaveIntoProject = function() return true, nil, {} end }
ProjectDependencies = { Get = function() end }
GameObjectParentData = { GetRootParentData = function() return {} end }
AssetFactory = { m_Recipes = {}, AssetNameOf = function(_, p_Guid) return p_Guid == 'PREFAB' and 'Range' or nil end }
function AssetFactory.ShallowCopy(p_Table)
	local s_Copy = {}
	for l_Key, l_Value in pairs(p_Table) do s_Copy[l_Key] = l_Value end
	return s_Copy
end

local m_Saved
DataBaseManager = setmetatable({
	Transaction = function(_, p_Save) return p_Save() end,
	SaveProject = function(_, _, _, _, _, p_Records) m_Saved = p_Records return true, nil, 1 end,
	SaveProjectShaders = function() return true end,
	SaveProjectDependencies = function() return true end,
}, { __index = function() return function() end end })

-- The live scene: a spawn puts its record there, and a save asks each object for its record.
GameObjectManager = { m_GameObjects = {}, GetDeletedParts = function() return {} end,
	GetGameObject = function(p_Self, p_Guid) return p_Self.m_GameObjects[p_Guid] end }
GameObjectSaveData = function(p_Object) return { GetAsTable = function() return p_Object end } end
local m_IsLoaded = {}
CommandActions = { [CommandActionType.SpawnGameObjectCommand] = function(_, p_Command)
	local s_Data = p_Command.gameObjectTransferData
	if not m_IsLoaded[s_Data.blueprintCtrRef.instanceGuid] then return nil, CARResponseType.Failure end
	GameObjectManager.m_GameObjects[s_Data.guid] = { guid = s_Data.guid, timeStamp = s_Data.timeStamp, IsUserModified = function() return true end }
	return { gameObjectTransferData = { guid = s_Data.guid } }, CARResponseType.Success
end }

dofile('ext/Shared/Modules/AssetParts.lua')
AssetParts = AssetParts.GatherSaved and AssetParts or AssetParts()
AssetParts.m_RecipesOfVersion = AssetParts.m_RecipesOfVersion or {}
local STM = dofile('ext/Server/ServerTransactionManager.lua')
local PM = dofile('ext/Server/ProjectManager.lua')
PM.EnsureProjectTables, PM.SetCurrentProjectHeader = function() end, function() end

local function At(p_Number) return string.format('ED170121-0000-0000-0000-%012X', p_Number) end
local function Record(p_Number, p_Origin, p_Blueprint, p_Parent)
	return { guid = At(p_Number), origin = p_Origin, timeStamp = p_Number, blueprintCtrRef = { instanceGuid = p_Blueprint },
		originalRef = { instanceGuid = 'REFERENCE' }, parentData = p_Parent and { guid = At(p_Parent) } }
end

local function Load(p_Records)
	GameObjectManager.m_GameObjects = {}
	PM:CreateAndExecuteImitationCommands(AssetParts:GatherSaved(p_Records), p_Records)
	local s_Commands = STM.m_Queue
	STM.m_Queue = {}
	STM:_executeCommands(s_Commands, 0)
	STM.m_LoadingInProgress = false
end

local function SavedGuids()
	assert(PM:SaveProjectCoroutine({ projectName = 'Test' }))
	local s_Guids = {}
	for _, l_Record in ipairs(m_Saved) do
		assert(l_Record.parts == nil, 'a save holds parts as records of their own')
		table.insert(s_Guids, tonumber(l_Record.guid:sub(-4), 16))
	end
	return table.concat(s_Guids, ' ')
end

local function Check(p_Name, p_Actual, p_Expected)
	assert(p_Actual == p_Expected, p_Name .. ': the save holds ' .. p_Actual .. ', expected ' .. p_Expected)
	print('  PASS ' .. p_Name)
end

local CUSTOM, CHILD = GameObjectOriginType.Custom, GameObjectOriginType.CustomChild
local function Project()
	return {
		Record(1, CUSTOM, 'TREE'),
		Record(2, CUSTOM, 'OTHER_MAP'), Record(3, CHILD, 'OTHER_MAP_PART', 2),
		-- a placed prefab of the author, and a part in it that he changed
		Record(4, CUSTOM, 'PREFAB'), Record(5, CHILD, 'WALL', 4), Record(6, CUSTOM, 'WALL', 5),
	}
end

m_IsLoaded = { TREE = true }
Load(Project())
Check('objects that were not placed are saved with their parts', SavedGuids(), '1 2 3 4 5 6')
assert(m_Saved[6].parentData.guid == At(5) and m_Saved[2].blueprintCtrRef.instanceGuid == 'OTHER_MAP', 'the records are as before')

GameObjectManager.m_GameObjects = {}
Check('an object that was placed and then deleted stays deleted', SavedGuids(), '2 3 4 5 6')

Load({ m_Saved[1], m_Saved[2], m_Saved[3], m_Saved[4], m_Saved[5] })
Check('a second load and save keeps them', SavedGuids(), '2 3 4 5 6')

m_IsLoaded = { TREE = true, OTHER_MAP = true, PREFAB = true }
Load(Project())
Check('placed objects are saved from the level only', SavedGuids(), '1 2 4')

m_IsLoaded = {}
Load(Project())
Load({})
Check('the next project does not get them', SavedGuids(), '')
