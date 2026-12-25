-- Offline test (no game): an object that a click cannot select. The save has it only when it is off, and it stays when the
-- object is made again, loaded, or sent to a player who joins. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

-- Their __init subscribes to the game.
local IS_BARE = { GameObjectManager = true, ClientTransactionManager = true, MapEditorClient = true }

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		if IS_BARE[p_Name] then return p_Self end
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

function Logger() return s_Noop end
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
function Guid(p_Value) return p_Value end
Events, NetEvents, Hooks, VehiclePreview = s_Noop, s_Noop, s_Noop, s_Noop
EMPTY_GUID, PREVIEW_GUID = 'empty', 'preview'
Realm, ME_CONFIG, ProjectLoadingState = {}, {}, { Loaded = 0 }
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return false end, GetTimeMS = function() return 0 end }
BlueprintRecords = { BlueprintHasLayer = function() return false end, GetBlueprintOverrides = function() end }
DataBaseManager, ServerTransactionManager = {}, {}
package.preload['__shared/EbxEdits'] = function() return dofile('ext/Shared/EbxEdits.lua') end
for _, l_Name in ipairs({ 'ShaderEditServer', 'GameplayProject', 'SaveConverter', 'BuildLevel', 'AuthoringProject' }) do
	package.preload[l_Name] = function() return s_Noop end
end
dofile('ext/Shared/Enums/Enums.lua')
dofile('ext/Shared/Types/GameObject.lua')
dofile('ext/Shared/Types/GameObjectSaveData.lua')
dofile('ext/Shared/Modules/AssetFactory.lua')
AssetFactory.TableToTransform = function(p_Table) return p_Table end
dofile('ext/Shared/Modules/AssetParts.lua')
dofile('ext/Shared/Modules/GameObjectManager.lua')
dofile('ext/Shared/Modules/CommandActions.lua')
dofile('ext/Server/ProjectManager.lua')

local s_Failed = 0
local function Check(p_What, p_Ok)
	print((p_Ok and 'PASS  ' or 'FAIL  ') .. p_What)
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

local GOM = GameObjectManager
GOM.UntrackDescendants, GOM.ForgetEntitiesOf, GOM.EnterInPrefab = function() end, function() end, function() end
GOM.IsModeObject = function() return false end
GOM.m_GameObjects, GOM.m_ReplacedVanilla, GOM.m_VanillaGameObjectGuids = {}, {}, {}
GOM.m_InstanceClones, GOM.m_PendingReinstantiate, GOM.m_Placeholders = {}, {}, {}
GOM.m_DeletedTimeStamps, GOM.m_EntityOwners = {}, {}

local function Table(p_Self) return p_Self end
local ROOT = { guid = EMPTY_GUID, GetTable = Table }
local PLACE = { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 }, trans = { x = 0, y = 0, z = 0 } }
function PLACE:Clone() return self end
function LinearTransform() return PLACE end
function ToLocal() return PLACE end
function ToWorld() return PLACE end
function GameObjectParentData(p_Data) return { guid = p_Data.guid, GetTable = Table } end

local function New(p_Guid, p_Origin, p_Children, p_Blueprint)
	local s_Reference = { instanceGuid = p_Blueprint or 'BLUEPRINT', partitionGuid = 'PARTITION', name = 'Tree', GetTable = Table }
	local s_Object = GameObject { guid = p_Guid, name = 'Tree', origin = p_Origin, blueprintCtrRef = s_Reference, originalRef = s_Reference,
		parentData = ROOT, transform = PLACE, variation = 0, isDeleted = false, isEnabled = true, children = p_Children }
	GOM.m_GameObjects[p_Guid] = s_Object
	for _, l_Child in ipairs(p_Children or {}) do
		l_Child.parentData = { guid = p_Guid, GetTable = Table }
	end
	return s_Object
end

GOM.InvokeBlueprintSpawn = function(p_Self, p_Guid, _, _, _, _, _, p_Variation)
	local s_New = New('TEMP', GameObjectOriginType.Custom)
	s_New.variation = p_Variation
	p_Self:ResolveRootObject(s_New, { customGuid = p_Guid, parentData = ROOT })
	return true
end

