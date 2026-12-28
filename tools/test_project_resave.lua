-- Run from the MapEditor root with vu-devenv/tools/lua54 tools/test_project_resave.lua.
-- Exercise the editor's command queue and save code without a VU client.
function class()
	local c = {}
	c.__index = c
	return setmetatable(c, { __call = function() return setmetatable({}, c) end })
end
local function noop() end
Logger = function() return { Write = noop, Warning = noop, Error = noop } end
NetEvents = { BroadcastLocal = noop }
json = { encode = function() return '{}' end }
ME_CONFIG = {}
ResourceCompartment = { ResourceCompartment_Game = 3 }
ProjectLoadingState = { PendingProjectLoad = 1, Loaded = 2 }
ContentPacks = dofile("ext/Shared/ContentPacks/ContentPacks.lua")
ContentPacks.m_Destruction, ContentPacks.m_Common = {}, {}
ContentPacks.m_LayoutModes = { ["xp1_002/advanceandsecurestd"] = "ConquestLarge0" }
GameObjectOriginType = { Custom = 2 }
CommandActionType = { SpawnGameObjectCommand = 'spawn' }
GameObjectParentData = { GetRootParentData = function() return {} end }
CARResponseType = { Success = 1, Failure = 2, Queue = 3 }
CommandActions = { spawn = function(_, command, pass)
	if pass == 1 then return nil, CARResponseType.Queue end
	if command.guid == 'UNAVAILABLE' then return nil, CARResponseType.Failure end
	return nil, CARResponseType.Success
end }
local saved, bundles
DataBaseManager = { SaveProject = function(_, _, _, mode, required, records)
	assert(mode == "ConquestLarge0")
	saved, bundles = records, required
	return true
end, GetProjectHeaders = noop }
GameObjectManager = { m_GameObjects = {}, m_Placeholders = {}, KeepOriginalRef = noop, GetDeletedParts = function() return {} end }
GameObjectSaveData = function(o) return { GetAsTable = function() return o end } end

local tx = dofile('ext/Server/ServerTransactionManager.lua')
local project = dofile('ext/Server/ProjectManager.lua')
tx:RegisterVars()
project:RegisterVars()
project.m_ProjectLoadingState = ProjectLoadingState.Loaded
project.m_MapName, project.m_GameMode = "XP1_002", "AdvanceAndSecureStd"
project.m_CurrentProjectHeader = { requiredBundles = { foreign = true } }
project:OnLoadBundles({'localBundle', 'gameplay', 'editor'}, {localbundle = true}, {'gameplay', 'localBundle'})
assert(project.m_LoadedBundles.gameplay)
ContentPacks.m_ProjectBundleNames = {copy = 'original', physics = false}
project:OnLoadBundles({'copy', 'physics'}, {}, {})
assert(project.m_LoadedBundles.original and project.m_LoadedBundles.copy and project.m_LoadedBundles.physics)
assert(project.m_ProjectBundles.original and not project.m_ProjectBundles.copy and not project.m_ProjectBundles.physics)
local unavailable = { guid = 'unavailable', origin = 2, timeStamp = 2, overrides = { example = 3 } }
project:CreateAndExecuteImitationCommands({ unavailable, { guid = 'deleted', origin = 2, timeStamp = 1 } })
local function batch(pass)
	local q = tx.m_Queue
	tx.m_Queue = {}
	return tx:_executeCommands(q, pass)
