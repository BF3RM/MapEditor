---@class LevelView
---The part of the screen that shows the level: the body of the WebUI's Level panel. The debug lines are drawn over the
---WebUI, so the editor draws them through here, which cuts them at the edges of that part and of the menus over it.
LevelView = class 'LevelView'

---A camera in plain numbers, which are much faster than vectors for hundreds of points: its place, its axes scaled to
---pixels, and its part of the window in pixels.
---@param p_Scale number pixels for one metre, of a camera with perspective in one metre distance
---@param p_IsFlat boolean whether the camera has no perspective
local function Eye(p_Camera, p_Scale, p_IsFlat, p_MiddleX, p_MiddleY, p_Left, p_Top, p_Right, p_Bottom)
	local s_Right, s_Up, s_Back, s_Place = p_Camera.left, p_Camera.up, p_Camera.forward, p_Camera.trans

	return {
		camera = p_Camera, scale = p_Scale, isFlat = p_IsFlat,
		x = s_Place.x, y = s_Place.y, z = s_Place.z,
		rightX = s_Right.x * p_Scale, rightY = s_Right.y * p_Scale, rightZ = s_Right.z * p_Scale,
		upX = s_Up.x * p_Scale, upY = s_Up.y * p_Scale, upZ = s_Up.z * p_Scale,
		backX = s_Back.x, backY = s_Back.y, backZ = s_Back.z,
		middleX = p_MiddleX, middleY = p_MiddleY, left = p_Left, top = p_Top, right = p_Right, bottom = p_Bottom,
	}
end

---The planes that a camera sees as the four edges of a part of the window in pixels. They face the inside.
local function Planes(p_Eye, p_Left, p_Top, p_Right, p_Bottom)
	local s_Camera = p_Eye.camera
	local s_Planes = {}

	for i, l_Edge in ipairs({
		{ s_Camera.left, p_Left - p_Eye.middleX }, { s_Camera.left * -1, p_Eye.middleX - p_Right },
		{ s_Camera.up, p_Eye.middleY - p_Bottom }, { s_Camera.up * -1, p_Top - p_Eye.middleY },
	}) do
		local s_Normal, s_Metres = l_Edge[1], l_Edge[2] / p_Eye.scale
		-- Without perspective the planes are beside the camera and not through it.
		s_Normal = p_Eye.isFlat and s_Normal or (s_Normal + s_Camera.forward * s_Metres):Normalize()
		s_Planes[i] = { x = s_Normal.x, y = s_Normal.y, z = s_Normal.z,
			offset = s_Normal:Dot(s_Camera.trans) + (p_Eye.isFlat and s_Metres or 0) }
	end

	return s_Planes
end

---How far a point is inside the nearest plane, below 0 for a point outside.
local function DepthIn(p_Planes, p_Point)
	local s_Depth = math.huge

	for _, l_Plane in ipairs(p_Planes) do
		s_Depth = math.min(s_Depth, p_Point.x * l_Plane.x + p_Point.y * l_Plane.y + p_Point.z * l_Plane.z - l_Plane.offset)
	end

	return s_Depth
end

function LevelView:__init()
	-- In screen coordinates from -1 to 1, y up. The whole screen until the WebUI sends its Level panel.
	self.m_Bounds = { left = -1, right = 1, bottom = -1, top = 1, aspect = 16 / 9 }
	-- The open menus and popups of the WebUI, as m_Bounds.
	self.m_Covers = {}
	self.m_Planes = {}
	-- The camera of the whole Level panel in this frame, and the cameras that the panel shows: this one, or four.
	-- covers of a camera are the planes of m_Covers.
	self.m_Eye = nil
	self.m_Eyes = {}
	-- The render targets that fill the Level panel in two rows, while the four views are open.
	self.m_Views = nil
end

---@param p_Bounds table { left, right, bottom, top, aspect }, aspect of the whole screen
function LevelView:SetBounds(p_Bounds)
	self.m_Bounds = p_Bounds
end

---@param p_Covers table[] the open menus and popups of the WebUI: { left, right, bottom, top }
function LevelView:SetCovers(p_Covers)
	self.m_Covers = p_Covers
end

---@param p_Views table[]|nil the four views, nil when they are closed: { id, camera, height }. The first has only the id,
---it shows the camera of the player. The others have no perspective and show height metres of the level.
function LevelView:SetViews(p_Views)
	self.m_Views = p_Views
end

---How far one unit of the screen coordinates goes to the side and up, one metre in front of the camera.
function LevelView:GetScale()
	local s_Up = math.tan(math.rad(FreeCam:GetCameraFOV() or 55) / 2)

	return s_Up * self.m_Bounds.aspect, s_Up
end

