-- Offline test (no game): only the markers closest to the camera are drawn, and they follow the camera.
-- Run from the MapEditor root with luajit or Lua 5.4.
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Object = setmetatable({}, s_Class)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

function Logger() return s_Noop end
function Vec3(x, y, z) return { x = x, y = y, z = z } end
function Vec4(x, y, z, w) return { x = x, y = y, z = z, w = w } end
SharedUtils, NetEvents, Events, Hooks, DebugRenderer = s_Noop, s_Noop, s_Noop, s_Noop, s_Noop
local s_CameraX = 0
ClientUtils = { GetCameraTransform = function() return { trans = Vec3(s_CameraX, 0, 0) } end }
GameObjectManager = { m_Placeholders = {} }
package.path = 'ext/Client/?.lua;' .. package.path
local s_Viewport = dofile('ext/Client/NativeViewport.lua')
if s_Viewport.NearestMarkers == nil or rawget(s_Viewport, 'm_Overlays') == nil then s_Viewport = s_Viewport() end

local function Range()
	local s_Min, s_Max, s_Markers = math.huge, -math.huge, s_Viewport:NearestMarkers()
	for _, l_Object in ipairs(s_Markers) do
		s_Min, s_Max = math.min(s_Min, l_Object.transform.trans.x), math.max(s_Max, l_Object.transform.trans.x)
	end
	return #s_Markers, s_Min, s_Max
end

assert(#s_Viewport:NearestMarkers() == 0)
for i = 1, 3771 do GameObjectManager.m_Placeholders['M' .. i] = { transform = { trans = Vec3(i, 0, 0) } } end
for _ = 1, 29 do assert(Range() == 0) end
local s_Count, s_Min, s_Max = Range()
assert(s_Count == 200 and s_Min == 1 and s_Max == 200)
s_CameraX = 3771
for _ = 1, 30 do s_Count, s_Min, s_Max = Range() end
assert(s_Count == 200 and s_Min == 3572 and s_Max == 3771)
print('PASS: the 200 markers closest to the camera are drawn')