local function Set(p_Guid, p_IsSelectable)
	return CommandActions.SetSelectable(nil, { type = CommandActionType.SetSelectableCommand,
		gameObjectTransferData = { guid = p_Guid, isSelectable = p_IsSelectable } })
end
local function Save(p_Object) return GameObjectSaveData(p_Object):GetAsTable() end

local s_Child = New('CHILD', GameObjectOriginType.Vanilla)
local s_Tree = New('TREE', GameObjectOriginType.Vanilla, { s_Child })
Check('an object that nobody touched has nothing about it in the save', Save(s_Tree).isSelectable == nil and not s_Tree:IsUserModified())

local s_Result, s_Response = Set('TREE', false)
Check('the command tells the editor', s_Response == CARResponseType.Success and s_Result.type == CARType.SetSelectable and
	s_Result.gameObjectTransferData.isSelectable == false and s_Result.gameObjectTransferData.origin == GameObjectOriginType.Vanilla)
Check('off is saved', s_Tree:IsUserModified() and Save(s_Tree).isSelectable == false)
Check('the children follow and are not saved', s_Child.isSelectable == false and not s_Child:IsUserModified())

GOM:SetVariation('TREE', 7)
local s_Copy = GOM.m_GameObjects.TREE
Check('an object that is made again stays off', s_Copy ~= s_Tree and s_Copy.isSelectable == false)
GOM:SetVariation('TREE', 0)
Check('and so does the object of the level that comes back', GOM.m_GameObjects.TREE == s_Tree and s_Tree.isSelectable == false)
GOM:SetVariation('TREE', 7)
Set('TREE', true)
GOM:SetVariation('TREE', 0)
Check('a change in between is kept', GOM.m_GameObjects.TREE.isSelectable == true)

s_Tree = New('TREE', GameObjectOriginType.Vanilla, { s_Child })
Set('TREE', false)
Set('TREE', true)
Check('on again leaves nothing to save', s_Child.isSelectable and not s_Tree:IsUserModified() and Save(s_Tree).isSelectable == nil)
Check('a missing object is a failed command', select(2, Set('GONE', false)) == CARResponseType.Failure)

-- A project load.
local s_Commands
ServerTransactionManager.QueueCommands = function(_, p_Commands) s_Commands = p_Commands end
ServerTransactionManager.SetLoadingProjectLastTransactionId = function() end
local function Load(p_Origin, p_IsSelectable)
	local s_Data = { { guid = 'TREE', origin = p_Origin, isSelectable = p_IsSelectable, name = 'Tree', parentData = ROOT, blueprintCtrRef = { name = 'Tree' } } }
	ProjectManager:CreateAndExecuteImitationCommands(s_Data, s_Data)
	return s_Commands
end
Load(GameObjectOriginType.Vanilla, false)
Check('a load sets it for an object of the level', #s_Commands == 2 and s_Commands[2].type == 'SetSelectableCommand' and
	s_Commands[2].gameObjectTransferData.isSelectable == false)