---The direction from the camera through the middle of the Level panel.
---@param p_Camera LinearTransform
---@return Vec3
function LevelView:GetDirection(p_Camera)
	local s_Bounds = self.m_Bounds
	local s_ScaleX, s_ScaleY = self:GetScale()
	local s_Right = p_Camera.left * ((s_Bounds.left + s_Bounds.right) / 2 * s_ScaleX)
	local s_Up = p_Camera.up * ((s_Bounds.bottom + s_Bounds.top) / 2 * s_ScaleY)

	return (s_Right + s_Up - p_Camera.forward):Normalize()
end

---Call this before the first line of a frame.
function LevelView:OnDraw()
	local s_Camera = ClientUtils:GetCameraTransform()

	if s_Camera == nil then
		return
	end

	local s_Bounds = self.m_Bounds
	local s_ScaleX, s_ScaleY = self:GetScale()
	local s_Window = ClientUtils:GetWindowSize()
	local s_MiddleX, s_MiddleY = s_Window.x / 2, s_Window.y / 2
	local s_Left, s_Right = (1 + s_Bounds.left) * s_MiddleX, (1 + s_Bounds.right) * s_MiddleX
	local s_Top, s_Bottom = (1 - s_Bounds.top) * s_MiddleY, (1 - s_Bounds.bottom) * s_MiddleY
	self.m_Eye = Eye(s_Camera, s_MiddleY / s_ScaleY, false, s_MiddleX, s_MiddleY, s_Left, s_Top, s_Right, s_Bottom)
	self.m_Eyes = { self.m_Eye }

	for i, l_View in ipairs(self.m_Views or {}) do
		local s_Width, s_Height = (s_Right - s_Left) / 2, (s_Bottom - s_Top) / 2
		local s_ViewLeft, s_ViewTop = s_Left + (i - 1) % 2 * s_Width, s_Top + (i > 2 and s_Height or 0)
		self.m_Eyes[i] = Eye(l_View.camera or s_Camera, l_View.height and s_Height / l_View.height or s_Height / 2 / s_ScaleY,
			l_View.height ~= nil, s_ViewLeft + s_Width / 2, s_ViewTop + s_Height / 2, s_ViewLeft, s_ViewTop,
			s_ViewLeft + s_Width, s_ViewTop + s_Height)
	end

	self.m_Planes = Planes(self.m_Eye, s_Left, s_Top, s_Right, s_Bottom)
	-- The menus for the engine, which wants window coordinates from 0 to 1, y down.
	self.m_CoverAreas = {}

	for i, l_Cover in ipairs(self.m_Covers) do
		self.m_CoverAreas[i] = Vec4((1 + l_Cover.left) / 2, (1 - l_Cover.top) / 2, (1 + l_Cover.right) / 2,
			(1 - l_Cover.bottom) / 2)
	end

	for _, l_Eye in ipairs(self.m_Eyes) do
		l_Eye.area = Vec4(l_Eye.left / s_Window.x, l_Eye.top / s_Window.y, l_Eye.right / s_Window.x, l_Eye.bottom / s_Window.y)
		l_Eye.covers = {}

		for i, l_Cover in ipairs(self.m_Covers) do
			l_Eye.covers[i] = Planes(l_Eye, (1 + l_Cover.left) * s_MiddleX, (1 - l_Cover.top) * s_MiddleY,
				(1 + l_Cover.right) * s_MiddleX, (1 - l_Cover.bottom) * s_MiddleY)
		end
	end
end

---Which part of a line is inside of planes, from 0 to 1.
---@return number|nil start nil when no part is
---@return number|nil finish
local function PartIn(p_Planes, p_FromX, p_FromY, p_FromZ, p_X, p_Y, p_Z)
	local s_Start, s_End = 0, 1

	for _, l_Plane in ipairs(p_Planes) do
		local s_Distance = p_FromX * l_Plane.x + p_FromY * l_Plane.y + p_FromZ * l_Plane.z - l_Plane.offset
		local s_Change = p_X * l_Plane.x + p_Y * l_Plane.y + p_Z * l_Plane.z

		if s_Distance < 0 and s_Distance + s_Change < 0 then
			return nil
		elseif s_Distance < 0 then
			s_Start = math.max(s_Start, -s_Distance / s_Change)
		elseif s_Distance + s_Change < 0 then
			s_End = math.min(s_End, -s_Distance / s_Change)
		end
	end

	if s_Start < s_End then
		return s_Start, s_End
	end
end

