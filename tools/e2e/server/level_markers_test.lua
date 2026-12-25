-- Offline test (no game): which objects get a marker in the viewport, where it is, and which one a click hits (GH #392).
-- Run from the MapEditor root with Lua 5.4.
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Object = setmetatable({}, s_Class)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

Events = { Subscribe = function() end }
GameObjectOriginType = { Vanilla = 1, Custom = 2 }
GameObjectManager = { m_GameObjects = {} }
function Guid(p_Value) return p_Value end

-- A transform that is only a position is enough here.
local function At(x, y, z)
	return { trans = { x = x, y = y, z = z }, up = { x = 0, y = 1, z = 0 }, Clone = function(p_Self) return p_Self end }
end

function ToWorld(p_Local, p_Parent)
	local a, b = p_Local.trans, p_Parent.trans
	return At(a.x + b.x, a.y + b.y, a.z + b.z)
end

local function Cast(p_Value) return p_Value end
PrefabBlueprint, ReferenceObjectData, SpatialEntityData, Blueprint = Cast, Cast, Cast, Cast

local function Data(p_Type, p_Fields, ...)
	local s_Bases = { [p_Type] = true }
	for _, l_Base in ipairs({ ... }) do s_Bases[l_Base] = true end
	p_Fields.typeInfo = { name = p_Type }
	p_Fields.Is = function(_, p_Base) return s_Bases[p_Base] == true end
	return p_Fields
end

local function VehicleSpawn(p_Place)
	return Data('VehicleSpawnReferenceObjectData', { blueprintTransform = p_Place,
		blueprint = { name = 'Vehicles/HumveeArmored/HumveeArmored' } }, 'ReferenceObjectData')
end

local s_Blueprints = {
	Spawner = Data('SpatialPrefabBlueprint', { objects = { VehicleSpawn(At(1, 0, 0)),
		Data('DelayEntityData', {}), Data('StaticModelEntityData', { transform = At(0, 0, 0) }) } }, 'PrefabBlueprint'),
	WorldPart = Data('WorldPartData', { objects = {
		Data('AlternateSpawnEntityData', { transform = At(5, 0, 0) }),
		Data('CameraEnterAreaTriggerEntityData', { transform = At(0, 0, 0) }) } }, 'PrefabBlueprint'),
	Logic = Data('LogicPrefabBlueprint', { objects = {} }, 'PrefabBlueprint'),
	House = Data('ObjectBlueprint', {}),
}
ResourceManager = { FindInstanceByGuid = function(_, _, p_Guid)
	if p_Guid == 'Broken' then error('not loaded') end
	return s_Blueprints[p_Guid]
end }

dofile('ext/Client/LevelMarkers.lua')

local function Object(p_Guid, p_Blueprint, p_Place, p_Fields)
	local s_Object = { guid = p_Guid, name = 'Test/' .. p_Blueprint, origin = GameObjectOriginType.Vanilla, isEnabled = true,
		isDeleted = false, transform = p_Place, children = {}, blueprintCtrRef = { partitionGuid = 'P', instanceGuid = p_Blueprint,
		typeName = s_Blueprints[p_Blueprint] and s_Blueprints[p_Blueprint].typeInfo.name } }
	for l_Key, l_Value in pairs(p_Fields or {}) do s_Object[l_Key] = l_Value end
	GameObjectManager.m_GameObjects[p_Guid] = s_Object
	return s_Object
end

local s_Eye = { x = 0, y = 0, z = 0 }

local function Shown(p_MaxDistance)
	LevelMarkers:Refresh()
	local s_Labels = {}
	for _, l_Marker in ipairs(LevelMarkers:Nearest(s_Eye, p_MaxDistance or 0)) do
		table.insert(s_Labels, l_Marker.label .. ' ' .. l_Marker.transform.trans.x)
	end
	return table.concat(s_Labels, ', ')
end

-- The spawn in a prefab, as a child of a world part. The trigger has no place of its own, so it gets none.
local s_Spawner = Object('B', 'Spawner', At(20, 0, 0))
LevelMarkers:Add(Object('A', 'WorldPart', At(0, 0, 0), { children = { s_Spawner } }))
LevelMarkers:Add(Object('C', 'House', At(3, 0, 0)))
LevelMarkers:Add(Object('D', 'Broken', At(3, 0, 0)))
assert(Shown() == 'Spawn point 5, Vehicle spawn: HumveeArmored 21', Shown())
assert(Shown(10) == 'Spawn point 5')

-- Logic only if it was placed; an object that is a placeholder has its own marker.
LevelMarkers:Add(Object('E', 'Logic', At(30, 0, 0)))
LevelMarkers:Add(Object('F', 'Logic', At(40, 0, 0), { origin = GameObjectOriginType.Custom }))
LevelMarkers:Add(Object('G', 'Spawner', At(50, 0, 0), { isPlaceholder = true }))
assert(Shown() == 'Spawn point 5, Vehicle spawn: HumveeArmored 21, Logic 40')

-- A click along +x goes past the world part's spawn point to the prefab.
local s_Guid, s_Distance = LevelMarkers.Pick(LevelMarkers.m_Shown, { x = 0, y = 1, z = 0 }, { x = 1, y = 0, z = 0 })
assert(s_Guid == 'B' and s_Distance == 21)
assert(LevelMarkers.Pick(LevelMarkers.m_Shown, { x = 0, y = 1, z = 0 }, { x = -1, y = 0, z = 0 }) == nil)
assert(LevelMarkers.Pick(LevelMarkers.m_Shown, { x = 0, y = 4, z = 0 }, { x = 1, y = 0, z = 0 }) == nil)

-- Markers follow a move, and go with a delete, a disable and an object that was built anew.
s_Spawner.transform = At(60, 0, 0)
assert(Shown() == 'Spawn point 5, Logic 40, Vehicle spawn: HumveeArmored 61')
s_Spawner.isDeleted = true
GameObjectManager.m_GameObjects.F.isEnabled = false
assert(Shown() == 'Spawn point 5')
GameObjectManager.m_GameObjects.A = nil
assert(Shown() == '')

-- The nearest ones when there are too many.
for i = 1, 200 do LevelMarkers:Add(Object('N' .. i, 'Spawner', At(i, 0, 0))) end
Shown()
assert(#LevelMarkers.m_Shown == 80 and LevelMarkers.m_Shown[80].transform.trans.x == 81)

LevelMarkers:Reset()
assert(Shown() == '')
print('level_markers_test: ok')
