-- What a project load cannot place or change stays in the project when it is saved, with all that it needs. Only the engine
-- and the database are stubs here. Run from the repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index, s_Class.static = s_Class, s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })

local function Copy(p_Value)
	if type(p_Value) ~= 'table' then return p_Value end
	local s_Copy = {}
	for l_Key, l_Value in pairs(p_Value) do
		if type(l_Value) ~= 'function' then s_Copy[l_Key] = Copy(l_Value) end
	end
	return s_Copy
end

-- ---- the engine ---------------------------------------------------------------------------------------------------
local LT = {}
LT.__index = LT
function Vec3(p_X, p_Y, p_Z) return { x = p_X or 0, y = p_Y or 0, z = p_Z or 0 } end
function LinearTransform(p_Left, p_Up, p_Forward, p_Trans)
	if p_Left ~= nil and p_Left.trans then return LinearTransform(p_Left.left, p_Left.up, p_Left.forward, p_Left.trans) end
	return setmetatable({ left = p_Left or Vec3(1), up = p_Up or Vec3(0, 1), forward = p_Forward or Vec3(0, 0, 1),
		trans = p_Trans or Vec3() }, LT)
end
LT.Clone = LinearTransform
local function At(p_X) return LinearTransform(nil, nil, nil, Vec3(p_X)) end
-- No object of this test is turned.
function ToWorld(p_Local, p_Parent) return At(p_Local.trans.x + p_Parent.trans.x) end
function ToLocal(p_World, p_Parent) return At(p_World.trans.x - p_Parent.trans.x) end
function SanitizeLT(p_Transform) return p_Transform end
function SanitizeEnum(p_Value) return p_Value end
function Guid(p_Text) return p_Text and tostring(p_Text):upper() end
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end

Events, Hooks = s_Noop, s_Noop
NetEvents = { Subscribe = function() end, Broadcast = function() end, BroadcastLocal = function() end, SendToLocal = function() end }
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end, GetTimeMS = function() return 0 end }
UpdatePass = { UpdatePass_PreSim = 1 }
PlayerManager = { GetPlayerByName = function(_, p_Name) return p_Name == 'ALICE' and {} or nil end }
json = { encode = Copy, decode = Copy }
ME_CONFIG, Realm, ProjectLoadingState = { LOAD_BATCH_SIZE = 100 }, {}, { Loaded = 0, PendingLevelLoad = 1, PendingProjectLoad = 2 }
EMPTY_GUID, PREVIEW_GUID, HAVOK_GUID = '00000000-0000-0000-0000-000000000000', 'PREVIEW', 'HAVOK'
EntityCreationParams = function() return {} end
ReferenceObjectData = function(p_Data) return p_Data end
ObjectBlueprint, SpatialPrefabBlueprint = ReferenceObjectData, ReferenceObjectData
InstanceParser = { GetPartition = function() return 'PARTITION' end }

local m_IsLoaded, m_IsRefused = {}, {}
local function Blueprint(p_Guid, p_Type)
	return { instanceGuid = p_Guid, partitionGuid = p_Guid, name = p_Guid, typeInfo = { name = p_Type }, needNetworkId = false, objects = {},
		Is = function(_, p_Name) return p_Name == p_Type or p_Name == 'Blueprint' end }
end
function Cast(p_Instance) return p_Instance end
local m_TempGuids = 0
function GenerateTempGuid() m_TempGuids = m_TempGuids + 1 return 'TEMP' .. m_TempGuids end
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return m_IsLoaded[p_Guid] and Blueprint(p_Guid, 'ObjectBlueprint') or nil end,
	FindDatabasePartition = function() end }
ResourceManager.SearchForInstanceByGuid = function(p_Self, p_Guid) return p_Self:FindInstanceByGuid(nil, p_Guid) end
EntityManager = { CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
	local s_Bus = nil
	GameObjectManager:OnEntityCreateFromBlueprint({ Call = function()
		s_Bus = not m_IsRefused[p_Blueprint.instanceGuid] and { entities = {} } or nil
		return s_Bus
	end }, p_Blueprint, p_Params.transform, p_Params.variationNameHash)
	return s_Bus
end }

