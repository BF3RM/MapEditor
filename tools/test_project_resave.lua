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
ContentPacks = dofile("ext/Shared/ContentPacks/ContentPacks.lua")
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
GameObjectManager = { m_GameObjects = {} }
GameObjectSaveData = function(o) return { GetAsTable = function() return o end } end

local tx = dofile('ext/Server/ServerTransactionManager.lua')
local project = dofile('ext/Server/ProjectManager.lua')
tx:RegisterVars()
project:RegisterVars()
project.m_MapName, project.m_GameMode = "XP1_002", "AdvanceAndSecureStd"
project.m_CurrentProjectHeader = { requiredBundles = { foreign = true } }
project:OnLoadBundles({'localBundle', 'gameplay', 'editor'}, {localbundle = true}, {'gameplay', 'localBundle'})
assert(project.m_LoadedBundles.gameplay)
local unavailable = { guid = 'unavailable', origin = 2, timeStamp = 2, overrides = { example = 3 } }
project:CreateAndExecuteImitationCommands({ unavailable, { guid = 'deleted', origin = 2, timeStamp = 1 } })
local function batch(pass)
	local q = tx.m_Queue
	tx.m_Queue = {}
	return tx:_executeCommands(q, pass)
end
assert(batch(1) == 0 and #tx.m_Queue == 2)
assert(batch(2) == 1 and tx.m_SkippedDuringLoad == 1)
-- A successful spawn subsequently removed from the scene must not reappear.
project:SaveProjectCoroutine({ projectName = 'copy' })
assert(#saved == 1 and saved[1] == unavailable and saved[1].overrides.example == 3)
assert(not bundles.gameplay and bundles.editor and bundles.foreign and bundles.localBundle and not project.m_LoadedBundles.foreign)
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
