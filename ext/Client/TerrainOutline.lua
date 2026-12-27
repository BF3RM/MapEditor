---@class TerrainOutline
---The border of the ground that a stroke covers, as lines on the ground. A search for the ground takes long where many
---objects stand, so Update works only a part of each frame. It takes only the dabs that came since the last time.
---
---The ground is divided into squares of a sixth of the radius. A line goes through each square that has corners inside and
---outside of the stroke.
TerrainOutline = class 'TerrainOutline'

local PART = 32 -- metres of ground whose lines are drawn together
local ROW = 100000 -- squares. A map has fewer from one side to the other

---@param p_Dabs table[] the outline follows when dabs are added to it
function TerrainOutline:__init(p_Dabs, p_Color)
	self.m_Dabs = p_Dabs
	self.m_DabCount = 0
	self.m_Color = p_Color
	self.m_Step = p_Dabs[1][3] / 6
	-- By corner: how far inside the stroke it is, in metres. Corners outside have a negative distance, or none.
	self.m_Inside = {}
	-- By side of a square: where the border crosses it, and the vertex there, or none without ground.
	self.m_Crossings = {}
	-- The squares whose lines are not made yet.
	self.m_Waiting = {}
	self.m_IsWaiting = {}
	self.m_Parts = {}
end

---@param p_Until integer SharedUtils:GetTimeNS at which to stop
function TerrainOutline:Update(p_Until)
	while self.m_DabCount < #self.m_Dabs do
		if SharedUtils:GetTimeNS() >= p_Until then
			return
		end

		self.m_DabCount = self.m_DabCount + 1
		self:AddDab(self.m_Dabs[self.m_DabCount])
	end

	local s_Changed = {}

	while #self.m_Waiting > 0 and SharedUtils:GetTimeNS() < p_Until do
		local s_Square = table.remove(self.m_Waiting)
		self.m_IsWaiting[s_Square] = nil

		local s_Part = self:UpdateSquare(s_Square)

		if s_Part ~= nil then
			s_Changed[s_Part] = true
		end
	end

	for l_Part in pairs(s_Changed) do
		self:JoinLines(l_Part)
	end
end

function TerrainOutline:JoinLines(p_Part)
	local s_MinX, s_MinY, s_MinZ = math.huge, math.huge, math.huge
	local s_MaxX, s_MaxY, s_MaxZ = -math.huge, -math.huge, -math.huge
	p_Part.vertices = {}

	for _, l_Line in pairs(p_Part.lines) do
		for _, l_Crossing in ipairs(l_Line) do
			local x, y, z = l_Crossing.x, l_Crossing.y, l_Crossing.z
			s_MinX, s_MinY, s_MinZ = math.min(s_MinX, x), math.min(s_MinY, y), math.min(s_MinZ, z)
			s_MaxX, s_MaxY, s_MaxZ = math.max(s_MaxX, x), math.max(s_MaxY, y), math.max(s_MaxZ, z)
			table.insert(p_Part.vertices, l_Crossing.vertex)
		end
	end

	p_Part.center = Vec3((s_MinX + s_MaxX) / 2, (s_MinY + s_MaxY) / 2, (s_MinZ + s_MaxZ) / 2)
	p_Part.radius = Vec3(s_MaxX - s_MinX, s_MaxY - s_MinY, s_MaxZ - s_MinZ).magnitude / 2
end

function TerrainOutline:AddDab(p_Dab)
	local s_X, s_Z, s_R = p_Dab[1], p_Dab[2], p_Dab[3]
	local s_Step = self.m_Step

	for z = math.ceil((s_Z - s_R) / s_Step) - 1, math.floor((s_Z + s_R) / s_Step) + 1 do
		for x = math.ceil((s_X - s_R) / s_Step) - 1, math.floor((s_X + s_R) / s_Step) + 1 do
			self:MoveInside(z * ROW + x, s_R - math.sqrt((x * s_Step - s_X) ^ 2 + (z * s_Step - s_Z) ^ 2))
		end
	end
end