-- ---- the editor ---------------------------------------------------------------------------------------------------
for _, l_Name in ipairs({ 'TerrainEditManager', 'BuildTest', 'ProjectDependencies', 'AuthoringProject', 'GameplayEdits', 'LevelConnections',
	'VehiclePartManager', 'WeaponModels', 'WeaponMotions', 'MapProject', 'StagedBundles', 'AssetCompiler', 'VehiclePreview',
	'ReplicatedEntities', 'PartitionSerializer', 'Placeholders', 'VehiclePartsProject' }) do
	_G[l_Name] = s_Noop
end
GameplayEdits = setmetatable({ UsedPartitions = function() return {} end }, getmetatable(s_Noop))
TerrainEditManager = { SaveIntoProject = function() return true end, LoadForProject = function() end }
VehicleParts = { Entries = function() return {} end }
SQL = s_Noop
for _, l_Name in ipairs({ 'EbxEdits', 'AssetFactory' }) do
	package.preload['__shared/' .. l_Name] = function() return dofile('ext/Shared/' .. l_Name .. '.lua') end
end
package.preload['SaveConverter'] = function() return {} end
package.preload['BuildLevel'] = function() return { PlacementOf = function() end } end
package.preload['AuthoringProject'] = function() return { Associate = function() return true end, ProjectRestored = function() end } end
package.preload['ShaderEditServer'] = function() return dofile('ext/Server/ShaderEditServer.lua') end
package.preload['GameplayProject'] = function() return dofile('ext/Server/GameplayProject.lua') end

Logger = class 'Logger'
local m_Log = ''
function Logger:Write() end
function Logger:WriteTable() end
function Logger:Warning(p_Text) m_Log = m_Log .. tostring(p_Text) .. '\n' end
Logger.Error = Logger.Warning

local m_Project
local m_Database = {
	Transaction = function(_, p_Save) return p_Save() end,
	SaveProject = function(_, _, _, _, _, p_Records) m_Project = { header = { id = 1 }, data = Copy(p_Records), ebx = {} } return true, nil, 1 end,
	SaveProjectShaders = function(_, _, p_Shaders) m_Project.shaders = Copy(p_Shaders) return true end,
	SaveProjectDependencies = function() return true end,
	SaveProjectAssets = function(_, _, p_Assets) m_Project.assets = Copy(p_Assets) return true end,
	SaveProjectEbx = function(_, _, _, p_Name, p_Partition)
		table.insert(m_Project.ebx, { name = p_Name, partition = p_Partition })
		return true
	end,
}
DataBaseManager = setmetatable(m_Database, { __index = function() return function() end end })

dofile('ext/Shared/Enums/Enums.lua')
for _, l_File in ipairs({ 'Shared/Types/CtrRef', 'Shared/Types/GameObjectParentData', 'Shared/Types/GameObject',
	'Shared/Types/GameObjectTransferData', 'Shared/Types/GameObjectSaveData', 'Shared/Modules/AssetFactory', 'Shared/Modules/AssetParts',
	'Shared/Modules/BlueprintRecords', 'Shared/Modules/GameObjectManager', 'Shared/Modules/CommandActions', 'Server/AssetManager',
	'Server/ServerTransactionManager', 'Server/ProjectObjects', 'Server/ProjectManager' }) do
	dofile('ext/' .. l_File .. '.lua')
end
if rawget(GameObjectManager, 'm_GameObjects') == nil then GameObjectManager = GameObjectManager(0) end
if rawget(CommandActions, 'SpawnGameObjectCommand') == nil then CommandActions = CommandActions(0) end
local GOM, STM, PM = GameObjectManager, ServerTransactionManager, ProjectManager
GOM.IsModeObject = function() return false end
function ProjectRecords:WriteProject(_, p_Records) m_Project[self.EXPORT_KEY] = Copy(p_Records) return true end
PM.EnsureProjectTables = function() end
PM.SetCurrentProjectHeader = function(p_Self) p_Self.m_CurrentProjectHeader = { id = 1, projectName = 'Test', mapName = 'MAP', gameModeName = 'MODE' } end
PM.ExportProject = function() return Copy(m_Project) end
PM.m_MapName, PM.m_GameMode = 'MAP', 'MODE'
PM:SetCurrentProjectHeader()