end
assert(batch(1) == 0 and #tx.m_Queue == 2)
assert(batch(2) == 1 and tx.m_SkippedDuringLoad == 1)
tx.m_LoadingInProgress = false
-- A successful spawn subsequently removed from the scene must not reappear.
project:SaveProjectCoroutine({ projectName = 'copy' })
assert(#saved == 1 and saved[1] == unavailable and saved[1].overrides.example == 3)
assert(not bundles.gameplay and bundles.editor and bundles.foreign and bundles.localBundle and not project.m_LoadedBundles.foreign)
-- Its edited blueprint comes along too, or a level built from the new save has it unedited.
local before = { SaveProject = DataBaseManager.SaveProject, header = project.m_CurrentProjectHeader, clones = project.SaveClonedBlueprints }
DataBaseManager.SaveProject = function() return true, nil, 8 end
DataBaseManager.GetProjectHeader = function(_, id) return { id = id } end
DataBaseManager.SetProjectBundleManifest = noop
DataBaseManager.GetProjectEbx = function(_, id)
	assert(id == 7, 'read from the project that was open')
	return { { objectGuid = 'Unavailable', partition = 'edited' }, { objectGuid = 'deleted', partition = 'stale' } }
end
BundleManager = { GetApplied = function() return {} end }
AssetManager, VehiclePartManager, TerrainEditManager = { SaveIntoProject = noop }, { SaveIntoProject = noop }, { SaveIntoProject = noop }
project.SaveBlueprintLayer = noop
local kept
project.SaveClonedBlueprints = function(_, id, rows) assert(id == 8) kept = rows end
project.m_CurrentProjectHeader = { id = 7, requiredBundles = { foreign = true } }
project:SaveProjectCoroutine({ projectName = 'copy' })
assert(#kept == 1 and kept[1].partition == 'edited')
DataBaseManager.SaveProject, project.m_CurrentProjectHeader, project.SaveClonedBlueprints = before.SaveProject, before.header, before.clones
local replacement = { guid = 'UNAVAILABLE', IsUserModified = function() return true end }
GameObjectManager.m_GameObjects = { replacement }
project:SaveProjectCoroutine({ projectName = 'replacement' })
assert(#saved == 1 and saved[1] == replacement)
GameObjectManager.m_GameObjects = {}
project:CreateAndExecuteImitationCommands({})
project:SaveProjectCoroutine({ projectName = 'other' })
assert(#saved == 0 and not bundles.foreign)
print('PASS: queued and skipped spawns, preserved bundles, deletion, replacement and new project')

ContentPacks.m_Project = {forks = {abc = 'def', xyz = 'uvw'}}
local row = {blueprintCtrRef = {partitionGuid='ABC'}, parentData={guid='XYZ'}, originalRef={guid='ABC'}}
project:TranslateProjectRefs({row}, false)
assert(row.blueprintCtrRef.partitionGuid == 'DEF' and row.parentData.guid == 'UVW' and row.originalRef.guid == 'ABC')
project:TranslateProjectRefs({row}, true)
assert(row.blueprintCtrRef.partitionGuid == 'ABC' and row.parentData.guid == 'XYZ')

local child = {originalRef = {partitionGuid = 'ABC', instanceGuid = 'XYZ'}}
local sibling = {originalRef = {partitionGuid = 'OTHER', instanceGuid = 'XYZ'}}
project:TranslateProjectRefs({child, sibling}, false)
assert(child.originalRef.partitionGuid == 'DEF' and child.originalRef.instanceGuid == 'UVW')
assert(sibling.originalRef.partitionGuid == 'OTHER' and sibling.originalRef.instanceGuid == 'XYZ')
project:TranslateProjectRefs({child, sibling}, true)
assert(child.originalRef.partitionGuid == 'ABC' and child.originalRef.instanceGuid == 'XYZ')
assert(sibling.originalRef.instanceGuid == 'XYZ')
print('PASS: original child references follow only their owning fork and round-trip to source GUIDs')

BundleManager = { Catalog = function() return {} end, Normalize = function(_, manifest)
	return { packs = manifest.packs or {}, mounts = {}, packBundles = manifest.packBundles }
end }
local inferred = 0
ContentPacks.InferManifest = function()
	inferred = inferred + 1
	return {packs = {'pack'}, packBundles = {'mapeditor/example/layout'}, resolveProject = true}
end
project:SelectProjectHeader({header = {bundleManifest = {packs = {}, resolveProject = true}}})
assert(inferred == 1 and project.m_CurrentProjectHeader.bundleManifest.packBundles[1] == 'mapeditor/example/layout')
project:SelectProjectHeader({header = {bundleManifest = {packs = {}}}})
assert(inferred == 1 and #project.m_CurrentProjectHeader.bundleManifest.packs == 0)
local legacy = {packBundles = {'mapeditor/mapeditor_slice/xp1_002'}}
project:SelectProjectHeader({header = {bundleManifest = legacy}})
assert(inferred == 2)
legacy.mounts = {{superBundle = 'myassets'}}
project:SelectProjectHeader({header = {bundleManifest = legacy}})
assert(inferred == 2 and project.m_CurrentProjectHeader.bundleManifest == legacy)

local manual = {resolveProject = true, mounts = legacy.mounts, packBundles = {'previous'}}
project:SelectProjectHeader({header = {bundleManifest = manual}})
local resolved = project.m_CurrentProjectHeader.bundleManifest
assert(resolved.mounts[1].superBundle == 'myassets' and resolved.packBundles[1] == 'mapeditor/example/layout')
ContentPacks.InferManifest = function() return nil end
project:SelectProjectHeader({header = {bundleManifest = manual}})
resolved = project.m_CurrentProjectHeader.bundleManifest
assert(resolved.resolveProject and resolved.mounts[1].superBundle == 'myassets' and not resolved.packBundles)

-- A project whose content cannot load leaves the current one selected.
do
	local current, check = project.m_CurrentProjectHeader, ContentPacks.CheckCopies
	ContentPacks.CheckCopies = function() return 'missing copy' end
	assert(project:SelectProjectHeader({header = {}}) == 'missing copy' and project.m_CurrentProjectHeader == current)
	ContentPacks.CheckCopies = check
end
print('PASS: a refused project is not selected')

-- A headless load must preserve client-only vanilla edits until the first realm sync.
GameObjectOriginType.Vanilla = 1
CommandActionType.DeleteGameObjectCommand = 'delete'
function GameObjectManager:GetGameObject(guid) return self.m_GameObjects[guid] end
local deleted = { guid = 'dust', origin = 1, isDeleted = true, timeStamp = 3 }
CommandActions.delete = function(_, command)
	assert(command.guid == 'DUST' and GameObjectManager:GetGameObject(command.guid))
	return {gameObjectTransferData = command.gameObjectTransferData}, CARResponseType.Success
end
tx:RegisterVars()
project:CreateAndExecuteImitationCommands({deleted})
assert(#tx.m_Queue == 0 and #tx.m_RealmEdits == 1)
tx.m_LoadingInProgress = false
project:SaveProjectCoroutine({projectName = 'headless'})
assert(#saved == 1 and saved[1] == deleted)
GameObjectManager.m_GameObjects.DUST = {}
tx:OnRealmsSynced()
tx:OnRealmsSynced()
assert(#tx.m_Queue == 1 and #tx.m_RealmEdits == 0)
assert(batch(2) == 1 and tx.m_Transactions[1] == 'DUST')
assert(not next(tx.m_PendingProjectRecords) and tx.m_SkippedDuringLoad == 0)
print('PASS: client-only deletion survives a headless save and executes once after realm sync')

GameObjectOriginType.CustomChild = 3
tx:RegisterVars()
GameObjectManager.m_GameObjects = {}
local child = {guid = 'detached', origin = 3, parentData = {guid = 'missing'}}
project:CreateAndExecuteImitationCommands({child})
assert(#tx.m_Queue == 0)
project:SaveProjectCoroutine({projectName = 'detached'})
assert(#saved == 1 and saved[1] == child)
project:CreateAndExecuteImitationCommands({})
assert(not next(tx.m_PendingProjectRecords))
print('PASS: detached child metadata survives resave without spawning a second object')

-- A prefab over the entity limit is a marker: the edits of its parts, and of their parts, stay in the save
-- while it is there. A prefab with real parts saves those itself.
local prefab = {guid = 'PREFAB', origin = 2, IsUserModified = function() return true end}
local part = {guid = 'part', origin = 3, isDeleted = true, parentData = {guid = 'prefab'}}
local nested = {guid = 'nested', origin = 3, parentData = {guid = 'part'}}
for _, scenario in ipairs({ {true, true, 3}, {false, true, 1}, {false, false, 0} }) do
	tx:RegisterVars()
	GameObjectManager.m_Placeholders = {PREFAB = scenario[1] and prefab or nil}
	GameObjectManager.m_GameObjects = {scenario[2] and prefab or nil}
	project:CreateAndExecuteImitationCommands({{guid = 'prefab', origin = 2}, part, nested})
	tx.m_PendingProjectRecords, tx.m_LoadingInProgress = {}, false
	project:SaveProjectCoroutine({projectName = 'marker'})
	project:SaveProjectCoroutine({projectName = 'marker again'})
	assert(#saved == scenario[3])
end
GameObjectManager.m_GameObjects, GameObjectManager.m_Placeholders = {}, {}
print('PASS: a marker keeps the edited parts of its prefab')

UpdatePass = { UpdatePass_PreSim = 1 }
ServerTransactionManager = tx
project.m_CurrentProjectHeader = nil
for _, scenario in ipairs({ {false, false, 1}, {false, true, 2}, {true, false, 2} }) do
	project.m_ProjectLoadingState = ProjectLoadingState.PendingProjectLoad
	project.m_HeadlessLoad, tx.m_ReadyToProcess = scenario[1], scenario[2]
	project:OnUpdatePass(0, UpdatePass.UpdatePass_PreSim)
	assert(project.m_ProjectLoadingState == scenario[3])
end
print('PASS: only explicit headless loads proceed before the first client sync')

project.m_ProjectLoadingState = ProjectLoadingState.Loaded
local previous = {id = 7, projectName = 'original'}
project.m_CurrentProjectHeader = previous
DataBaseManager.SaveProject = function() return false, 'disk full' end
local ok, reason = project:OnRequestProjectSave(nil, {projectName = 'copy'})
assert(ok == false and reason == 'disk full' and project.m_CurrentProjectHeader == previous)
print('PASS: failed save reports the error and keeps the active project')

tx:RegisterVars()
tx.m_LoadingInProgress, tx.m_WaitingForBatchAck, tx.m_BatchAckSafety = true, true, 20
tx._HasConnectedPlayers = function() return true end
tx:OnUpdatePass(1, UpdatePass.UpdatePass_PreSim)
assert(tx.m_LoadingInProgress and tx.m_WaitingForBatchAck)
tx._HasConnectedPlayers = function() return false end
tx:OnUpdatePass(1, UpdatePass.UpdatePass_PreSim)
assert(not tx.m_LoadingInProgress and not tx.m_WaitingForBatchAck)
print('PASS: the last batch stops waiting when the client leaves')