---Draws the part of a line from p_Start to p_End, both from 0 to 1, where no menu is.
---@param p_Covers table[] planes of each menu
---@param p_Draw fun(p_From: Vec3, p_To: Vec3)
local function DrawUncovered(p_Covers, p_From, p_To, p_Start, p_End, p_Draw)
	local s_FromX, s_FromY, s_FromZ = p_From.x, p_From.y, p_From.z
	local s_X, s_Y, s_Z = p_To.x - s_FromX, p_To.y - s_FromY, p_To.z - s_FromZ

	local function Point(p_Part)
		return Vec3(s_FromX + s_X * p_Part, s_FromY + s_Y * p_Part, s_FromZ + s_Z * p_Part)
	end

	local function Draw(p_First, p_Last, p_Cover)
		if p_First >= p_Last then
			return
		end

		local s_Planes = p_Covers[p_Cover]

		if s_Planes == nil then
			p_Draw(Point(p_First), Point(p_Last))
			return
		end

		local s_HiddenStart, s_HiddenEnd = PartIn(s_Planes, s_FromX, s_FromY, s_FromZ, s_X, s_Y, s_Z)
		Draw(p_First, math.min(p_Last, s_HiddenStart or p_Last), p_Cover + 1)
		Draw(math.max(p_First, s_HiddenEnd or p_Last), p_Last, p_Cover + 1)
	end

	Draw(p_Start, p_End, 1)
end

---Draws a line in each of the four views, without the parts behind a menu.
function LevelView:DrawInViews(p_From, p_To, p_Color)
	local s_Bounds = self.m_Bounds
	-- The engine wants window coordinates from 0 to 1, y down.
	local s_Size = Vec2((s_Bounds.right - s_Bounds.left) / 4, (s_Bounds.top - s_Bounds.bottom) / 4)

	for i, l_View in ipairs(self.m_Views) do
		local s_Column, s_Row = (i - 1) % 2, i > 2 and 1 or 0
		local s_Origin = Vec2((s_Bounds.left + 1) / 2 + s_Column * s_Size.x, (1 - s_Bounds.top) / 2 + s_Row * s_Size.y)
		DrawUncovered(self.m_Eyes[i].covers, p_From, p_To, 0, 1, function(p_Start, p_End)
			DebugRenderer:DrawRenderTargetLine(l_View.id, p_Start, p_End, p_Color, s_Origin, s_Size)
		end)
	end
end

local function IsInside(p_Eye, p_X, p_Y)
	return p_X >= p_Eye.left and p_X <= p_Eye.right and p_Y >= p_Eye.top and p_Y <= p_Eye.bottom
end

---How many pixels are free around a pixel, up to the edge of its view or a menu. Below 0 inside a menu.
function LevelView:GetRoom(p_Eye, p_X, p_Y)
	local s_Room = math.min(p_X - p_Eye.left, p_Eye.right - p_X, p_Y - p_Eye.top, p_Eye.bottom - p_Y)
	local s_MiddleX, s_MiddleY = self.m_Eye.middleX, self.m_Eye.middleY

	for _, l_Cover in ipairs(self.m_Covers) do
		s_Room = math.min(s_Room, math.max((1 + l_Cover.left) * s_MiddleX - p_X, p_X - (1 + l_Cover.right) * s_MiddleX,
			(1 - l_Cover.top) * s_MiddleY - p_Y, p_Y - (1 - l_Cover.bottom) * s_MiddleY))
	end

	return s_Room
end

---The pixel of the window where a camera of m_Eyes shows a point of the level.
---@param p_Eye table
---@param p_Point table|Vec3 with x, y and z
---@return number|nil x nil when the camera does not show the point
---@return number|nil y
---@return number|nil depth in metres
function LevelView:ToScreen(p_Eye, p_Point)
	local s_X, s_Y, s_Z = p_Point.x - p_Eye.x, p_Point.y - p_Eye.y, p_Point.z - p_Eye.z
	local s_Depth = -(s_X * p_Eye.backX + s_Y * p_Eye.backY + s_Z * p_Eye.backZ)

	if s_Depth < 0.1 then
		return nil
	end

	local s_Divisor = p_Eye.isFlat and 1 or s_Depth
	local s_Column = p_Eye.middleX + (s_X * p_Eye.rightX + s_Y * p_Eye.rightY + s_Z * p_Eye.rightZ) / s_Divisor
	local s_Row = p_Eye.middleY - (s_X * p_Eye.upX + s_Y * p_Eye.upY + s_Z * p_Eye.upZ) / s_Divisor

	if IsInside(p_Eye, s_Column, s_Row) then
		return s_Column, s_Row, s_Depth
	end
end