-- The author's prefab has one wall. The engine makes it from the wall's blueprint.
local ASSET = 'AAAA0000-0000-0000-0000-000000000001'
local WALL = { key = 'W', typeName = 'ReferenceObjectData', blueprint = { instanceGuid = 'WALL', partitionGuid = 'WALL', name = 'WALL' } }
local RECIPE = { name = 'Range', guid = ASSET, members = { WALL }, connections = {} }
AssetManager.Store = function() return true end
AssetManager.KeepVersion = function() end
AssetManager.LibraryInOrder = function() return {} end
AssetManager.PayloadFor = function() end
-- A refused prefab passes the check of the command (no depth), and fails when it is made.
function AssetFactory:Resolve(p_Guid, p_Depth) return m_IsLoaded.WALL and not (p_Depth and m_IsRefused[ASSET]) and Blueprint(p_Guid, 'PrefabBlueprint') or nil, 'no WALL', ASSET end
function AssetFactory:Materialize() return m_IsLoaded.WALL and {} or nil, 'no WALL' end
PrefabBlueprint = ReferenceObjectData
AssetManager.SerializeAsset = function() return m_IsLoaded.WALL and { ['$primaryInstance'] = ASSET, made = 'WITH THE WALL' } or nil, 'no WALL' end

local function Id(p_Number) return string.format('ED170121-0000-0000-0000-%012X', p_Number) end
local ROOT = { guid = nil, typeName = 'custom_root' }

local function Record(p_Number, p_Blueprint, p_Fields)
	local s_Record = { guid = Id(p_Number), name = p_Blueprint .. p_Number, origin = GameObjectOriginType.Custom, timeStamp = p_Number,
		transform = Copy(At(p_Number)), blueprintCtrRef = { instanceGuid = p_Blueprint, partitionGuid = p_Blueprint, name = p_Blueprint, typeName = 'ObjectBlueprint' } }
	for l_Key, l_Value in pairs(p_Fields or {}) do s_Record[l_Key] = l_Value end
	return s_Record
end

local function Vanilla(p_Number)
	local s_Object = GameObject(Record(p_Number, 'TREE', { transform = At(p_Number),
		origin = GameObjectOriginType.Vanilla, variation = 0, isDeleted = false, isEnabled = true }))
	s_Object.blueprintCtrRef, s_Object.originalRef = CtrRef(s_Object.blueprintCtrRef), CtrRef { instanceGuid = 'REFERENCE', partitionGuid = 'LEVEL' }
	s_Object.parentData, s_Object.gameEntities, s_Object.children, s_Object.overrides = GameObjectParentData(ROOT), {}, {}, {}
	GOM.m_GameObjects[Id(p_Number)] = s_Object
	return s_Object
end

-- p_Vanilla: the numbers of the objects of the level
local function Load(p_Loaded, p_Vanilla)
	m_IsLoaded, m_Log = p_Loaded, ''
	GOM:RegisterVars()
	STM:RegisterVars()
	BlueprintRecords:ResetVars()
	for _, l_Number in ipairs(p_Vanilla or {}) do Vanilla(l_Number) end
	PM.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
	PM.m_GUID_To_Timestamps, PM.m_MapChanges = {}, {}
	PM:OnUpdatePass(0, UpdatePass.UpdatePass_PreSim)
	local s_Commands = STM.m_Queue
	STM.m_Queue = {}
	STM:_executeCommands(s_Commands, UpdatePass.UpdatePass_PreSim)
	STM.m_LoadingInProgress = false
end

local function Save()
	assert(PM:SaveProjectCoroutine({ projectName = 'Test' }))
	local s_ByNumber, s_Numbers = {}, {}
	for _, l_Record in ipairs(m_Project.data) do
		assert(l_Record.parts == nil, 'a save holds parts as records of their own')
		local s_Number = tonumber(l_Record.guid:sub(-4), 16)
		assert(s_ByNumber[s_Number] == nil, 'record ' .. s_Number .. ' is saved twice')
		s_ByNumber[s_Number] = l_Record
		table.insert(s_Numbers, s_Number)
	end
	return s_ByNumber, table.concat(s_Numbers, ' ')
end

local s_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and '  PASS ' or '  FAIL ') .. p_Name)
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

local function Send(p_Type, p_Data)
	return STM:_executeCommands({ { type = p_Type, sender = 'ALICE', gameObjectTransferData = p_Data } }, UpdatePass.UpdatePass_PreSim)
end

