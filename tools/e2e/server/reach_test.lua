-- Offline unit test of the lines that show the reach of lights and cameras (no game).
--
--     lua tools/e2e/server/reach_test.lua

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self) return setmetatable({}, p_Self) end })
end

local s_Meta = {}
function Vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, s_Meta) end
s_Meta.__add = function(a, b) return Vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
s_Meta.__sub = function(a, b) return Vec3(a.x - b.x, a.y - b.y, a.z - b.z) end
s_Meta.__mul = function(a, n) return Vec3(a.x * n, a.y * n, a.z * n) end

SpotLightShape = { SpotLightShape_Cone = 0, SpotLightShape_Frustum = 1, SpotLightShape_OrthoFrustum = 2 }
for _, l_Type in ipairs({ 'SpotLightEntityData', 'PointLightEntityData', 'CameraEntityData' }) do
	_G[l_Type] = function(p_Data) return p_Data end
end
function ToWorld(p_Local) return p_Local end

local s_Points
LevelView = { DrawLine = function(_, p_From, p_To)
	table.insert(s_Points, p_From)
	table.insert(s_Points, p_To)
end }

local Reach = dofile(ROOT .. '/ext/Client/Reach.lua')
local PLACE = { left = Vec3(1, 0, 0), up = Vec3(0, 1, 0), forward = Vec3(0, 0, 1), trans = Vec3(10, 0, 0) }

local function Draw(p_Type, p_Fields)
	s_Points = {}
	p_Fields.Is = function(_, p_Name) return p_Name == p_Type end
	local s_Entity = { entity = { data = p_Fields }, transform = PLACE, initiatorRef = { typeName = p_Type } }
	-- The light belongs to a child of the drawn object.
	Reach:Draw({ children = { { gameEntities = { s_Entity } } } })
	return s_Points
end

local function Size(p_Point) return math.sqrt((p_Point.x - 10) ^ 2 + p_Point.y ^ 2 + p_Point.z ^ 2) end

local function Near(a, b) return math.abs(a - b) < 1e-6 end

local s_Count = #Draw('PointLightEntityData', { radius = 5 })
assert(s_Count == 3 * 64)
for _, l_Point in ipairs(s_Points) do assert(Near(Size(l_Point), 5)) end

Draw('SpotLightEntityData', { shape = 0, radius = 5, coneOuterAngle = 90 })
for _, l_Point in ipairs(s_Points) do
	assert(Near(Size(l_Point), 0) or Near(Size(l_Point), 5) and Near(l_Point.z, -5 * math.sqrt(0.5)))
end

Draw('SpotLightEntityData', { shape = 1, radius = 4, frustumFov = 90, frustumAspect = 2 })
local s_Far = s_Points[2]
assert(Near(s_Far.x, 10 - 8) and Near(s_Far.y, -4) and Near(s_Far.z, -4))

Draw('SpotLightEntityData', { shape = 2, radius = 4, orthoWidth = 2, orthoHeight = 6 })
assert(Near(s_Points[1].x, 9) and Near(s_Points[2].x, 9) and Near(s_Points[2].y, -3))

Draw('CameraEntityData', { fov = 90 })
assert(Near(s_Points[2].y, -3) and Near(s_Points[2].z, -3))

assert(#Draw('StaticModelEntityData', {}) == 0)
print('reach: all passed')
