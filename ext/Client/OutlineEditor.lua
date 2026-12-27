---@class OutlineEditor
---Outlines in the level that a page of the WebUI shows, such as the border of a map, and the mouse work on one of them.
---
---WebUI/src/script/modules/OutlineEditor.ts sends the outlines and the ray under the cursor. A drag changes only the copy
---here. When it ends, the WebUI gets the new corners as one change and sends the outlines again.
---
---An outline with a height is flat. One without lies on the ground.
OutlineEditor = class 'OutlineEditor'

local MAX_DISTANCE = 5000
local CORNER_PIXELS = 14 -- how near to a corner the cursor takes it
local SIDE_PIXELS = 9
local CORNER_RADIUS = 9 -- pixels
local STEP = 10 -- metres between two heights of the ground on a side
local MAX_STEPS = 100 -- of a side
local PIECE = 8 -- steps that go to the engine at once, as hundreds of single ones take milliseconds
local LIFT = 0.3 -- metres above the ground
local SKY = 1000 -- metres, above every ground
local DOWN = Vec3(0, -1, 0)
local BAND = 5 -- pixels
local WALL = 6 -- metres, on the ground only, and not so far away that the band is wider
local CROSSED = Vec4(1, 0.2, 0.15, 1)
local WHITE = Vec4(1, 1, 1, 1)

local function Faded(p_Color, p_Alpha)
	return Vec4(p_Color.x, p_Color.y, p_Color.z, p_Alpha)
end

function OutlineEditor:__init()
	self:Clear()

	Events:Subscribe('MapEditor:Outlines', self, self.OnOutlines)
	Events:Subscribe('MapEditor:OutlineRay', self, self.OnRay)
	Events:Subscribe('MapEditor:OutlinePress', self, self.OnPress)
	Events:Subscribe('MapEditor:OutlineDelete', self, self.OnDelete)
	Events:Subscribe('MapEditor:OutlineDeselect', self, self.OnDeselect)
	Events:Subscribe('MapEditor:OutlineFinish', self, self.OnFinish)
	Events:Subscribe('Level:Destroy', self, self.Clear)
end

function OutlineEditor:Clear()
	-- Each outline: { id, points, color, height, ceiling, sides }. sides are made when they are drawn.
	self.m_Outlines = {}
	self.m_Edited = nil
	-- The outline that the author draws, with the corners so far.
	self.m_Drawn = nil
	-- The direction under the cursor in the axes of the camera, so that it stays right while the camera moves.
	self.m_Ray = nil
	-- What is under the cursor: { corner } or { side, point }.
	self.m_Over = nil
	-- The corner that the mouse holds, and the corners before the drag.
	self.m_Dragged = nil
	self.m_Before = nil
	self.m_Selected = nil
	self.m_GroundVersion = nil
end

-- ---------------------------------------------------------------------------------------------
-- WebUI events

local function ReadOutline(p_Outline)
	local s_Color = p_Outline.color

	return {
		id = p_Outline.id, points = p_Outline.points or {}, height = p_Outline.height, ceiling = p_Outline.ceiling,
		color = Vec4(s_Color[1], s_Color[2], s_Color[3], 1), sides = {},
	}
end

local function IsSame(p_First, p_Second)
	if #p_First.points ~= #p_Second.points or p_First.height ~= p_Second.height then
		return false
	end

	for i, l_Point in ipairs(p_First.points) do
		-- The server rounds the corners.
		if math.abs(l_Point.x - p_Second.points[i].x) > 0.01 or math.abs(l_Point.z - p_Second.points[i].z) > 0.01 then
			return false
		end
	end

	return true
end