function TerrainOutline:MoveInside(p_Corner, p_Distance)
	if p_Distance <= (self.m_Inside[p_Corner] or -self.m_Step) then
		return
	end

	self.m_Inside[p_Corner] = p_Distance

	for _, l_Square in ipairs({ p_Corner, p_Corner - 1, p_Corner - ROW, p_Corner - ROW - 1 }) do
		if not self.m_IsWaiting[l_Square] then
			self.m_IsWaiting[l_Square] = true
			table.insert(self.m_Waiting, l_Square)
		end
	end
end

---@return table|nil the part whose lines changed
function TerrainOutline:UpdateSquare(p_Square)
	local s_Line = {}
	self:AddCrossing(s_Line, p_Square, 1)
	self:AddCrossing(s_Line, p_Square + 1, ROW)
	self:AddCrossing(s_Line, p_Square + ROW, 1)
	self:AddCrossing(s_Line, p_Square, ROW)

	local x, z = self:PlaceOf(p_Square)
	local s_Key = math.floor(z / PART) * ROW + math.floor(x / PART)
	local s_Part = self.m_Parts[s_Key]

	-- An end without ground has no height. That line is left out.
	if #s_Line == 0 or #s_Line % 2 == 1 then
		if s_Part == nil or s_Part.lines[p_Square] == nil then
			return nil
		end

		s_Part.lines[p_Square] = nil

		return s_Part
	end

	if s_Part == nil then
		s_Part = { lines = {}, vertices = {} }
		self.m_Parts[s_Key] = s_Part
	end

	s_Part.lines[p_Square] = s_Line

	return s_Part
end

---Adds the place where the border crosses a side of a square.
---@param p_Way integer to the other corner of the side: 1 or ROW
function TerrainOutline:AddCrossing(p_Line, p_Corner, p_Way)
	local s_From = self.m_Inside[p_Corner] or -self.m_Step
	local s_To = self.m_Inside[p_Corner + p_Way] or -self.m_Step

	if (s_From < 0) == (s_To < 0) then
		return
	end

	local s_Along = s_From / (s_From - s_To)
	local s_Side = p_Corner * 2 + (p_Way == 1 and 0 or 1)
	local s_Crossing = self.m_Crossings[s_Side]

	if s_Crossing == nil or s_Crossing.along ~= s_Along then
		s_Crossing = self:FindCrossing(p_Corner, p_Way, s_Along)
		self.m_Crossings[s_Side] = s_Crossing
	end

	if s_Crossing.vertex ~= nil then
		table.insert(p_Line, s_Crossing)
	end
end

function TerrainOutline:FindCrossing(p_Corner, p_Way, p_Along)
	local x, z = self:PlaceOf(p_Corner)

	if p_Way == 1 then
		x = x + p_Along * self.m_Step
	else
		z = z + p_Along * self.m_Step
	end

	local s_Height = TerrainEdits.SampleHeight(x, z)

	if s_Height == nil then
		return { along = p_Along }
	end

	local y = s_Height + 0.1

	return { along = p_Along, x = x, y = y, z = z, vertex = DebugVertex(Vec3(x, y, z), self.m_Color) }
end

---The first corner of a square in metres.
function TerrainOutline:PlaceOf(p_Square)
	local s_Row = (p_Square + ROW // 2) // ROW

	return (p_Square - s_Row * ROW) * self.m_Step, s_Row * self.m_Step
end

function TerrainOutline:Draw()
	for _, l_Part in pairs(self.m_Parts) do
		if #l_Part.vertices > 0 then
			if LevelView:Contains(l_Part.center, l_Part.radius) then
				DebugRenderer:DrawVertices(DebugGeometryType.Line3d, l_Part.vertices)
			elseif LevelView:Touches(l_Part.center, l_Part.radius) then
				for i = 1, #l_Part.vertices, 2 do
					local s_From, s_To = l_Part.vertices[i], l_Part.vertices[i + 1]
					LevelView:DrawLine(s_From.pos, s_To.pos, s_From.color)
				end
			end
		end
	end
end

return TerrainOutline
