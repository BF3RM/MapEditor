-- Transforms as tables of right, up, forward and trans, the form in which Rime reads and writes them.
local Transforms = {}

local AXES = { 'right', 'up', 'forward' }

---@param p_Yaw number degrees, 0 looks along z
function Transforms.New(p_X, p_Y, p_Z, p_Yaw)
	local s_Yaw = math.rad(p_Yaw)
	local s_Sin, s_Cos = math.sin(s_Yaw), math.cos(s_Yaw)

	return {
		right = { x = s_Cos, y = 0, z = -s_Sin }, up = { x = 0, y = 1, z = 0 }, forward = { x = s_Sin, y = 0, z = s_Cos },
		trans = { x = p_X, y = p_Y, z = p_Z }
	}
end

---A transform of the level in the axes of p_Frame, which has no scale.
function Transforms.ToLocal(p_Transform, p_Frame)
	local s_Local = {}

	local function Turned(p_Vector)
		local s_Turned = {}

		for l_Index, l_Axis in ipairs({ 'x', 'y', 'z' }) do
			local s_Side = p_Frame[AXES[l_Index]]
			s_Turned[l_Axis] = p_Vector.x * s_Side.x + p_Vector.y * s_Side.y + p_Vector.z * s_Side.z
		end

		return s_Turned
	end

	for _, l_Name in ipairs(AXES) do
		s_Local[l_Name] = Turned(p_Transform[l_Name])
	end

	local s_At, s_From = p_Transform.trans, p_Frame.trans
	s_Local.trans = Turned({ x = s_At.x - s_From.x, y = s_At.y - s_From.y, z = s_At.z - s_From.z })

	return s_Local
end

---A transform in the axes of p_Frame as one of the level.
function Transforms.ToWorld(p_Transform, p_Frame)
	local s_World = {}

	for _, l_Name in ipairs({ 'right', 'up', 'forward', 'trans' }) do
		local s_Vector = p_Transform[l_Name]
		s_World[l_Name] = {}

		for _, l_Axis in ipairs({ 'x', 'y', 'z' }) do
			s_World[l_Name][l_Axis] = p_Frame.right[l_Axis] * s_Vector.x + p_Frame.up[l_Axis] * s_Vector.y +
				p_Frame.forward[l_Axis] * s_Vector.z + (l_Name == 'trans' and p_Frame.trans[l_Axis] or 0)
		end
	end

	return s_World
end

---A transform as the value of an interface field.
function Transforms.Text(p_Transform)
	local s_Vectors = {}

	for _, l_Name in ipairs({ 'right', 'up', 'forward', 'trans' }) do
		local s_Vector = p_Transform[l_Name]
		table.insert(s_Vectors, ('(%.9g,%.9g,%.9g)'):format(s_Vector.x, s_Vector.y, s_Vector.z))
	end

	return 'LinearTransform (' .. table.concat(s_Vectors, ',') .. ')'
end

return Transforms