Check('a save without it loads as before', #Load(GameObjectOriginType.Vanilla) == 1)
Check('a load places an object with it', Load(GameObjectOriginType.Custom, false)[1].gameObjectTransferData.isSelectable == false and #s_Commands == 1)
Check('and one without it as the object that it is in', Load(GameObjectOriginType.Custom)[1].gameObjectTransferData.isSelectable == nil)

GOM:SpawnInPlace('server', { guid = 'NEW', name = 'Tree', blueprintCtrRef = {}, variation = 0, transform = PLACE, isSelectable = false })
Check('the spawn of a load or a join applies it', GOM.m_GameObjects.NEW.isSelectable == false)
GOM:SpawnInPlace('server', { guid = 'NEW', name = 'Tree', blueprintCtrRef = {}, variation = 0, transform = PLACE })
Check('a spawn without it is selectable', GOM.m_GameObjects.NEW.isSelectable == true)
local s_Part = New('PART', GameObjectOriginType.Custom)
New('PREFAB', GameObjectOriginType.Custom, { s_Part }).isSelectable = false
GOM:RestoreNameAndState({ guid = 'PART', name = 'Tree' })
Check('in an object that is off it is off', s_Part.isSelectable == false and Save(s_Part).isSelectable == nil)
GOM:RestoreNameAndState({ guid = 'PART', name = 'Tree', isSelectable = true })

-- A placed asset: the save, the join and a respawn go through Update and SpawnsOf.
local ASSET = 'ED170121-0000-0000-0000-000000000001'
AssetFactory:SetRecipe({ name = 'Camp', guid = 'AAAA0000-0000-0000-0000-000000000001', connections = {}, members = {
	{ key = 'A', typeName = 'ReferenceObjectData', label = 'Tent', transform = PLACE, blueprint = { instanceGuid = 'TENT', name = 'Tent' } } } })
local s_PartGuid = AssetParts:PartGuid(ASSET, 'Camp', 'A')
local function Camp(p_IsSelectable, p_IsPartSelectable)
	local s_Data = { guid = ASSET, isSelectable = p_IsSelectable, transform = PLACE, overrides = {},
		blueprintCtrRef = AssetParts.ReferenceTo(AssetFactory:GetRecipe('Camp')), parts = { { guid = s_PartGuid, name = 'Tent', variation = 0,
			isEnabled = true, isSelectable = p_IsPartSelectable, transform = PLACE, overrides = {}, parentData = { guid = ASSET } } } }
	return s_Data, AssetParts:Update(s_Data)
end
local s_Data, s_Report = Camp(true, false)
Check('a part keeps it, and the asset does not count it as a change', #s_Data.parts == 1 and next(s_Report.changes) == nil and
	AssetParts:SpawnsOf(s_Data)[1].isSelectable == false)
Check('a part without it is no change', #Camp(true, true).parts == 0)
Check('the parts of an asset that is off are not listed one by one', #Camp(false, false).parts == 0)
s_Data = Camp(false, true)
Check('a part that is on in an asset that is off keeps it', #s_Data.parts == 1 and AssetParts:SpawnsOf(s_Data)[1].isSelectable == true)

-- A player who joins.
dofile('ext/Client/ClientTransactionManager.lua')
function GetChanges(p_Old, p_New)
	local s_Changes = {}
	for l_Key, l_Value in pairs(p_New) do
		if p_Old[l_Key] ~= l_Value then table.insert(s_Changes, l_Key) end
	end
	return s_Changes
end
ClientTransactionManager.QueueCommands = function(_, p_Commands) s_Commands = p_Commands end
New('TREE', GameObjectOriginType.Vanilla)
ClientTransactionManager:SyncClientTransferDatas({ { guid = 'TREE', isDeleted = false, isSelectable = false } })
Check('a join sets it on an object of the level', #s_Commands == 1 and s_Commands[1].type == 'SetSelectableCommand' and
	s_Commands[1].gameObjectTransferData.isSelectable == false)

-- The asset was off, and then its part was put on again. The client has both on.
s_Child = New('CHILD', GameObjectOriginType.Vanilla)
New('TREE', GameObjectOriginType.Vanilla, { s_Child })
ClientTransactionManager:SyncClientTransferDatas({ { guid = 'CHILD', parentData = { guid = 'TREE' }, isDeleted = false, isSelectable = true, timeStamp = 2 },
	{ guid = 'TREE', isDeleted = false, isSelectable = false, timeStamp = 1 } })
for _, l_Command in ipairs(s_Commands) do Set(l_Command.gameObjectTransferData.guid, l_Command.gameObjectTransferData.isSelectable) end
Check('a join keeps an object that is on in one that is off', s_Child.isSelectable == true and GOM.m_GameObjects.TREE.isSelectable == false)

-- A click in the level: three objects in a row at 10, 20 and 30.
local s_Require = require
require = function() return s_Noop end
json = { decode = function(p_Value) return p_Value end }
local s_Vector = {}
s_Vector.__index = s_Vector
s_Vector.__add = function(a, b) return Vec3(a.x + b.x) end
s_Vector.__mul = function(a, b) return Vec3(a.x * b) end
function Vec3(p_X) return setmetatable({ x = p_X }, s_Vector) end
RayCastFlags = {}
local m_Answer = nil
VehicleOwners = { Find = function(_, p_Hit, p_Found)
	local s_Wall = p_Hit.rigidBody.wall
	if s_Wall.isVehicle then m_Answer = function() p_Found(s_Wall.guid) end end
	return s_Wall.isVehicle == true
end }
LevelView = { FindCursor = function() return {}, 0, 0 end, GetRay = function() return Vec3(0), Vec3(1) end }
local s_Walls = { { x = 10, guid = 'F1' }, { x = 20, guid = 'F2' }, { x = 30, guid = 'F3' } }
RaycastManager = { Raycast = function(_, p_From)
	for i, l_Wall in ipairs(s_Walls) do
		if l_Wall.x > p_From.x then return { position = Vec3(l_Wall.x), rigidBody = { instanceId = i, wall = l_Wall } } end
	end
end }
for i, l_Wall in ipairs(s_Walls) do GOM.m_EntityOwners[i] = New(l_Wall.guid, GameObjectOriginType.Custom) end
local s_Picked
WebUI = { ExecuteJS = function(_, p_Code) s_Picked = p_Code end }
dofile('ext/Client/__init__.lua')
require = s_Require
local function Pick()
	MapEditorClient:OnNativePick({ dx = 1 })
	return s_Picked:match("'([^']*)'")
end
Check('a click selects the first object', Pick() == 'F1')
Set('F1', false)
Set('F2', false)
Check('it goes through objects that are off', Pick() == 'F3')
Set('F3', false)
Check('and selects nothing when all are off', Pick() == '')
Set('F3', true)
for i = 1, 20 do table.insert(s_Walls, i, { x = 10 + i / 10, guid = 'F1' }) end
local s_Owners = GOM.m_EntityOwners
GOM.m_EntityOwners = {}
for i, l_Wall in ipairs(s_Walls) do GOM.m_EntityOwners[i] = GOM.m_GameObjects[l_Wall.guid] end
Check('one object with many walls does not stop it', Pick() == 'F3')

-- The server tells the object of a vehicle later.
table.insert(s_Walls, 1, { x = 5, guid = 'C1', isVehicle = true })
for i, l_Wall in ipairs(s_Walls) do GOM.m_EntityOwners[i] = GOM.m_GameObjects[l_Wall.guid] or New(l_Wall.guid, GameObjectOriginType.Custom) end
Pick()
m_Answer()
Check('a click selects a vehicle', s_Picked:find("'C1'", 1, true) ~= nil)
Set('C1', false)
Pick()
m_Answer()
Check('it goes through a vehicle that is off', s_Picked:find("'F3'", 1, true) ~= nil)

-- The hit does not tell the object, so the smallest box around it does.
s_Walls, GOM.m_EntityOwners = { { x = 10 }, { x = 20, guid = 'F2' } }, { [2] = GOM.m_GameObjects.F2 }
Set('F2', true)
function SpatialEntity(p_Entity) return p_Entity end
s_Vector.__sub = function(a, b) return Vec3(a.x - b.x) end
s_Vector.Dot = function(a, b) return a.x * b.x end
local s_Vec3 = Vec3
function Vec3(p_X) local s_Vec = s_Vec3(p_X) s_Vec.y, s_Vec.z = 0, 0 return s_Vec end
local function Box(p_Guid, p_Half)
	local s_Object = New(p_Guid, GameObjectOriginType.Custom)
	s_Object.transform = { trans = Vec3(10) }
	local s_Min, s_Max = Vec3(-p_Half), Vec3(p_Half)
	s_Min.y, s_Min.z, s_Max.y, s_Max.z = -p_Half, -p_Half, p_Half, p_Half
	s_Object.gameEntities = { { isSpatial = true, entity = { aabb = { min = s_Min, max = s_Max },
		aabbTransform = { trans = Vec3(10), left = Vec3(1), up = Vec3(0), forward = Vec3(0) } } } }
end
Box('A1', 5)
Box('B1', 1)
Check('the smallest box gets the click', Pick() == 'B1')
Set('B1', false)
Check('not when it is off', Pick() == 'A1')
Set('A1', false)
Check('and the click goes on when all boxes are off', Pick() == 'F2')
GOM.m_EntityOwners = s_Owners

print(s_Failed == 0 and 'selectable: all checks passed' or 'selectable: ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
