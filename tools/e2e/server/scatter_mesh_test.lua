-- Offline test of prefabs that show a scatter mesh (ME_CONFIG.SCATTER_MESH_PREFABS), without the game:
--
--     docker run --rm -v "$PWD":/r -w /r nickblah/lua:5.4 lua tools/e2e/server/scatter_mesh_test.lua
--
-- It runs the real InstanceParser, AssetFactory, AssetManager and EbxEdits on stand-ins for the containers of VEXT. It
-- cannot tell whether the game draws the mesh or survives the spawn.

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'
local MESH = '78E75FD4-77DF-A27D-4724-7415996CF9D3'
local PARTITION = 'A77FFB87-AEB9-0D9A-1D01-577DC853D403'

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Object = setmetatable({}, p_Self)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

local function NoOp() end
Logger = class()
Logger.Write, Logger.Warning, Logger.Error = NoOp, NoOp, NoOp
Events = { Subscribe = NoOp }
NetEvents = { Subscribe = NoOp }
SharedUtils = { IsClientModule = function() return false end }
Realm = { Realm_Client = 0, Realm_Server = 1, Realm_ClientAndServer = 2, Realm_None = 3 }
ME_CONFIG = {}
Set = function(p_List) return p_List end
Vec3 = function(x, y, z) return { x = x, y = y, z = z } end
LinearTransform = function(...) return { ... } end
Guid = function(p_Text) return p_Text end
GenerateGuid = function() return '00000000-0000-0000-0000-000000000001' end
firstToLower = function(p_Name) return p_Name:sub(1, 1):lower() .. p_Name:sub(2) end
getFields = function(p_Type) return p_Type.fields end

-- A type of VEXT as a global constructor. It takes a guid, or a container to cast.
local function DefineType(p_Name, p_Super, p_Fields)
	local s_Type = { name = p_Name, super = p_Super, fields = p_Fields or {} }

	_G[p_Name] = function(p_From)
		if type(p_From) == 'table' then return p_From end

		return { typeInfo = s_Type, instanceGuid = p_From, objects = setmetatable({}, { __index = { add = table.insert } }), MakeWritable = NoOp,
			Is = function(p_Self, p_Other)
				local s_Info = p_Self.typeInfo
				while s_Info ~= nil and s_Info.name ~= p_Other do s_Info = s_Info.super end
				return s_Info ~= nil
			end }
	end

	return s_Type
end

local s_Root = DefineType('DataContainer')
local s_Asset = DefineType('MeshAsset', s_Root)
DefineType('RigidMeshAsset', s_Asset)
DefineType('SpatialPrefabBlueprint', s_Root)
DefineType('StaticModelEntityData', DefineType('GameObjectData', s_Root), {
	{ name = 'Mesh', typeInfo = s_Asset }, { name = 'Visible', typeInfo = { name = 'Boolean' } } })

local s_Loaded = { [MESH] = RigidMeshAsset(MESH) }
s_Loaded[MESH].partitionGuid = PARTITION
s_Loaded[MESH].name = 'levels/mp_012/scattermeshes/meshes/mp_012_desertbush_01_Mesh'
ResourceManager = {
	FindInstanceByGuid = function(_, _, p_Guid) return s_Loaded[p_Guid:upper()] end,
	SearchForInstanceByGuid = function(_, p_Guid) return s_Loaded[p_Guid:upper()] end,
	FindDatabasePartition = NoOp
}

package.preload['__shared/EbxEdits'] = function() return dofile(ROOT .. '/ext/Shared/EbxEdits.lua') end
package.preload['SaveConverter'] = function() return dofile(ROOT .. '/ext/Server/SaveConverter.lua') end
dofile(ROOT .. '/ext/Shared/Modules/InstanceParser.lua')
dofile(ROOT .. '/ext/Shared/Modules/AssetFactory.lua')
dofile(ROOT .. '/ext/Server/AssetManager.lua')

local s_Failed = 0

local function Check(p_Name, p_Ok, p_Detail)
	print((p_Ok and '  PASS ' or '  FAIL ') .. p_Name .. (p_Ok and '' or ' -- ' .. tostring(p_Detail)))
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

-- The list for the Content Browser
local function Load(p_Mesh, p_Partition)
	InstanceParser:OnPartitionLoaded({ guid = p_Partition, name = p_Mesh.name:lower(), primaryInstance = p_Mesh,
		GetInstancesByType = function(_, p_Types) return p_Types[1] == 'Blueprint' and { p_Mesh } or {} end })
end

local s_Barrel = RigidMeshAsset('00000000-0000-0000-0000-00000000000B')
s_Barrel.name = 'props/oildrum_mesh'
Load(s_Loaded[MESH], PARTITION)
Load(s_Barrel, '00000000-0000-0000-0000-00000000000C')
local s_List = InstanceParser:GetScatterMeshes()
Check('only the scatter mesh is in the list', #s_List == 1 and s_List[1].instance == MESH:lower() and
	s_List[1].partition == PARTITION:lower(), #s_List)

-- The prefab, with the member that ScatterMesh.ts makes from an entry of that list
local function Build(p_Name, p_Fields)
	local s_Recipe = { name = p_Name, guid = require('__shared/EbxEdits').DeriveGuid(p_Name), members = {}, connections = {} }
	AssetFactory:SetRecipe(s_Recipe)
	local s_Ok, s_Err = AssetManager:ApplyOps(s_Recipe, { { op = 'addMember', member = {
		typeName = 'StaticModelEntityData', label = 'mp_012_desertbush_01', fields = p_Fields } } })
	if not s_Ok then return nil, s_Err end
	return AssetFactory:Materialize(s_Recipe)
end

local function Fields(p_Instance)
	return { mesh = { type = 'MeshAsset', ref = true, value = { partitionGuid = s_List[1].partition, instanceGuid = p_Instance } },
		visible = { type = 'Boolean', value = true } }
end

local s_Prefab, s_Err = Build('off', Fields(s_List[1].instance))
Check('refused while the setting is off', s_Prefab == nil and tostring(s_Err):find('refusing a StaticModelEntityData', 1, true), s_Err)

ME_CONFIG.SCATTER_MESH_PREFABS = true
s_Prefab, s_Err = Build('on', Fields(s_List[1].instance))
Check('one static model with the mesh', s_Prefab ~= nil and #s_Prefab.objects == 1 and s_Prefab.objects[1].mesh == s_Loaded[MESH] and
	s_Prefab.objects[1].visible == true, s_Err)

s_Prefab, s_Err = Build('other level', Fields('00000000-0000-0000-0000-0000000000FF'))
Check('refused when this level does not have the mesh', s_Prefab == nil and tostring(s_Err):find('mesh', 1, true), s_Err)

s_Prefab, s_Err = Build('no mesh', {})
Check('refused without a mesh', s_Prefab == nil and tostring(s_Err):find('needs a mesh', 1, true), s_Err)

if s_Failed > 0 then error(s_Failed .. ' failed') end