local CUSTOM, CHILD, VANILLA = GameObjectOriginType.Custom, GameObjectOriginType.CustomChild, GameObjectOriginType.Vanilla
local s_WallGuid = AssetParts:PartGuid(Id(4), 'Range', 'W')
local s_WallNumber = tonumber(s_WallGuid:sub(-4), 16)
local function Project()
	return { header = { id = 1 }, assets = { { name = 'Range', recipe = Copy(RECIPE) } },
		ebx = { { name = 'MapEditorAssets/Range', partition = { ['$primaryInstance'] = ASSET, made = 'BEFORE' } } }, data = {
			Record(1, 'TREE'),
			Record(2, 'OTHER_MAP', { variation = 9 }), Record(3, 'PART', { origin = CHILD, isDeleted = true, parentData = { guid = Id(2) } }),
			Record(4, ASSET),
			Record(s_WallNumber, 'WALL', { guid = s_WallGuid, name = 'My wall', parentData = { guid = Id(4) } }),
		},
		blueprintRecords = { { op = 'set', path = { 'x' }, value = 1, target = { instance = 'OTHER_MAP', partition = 'OTHER_MAP' } } },
		projectObjects = { { item = { id = 'other_map', name = 'Other' }, bundle = {}, blueprints = { 'OTHER_MAP' } } },
		shaders = { { surfaceKey = 'S', data = 'D', name = 'Mine' } } }
end
PrivateSurfaces = { Create = function() return nil, 'no surface' end }