---@param p_Json string { outlines, edited, draw }
function OutlineEditor:OnOutlines(p_Json)
	local s_View = json.decode(p_Json)
	local s_Old = self.m_Outlines
	local s_LastEdited = self.m_Edited
	self.m_Outlines = {}
	self.m_Edited = nil

	for _, l_Outline in ipairs(s_View.outlines) do
		local s_Outline = ReadOutline(l_Outline)

		for _, l_Old in ipairs(s_Old) do
			if l_Old.id == s_Outline.id and l_Old.color == s_Outline.color and IsSame(l_Old, s_Outline) then
				s_Outline.sides = l_Old.sides
			end
		end

		table.insert(self.m_Outlines, s_Outline)

		if s_Outline.id == s_View.edited then
			self.m_Edited = s_Outline
		end
	end

	local s_IsSameOutline = self.m_Edited ~= nil and s_LastEdited ~= nil and s_LastEdited.id == self.m_Edited.id

	if s_IsSameOutline and self.m_Dragged ~= nil and IsSame({ points = self.m_Before, height = s_LastEdited.height }, self.m_Edited) then
		-- Something else changed during the drag.
		self.m_Edited.points, self.m_Edited.sides, self.m_Edited.isCrossed = s_LastEdited.points, s_LastEdited.sides, s_LastEdited.isCrossed
	elseif not s_IsSameOutline or not IsSame(s_LastEdited, self.m_Edited) then
		-- Someone typed a number or used Undo, another author changed the outline, or the page shows another one.
		self.m_Dragged = nil

		if not s_IsSameOutline or #s_LastEdited.points ~= #self.m_Edited.points then
			self.m_Selected = nil
		end
	end

	if s_View.draw == nil then
		self.m_Drawn = nil
	elseif self.m_Drawn == nil then
		self.m_Drawn = ReadOutline(s_View.draw)
	end

	self:SendState()
end

---@param p_Json string the world direction under the cursor, empty when the cursor left the level
function OutlineEditor:OnRay(p_Json)
	local s_Direction = json.decode(p_Json)
	local s_Camera = LevelView.m_Eye ~= nil and LevelView.m_Eye.camera or nil

	if s_Direction.x == nil or s_Camera == nil then
		self.m_Ray = nil
		return
	end

	local s_Ray = Vec3(s_Direction.x, s_Direction.y, s_Direction.z)
	self.m_Ray = Vec3(s_Ray:Dot(s_Camera.left), s_Ray:Dot(s_Camera.up), s_Ray:Dot(s_Camera.forward))
end

---@param p_Json string { down }
function OutlineEditor:OnPress(p_Json)
	if not json.decode(p_Json).down then
		self:EndDrag()
		return
	end

	self:FindUnderCursor()

	if self.m_Drawn ~= nil then
		self:AddDrawnCorner()
		return
	end

	local s_Over = self.m_Over
	local s_Outline = self.m_Edited

	if s_Over == nil or s_Outline == nil then
		return
	end

	self.m_Before = { table.unpack(s_Outline.points) }

	if s_Over.side ~= nil then
		table.insert(s_Outline.points, s_Over.side + 1, s_Over.point)
		s_Outline.sides = {}
	end

	self.m_Dragged = s_Over.corner or s_Over.side + 1
	self.m_HasMoved = s_Over.side ~= nil
	self.m_Selected = self.m_Dragged
	self:SendState()
end

function OutlineEditor:OnDeselect()
	self.m_Selected = nil
	self:SendState()
end

function OutlineEditor:OnDelete()
	local s_Outline = self.m_Edited

	if s_Outline == nil or self.m_Selected == nil or self.m_Dragged ~= nil or #s_Outline.points <= 3 then
		return
	end

	local s_Points = { table.unpack(s_Outline.points) }
	table.remove(s_Points, self.m_Selected)

	if not self.Crosses(s_Points) then
		self.m_Selected = nil
		self:SendState()
		WebUpdater:AddUpdate('OutlineChanged', { id = s_Outline.id, points = s_Points })
	end
end

function OutlineEditor:OnFinish()
	if self.m_Drawn ~= nil and #self.m_Drawn.points >= 3 and not self.Crosses(self.m_Drawn.points) then
		WebUpdater:AddUpdate('OutlineDrawn', { points = self.m_Drawn.points })
		self.m_Drawn.points = {}
		self.m_Drawn.sides = {}
	end
