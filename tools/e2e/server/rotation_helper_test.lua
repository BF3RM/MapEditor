-- The angles that RotationHelper reads from a direction give the same direction again, also with the 32-bit vectors of
-- the game. Offline: lua tools/e2e/server/rotation_helper_test.lua

local function f32(p_Number)
	return (string.unpack('f', string.pack('f', p_Number)))
end

local Vector = {}
Vector.__index = Vector

function Vec3(p_X, p_Y, p_Z)
	return setmetatable({ x = f32(p_X), y = f32(p_Y), z = f32(p_Z) }, Vector)
end

function Vector:Cross(p_Other)
	return Vec3(self.y * p_Other.z - self.z * p_Other.y, self.z * p_Other.x - self.x * p_Other.z,
		self.x * p_Other.y - self.y * p_Other.x)
end

function Vector:Dot(p_Other)
	return f32(self.x * p_Other.x + self.y * p_Other.y + self.z * p_Other.z)
end

function Logger()
	return { Write = function() end }
end

function class(p_Name)
	_G[p_Name] = {}
	return _G[p_Name]
end

local s_Root = arg[0]:match('^(.*)tools/e2e/server/') or ''
local s_Helper = dofile(s_Root .. 'ext/Shared/Util/RotationHelper.lua')

local s_Checked, s_Failed = 0, 0

local function Check(p_Name, p_Left, p_Up, p_Forward)
	local s_Yaw, s_Pitch, s_Roll = s_Helper:GetYPRfromLUF(p_Left, p_Up, p_Forward)
	-- As FreeCam:UpdateFreeCamVars does it.
	local s_NewLeft, s_NewUp, s_NewForward = s_Helper:GetLUFfromYPR(s_Yaw - math.pi, -(s_Pitch - math.pi), s_Roll - math.pi)
	local s_Same = true

	for _, l_Pair in ipairs({ { p_Left, s_NewLeft }, { p_Up, s_NewUp }, { p_Forward, s_NewForward } }) do
		for _, l_Axis in ipairs({ 'x', 'y', 'z' }) do
			-- A NaN is not below the limit either.
			s_Same = s_Same and math.abs(l_Pair[1][l_Axis] - l_Pair[2][l_Axis]) < 0.001
		end
	end

	s_Checked = s_Checked + 1

	if not s_Same then
		s_Failed = s_Failed + 1

		if s_Failed <= 10 then
			print('FAIL ' .. p_Name)
		end
	end
end

for l_YawStep = -36, 36 do
	-- A hair beside a round heading, one vector component is almost 0.
	for _, l_Beside in ipairs({ 0, 1e-8, -1e-8, 1e-4 }) do
		for l_Pitch = -89, 89 do
			for _, l_Roll in ipairs({ 0, 30, -60 }) do
				Check(string.format('yaw %d, pitch %d, roll %d', l_YawStep * 5, l_Pitch, l_Roll),
					s_Helper:GetLUFfromYPR(math.rad(l_YawStep * 5) + l_Beside, math.rad(l_Pitch), math.rad(l_Roll)))
			end
		end
	end
end

-- Exactly straight up and down, with the top of the screen to each side.
for _, l_Y in ipairs({ 1, -1 }) do
	for _, l_Up in ipairs({ Vec3(1, 0, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, -1) }) do
		local s_Forward = Vec3(0, l_Y, 0)
		Check(string.format('forward %d, up %d %d', l_Y, l_Up.x, l_Up.z), l_Up:Cross(s_Forward), l_Up, s_Forward)
	end
end

print((s_Checked - s_Failed) .. ' of ' .. s_Checked .. ' directions are the same')
os.exit(s_Failed == 0 and 0 or 1)