-- ---- placed objects and what they need -----------------------------------------------------------------------------
AssetFactory.m_Recipes = {}
m_Project = Project()
ProjectObjects:RestoreFromProject(m_Project.projectObjects)
Load({ TREE = true })
local s_Saved, s_List = Save()
Check('objects that were not placed are saved with their parts: ' .. s_List, GetLength(s_Saved) == 5)
Check('as they were', s_Saved[2] and s_Saved[2].variation == 9 and s_Saved[3].isDeleted == true and s_Saved[s_WallNumber].name == 'My wall')
Check('the recipe of an unplaced prefab is saved', m_Project.assets[1] ~= nil and m_Project.assets[1].name == 'Range')
Check('and the bake that it had', m_Project.ebx[1] ~= nil and m_Project.ebx[1].partition.made == 'BEFORE')
Check('the bundle of an unplaced object of another level is saved', #m_Project.projectObjects == 1)
Check('the shared records of its blueprint are saved', #m_Project.blueprintRecords == 1)
Check('an edited surface that this level cannot make is saved', #m_Project.shaders == 1)
Check('its prefab cannot be deleted', tostring(select(2, AssetManager:Delete('Range'))):find('could not place', 1, true) ~= nil)
local s_State = STM:LoadState()
Check('the author is told about two objects', s_State.unplaced == 2 and s_State.unchanged == 0)

local function Reasons()
	local s_Reasons = {}
	for l_Text in pairs(STM:LoadState().refused) do table.insert(s_Reasons, l_Text) end
	table.sort(s_Reasons)
	return table.concat(s_Reasons, '\n'), #s_Reasons
end
local s_Text, s_Lines = Reasons()
Check('and why, by name: ' .. s_Text, s_Lines == 2 and s_Text:find("The prefab 'Range' cannot be placed here. no WALL", 1, true) ~= nil and
	s_Text:find('OTHER_MAP2', 1, true) ~= nil)
Check('and that a save keeps them', select(2, s_Text:gsub('kept in the project', '')) == 2 and not s_Text:find('removes', 1, true))

-- The engine of this test makes no parts, so there is none to delete.
table.remove(m_Project.data, 3)
Load({ TREE = true, OTHER_MAP = true, WALL = true })
s_Saved, s_List = Save()
Check('nothing is left to tell', select(2, Reasons()) == 0)
Check('a level that has the blueprints places them again', #STM:GetUnplaced() == 0 and GOM:GetGameObject(Id(2)).variation == 9 and
	GOM:GetGameObject(s_WallGuid) ~= nil and s_Saved[s_WallNumber].name == 'My wall')
Check('and makes the bake anew', m_Project.ebx[1].partition.made == 'WITH THE WALL')

GOM:DeleteGameObject(Id(1))
s_Saved = Save()
Check('an object that was placed and then deleted stays deleted', s_Saved[1] == nil and s_Saved[2] ~= nil)

-- ---- one part of a placed prefab ------------------------------------------------------------------------------------
m_Project = Project()
m_Project.data = { Record(4, ASSET), Record(6, 'OTHER_MAP', { parentData = { guid = Id(4) } }) }
Load({ WALL = true })
s_Saved = Save()
Check('a part that was not placed is saved, its prefab is in the level', GOM:GetGameObject(Id(4)) ~= nil and s_Saved[6] ~= nil)
GOM:GetGameObject(Id(4)).transform = At(104)
s_Saved = Save()
Check('it moves with its prefab', s_Saved[6].transform.trans.x == 106)
GOM:DeleteGameObject(Id(4))
s_Saved = Save()
Check('it goes with its prefab', s_Saved[6] == nil)

-- ---- objects of the level -------------------------------------------------------------------------------------------
local function LevelProject()
	return { header = { id = 1 }, data = {
		Record(10, 'OTHER_MAP', { originalRef = { instanceGuid = 'REFERENCE', partitionGuid = 'LEVEL' }, overrides = { x = { op = 'set', path = { 'x' }, value = 1 } } }),
		Record(11, 'TREE', { origin = VANILLA, name = 'My tree' }), Record(12, 'TREE', { origin = VANILLA, isDeleted = true }),
	} }
end

for _, l_Case in ipairs({ 'the level lacks its blueprint', 'the engine refuses its entities' }) do
	m_Project = LevelProject()
	m_IsRefused = { OTHER_MAP = l_Case ~= 'the level lacks its blueprint' }
	Load({ TREE = true, OTHER_MAP = m_IsRefused.OTHER_MAP }, { 10, 11, 12 })
	local s_Tree = GOM:GetGameObject(Id(10))
	Check('an object of the level comes back when its changed one fails: ' .. l_Case, s_Tree.origin == VANILLA and not s_Tree.isDeleted)
	s_Saved = Save()
	Check('and its record is saved, not a deletion', s_Saved[10] ~= nil and not s_Saved[10].isDeleted and s_Saved[10].overrides ~= nil and
		s_Saved[10].blueprintCtrRef.instanceGuid == 'OTHER_MAP')
end

local s_Count = Send('SetTransformCommand', { guid = Id(10), transform = At(1) })
Check('an edit that the save would not hold is refused', s_Count == 0 and GOM:GetGameObject(Id(10)).transform.trans.x == 10)
Check('selecting it is not', Send('SelectGameObjectCommand', { guid = Id(10) }) == 1)

m_IsRefused = {}
m_Project = LevelProject()
Load({ TREE = true, OTHER_MAP = true }, { 10 })
s_Saved, s_List = Save()
Check('changes of objects that this level does not have are saved: ' .. s_List, s_Saved[11] ~= nil and s_Saved[11].name == 'My tree' and
	s_Saved[12] ~= nil and s_Saved[12].isDeleted == true)
s_State = STM:LoadState()
Check('and counted apart', s_State.unplaced == 0 and s_State.unchanged == 2)
s_Text, s_Lines = Reasons()
Check('and named: ' .. s_Text, s_Lines == 2 and s_Text:find("The changes of 'My tree'. This level and game mode do not have", 1, true) ~= nil)

PM:DropUnplaced()
s_Saved, s_List = Save()
Check('and are not named any more once they are removed', select(2, Reasons()) == 0)
Check('the author can remove them: ' .. s_List, s_Saved[10] ~= nil and s_Saved[11] == nil and s_Saved[12] == nil)

-- ---- live edits -----------------------------------------------------------------------------------------------------
m_Project = { header = { id = 1 }, data = {} }
Load({ TREE = true }, { 10 })
m_IsRefused = { TREE = true }
Check('a variation that the engine refuses is refused', Send('SetVariationCommand', { guid = Id(10), variation = 3 }) == 0)
s_Saved = Save()
Check('and the object of the level stays', not GOM:GetGameObject(Id(10)).isDeleted and s_Saved[10] == nil)

-- An object of the author whose respawn fails, as after an edit of its prefab.
local m_Told = nil
NetEvents.BroadcastLocal = function(_, p_Name, p_State)
	if p_Name == 'ServerTransactionManager:Unplaced' then m_Told = p_State end
end
local function Update() STM.m_ReadyToProcess = true STM:OnUpdatePass(0, UpdatePass.UpdatePass_PreSim) end

local function LoadPrefab()
	m_IsRefused, m_Told = {}, nil
	m_Project = Project()
	m_Project.data = { Record(4, ASSET, { variation = 5 }), Record(s_WallNumber, 'WALL', { guid = s_WallGuid, name = 'My wall', parentData = { guid = Id(4) } }),
		Record(6, 'TREE', { parentData = { guid = Id(4) } }) }
	Load({ WALL = true, TREE = true })
	assert(#STM:GetUnplaced() == 0 and GOM:GetGameObject(Id(4)) and GOM:GetGameObject(s_WallGuid) and GOM:GetGameObject(Id(6)), m_Log)
end

local function Respawn(p_PartVariation)
	local s_Data = Copy(GOM:GetGameObject(Id(4)):GetGameObjectTransferData())
	s_Data.transform, s_Data.parts = At(4), GOM:GetChangedParts(GOM:GetGameObject(Id(4)))
	for _, l_Part in ipairs(s_Data.parts) do
		if l_Part.guid == Id(6) then l_Part.variation = p_PartVariation or l_Part.variation end
	end
	return Send('SpawnGameObjectCommand', s_Data), s_Data
end

LoadPrefab()
m_IsLoaded.WALL = nil
local s_Sent, s_Data = Respawn()
Check('a prefab that cannot be made again stays in the level as it was', s_Sent == 0 and #STM:GetUnplaced() == 0 and
	GOM:GetGameObject(Id(4)) ~= nil and not GOM:GetGameObject(Id(4)).isDeleted and GOM:GetGameObject(s_WallGuid) ~= nil)

LoadPrefab()
m_IsRefused = { [ASSET] = true }
s_Sent, s_Data = Respawn()
s_Saved, s_List = Save()
Check('a prefab whose respawn fails is saved with its parts: ' .. s_List, s_Sent == 0 and s_Saved[4] ~= nil and s_Saved[4].variation == 5 and
	not s_Saved[4].isDeleted and s_Saved[s_WallNumber] ~= nil and s_Saved[s_WallNumber].name == 'My wall' and s_Saved[6] ~= nil)
Update()
Check('the author is told', m_Told ~= nil and m_Told.unplaced == 1)
Check('a move of it is refused', Send('SetTransformCommand', { guid = Id(4), transform = At(1) }) == 0)

m_IsRefused = {}
s_Sent = Send('SpawnGameObjectCommand', s_Data)
Check('it can be placed again, and the kept record goes', s_Sent == 1 and #STM:GetUnplaced() == 0 and
	Send('SetTransformCommand', { guid = Id(4), transform = At(1) }) == 1)

LoadPrefab()
m_IsRefused = { [ASSET] = true }
Respawn()
s_Sent = Send('DeleteGameObjectCommand', { guid = Id(4) })
s_Saved = Save()
Check('the author can delete it, for every client too', s_Sent == 1 and s_Saved[4] == nil and s_Saved[s_WallNumber] == nil and s_Saved[6] == nil)

LoadPrefab()
m_IsRefused = { TREE = true }
Respawn(8)
s_Saved = Save()
Check('a part whose respawn fails is saved, its prefab is in the level', GOM:GetGameObject(Id(4)) ~= nil and GOM:GetGameObject(Id(6)) == nil and
	s_Saved[6] ~= nil and not s_Saved[6].isDeleted)

m_Project = LevelProject()
Load({ TREE = true, OTHER_MAP = true }, { 10, 11, 12 })
m_IsRefused = { OTHER_MAP = true }
Send('SetVariationCommand', { guid = Id(10), variation = 3 })
s_Saved = Save()
Check('a changed object of the level is saved when its next change fails', GOM:GetGameObject(Id(10)).origin == VANILLA and s_Saved[10] ~= nil and
	s_Saved[10].blueprintCtrRef.instanceGuid == 'OTHER_MAP' and s_Saved[10].overrides ~= nil)
s_Sent = Send('DeleteGameObjectCommand', { guid = Id(10) })
s_Saved = Save()
Check('the author can delete it as well', s_Sent == 1 and s_Saved[10].isDeleted == true and #STM:GetUnplaced() == 0)
Send('UndeleteGameObjectCommand', { guid = Id(10), origin = VANILLA })
s_Saved = Save()
Check('an undo of that brings the kept record back', s_Saved[10] ~= nil and not s_Saved[10].isDeleted and s_Saved[10].overrides ~= nil)

s_Sent = Send('SetVariationCommand', { guid = Id(10), variation = 0 })
Check('its records are more than a variation, so an undo of that is refused', s_Sent == 0 and #STM:GetUnplaced() == 1)

m_IsRefused = {}
Load({ TREE = true, OTHER_MAP = true }, { 10, 11, 12 })
Check('and the next load that can place it ends the refusal', #STM:GetUnplaced() == 0 and
	Send('SetTransformCommand', { guid = Id(10), transform = At(1) }) == 1)

-- ---- undo ------------------------------------------------------------------------------------------------------------
local m_Refused = nil
NetEvents.SendToLocal = function(_, p_Name, _, p_Data)
	if p_Name == 'ServerTransactionManager:CommandRefused' then m_Refused = p_Data end
end

local function LoseVariation()
	m_Project = { header = { id = 1 }, data = {} }
	m_IsRefused = {}
	Load({ TREE = true }, { 10 })
	assert(Send('SetVariationCommand', { guid = Id(10), variation = 3 }) == 1)
	m_IsRefused = { TREE = true }
	assert(Send('SetVariationCommand', { guid = Id(10), variation = 5 }) == 0 and #STM:GetUnplaced() == 1)
end

LoseVariation()
m_Refused = nil
Send('SetTransformCommand', { guid = Id(10), transform = At(1) })
Check('the refusal of a kept object is final, so its step leaves the history', m_Refused ~= nil and m_Refused.final == true)
s_Sent = Send('SetVariationCommand', { guid = Id(10), variation = 0 })
s_Saved = Save()
Check('an undo to the variation of the level needs no kept record', s_Sent == 1 and #STM:GetUnplaced() == 0 and s_Saved[10] == nil and
	GOM:GetGameObject(Id(10)).origin == VANILLA)
Check('and the object can be changed again', Send('SetTransformCommand', { guid = Id(10), transform = At(1) }) == 1)

m_IsRefused = {}
m_Project = { header = { id = 1 }, data = { Record(1, 'TREE') } }
Load({ TREE = true })
s_Data = Copy(GOM:GetGameObject(Id(1)):GetGameObjectTransferData())
s_Data.transform = At(1)
m_IsRefused = { TREE = true }
Send('SetVariationCommand', { guid = Id(1), variation = 3 })
Send('DeleteGameObjectCommand', { guid = Id(1) })
s_Saved = Save()
Check('a lost object that the author deletes is not saved', s_Saved[1] == nil)
s_Sent = Send('SpawnGameObjectCommand', s_Data)
s_Saved = Save()
Check('when the undo of that fails, it is saved again', s_Sent == 0 and s_Saved[1] ~= nil and #STM:GetUnplaced() == 1)

-- ---- a prefab that gets lost after its part --------------------------------------------------------------------------
local function LosePrefab(p_Move)
	m_IsRefused = {}
	m_Project = Project()
	m_Project.data = { Record(4, ASSET), Record(6, 'OTHER_MAP', { parentData = { guid = Id(4) } }) }
	Load({ WALL = true })
	assert(#STM:GetUnplaced() == 1)
	if p_Move then GOM:GetGameObject(Id(4)).transform = At(104) end
	local s_Prefab = Copy(GOM:GetGameObject(Id(4)):GetGameObjectTransferData())
	s_Prefab.transform, s_Prefab.parts = At(p_Move and 104 or 4), {}
	m_IsRefused = { [ASSET] = true }
	assert(Send('SpawnGameObjectCommand', s_Prefab) == 0)
	return Save()
end
s_Saved, s_List = LosePrefab()
Check('a part and then its prefab get lost, and both are saved: ' .. s_List, s_Saved[4] ~= nil and s_Saved[6] ~= nil)
s_Saved = LosePrefab(true)
Check('the part where the prefab was last', s_Saved[4].transform.trans.x == 104 and s_Saved[6].transform.trans.x == 106)
Send('DeleteGameObjectCommand', { guid = Id(4) })
s_Saved, s_List = Save()
Check('both go when the author deletes the prefab: ' .. s_List, s_Saved[4] == nil and s_Saved[6] == nil)

-- The part is in one that the prefab makes, which has no record.
m_IsRefused = {}
m_Project = Project()
m_Project.data = { Record(4, ASSET) }
Load({ WALL = true })
local s_Inner = Vanilla(7)
s_Inner.origin, s_Inner.parentData = CHILD, GameObjectParentData({ guid = Id(4) })
table.insert(GOM:GetGameObject(Id(4)).children, s_Inner)
STM:KeepLost({ Record(8, 'TREE', { parentData = { guid = Id(7) } }) })
STM:KeepLost({ Record(4, ASSET) })
GOM.m_GameObjects[Id(7)], GOM.m_GameObjects[Id(4)] = nil, nil
s_Saved = Save()
Check('a part deeper in the prefab as well', s_Saved[8] ~= nil)

-- ---- a load before the first client ---------------------------------------------------------------------------------
m_IsRefused = {}
m_Project = { header = { id = 1 }, data = { Record(20, 'TREE', { origin = VANILLA, transform = Copy(At(77)), name = 'My tree' }),
	Record(21, 'TREE', { origin = VANILLA, transform = Copy(At(78)), parentData = { guid = Id(20) } }), Record(22, 'OTHER_MAP') } }
Load({ TREE = true })
Check('objects that only the client makes are kept, and the load is not done', #STM:GetUnplaced() == 2 and not STM:LoadState().done)
local m_Progress = nil
NetEvents.BroadcastLocal = function(_, p_Name, p_State)
	if p_Name == 'ServerTransactionManager:LoadProgress' then m_Progress = p_State end
end
Vanilla(20)
Vanilla(21)
STM:OnRealmsSynced()
Update()
Check('they get their changes when the client has sent them', #STM:GetUnplaced() == 1 and
	GOM:GetGameObject(Id(20)).transform.trans.x == 77 and GOM:GetGameObject(Id(20)).name == 'My tree' and
	GOM:GetGameObject(Id(21)).transform.trans.x == 78)
Check('the load is done then, with one object that was not placed', m_Progress ~= nil and m_Progress.done and m_Progress.unplaced == 1 and
	m_Progress.unchanged == 0)
s_Text, s_Lines = Reasons()
Check('only that one is named: ' .. s_Text, s_Lines == 1 and s_Text:find('OTHER_MAP22', 1, true) ~= nil and m_Progress.refused[s_Text] == true)
Check('and the author can change them', Send('SetTransformCommand', { guid = Id(20), transform = At(5) }) == 1)

m_Project = { header = { id = 1 }, data = { Record(20, 'TREE', { origin = VANILLA }) } }
Load({ TREE = true })
STM:OnRealmsSynced()
Check('one that the client does not have either stays kept, and the load is done', #STM:GetUnplaced() == 1 and STM:LoadState().done)
Check('and is named', select(2, Reasons()) == 1)

-- ---- whether a click can select an object ----------------------------------------------------------------------------
-- 30 holds 31, and 31 holds 32.
local function LoadTree(p_Data)
	m_Project = { header = { id = 1 }, data = p_Data }
	local s_Register = GOM.RegisterVars
	GOM.RegisterVars = function(p_Self)
		s_Register(p_Self)
		local s_Objects = { Vanilla(30), Vanilla(31), Vanilla(32) }
		for i = 1, 2 do
			s_Objects[i].children = { s_Objects[i + 1] }
			s_Objects[i + 1].parentData = GameObjectParentData({ guid = Id(29 + i), typeName = 'PrefabBlueprint' })
		end
	end
	Load({ TREE = true })
	GOM.RegisterVars = s_Register
end
local function Selectable(p_Number, p_IsSelectable)
	assert(Send('SetSelectableCommand', { guid = Id(p_Number), isSelectable = p_IsSelectable }) == 1)
end
local function Flags()
	local s_Flags = {}
	for i = 30, 32 do s_Flags[#s_Flags + 1] = GOM:GetGameObject(Id(i)).isSelectable and 'on' or 'off' end
	return table.concat(s_Flags, ' ')
end

LoadTree({})
Selectable(30, false)
Selectable(31, true)
Selectable(32, false)
s_Saved, s_List = Save()
local s_Before = Copy(m_Project.data)
Check('a save has it where it is not that of the parent: ' .. s_List, s_Saved[30].isSelectable == false and s_Saved[31].isSelectable == true and
	s_Saved[32].isSelectable == false)
LoadTree(m_Project.data)
Check('a load gives each object its own: ' .. Flags(), Flags() == 'off on off')
Save()
Check('and the next save is the same', require('__shared/EbxEdits').SameValue(m_Project.data, s_Before))
Selectable(30, true)
s_Saved, s_List = Save()
Check('the parts follow a change of the parent, and nothing is left to save: [' .. s_List .. ']', Flags() == 'on on on' and s_List == '')

Selectable(30, false)
s_Saved, s_List = Save()
Check('only this changed, so a build does not need it: ' .. s_List, s_List == '30' and s_Saved[30].isEditorOnly == true)
LoadTree(m_Project.data)
Send('SetTransformCommand', { guid = Id(30), transform = At(5) })
s_Saved = Save()
Check('it does after a move', s_Saved[30].isEditorOnly == nil and s_Saved[30].isSelectable == false)

print(s_Failed == 0 and 'unplaced objects: all checks passed' or 'unplaced objects: ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
