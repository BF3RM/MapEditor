-- Offline test (no game): a deleted or replaced part of a placed prefab stays that way after a load, when its
-- prefab is built anew, and for a client that joins later. Run from the MapEditor root with Lua 5.4.
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class()
	local s_Class = {}
	s_Class.__index, s_Class.static = s_Class, s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Object = setmetatable({}, s_Class)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

function Logger() return s_Noop end
function Guid(p_Value) return p_Value end
Events, Hooks, VehiclePreview, ShellPool, WebUpdater = s_Noop, s_Noop, s_Noop, s_Noop, s_Noop
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end }
ResourceManager = { FindInstanceByGuid = function() end }
Realm = { Realm_Server = 1 }
UpdatePass = { UpdatePass_PreSim = 1 }
CARResponseType = { Success = 1, Queue = 2, Failure = 3 }
ME_CONFIG = { LOAD_INJECTION = false, SPAWN_OVERRIDES_SETTLE = 1, QUEUE_MAX_COMMANDS = 100, LOAD_BATCH_SIZE = 100, QUEUE_DELAY_PER_COMMAND = 0 }
EMPTY_GUID, PREVIEW_GUID, HAVOK_GUID = 'EMPTY', 'PREVIEW', 'HAVOK'
json = { encode = function(p_Value) return p_Value end }
InstanceParser = { GetPartition = function() return 'PARTITION' end }
PlayerManager = { GetPlayers = function() return {} end, GetPlayerByName = function() end }
function GenerateChildGuid(p_Parent, p_Offset) return p_Parent .. '-' .. p_Offset end
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
function SanitizeEnum(p_Value) return p_Value end

-- Only the position counts here.
function LinearTransform(p_From)
	local s_Trans = p_From and p_From.trans or { x = 0, y = 0, z = 0 }
	return { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 },
		trans = { x = s_Trans.x, y = s_Trans.y, z = s_Trans.z } }
end
local function At(p_X) return LinearTransform({ trans = { x = p_X, y = 0, z = 0 } }) end
function ToWorld(a, b) return At(a.trans.x + b.trans.x) end
function ToLocal(a, b) return At(a.trans.x - b.trans.x) end

local s_Synced
NetEvents = { Subscribe = function() end, SendLocal = function() end, BroadcastLocal = function() end,
	SendToLocal = function(_, p_Event, _, ...) if p_Event == 'ServerTransactionManager:SyncClientContext' then s_Synced = { ... } end end }

dofile('ext/Shared/Enums/Enums.lua')
dofile('ext/Shared/Types/CtrRef.lua')
dofile('ext/Shared/Types/GameObjectParentData.lua')
dofile('ext/Shared/Types/GameObject.lua')
dofile('ext/Shared/Types/GameObjectSaveData.lua')
dofile('ext/Shared/Modules/GameObjectManager.lua')
dofile('ext/Shared/Modules/CommandActions.lua')
dofile('ext/Server/ServerTransactionManager.lua')
dofile('ext/Client/ClientTransactionManager.lua')
ContentPacks = { m_Project = { forks = {} }, LayoutMode = function() return 'mode' end }
BundleManager = { GetApplied = function() end, GetManifest = function() end }
local s_Save
DataBaseManager = { SaveProject = function(_, _, _, _, _, p_Records) s_Save = p_Records return false, 'test' end }
dofile('ext/Server/ProjectManager.lua')
ProjectManager.m_ProjectLoadingState = ProjectLoadingState.Loaded
ProjectManager.m_ProjectBundles, ProjectManager.m_CurrentProjectHeader = {}, {}
ProjectManager.m_GUID_To_Timestamps = {}
local GOM, Server, Client = GameObjectManager, ServerTransactionManager, ClientTransactionManager

