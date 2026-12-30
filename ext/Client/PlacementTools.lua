---The client part of the tools that place many objects (WebUI/src/script/modules/ObjectPainter.ts): the ground at many
---points, and the marks that only this player sees until the objects are placed.
---@class PlacementTools
---@overload fun():PlacementTools
PlacementTools = class 'PlacementTools'

-- The WebUI never asks for more in one request.
local MAX_POINTS = 200
local RING_SEGMENTS = 32
-- The ring stands this far above the ground.
local RING_HEIGHT = 0.05
local RAY_FLAGS = 180 -- DontCheckWater 4 + DontCheckRagdoll 16 + DontCheckCharacter 32 + DontCheckPhantoms 128

local m_RingColor = Vec4(1, 1, 1, 1)
local m_PathColor = Vec4(1, 0.8, 0.2, 1)
local m_UpColor = Vec4(0.3, 1, 0.3, 1)
local m_ForwardColor = Vec4(0.3, 0.6, 1, 1)

-- Above the ground, so that small bumps do not hide the line.
local m_PathHeight = Vec3(0, 0.2, 0)

local function ToVec3(p_Table)
	return Vec3(p_Table.x, p_Table.y, p_Table.z)
end

local function ToTable(p_Vec)
	return { x = p_Vec.x, y = p_Vec.y, z = p_Vec.z }
end

function PlacementTools:__init()
	self:OnLevelDestroy()
end

function PlacementTools:OnLevelDestroy()
	self.m_Ring = {}
	self.m_Marks = {}
	self.m_Path = {}
end

---MapEditor:SurfacePoints { id, points, up, reach }. Answers with { position, normal } or false for each point: the
---first surface on the way down from reach metres above it to reach metres below it.
---@param p_Json string
function PlacementTools:OnSurfacePoints(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Reach = ToVec3(s_Request.up) * s_Request.reach
	local s_Surfaces = {}

	for i = 1, math.min(#s_Request.points, MAX_POINTS) do
		local s_Point = ToVec3(s_Request.points[i])
		local s_Hit = RaycastManager:Raycast(s_Point + s_Reach, s_Point - s_Reach, RAY_FLAGS)

		s_Surfaces[i] = s_Hit ~= nil and { position = ToTable(s_Hit.position), normal = ToTable(s_Hit.normal) } or false
	end

	WebUpdater:Reply(s_Request.id, { surfaces = s_Surfaces })
end

---MapEditor:PlacementPreview { ring, marks, clear, path }. The marks are added to those that are there. The path stays
---until the next clear or path.
---@param p_Json string
function PlacementTools:OnPreview(p_Json)
	local s_Preview = json.decode(p_Json)

	if s_Preview.clear then
		self.m_Marks = {}
		self.m_Path = {}
	end

	if type(s_Preview.path) == 'table' then
		self.m_Path = {}

		for i = 2, #s_Preview.path do
			self.m_Path[i - 1] = {
				from = ToVec3(s_Preview.path[i - 1]) + m_PathHeight,
				to = ToVec3(s_Preview.path[i]) + m_PathHeight,
				color = m_PathColor
			}
		end
	end

	for _, l_Mark in ipairs(s_Preview.marks) do
		local s_From = ToVec3(l_Mark.trans)
		table.insert(self.m_Marks, { from = s_From, to = s_From + ToVec3(l_Mark.up), color = m_UpColor })
		table.insert(self.m_Marks, { from = s_From, to = s_From + ToVec3(l_Mark.forward) * 0.5, color = m_ForwardColor })
	end

	self.m_Ring = type(s_Preview.ring) == 'table' and self:RingLines(s_Preview.ring) or {}
end

function PlacementTools:RingLines(p_Ring)
	local s_Normal = ToVec3(p_Ring.normal)
	local s_Center = ToVec3(p_Ring.center) + s_Normal * RING_HEIGHT
	local s_Side = math.abs(s_Normal.y) > 0.99 and Vec3(1, 0, 0) or Vec3(0, 1, 0)
	local s_X = s_Side:Cross(s_Normal):Normalize() * p_Ring.radius
	local s_Y = s_Normal:Cross(s_X)
	local s_Lines = {}
	local s_Last = s_Center + s_X

	for i = 1, RING_SEGMENTS do
		local s_Angle = i * 2 * math.pi / RING_SEGMENTS
		local s_Point = s_Center + s_X * math.cos(s_Angle) + s_Y * math.sin(s_Angle)
		s_Lines[i] = { from = s_Last, to = s_Point, color = m_RingColor }
		s_Last = s_Point
	end

	return s_Lines
end

function PlacementTools:OnDraw()
	for _, l_Lines in ipairs({ self.m_Ring, self.m_Path, self.m_Marks }) do
		for _, l_Line in ipairs(l_Lines) do
			LevelView:DrawLine(l_Line.from, l_Line.to, l_Line.color)
		end
	end
end

PlacementTools = PlacementTools()

return PlacementTools