end

function OutlineEditor:SendState()
	WebUpdater:AddUpdate('OutlineState', {
		over = self.m_Over ~= nil or self.m_Dragged ~= nil,
		selected = self.m_Selected ~= nil and self.m_Selected - 1 or nil,
	}, true)
end

-- ---------------------------------------------------------------------------------------------
-- The mouse

---Whether two sides of a closed outline cross.
---@param p_Points table[] { x, z }
function OutlineEditor.Crosses(p_Points)
	local s_Count = #p_Points

	local function Turn(p_A, p_B, p_C)
		return (p_B.x - p_A.x) * (p_C.z - p_A.z) - (p_B.z - p_A.z) * (p_C.x - p_A.x)
	end

	for i = 1, s_Count - 2 do
		local s_A, s_B = p_Points[i], p_Points[i + 1]

		for j = i + 2, i == 1 and s_Count - 1 or s_Count do
			local s_C, s_D = p_Points[j], p_Points[j % s_Count + 1]

			if Turn(s_A, s_B, s_C) * Turn(s_A, s_B, s_D) < 0 and Turn(s_C, s_D, s_A) * Turn(s_C, s_D, s_B) < 0 then
				return true
			end
		end
	end

	return false
end

---The camera under the cursor and the pixel of the cursor.
function OutlineEditor:Cursor()
	local s_Camera = LevelView.m_Eye ~= nil and LevelView.m_Eye.camera or nil

	if self.m_Ray == nil or s_Camera == nil then
		return nil
	end

	return LevelView:FindCursor(s_Camera.trans,
		s_Camera.left * self.m_Ray.x + s_Camera.up * self.m_Ray.y + s_Camera.forward * self.m_Ray.z)
end

---The place under the cursor on the ground, or at the height of a flat outline. The level can end before the border, so
---a ray that finds no ground goes on to p_Fallback.
---@return Vec3|nil
function OutlineEditor:PointUnderCursor(p_Height, p_Fallback)
	local s_Eye, s_X, s_Y = self:Cursor()

	if s_Eye == nil then
		return nil
	end

	local s_From, s_Direction = LevelView:GetRay(s_Eye, s_X, s_Y)
	local s_Ground = p_Height == nil and TerrainBrush.GroundOnRay(s_From, s_Direction) or nil

	if s_Ground ~= nil then
		return s_Ground
	end

	local s_Distance = ((p_Height or p_Fallback) - s_From.y) / s_Direction.y

	if s_Distance > 0 and s_Distance < MAX_DISTANCE then
		return s_From + s_Direction * s_Distance
	end
end

local function CornerPlace(p_Outline, p_Index)
	local s_Point = p_Outline.points[p_Index]
	local s_Side = p_Outline.sides[p_Index]

	return Vec3(s_Point.x, p_Outline.height or s_Side ~= nil and s_Side.points[1].y or 0, s_Point.z)
end