-- What the game does on a spawn: 'Prefab' builds two parts, 'Nested' and 'Part'; 'Nested' has one 'Part'.
local s_Entities = {}
local function New(p_Name, p_Transform, p_Variation, p_TimeStamp)
	local s_Entity = { alive = true, on = true }
	s_Entity.entity = s_Entity
	function s_Entity:Disable() self.on = false end
	function s_Entity:Enable() self.on = true end
	function s_Entity:Destroy() assert(self.alive, 'destroyed twice') self.alive = false end
	function s_Entity:SetTransform() assert(self.alive, 'moved after it was destroyed') return true end
	function s_Entity:GetGameEntityTransferData() return {} end
	s_Entity.isEditorSpawned = true
	s_Entities[#s_Entities + 1] = s_Entity
	local s_Ref = CtrRef { name = p_Name, typeName = 'PrefabBlueprint', partitionGuid = 'PARTITION', instanceGuid = p_Name }
	return GameObject { guid = 'TEMP', name = p_Name, origin = GameObjectOriginType.Vanilla, isEnabled = true, isDeleted = false,
		variation = p_Variation or 0, transform = p_Transform, blueprintCtrRef = s_Ref, originalRef = CtrRef { instanceGuid = p_Name },
		parentData = GameObjectParentData {}, children = {}, gameEntities = { s_Entity }, timeStamp = p_TimeStamp or GOM:NextTimeStamp() }
end
local function BuildParts(p_Prefab)
	for l_Offset, l_Name in ipairs(({ Prefab = { 'Nested', 'Part' }, Nested = { 'Part' } })[p_Prefab.name] or {}) do
		local s_Part = New(l_Name, At(p_Prefab.transform.trans.x + l_Offset))
		GOM:ResolveChildObject(s_Part, p_Prefab)
		BuildParts(s_Part)
	end
end
local s_Time = 0
SharedUtils.GetTimeMS = function() s_Time = s_Time + 1 return s_Time end
GOM.IsPlaceholderBlueprint = function() return false end
function GOM:InvokeBlueprintSpawn(p_Guid, _, _, p_Blueprint, p_Parent, p_Transform, p_Variation, _, _, p_TimeStamp)
	if p_Blueprint == 'Missing' then return false end
	local s_Object = New(p_Blueprint, p_Transform, p_Variation, p_TimeStamp or self.m_DeletedTimeStamps[p_Guid])
	self:ResolveRootObject(s_Object, { customGuid = p_Guid, parentData = p_Parent })
	BuildParts(s_Object)
	return true
end
function GOM:InvokeBlueprintSpawnFromClone(p_Guid, p_Sender, _, p_Parent, p_Transform, p_Variation, p_Overrides, p_TimeStamp)
	return self:InvokeBlueprintSpawn(p_Guid, p_Sender, nil, 'Prefab', p_Parent, p_Transform, p_Variation, false, p_Overrides, p_TimeStamp)
end

local function Settle()
	GOM:OnPendingOverridesPump(2)
	assert(#GOM.m_RemovedParts == 0)
end
-- Every entity that is alive and on belongs to an object of the scene.
local function Scene()
	local s_Names, s_Shown = {}, 0
	for l_Guid, l_Object in pairs(GOM.m_GameObjects) do
		table.insert(s_Names, l_Guid .. (l_Object.variation ~= 0 and '/' .. l_Object.variation or ''))
		if l_Object.gameEntities[1].on then s_Shown = s_Shown + 1 end
	end
	local s_Alive = 0
	for _, l_Entity in ipairs(s_Entities) do if l_Entity.alive and l_Entity.on then s_Alive = s_Alive + 1 end end
	assert(s_Alive == s_Shown, 'something without an object is still shown')
	table.sort(s_Names)
	return table.concat(s_Names, ' ')
end
local function NewLevel()
	s_Entities = {}
	GOM:RegisterVars()
	Server:RegisterVars()
	Client:RegisterVars()
end
local function Run()
	for _ = 1, 5 do Server.m_QueueDelay = 0 Server:OnUpdatePass(1, UpdatePass.UpdatePass_PreSim) end
	assert(#Server.m_Queue == 0 and #Server.m_RealmEdits == 0)
end
local function Send(p_Type, p_Data)
	Server:QueueCommands({ { type = p_Type, sender = 'me', gameObjectTransferData = p_Data } })
	Run()
end
local ROOT = GameObjectParentData { guid = EMPTY_GUID, typeName = 'custom_root' }
GameObjectParentData.GetRootParentData = function() return ROOT end
local function Place(p_Guid, p_X, p_Blueprint)
	Send('SpawnGameObjectCommand', { guid = p_Guid, name = 'Prefab', parentData = ROOT, transform = At(p_X), variation = 0,
		blueprintCtrRef = { name = 'Prefab', instanceGuid = p_Blueprint or 'Prefab', partitionGuid = 'PARTITION' } })
end
local function Save()
	ProjectManager:SaveProjectCoroutine({ projectName = 'test' })
	return s_Save
end
local function SaveAndLoad()
	local s_Records = Save()
	NewLevel()
	ProjectManager:CreateAndExecuteImitationCommands(s_Records)
	Run()
	Server.m_LoadingInProgress = false
end
-- A player joins: the client has only what the server tells it.
local function Join()
	Server:SyncClient({ name = 'late' }, 0)
	NewLevel()
	Client:OnSyncClientContext(s_Synced[1], s_Synced[2], s_Synced[3], s_Synced[4])
	while #Client.m_Queue.commands > 0 do Client:OnUpdatePass(1, UpdatePass.UpdatePass_PreSim) end
end

-- A deleted part, and one inside a nested prefab: gone after two saves, and for a player who joins.
NewLevel()
Place('A', 10)
Place('B', 50)
Settle()
assert(Scene() == 'A A-1 A-1-1 A-2 B B-1 B-1-1 B-2', Scene())
Send('DeleteGameObjectCommand', { guid = 'A-2' })
Send('DeleteGameObjectCommand', { guid = 'B-1-1' })
for _ = 1, 2 do
	SaveAndLoad()
	assert(Scene() == 'A A-1 A-1-1 B B-1 B-2', Scene())
	assert(#GOM.m_RemovedParts == 2, 'not destroyed right after the prefab was built')
	Settle()
	Scene()
end
assert(GOM.m_GameObjects.A:SetTransform(At(20), true), 'the prefab still moves')
Join()
assert(Scene() == 'A A-1 A-1-1 B B-1 B-2', Scene())

-- A deleted nested prefab takes its own parts along. A deleted prefab leaves nothing in the save.
NewLevel()
Place('A', 10)
Send('DeleteGameObjectCommand', { guid = 'A-1' })
SaveAndLoad()
assert(Scene() == 'A A-2', Scene())
Send('DeleteGameObjectCommand', { guid = 'A' })
Settle()
assert(Scene() == '' and #Save() == 0)

-- A changed look replaces the part. It is saved, there is only one of it, and it moves with the prefab.
NewLevel()
Place('A', 10)
Settle()
Send('SetVariationCommand', { guid = 'A-2', variation = 7 })
SaveAndLoad()
assert(Scene() == 'A A-1 A-1-1 A-2/7', Scene())
Settle()
GOM.m_GameObjects.A:SetTransform(At(20), true)
assert(GOM.m_GameObjects['A-2'].transform.trans.x == 22)
Join()
assert(Scene() == 'A A-1 A-1-1 A-2/7', Scene())
-- Deleted after that (the counterpart of a changed level object): it does not come back either.
Send('DeleteGameObjectCommand', { guid = 'A-2' })
SaveAndLoad()
assert(Scene() == 'A A-1 A-1-1', Scene())

-- Undoing the delete brings it back, and only once after a load.
Send('UndeleteGameObjectCommand', { guid = 'A-2', name = 'Part', origin = GameObjectOriginType.CustomChild, variation = 0,
	transform = At(12), parentData = { guid = 'A', typeName = 'PrefabBlueprint' },
	blueprintCtrRef = { name = 'Part', instanceGuid = 'Part', partitionGuid = 'PARTITION' } })
SaveAndLoad()
assert(Scene() == 'A A-1 A-1-1 A-2', Scene())

-- The prefab is built anew (own EBX edits after a load, or a new variation): the changes on its parts stay.
NewLevel()
Place('A', 10)
Settle()
Send('DeleteGameObjectCommand', { guid = 'A-1-1' })
Send('SetVariationCommand', { guid = 'A-2', variation = 7 })
Send('SetTransformCommand', { guid = 'A-1', transform = At(15) })
for _ = 1, 2 do
	GOM:ReinstantiateFromClone('A', {})
	assert(Scene() == 'A A-1 A-2/7', Scene())
	assert(GOM.m_GameObjects['A-1'].transform.trans.x == 15)
	Settle()
end
SaveAndLoad()
Join()
assert(Scene() == 'A A-1 A-2/7' and GOM.m_GameObjects['A-1'].transform.trans.x == 15, Scene())

-- The bundle of a prefab is missing: the records of its parts stay in the save.
NewLevel()
Place('A', 10)
Send('DeleteGameObjectCommand', { guid = 'A-2' })
Send('SetTransformCommand', { guid = 'A-1', transform = At(15) })
local s_Records = Save()
for _, l_Record in ipairs(s_Records) do if l_Record.guid == 'A' then l_Record.blueprintCtrRef.instanceGuid = 'Missing' end end
NewLevel()
ProjectManager:CreateAndExecuteImitationCommands(s_Records)
Run()
Server.m_LoadingInProgress = false
local s_Found = {}
for _, l_Record in ipairs(Save()) do s_Found[l_Record.guid] = l_Record end
assert(s_Found.A and s_Found['A-2'].isDeleted and s_Found['A-1'].changedFields[1] == 'transform')

-- The prefab was the level's own object, changed, and is that again: its parts are level objects then.
NewLevel()
Place('A', 10)
Send('DeleteGameObjectCommand', { guid = 'A-2' })
GOM.m_GameObjects.A.origin, GOM.m_GameObjects.A.isDeleted = GameObjectOriginType.Vanilla, true
assert(#GOM:GetDeletedParts() == 0)
print('part_delete_test: ok')
