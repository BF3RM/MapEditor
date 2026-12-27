---@class RotationHelper
---@overload fun():RotationHelper
RotationHelper = class 'RotationHelper'

local m_Logger = Logger("RotationHelper", false)
--YPR: yaw, pitch, roll
--LUF: left, up, forward
--LT: LinearTransform

function RotationHelper:GetYawfromForward(forward)
	return math.atan(forward.x, forward.z) + math.pi
end

function RotationHelper:GetYPRfromLUF(p_Left, p_Up, p_Forward)
	-- Ranges: (0, 2*PI)
	-- A 32-bit forward can be a little longer than 1.
	local s_Pitch = math.asin(math.max(-1, math.min(1, -p_Forward.y))) + math.pi
	local s_Yaw = math.atan(p_Forward.x, p_Forward.z) + math.pi

	-- Straight up or down, only the up vector tells the heading.
	if p_Forward.x == 0 and p_Forward.z == 0 then
		s_Yaw = math.atan(-p_Up.x * p_Forward.y, -p_Up.z * p_Forward.y) + math.pi
	end

	-- The right and up vectors before the roll. GetLUFfromYPR turns the up vector from the second to the first.
	local s_Right = Vec3(-math.cos(s_Yaw), 0, math.sin(s_Yaw))
	local s_Roll = math.atan(-p_Up:Dot(s_Right), p_Up:Dot(p_Forward:Cross(s_Right))) + math.pi

	return self:AdjustRangeRad(s_Yaw), self:AdjustRangeRad(s_Pitch), self:AdjustRangeRad(s_Roll)
end

function RotationHelper:GetLUFfromYPR(p_Yaw, p_Pitch, p_Roll)
	-- Reference: http://planning.cs.uiuc.edu/node102.html

	local fx = math.sin(p_Yaw)*math.cos(p_Pitch)
	local fy = math.sin(p_Pitch)
	local fz = math.cos(p_Yaw)*math.cos(p_Pitch)

	local s_Forward = Vec3(fx, fy, fz)

	local ux = -(math.sin(p_Yaw)*math.sin(p_Pitch)*math.cos(p_Roll) + math.cos(p_Yaw)*math.sin(p_Roll))
	local uy = math.cos(p_Pitch)*math.cos(p_Roll)
	local uz = -(math.cos(p_Yaw)*math.sin(p_Pitch)*math.cos(p_Roll) - math.sin(p_Yaw)*math.sin(p_Roll))

	local s_Up = Vec3(ux, uy, uz)

	local s_Left = s_Forward:Cross(Vec3(s_Up.x * -1, s_Up.y * -1, s_Up.z * -1))

	return s_Left, s_Up, s_Forward
end

--------------Linear Transform variants-------
function RotationHelper:GetYPRfromLT(p_LinearTransform)
	if p_LinearTransform.typeInfo.name == nil or p_LinearTransform.typeInfo.name ~= "LinearTransform" then
		m_Logger:Write("Wrong argument, expected LinearTransform")
		return
	end

	local s_Yaw, s_Pitch, s_Roll = self:GetYPRfromLUF(
			p_LinearTransform.left,
			p_LinearTransform.up,
			p_LinearTransform.forward
	)

	return self:AdjustRangeRad(s_Yaw), self:AdjustRangeRad(s_Pitch), self:AdjustRangeRad(s_Roll)
end

function RotationHelper:GetLTfromYPR(yaw, pitch, roll)
	local s_Left, s_Up, s_Forward = self:GetLUFfromYPR(yaw, pitch, roll)

	return LinearTransform(s_Left, s_Up, s_Forward, Vec3(0, 0, 0) )
end

function RotationHelper:AdjustRangeRad(p_Angle)
	if p_Angle > 2 * math.pi then
		return p_Angle - 2 * math.pi
	elseif p_Angle < 0 then
		return p_Angle + 2 * math.pi
	end

	return p_Angle
end

return RotationHelper