function OutlineEditor:FindUnderCursor()
	self.m_Over = nil
	local s_Outline = self.m_Drawn or self.m_Edited
	local s_Eye, s_X, s_Y = self:Cursor()

	if s_Outline == nil or s_Eye == nil then
		return
	end

	local s_Nearest = CORNER_PIXELS

	for i = 1, #s_Outline.points do
		local s_Column, s_Row = LevelView:ToScreen(s_Eye, CornerPlace(s_Outline, i))
		local s_Distance = s_Column ~= nil and math.sqrt((s_Column - s_X) ^ 2 + (s_Row - s_Y) ^ 2) or math.huge

		if s_Distance < s_Nearest then
			s_Nearest = s_Distance
			self.m_Over = { corner = i }
		end
	end

	if self.m_Over ~= nil or self.m_Drawn ~= nil then
		return
	end

	s_Nearest = SIDE_PIXELS

	for i, l_Side in ipairs(s_Outline.sides) do
		local s_FromX, s_FromY = LevelView:ToScreen(s_Eye, l_Side.points[1])

		for j = 2, #l_Side.points do
			local s_ToX, s_ToY = LevelView:ToScreen(s_Eye, l_Side.points[j])

			if s_FromX ~= nil and s_ToX ~= nil then
				local s_Width, s_Height = s_ToX - s_FromX, s_ToY - s_FromY
				local s_Part = ((s_X - s_FromX) * s_Width + (s_Y - s_FromY) * s_Height) / math.max(0.01, s_Width ^ 2 + s_Height ^ 2)
				s_Part = math.max(0, math.min(1, s_Part))
				local s_Distance = math.sqrt((s_FromX + s_Width * s_Part - s_X) ^ 2 + (s_FromY + s_Height * s_Part - s_Y) ^ 2)

				if s_Distance < s_Nearest then
					s_Nearest = s_Distance
					local s_Place = l_Side.points[j - 1] + (l_Side.points[j] - l_Side.points[j - 1]) * s_Part
					self.m_Over = { side = i, place = s_Place, point = { x = s_Place.x, z = s_Place.z } }
				end
			end

			s_FromX, s_FromY = s_ToX, s_ToY
		end
	end
end

