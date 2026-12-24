-- Offline test of the entity limit (no game): above ME_CONFIG.MAX_SPATIAL_ENTITIES an object is placed as a marker, which a
-- save keeps, and a deleted object makes room again. Run from the root of the repo:
--
--     lua5.4 tools/e2e/server/entity_limit_test.lua
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		if p_Name == 'GameObjectManager' then return p_Self end
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

function Logger() return s_Noop end

local s_Transform = {}
s_Transform.Clone = function() return s_Transform end
LinearTransform = function() return s_Transform end
Vec3, Guid = function() return {} end, function(p_Text) return p_Text end
EMPTY_GUID, PREVIEW_GUID, HAVOK_GUID = 'empty', 'preview', 'havok'
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
Realm = {}
Events, VehiclePreview, ReplicatedEntities, EBXManager = s_Noop, s_Noop, s_Noop, nil
BlueprintRecords = { BlueprintHasLayer = function() return false end }
AssetFactory = { IsAssetGuid = function() return false end }
AssetParts = { OwnMemberOf = function() end }
InstanceParser = { GetPartition = function() end }
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end }
EntityCreationParams = function() return {} end
GameObjectParentData = function(p_Data)
	return { guid = p_Data.guid, typeName = p_Data.typeName, GetTable = function(p_Self) return p_Self end }
end
CtrRef = function(p_Data)
	p_Data.GetTable = function(p_Self) return p_Self end
	return p_Data
end

local function Blueprint(p_Guid)
	return { typeInfo = { name = 'ObjectBlueprint' }, instanceGuid = p_Guid, name = 'Trees/' .. p_Guid, needNetworkId = false,
		Is = function() return false end }
end

ObjectBlueprint = function(p_Blueprint) return p_Blueprint end
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid) return Blueprint(p_Guid) end,
	SearchForInstanceByGuid = function() end }

package.preload['__shared/EbxEdits'] = function() return {} end
ME_CONFIG = {}
dofile('ext/Shared/Config.lua')
assert(ME_CONFIG.MAX_SPATIAL_ENTITIES == 10000, 'Config.lua has the limit')
dofile('ext/Shared/Types/PlaceholderEntity.lua')
dofile('ext/Shared/Types/GameObject.lua')
dofile('ext/Shared/Types/GameObjectSaveData.lua')
dofile('ext/Shared/Modules/GameObjectManager.lua')
dofile('ext/Shared/Modules/Placeholders.lua')

local GOM = GameObjectManager
GOM:RegisterVars()
GOM.IsModeObject = function() return false end
ME_CONFIG.MAX_SPATIAL_ENTITIES = 4

-- The engine: two spatial entities and one other for each object.
local s_Made, s_InstanceId = 0, 0
EntityManager = {
	CreateEntitiesFromBlueprint = function(_, p_Blueprint, p_Params)
		s_Made = s_Made + 1
		local s_Record = GOM:TakeSpawnRecord(p_Blueprint)
		local s_GameObject = GameObject { guid = 'TEMP', name = p_Blueprint.name, blueprintCtrRef = CtrRef { name = p_Blueprint.name,
			instanceGuid = p_Blueprint.instanceGuid, partitionGuid = 'PARTITION' }, originalRef = CtrRef {}, transform = p_Params.transform,
			variation = 0, isDeleted = false, isEnabled = true, overrides = s_Record.overrides }
		GOM:ResolveRootObject(s_GameObject, s_Record)

		local s_Bus = { entities = {} }

		for l_Index = 1, 3 do
			s_InstanceId = s_InstanceId + 1
			s_Bus.entities[l_Index] = { instanceId = s_InstanceId, typeInfo = { name = 'OccluderVolumeEntity' }, Init = function() end,
				Is = function(_, p_Type) return p_Type == 'SpatialEntity' and l_Index < 3 end }
			-- The boxes are not part of this test.
			GOM.m_PendingEntities[s_InstanceId] = { aabb = {}, transform = {}, entity = {}, Destroy = function() end,
				Disable = function() end }
		end

		GOM:AdoptBlueprintEntities(s_GameObject, s_Bus, p_Params.transform, s_Record)

		return s_Bus
	end
}

local ROOT = { guid = nil, typeName = 'custom_root' }

local function Spawn(p_Guid, p_IsPreview)
	return GOM:InvokeBlueprintSpawn(p_Guid, 'tester', 'PARTITION', 'TREE', ROOT, s_Transform, 0, p_IsPreview == true,
		{ x = 'edit' }, 7)
end

local s_Failed = 0
local function Check(p_What, p_Ok)
	print((p_Ok and 'PASS  ' or 'FAIL  ') .. p_What)
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

Spawn('A')
Spawn('B')
Check('objects below the limit are real', s_Made == 2 and not GOM.m_GameObjects.A.isPlaceholder)

local s_IsSpawned = Spawn('C')
local s_Marker = GOM.m_GameObjects.C
Check('an object above the limit is a marker', s_IsSpawned and s_Made == 2 and s_Marker ~= nil and s_Marker.isPlaceholder)

local s_Saved = s_Marker and GameObjectSaveData(s_Marker):GetAsTable() or {}
Check('a save keeps the marker', s_Saved.blueprintCtrRef ~= nil and s_Saved.blueprintCtrRef.instanceGuid == 'TREE' and
	s_Saved.overrides ~= nil and s_Saved.overrides.x == 'edit' and s_Saved.timeStamp == 7)
Check('a preview above the limit is refused', Spawn(PREVIEW_GUID, true) == false and s_Made == 2)

-- An object of the level that the project changed.
GOM.m_GameObjects.LEVEL = { origin = GameObjectOriginType.Vanilla, originalRef = CtrRef { instanceGuid = 'ROD', partitionGuid = 'LEVEL' } }
Spawn('LEVEL')
Check('the marker of an object of the level names the one that it replaces',
	GOM.m_GameObjects.LEVEL.isPlaceholder and GOM.m_GameObjects.LEVEL.originalRef.instanceGuid == 'ROD')

-- The first edit of an object makes it anew from a copy of its blueprint.
GOM:RegisterInstanceClone('D', Blueprint('COPY'), {}, { instanceGuid = 'TREE', partitionGuid = 'PARTITION' }, nil)
local s_IsCloned = GOM:InvokeBlueprintSpawnFromClone('D', 'tester', Blueprint('COPY'), ROOT, s_Transform, 0, { x = 'edit' }, 8)
Check('an edited object above the limit is a marker of its blueprint', s_IsCloned and s_Made == 2 and
	GOM.m_GameObjects.D.isPlaceholder and GOM.m_GameObjects.D.blueprintCtrRef.instanceGuid == 'TREE')

GOM:DeleteGameObject('A')
Spawn('E')
Check('a deleted object makes room', s_Made == 3 and not GOM.m_GameObjects.E.isPlaceholder)

print(s_Failed == 0 and 'entity limit: all checks passed' or 'entity limit: ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
