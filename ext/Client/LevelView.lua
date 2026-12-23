---@class LevelView
---The part of the screen that shows the level: the body of the WebUI's Level panel. The debug lines are drawn over the
---WebUI, so the editor draws them through here, which cuts them at the edges of that part.
LevelView = class 'LevelView'

function LevelView:__init()
	-- In screen coordinates from -1 to 1, y up. The whole screen until the WebUI sends its Level panel.
	self.m_Bounds = { left = -1, right = 1, bottom = -1, top = 1, aspect = 16 / 9 }
	-- The planes through the camera and the four edges. They face the inside.
	self.m_Planes = {}
	-- The render targets that fill the Level panel in two rows, while the four views are open.
	self.m_Views = nil
end

---@param p_Bounds table { left, right, bottom, top, aspect }, aspect of the whole screen
function LevelView:SetBounds(p_Bounds)
	self.m_Bounds = p_Bounds
end

---@param p_Views number[]|nil ids of the four views, nil when they are closed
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
	local s_Normals = {
		s_Camera.left + s_Camera.forward * (s_Bounds.left * s_ScaleX),
		(s_Camera.left + s_Camera.forward * (s_Bounds.right * s_ScaleX)) * -1,
		s_Camera.up + s_Camera.forward * (s_Bounds.bottom * s_ScaleY),
		(s_Camera.up + s_Camera.forward * (s_Bounds.top * s_ScaleY)) * -1,
	}

	self.m_Planes = {}

	for i, l_Normal in ipairs(s_Normals) do
		local s_Normal = l_Normal:Normalize()
		self.m_Planes[i] = { x = s_Normal.x, y = s_Normal.y, z = s_Normal.z, offset = s_Normal:Dot(s_Camera.trans) }
	end
end

---Draws a line in each of the four views.
function LevelView:DrawInViews(p_From, p_To, p_Color)
	local s_Bounds = self.m_Bounds
	-- The engine wants window coordinates from 0 to 1, y down.
	local s_Size = Vec2((s_Bounds.right - s_Bounds.left) / 4, (s_Bounds.top - s_Bounds.bottom) / 4)

	for i, l_View in ipairs(self.m_Views) do
		local s_Column, s_Row = (i - 1) % 2, i > 2 and 1 or 0
		local s_Origin = Vec2((s_Bounds.left + 1) / 2 + s_Column * s_Size.x, (1 - s_Bounds.top) / 2 + s_Row * s_Size.y)
		DebugRenderer:DrawRenderTargetLine(l_View, p_From, p_To, p_Color, s_Origin, s_Size)
	end
end

---Draws the part of a line that is inside the Level panel.
function LevelView:DrawLine(p_From, p_To, p_Color)
	if self.m_Views then
		self:DrawInViews(p_From, p_To, p_Color)
		return
	end

	local s_FromX, s_FromY, s_FromZ = p_From.x, p_From.y, p_From.z
	local s_X, s_Y, s_Z = p_To.x - s_FromX, p_To.y - s_FromY, p_To.z - s_FromZ
	local s_Start, s_End = 0, 1

	for _, l_Plane in ipairs(self.m_Planes) do
		local s_Distance = s_FromX * l_Plane.x + s_FromY * l_Plane.y + s_FromZ * l_Plane.z - l_Plane.offset
		local s_Change = s_X * l_Plane.x + s_Y * l_Plane.y + s_Z * l_Plane.z

		if s_Distance < 0 and s_Distance + s_Change < 0 then
			return
		elseif s_Distance < 0 then
			s_Start = math.max(s_Start, -s_Distance / s_Change)
		elseif s_Distance + s_Change < 0 then
			s_End = math.min(s_End, -s_Distance / s_Change)
		end
	end

	if s_Start >= s_End then
		return
	end

	local function Point(p_Part)
		return Vec3(s_FromX + s_X * p_Part, s_FromY + s_Y * p_Part, s_FromZ + s_Z * p_Part)
	end

	DebugRenderer:DrawLine(Point(s_Start), Point(s_End), p_Color, p_Color)
end

---@return boolean whether a whole ball is inside the Level panel. False while the four views are open.
function LevelView:Contains(p_Center, p_Radius)
	if self.m_Views then
		return false
	end

	for _, l_Plane in ipairs(self.m_Planes) do
		if p_Center.x * l_Plane.x + p_Center.y * l_Plane.y + p_Center.z * l_Plane.z - l_Plane.offset < p_Radius then
			return false
		end
	end

	return true
end

---@return boolean whether a part of a ball can be inside the Level panel. True while the four views are open.
function LevelView:Touches(p_Center, p_Radius)
	if self.m_Views then
		return true
	end

	for _, l_Plane in ipairs(self.m_Planes) do
		if p_Center.x * l_Plane.x + p_Center.y * l_Plane.y + p_Center.z * l_Plane.z - l_Plane.offset < -p_Radius then
			return false
		end
	end

	return true
end

LevelView = LevelView()

return LevelView
