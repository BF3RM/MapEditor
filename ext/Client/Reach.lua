---@class Reach
---Lines that show how far the lights of an object shine and what its cameras see.
Reach = class 'Reach'

-- How long the picture of a camera is, in metres.
local CAMERA_LENGTH = 3

local function Ring(p_Center, p_Side, p_Up, p_Color)
	local s_Count = 32
	local s_Last = p_Center + p_Side

	for i = 1, s_Count do
		local s_Angle = 2 * math.pi * i / s_Count
		local s_Point = p_Center + p_Side * math.cos(s_Angle) + p_Up * math.sin(s_Angle)
		LevelView:DrawLine(s_Last, s_Point, p_Color)
		s_Last = s_Point
	end
end

---Draws the edges of a square beam. p_Near and p_Far are half the width and height at both ends.
local function Beam(p_World, p_Length, p_NearX, p_NearY, p_FarX, p_FarY, p_Color)
	-- Lights and cameras look along the negative forward axis.
	local s_End = p_World.trans - p_World.forward * p_Length
	local s_Near, s_Far = {}, {}

	for i, l_Corner in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
		s_Near[i] = p_World.trans + p_World.left * (l_Corner[1] * p_NearX) + p_World.up * (l_Corner[2] * p_NearY)
		s_Far[i] = s_End + p_World.left * (l_Corner[1] * p_FarX) + p_World.up * (l_Corner[2] * p_FarY)
	end

	for i = 1, 4 do
		LevelView:DrawLine(s_Near[i], s_Far[i], p_Color)
		LevelView:DrawLine(s_Far[i], s_Far[i % 4 + 1], p_Color)
	end
end

---Half the width of a beam with a full angle in degrees at a distance.
local function HalfWidth(p_Angle, p_Distance)
	return p_Distance * math.tan(math.rad(math.max(0, math.min(p_Angle, 170)) / 2))
end

local function DrawSpot(p_Light, p_World, p_Color)
	local s_Radius = p_Light.radius

	if p_Light.shape == SpotLightShape.SpotLightShape_OrthoFrustum then
		local s_X, s_Y = p_Light.orthoWidth / 2, p_Light.orthoHeight / 2
		Beam(p_World, s_Radius, s_X, s_Y, s_X, s_Y, p_Color)
	elseif p_Light.shape == SpotLightShape.SpotLightShape_Frustum then
		local s_Y = HalfWidth(p_Light.frustumFov, s_Radius)
		Beam(p_World, s_Radius, 0, 0, s_Y * p_Light.frustumAspect, s_Y, p_Color)
	else
		-- The beam ends on a sphere around the light.
		local s_Half = math.rad(math.max(0, math.min(p_Light.coneOuterAngle, 360)) / 2)
		local s_Center = p_World.trans - p_World.forward * (s_Radius * math.cos(s_Half))
		local s_Side, s_Up = p_World.left * (s_Radius * math.sin(s_Half)), p_World.up * (s_Radius * math.sin(s_Half))
		Ring(s_Center, s_Side, s_Up, p_Color)

		for _, l_Edge in ipairs({ s_Side, s_Side * -1, s_Up, s_Up * -1 }) do
			LevelView:DrawLine(p_World.trans, s_Center + l_Edge, p_Color)
		end
	end
end

---@param p_Data DataContainer the data of an entity
---@param p_World LinearTransform where the entity is
local function DrawEntity(p_Data, p_World, p_Color)
	if p_Data:Is('SpotLightEntityData') then
		DrawSpot(SpotLightEntityData(p_Data), p_World, p_Color)
	elseif p_Data:Is('PointLightEntityData') then
		local s_Radius = PointLightEntityData(p_Data).radius
		Ring(p_World.trans, p_World.left * s_Radius, p_World.up * s_Radius, p_Color)
		Ring(p_World.trans, p_World.left * s_Radius, p_World.forward * s_Radius, p_Color)
		Ring(p_World.trans, p_World.up * s_Radius, p_World.forward * s_Radius, p_Color)
	elseif p_Data:Is('CameraEntityData') then
		local s_Y = HalfWidth(CameraEntityData(p_Data).fov, CAMERA_LENGTH)
		Beam(p_World, CAMERA_LENGTH, 0, 0, s_Y * 16 / 9, s_Y, p_Color)
	end
end

---Draws the reach of an object and of the objects in it.
---@param p_GameObject GameObject|nil
function Reach:Draw(p_GameObject, p_Color)
	if p_GameObject == nil then
		return
	end

	for _, l_GameEntity in pairs(p_GameObject.gameEntities or {}) do
		local s_Type = l_GameEntity.initiatorRef and l_GameEntity.initiatorRef.typeName or ''

		if l_GameEntity.entity ~= nil and l_GameEntity.transform ~= nil and
			(s_Type:find('LightEntityData$') or s_Type == 'CameraEntityData') then
			-- The engine can destroy the entity while this handle stays.
			pcall(function()
				DrawEntity(l_GameEntity.entity.data, ToWorld(l_GameEntity.transform, p_GameObject.transform), p_Color)
			end)
		end
	end

	for _, l_Child in pairs(p_GameObject.children or {}) do
		self:Draw(l_Child, p_Color)
	end
end

Reach = Reach()

return Reach