function OutlineEditor:AddDrawnCorner()
	local s_Outline = self.m_Drawn
	local s_Points = s_Outline.points

	if #s_Points >= 3 and self.m_Over ~= nil and self.m_Over.corner == 1 then
		self:OnFinish()
		return
	end

	local s_Last = s_Points[1] ~= nil and CornerPlace(s_Outline, #s_Points).y or 0
	local s_Place = self:PointUnderCursor(s_Outline.height, s_Last)

	if s_Place ~= nil then
		table.insert(s_Points, { x = s_Place.x, z = s_Place.z })
		s_Outline.sides = {}
	end
end

function OutlineEditor:Drag()
	local s_Outline = self.m_Edited
	local s_Index = self.m_Dragged
	local s_Old = s_Outline.points[s_Index]
	local s_Place = self:PointUnderCursor(s_Outline.height, CornerPlace(s_Outline, s_Index).y)

	if s_Place == nil or s_Place.x == s_Old.x and s_Place.z == s_Old.z then
		return
	end

	-- A click on a corner only selects it, although the cursor is not on its middle.
	if not self.m_HasMoved then
		local s_Eye, s_X, s_Y = self:Cursor()
		local s_Column, s_Row = LevelView:ToScreen(s_Eye, CornerPlace(s_Outline, s_Index))
		self.m_HasMoved = s_Column == nil or (s_Column - s_X) ^ 2 + (s_Row - s_Y) ^ 2 > CORNER_PIXELS ^ 2

		if not self.m_HasMoved then
			return
		end
	end

	s_Outline.points[s_Index] = { x = s_Place.x, z = s_Place.z }
	s_Outline.sides[s_Index] = nil
	s_Outline.sides[(s_Index - 2) % #s_Outline.points + 1] = nil
	s_Outline.isCrossed = self.Crosses(s_Outline.points)
end

function OutlineEditor:EndDrag()
	local s_Outline = self.m_Edited

	if self.m_Dragged == nil then
		return
	end

	self.m_Dragged = nil

	if s_Outline.isCrossed then
		s_Outline.isCrossed = false
		s_Outline.points = self.m_Before
		s_Outline.sides = {}
		self.m_Selected = nil
	elseif self.m_HasMoved then
		WebUpdater:AddUpdate('OutlineChanged', { id = s_Outline.id, points = s_Outline.points })
	end

	self:SendState()
end

-- ---------------------------------------------------------------------------------------------
-- The picture

---A side from one corner to the next.
---@return table { points: Vec3[], pieces }
local function Side(p_Outline, p_From, p_To, p_Hint)
	local s_X, s_Z = p_To.x - p_From.x, p_To.z - p_From.z
	local s_Steps = math.max(1, math.min(MAX_STEPS, math.ceil(math.sqrt(s_X * s_X + s_Z * s_Z) / STEP)))
	local s_Points = {}
	local s_Height = p_Outline.height or p_Hint

	for i = 0, s_Steps do
		local s_PointX, s_PointZ = p_From.x + s_X * i / s_Steps, p_From.z + s_Z * i / s_Steps

		if p_Outline.height == nil then
			local s_Ground = TerrainBrush.GroundOnRay(Vec3(s_PointX, SKY, s_PointZ), DOWN)
			s_Height = s_Ground ~= nil and s_Ground.y or s_Height
		end

		s_Points[i + 1] = Vec3(s_PointX, s_Height + LIFT, s_PointZ)
	end

	local s_Pieces = {}

	for i = 1, s_Steps, PIECE do
		local s_Last = math.min(i + PIECE, s_Steps + 1)
		local s_Center = (s_Points[i] + s_Points[s_Last]) * 0.5
		local s_Radius = 0

		for j = i, s_Last do
			s_Radius = math.max(s_Radius, s_Center:Distance(s_Points[j]))
		end

		table.insert(s_Pieces, { first = i, last = s_Last, center = s_Center, radius = s_Radius })
	end

	return { points = s_Points, pieces = s_Pieces }
end

local function DrawLines(p_Points, p_Piece, p_Color)
	if not LevelView:Contains(p_Piece.center, p_Piece.radius) then
		for i = p_Piece.first, p_Piece.last - 1 do
			LevelView:DrawLine(p_Points[i], p_Points[i + 1], p_Color)
		end

		return
	end

	if p_Piece.lines == nil or p_Piece.lineColor ~= p_Color then
		p_Piece.lines, p_Piece.lineColor = {}, p_Color

		for i = p_Piece.first, p_Piece.last - 1 do
			table.insert(p_Piece.lines, DebugVertex(p_Points[i], p_Color))
			table.insert(p_Piece.lines, DebugVertex(p_Points[i + 1], p_Color))
		end
	end

	DebugRenderer:DrawVertices(DebugGeometryType.Line3d, p_Piece.lines)
end

---The metres of BAND at a point. They grow in steps, so that few movements of the camera need new triangles.
local function WidthAt(p_Point)
	local s_Eye = LevelView.m_Eye
	local s_Distance = math.max(1, math.sqrt((p_Point.x - s_Eye.x) ^ 2 + (p_Point.y - s_Eye.y) ^ 2 + (p_Point.z - s_Eye.z) ^ 2))

	return 2 ^ (math.ceil(math.log(s_Distance * BAND / s_Eye.scale, 2) * 2) / 2)
end

---The triangles of a flat shape. The game draws only one side of a triangle, so each is there twice.
---@param p_Corners table[] as LevelView:Cut has them
local function AddTriangles(p_Vertices, p_Corners)
	local s_Corners = {}

	for i, l_Corner in ipairs(p_Corners) do
		s_Corners[i] = DebugVertex(l_Corner.place, l_Corner.color)
	end

	for i = 2, #s_Corners - 1 do
		for _, l_Corner in ipairs({ 1, i, i + 1, 1, i + 1, i }) do
			table.insert(p_Vertices, s_Corners[l_Corner])
		end
	end
end

---One step of a side: a band, and on the ground a low wall that gets clear at its top.
---@param p_Across Vec3 one metre to the side
local function Part(p_From, p_To, p_Across, p_FromWidth, p_ToWidth, p_Color, p_HasWall)
	local s_FromSide, s_ToSide = p_Across * (p_FromWidth / 2), p_Across * (p_ToWidth / 2)
	local s_Band = Faded(p_Color, 0.75)
	local s_Up = Vec3(0, p_HasWall and WALL or 0, 0)
	local s_Part = { center = (p_From + p_To + s_Up) * 0.5,
		radius = ((p_To - p_From).magnitude + s_Up.y + math.max(p_FromWidth, p_ToWidth)) / 2, vertices = {}, shapes = {
			{ { place = p_From - s_FromSide, color = s_Band }, { place = p_To - s_ToSide, color = s_Band },
				{ place = p_To + s_ToSide, color = s_Band }, { place = p_From + s_FromSide, color = s_Band } },
		} }

	if p_HasWall then
		local s_Foot, s_Top = Faded(p_Color, 0.5), Faded(p_Color, 0)
		s_Part.shapes[2] = { { place = p_From, color = s_Foot }, { place = p_To, color = s_Foot },
			{ place = p_To + s_Up, color = s_Top }, { place = p_From + s_Up, color = s_Top } }
	end

	for _, l_Shape in ipairs(s_Part.shapes) do
		AddTriangles(s_Part.vertices, l_Shape)
	end

	return s_Part
end

local function DrawPart(p_Part)
	local s_Vertices = p_Part.vertices

	if not LevelView:Touches(p_Part.center, p_Part.radius) or not LevelView:IsUncovered(p_Part.center, p_Part.radius) then
		return
	elseif not LevelView:Contains(p_Part.center, p_Part.radius) then
		s_Vertices = {}

		for _, l_Shape in ipairs(p_Part.shapes) do
			AddTriangles(s_Vertices, LevelView:Cut(l_Shape))
		end
	end

	if #s_Vertices > 0 then
		DebugRenderer:DrawVertices(DebugGeometryType.Triangle3d, s_Vertices)
	end
end

---Draws the band of a piece, and makes its parts again when they have another width or color.
local function DrawBand(p_Points, p_Piece, p_Color, p_HasWall)
	local s_First, s_Last = p_Piece.first, p_Piece.last
	local s_FromWidth, s_ToWidth = WidthAt(p_Points[s_First]), WidthAt(p_Points[s_Last])

	if p_Piece.fromWidth ~= s_FromWidth or p_Piece.toWidth ~= s_ToWidth or p_Piece.color ~= p_Color then
		p_Piece.fromWidth, p_Piece.toWidth, p_Piece.color = s_FromWidth, s_ToWidth, p_Color
		p_Piece.parts, p_Piece.vertices = {}, {}
		local s_Along = p_Points[s_Last] - p_Points[s_First]
		local s_Across = Vec3(-s_Along.z, 0, s_Along.x) * (1 / math.max(0.01, math.sqrt(s_Along.x ^ 2 + s_Along.z ^ 2)))
		local s_Growth = (s_ToWidth - s_FromWidth) / (s_Last - s_First)

		for i = s_First, s_Last - 1 do
			local s_Width = s_FromWidth + s_Growth * (i - s_First)
			local s_Part = Part(p_Points[i], p_Points[i + 1], s_Across, s_Width, s_Width + s_Growth, p_Color,
				p_HasWall and s_Width < WALL)
			table.insert(p_Piece.parts, s_Part)
			table.move(s_Part.vertices, 1, #s_Part.vertices, #p_Piece.vertices + 1, p_Piece.vertices)
		end
	end

	if LevelView:Contains(p_Piece.center, p_Piece.radius + WALL + math.max(s_FromWidth, s_ToWidth)) then
		DebugRenderer:DrawVertices(DebugGeometryType.Triangle3d, p_Piece.vertices)
		return
	end

	for _, l_Part in ipairs(p_Piece.parts) do
		DrawPart(l_Part)
	end
end

function OutlineEditor:DrawOutline(p_Outline, p_IsStrong)
	local s_Points = p_Outline.points
	local s_Color = p_Outline.isCrossed and CROSSED or p_Outline.color
	local s_Hint = 0

	-- While the author draws an outline, the last side has only its first corner.
	for i, l_Point in ipairs(s_Points) do
		local s_Side = p_Outline.sides[i]

		if s_Side == nil then
			local s_Next = s_Points[i + 1] or p_Outline ~= self.m_Drawn and s_Points[1] or l_Point
			s_Side = Side(p_Outline, l_Point, s_Next, s_Hint)
			p_Outline.sides[i] = s_Side
		end

		s_Hint = s_Side.points[1].y - LIFT

		for _, l_Piece in ipairs(s_Side.pieces) do
			if LevelView:Touches(l_Piece.center, l_Piece.radius + WALL) then
				if p_IsStrong then
					DrawBand(s_Side.points, l_Piece, s_Color, p_Outline.height == nil)
				end

				DrawLines(s_Side.points, l_Piece, s_Color)
			end
		end
	end
end

function OutlineEditor:DrawCeiling(p_Outline)
	local s_Color = Faded(p_Outline.color, 0.6)
	local s_Points = p_Outline.points

	for i, l_Point in ipairs(s_Points) do
		local s_Next = s_Points[i % #s_Points + 1]
		local s_Top = Vec3(l_Point.x, p_Outline.ceiling, l_Point.z)
		LevelView:DrawLine(s_Top, Vec3(s_Next.x, p_Outline.ceiling, s_Next.z), s_Color)
		LevelView:DrawLine(CornerPlace(p_Outline, i), s_Top, Faded(p_Outline.color, 0.25))
	end
end

function OutlineEditor:DrawCorner(p_Place, p_Radius, p_Color)
	for _, l_Eye in ipairs(LevelView.m_Eyes) do
		local s_Column, s_Row = LevelView:ToScreen(l_Eye, p_Place)

		if s_Column ~= nil and LevelView:GetRoom(l_Eye, s_Column, s_Row) >= p_Radius then
			DebugRenderer:DrawShape(Symbols.DOT, s_Column, s_Row, p_Radius, p_Color)
		end
	end
end

function OutlineEditor:OnDraw()
	if not TerrainBrush:IsEditorOpen() or #self.m_Outlines == 0 and self.m_Drawn == nil then
		return
	end

	-- A brush stroke moves the ground under the outlines.
	local s_Version = #TerrainEdits.m_Order .. tostring(TerrainEdits.m_Order[#TerrainEdits.m_Order])

	if s_Version ~= self.m_GroundVersion then
		self.m_GroundVersion = s_Version

		for _, l_Outline in ipairs(self.m_Outlines) do
			l_Outline.sides = {}
		end
	end

	if self.m_Dragged ~= nil then
		self:Drag()
	end

	for _, l_Outline in ipairs(self.m_Outlines) do
		self:DrawOutline(l_Outline, l_Outline == self.m_Edited)

		if l_Outline.ceiling ~= nil then
			self:DrawCeiling(l_Outline)
		end
	end

	if self.m_Drawn ~= nil then
		self:DrawOutline(self.m_Drawn, true)
	end

	if self.m_Dragged == nil then
		local s_WasOver = self.m_Over ~= nil
		self:FindUnderCursor()

		if s_WasOver ~= (self.m_Over ~= nil) then
			self:SendState()
		end
	end

	self:DrawCorners()
end

function OutlineEditor:DrawCorners()
	local s_Outline = self.m_Drawn or self.m_Edited

	if s_Outline == nil then
		return
	end

	local s_Over = self.m_Over or {}

	for i = 1, #s_Outline.points do
		local s_IsMarked = i == self.m_Selected or i == s_Over.corner
		self:DrawCorner(CornerPlace(s_Outline, i), s_IsMarked and CORNER_RADIUS * 1.4 or CORNER_RADIUS,
			i == self.m_Selected and WHITE or s_Outline.color)
	end

	if self.m_Dragged == nil and s_Over.place ~= nil then
		self:DrawCorner(s_Over.place, CORNER_RADIUS * 0.8, WHITE)
	end
end

OutlineEditor = OutlineEditor()

return OutlineEditor