---The camera of m_Eyes under the cursor and the pixel of the cursor. The WebUI knows only the camera of the player, so it
---sends the ray of that one through the cursor.
---@return table|nil eye nil when the cursor is not in the Level panel
---@return number|nil x
---@return number|nil y
function LevelView:FindCursor(p_From, p_Direction)
	local s_X, s_Y = self:ToScreen(self.m_Eye, p_From + p_Direction)

	for _, l_Eye in ipairs(s_X and self.m_Eyes or {}) do
		if IsInside(l_Eye, s_X, s_Y) then
			return l_Eye, s_X, s_Y
		end
	end
end

---The ray of a camera of m_Eyes through a pixel of the window.
---@return Vec3 from
---@return Vec3 direction
function LevelView:GetRay(p_Eye, p_X, p_Y)
	local s_Camera = p_Eye.camera
	local s_Side = s_Camera.left * ((p_X - p_Eye.middleX) / p_Eye.scale) + s_Camera.up * ((p_Eye.middleY - p_Y) / p_Eye.scale)

	if p_Eye.isFlat then
		return s_Camera.trans + s_Side, s_Camera.forward * -1
	end

	return s_Camera.trans, (s_Side - s_Camera.forward):Normalize()
end

---Draws the parts of a line that are inside the Level panel and not behind a menu.
function LevelView:DrawLine(p_From, p_To, p_Color)
	if self.m_Views then
		self:DrawInViews(p_From, p_To, p_Color)
		return
	end

	local s_FromX, s_FromY, s_FromZ = p_From.x, p_From.y, p_From.z
	local s_X, s_Y, s_Z = p_To.x - s_FromX, p_To.y - s_FromY, p_To.z - s_FromZ
	local s_Start, s_End = PartIn(self.m_Planes, s_FromX, s_FromY, s_FromZ, s_X, s_Y, s_Z)

	if s_Start == nil then
		return
	end

	DrawUncovered(self.m_Eye.covers, p_From, p_To, s_Start, s_End, function(p_Start, p_End)
		DebugRenderer:DrawLine(p_Start, p_End, p_Color, p_Color)
	end)
end

---The same for lines that the engine cuts, which is much faster for thousands of them.
---@param p_Lines DebugLines
---@param p_Transform LinearTransform the axes of the lines
function LevelView:DrawLines(p_Lines, p_Transform, p_Color)
	for i, l_Eye in ipairs(self.m_Eyes) do
		if self.m_Views ~= nil then
			DebugRenderer:DrawRenderTargetLines(self.m_Views[i].id, p_Lines, p_Transform, p_Color, l_Eye.area, self.m_CoverAreas)
		else
			DebugRenderer:DrawLines(p_Lines, p_Transform, p_Color, l_Eye.area, self.m_CoverAreas)
		end
	end
end

---@return boolean whether a whole ball is inside the Level panel and not behind a menu. False while the four views are
---open.
function LevelView:Contains(p_Center, p_Radius)
	return DepthIn(self.m_Planes, p_Center) >= p_Radius and self:IsUncovered(p_Center, p_Radius)
end

---@return boolean whether no part of a ball is behind a menu. False while the four views are open.
function LevelView:IsUncovered(p_Center, p_Radius)
	if self.m_Views ~= nil then
		return false
	end

	for _, l_Planes in ipairs(self.m_Eye.covers) do
		if DepthIn(l_Planes, p_Center) > -p_Radius then
			return false
		end
	end

	return true
end

---The part of a flat shape that is inside the Level panel.
---@param p_Corners table[] { place: Vec3, color: Vec4 }, in the order around the shape, which has no corner to the inside
---@return table[] corners as p_Corners, none when all of it is outside
function LevelView:Cut(p_Corners)
	for _, l_Plane in ipairs(self.m_Planes) do
		local s_Corners = {}
		local s_Last = p_Corners[#p_Corners]
		local s_LastDepth = s_Last and DepthIn({ l_Plane }, s_Last.place)

		for _, l_Corner in ipairs(p_Corners) do
			local s_Depth = DepthIn({ l_Plane }, l_Corner.place)

			if s_Depth < 0 ~= (s_LastDepth < 0) then
				local s_Part = s_LastDepth / (s_LastDepth - s_Depth)
				table.insert(s_Corners, { place = s_Last.place + (l_Corner.place - s_Last.place) * s_Part,
					color = s_Last.color + (l_Corner.color - s_Last.color) * s_Part })
			end

			if s_Depth >= 0 then
				table.insert(s_Corners, l_Corner)
			end

			s_Last, s_LastDepth = l_Corner, s_Depth
		end

		p_Corners = s_Corners
	end

	return p_Corners
end

---@return boolean whether a part of a ball can be inside the Level panel. True while the four views are open.
function LevelView:Touches(p_Center, p_Radius)
	return self.m_Views ~= nil or DepthIn(self.m_Planes, p_Center) >= -p_Radius
end

LevelView = LevelView()

return LevelView
