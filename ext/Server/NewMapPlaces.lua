-- Where the objects of a game mode stand on a new map before the author places any. The ground is flat, and the middle of the map
-- is 0, 0. A place is { x, z, rot } (PrefabBuilder), a corner { x, z } as an array.
local NewMapPlaces = {}

local SPAWNS = 8

-- A map is laid out along z. One that is longest along x gets everything turned by 90 degrees.
local Layout = {}
Layout.__index = Layout

local function NewLayout(p_Width, p_Length)
	local self = setmetatable({}, Layout)
	self.isTurned = p_Width > p_Length
	self.width, self.length = math.min(p_Width, p_Length), math.max(p_Width, p_Length)

	return self
end

function Layout:Place(p_X, p_Z, p_Rot)
	if self.isTurned then
		return { x = p_Z, z = -p_X, rot = p_Rot + 90 }
	end

	return { x = p_X, z = p_Z, rot = p_Rot }
end

function Layout:Corners(p_Corners)
	local s_Corners = {}

	for l_Index, l_Corner in ipairs(p_Corners) do
		s_Corners[l_Index] = self.isTurned and { l_Corner[2], -l_Corner[1] } or l_Corner
	end

	return s_Corners
end

---The edge of the map.
function Layout:Border()
	local s_X, s_Z = self.width / 2, self.length / 2

	return self:Corners({ { -s_X, -s_Z }, { s_X, -s_Z }, { s_X, s_Z }, { -s_X, s_Z } })
end

---Two rows of spawns behind a place.
function Layout:Rows(p_X, p_Z, p_Rot)
	local s_Sin, s_Cos = math.sin(math.rad(p_Rot)), math.cos(math.rad(p_Rot))
	local s_Places = {}

	for i = 0, SPAWNS - 1 do
		local s_Right, s_Back = 3 * (i % 4) - 4.5, 3 * (i // 4)
		s_Places[i + 1] = self:Place(p_X + s_Right * s_Cos - s_Back * s_Sin, p_Z - s_Right * s_Sin - s_Back * s_Cos, p_Rot)
	end

	return s_Places
end

---Spawns in a circle that look away from its middle.
function Layout:Around(p_X, p_Z, p_Radius)
	local s_Places = {}

	for i = 0, SPAWNS - 1 do
		local s_Rot = 360 * i / SPAWNS
		s_Places[i + 1] = self:Place(p_X + p_Radius * math.sin(math.rad(s_Rot)), p_Z + p_Radius * math.cos(math.rad(s_Rot)), s_Rot)
	end

	return s_Places
end

---How far the objects of a mode are from the middle.
local function Reach(p_Side)
	return math.min(0.375 * p_Side, 250)
end

---One of p_Steps equal steps from one end to the other.
local function Step(p_Reach, p_Step, p_Steps)
	return -p_Reach + 2 * p_Reach * p_Step / p_Steps
end

---Two bases at the ends of the map with flags between them.
---@return table { area, bases = { us, ru }, flags }. A base and a flag have at and spawns, and a flag has a radius.
function NewMapPlaces.WithFlags(p_Width, p_Length, p_Flags)
	local s_Layout = NewLayout(p_Width, p_Length)
	local s_Reach = Reach(s_Layout.length)
	local s_Apart = math.min(0.3 * s_Reach, 0.5 * s_Layout.width - 20)
	local s_Flags = {}
	local s_Closest = math.huge
	local s_LastX, s_LastZ = nil, nil

	for i = 0, p_Flags - 1 do
		-- The flags go from side to side. The one in the middle of an odd number stands between the sides.
		local s_Side = p_Flags - 1 - 2 * i
		local s_X = s_Side == 0 and 0 or ((s_Side > 0) == (i % 2 == 0) and -s_Apart or s_Apart)
		local s_Z = Step(s_Reach, i + 1, p_Flags + 1)
		s_Flags[i + 1] = { at = s_Layout:Place(s_X, s_Z, 0), spawns = s_Layout:Around(s_X, s_Z, 14) }

		if s_LastX ~= nil then
			s_Closest = math.min(s_Closest, math.sqrt((s_X - s_LastX) ^ 2 + (s_Z - s_LastZ) ^ 2))
		end

		s_LastX, s_LastZ = s_X, s_Z
	end

	-- On a small map the circles end where they would touch, so that nobody stands in two of them.
	for _, l_Flag in ipairs(s_Flags) do
		l_Flag.radius = math.min(10, s_Closest / 2)
	end

	return {
		area = s_Layout:Border(), flags = s_Flags,
		bases = {
			us = { at = s_Layout:Place(0, -s_Reach, 0), spawns = s_Layout:Rows(0, -s_Reach, 0) },
			ru = { at = s_Layout:Place(0, s_Reach, 180), spawns = s_Layout:Rows(0, s_Reach, 180) }
		}
	}
end

---Four zones around the middle of the map, between which a deathmatch moves the teams.
---@return table { area, zones }. A zone has corners and spawns.
function NewMapPlaces.WithZones(p_Width, p_Length)
	local s_Layout = NewLayout(p_Width, p_Length)
	local s_Across, s_Along = math.min(Reach(s_Layout.width), 80), math.min(Reach(s_Layout.length), 80)
	local s_Zones = {}

	for l_Index, l_Side in ipairs({ { -1, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 } }) do
		local s_X, s_Z = l_Side[1] * s_Across, l_Side[2] * s_Along
		s_Zones[l_Index] = {
			corners = s_Layout:Corners({ { 0, 0 }, { s_X, 0 }, { s_X, s_Z }, { 0, s_Z } }),
			spawns = s_Layout:Rows(s_X * 0.7, s_Z * 0.7, math.deg(math.atan(-s_X, -s_Z)))
		}
	end

	return { area = s_Layout:Border(), zones = s_Zones }
end

---Pairs of stations from one end of the map to the other. Each team spawns one step away from them.
---@return table { area, stages }. A stage has stations = { A, B } and the spawns of us and ru.
function NewMapPlaces.WithStages(p_Width, p_Length, p_Stages)
	local s_Layout = NewLayout(p_Width, p_Length)
	local s_Reach = Reach(s_Layout.length)
	local s_Apart = math.min(0.2 * s_Reach, 0.3 * s_Layout.width)
	local s_Stages = {}

	for i = 1, p_Stages do
		local s_Z = Step(s_Reach, i, p_Stages + 1)
		s_Stages[i] = {
			stations = { A = s_Layout:Place(-s_Apart, s_Z, 180), B = s_Layout:Place(s_Apart, s_Z, 180) },
			us = s_Layout:Rows(0, Step(s_Reach, i - 1, p_Stages + 1), 0),
			ru = s_Layout:Rows(0, Step(s_Reach, i + 1, p_Stages + 1), 180)
		}
	end

	return { area = s_Layout:Border(), stages = s_Stages }
end

return NewMapPlaces
