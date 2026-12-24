---@class TerrainBrush
---The in-game terrain brush: where it is, how it is drawn, and what a stroke paints.
---
---Gameface has no canvas, so the WebUI cannot draw anything into the world. It owns the brush
---SETTINGS (mode on/off, operation, radius, strength: the toolbar) and the mouse; this side owns
---everything that needs the engine:
---
---  * the cursor ray: the WebUI sends the world direction under the mouse (MapEditor:TerrainBrushRay,
---    from the same picking camera it selects objects with). The direction is stored in the camera's
---    own frame, so the brush stays under the cursor while the camera flies with the mouse still;
---  * the circle: LevelView lines from UI:DrawHud, a FLAT ring in the world's horizontal plane at
---    the hit height (not tilted to the slope), a half-strength ring (the falloff is a smoothstep,
---    which is exactly 0.5 there), a centre mark, a strength arrow, and plumb lines from the ring
---    down/up to the ground so the ring reads correctly on a slope;
---  * painting: while the button is held, every PreSim frame adds strength * dt to the current dab
---    (a new dab starts once the cursor has moved a quarter radius) and previews it on this client
---    at once. On release the stroke goes to the WebUI (TerrainStrokeFinished), which turns it into
---    one undoable ApplyTerrainStrokeCommand. When that command comes back from the server the
---    preview is swapped for the real stroke (TerrainEdits:ApplyStroke), in the same frame.
---    A material does not change the look of the ground, so outlines show where the materials are painted,
---    in the colours of the panel;
---  * MapEditor:TerrainRequest from the WebUI goes to the server (TerrainEditManager:OnRequest) and its
---    answer comes back to the WebUI's vext.request.
TerrainBrush = class 'TerrainBrush'

local m_Logger = Logger("TerrainBrush", true)

local MAX_RAY = 3000
local RAY_FLAGS = 180 -- DontCheckWater 4 + DontCheckRagdoll 16 + DontCheckCharacter 32 + DontCheckPhantoms 128
local MAX_OBJECTS = 64 -- surfaces of objects between the camera and the ground
local OBJECT_STEP = 0.05 -- metres behind the surface of an object where the search for the ground goes on
local SPACING = 0.25 -- of the radius: how far the cursor moves before a new dab starts
local MAX_NEW_DABS = 64 -- between two frames. After a longer way, such as over a ridge, the stroke goes on at the end
local PREVIEW_TIMEOUT = 15 -- seconds a sent stroke may stay unconfirmed before its preview is taken out
local RING_SEGMENTS = 72
local PLUMB_COUNT = 12
local PLUMB_REFRESH = 0.15 -- seconds between plumb-line height samples
local OUTLINE_REFRESH = 0.15 -- seconds between the outlines of the stroke that is being painted
local OUTLINE_PART = 32 -- metres of ground whose lines are drawn together

local m_Colors = {
	raise = Vec4(0.35, 1.0, 0.45, 1.0),
	lower = Vec4(1.0, 0.5, 0.2, 1.0),
	flatten = Vec4(0.35, 0.75, 1.0, 1.0),
	smooth = Vec4(1.0, 0.88, 0.3, 1.0),
	paint = Vec4(0.85, 0.45, 1.0, 1.0),
	color = Vec4(1.0, 0.55, 0.75, 1.0),
	material = Vec4(0.9, 0.9, 0.9, 1.0),
}
local m_White = Vec4(1, 1, 1, 0.9)
local m_HiddenLayerColor = Vec4(1.0, 0.25, 0.2, 1.0)

local function Scaled(p_Color, p_Factor, p_Alpha)
	return Vec4(p_Color.x * p_Factor, p_Color.y * p_Factor, p_Color.z * p_Factor, p_Alpha or p_Color.w)
end

function TerrainBrush:__init()
	self:ResetVars()
	-- the server's terrain state (TerrainEditManager:Status): { live, frozen, levelLoads, count, projectCount, boot }
	self.m_Server = {}
	-- this realm's per-level probe finished (TerrainEdits:ProbeLive): tell the toolbar
	TerrainEdits.OnLiveChanged = function() self:SendStatus() end

	Events:Subscribe('MapEditor:TerrainRequest', self, self.OnRequest)
	NetEvents:Subscribe('MapEditor:TerrainReply', self, self.OnReply)
end

---MapEditor:TerrainServerStatus: the server's own terrain state (its probe of the level it is on, and
---whether a loaded project's terrain is waiting for a server start).
function TerrainBrush:OnServerStatus(p_Json)
	local s_Ok, s_Msg = pcall(function() return json.decode(p_Json) end)

	if s_Ok and type(s_Msg) == 'table' then
		self.m_Server = s_Msg
		self:SendStatus()
	end
end

---Whether a stroke painted now would reach the terrain everywhere: false + why otherwise. Height strokes
---need both this game and the server measured live on this level (TerrainEdits:ProbeLive).
---@return boolean, string|nil 'server' | 'client' (frozen), 'pending' (not measured yet), 'layer' | 'color' |
---'material'
function TerrainBrush:CanPaint()
	local s_Op = self:Op()

	if s_Op == 'paint' then
		return self.m_Settings.layer ~= nil, 'layer'
	elseif s_Op == 'color' then
		return self.m_Settings.color ~= nil, 'color'
	elseif s_Op == 'material' then
		return self.m_Settings.material ~= nil, 'material'
	end

	if self.m_Server.frozen == true then
		return false, 'server'
	end

	if TerrainEdits:IsFrozen() then
		return false, 'client'
	end

	if self.m_Server.live ~= true or TerrainEdits:IsLive() ~= true then
		return false, 'pending'
	end

	return true
end

function TerrainBrush:ResetVars()
	self.m_Active = false
	self.m_Settings = { op = 'raise', radius = 12, strength = 2, target = nil, layer = nil, material = nil }
	self.m_RayLocal = nil -- direction in the camera frame { left, up, forward }
	self.m_Hit = nil
	self.m_LayerHidden = false
	self.m_Painting = false
	self.m_Invert = false
	self.m_Stroke = nil
	self.m_Plumbs = nil
	self.m_PlumbAge = 0
	self.m_PlumbCenter = nil
	self.m_DrawnFrames = 0
	self.m_StrokesSent = 0
	-- The outlines of the project's material strokes by id, and the strokes that they were made from.
	self.m_Outlines = {}
	self.m_OutlinedCount = 0
	self.m_OutlinedHeights = 0
	self.m_LastOutlined = nil
	self.m_SelectedOutline = nil
	self.m_StrokeOutline = nil
	self.m_StrokeOutlineAge = 0
end

function TerrainBrush:OnLevelDestroy()
	self:ResetVars()
	-- the server says again once this client is in (ClientReady -> TerrainEditManager:SendLayerTo)
	self.m_Server = {}
end

-- ---------------------------------------------------------------------------------------------
-- WebUI events

-- json.decode gives whole numbers as floats; native indices are integers >= 0.
local function ReadIndex(p_Value)
	local s_Index = type(p_Value) == 'number' and math.tointeger(p_Value) or nil
	return s_Index ~= nil and s_Index >= 0 and s_Index or nil
end

---MapEditor:TerrainBrush { active, op, radius, strength, target, layer, color, material, materialColors, stroke }
---target: flatten elevation in metres or null (the ground under the first press); layer / material: native indices for
---the paint / material ops; color: "#rrggbb"; materialColors: [material index as text] = { r, g, b } from 0 to 255;
---stroke: the id of the stroke that is selected in the panel, or null.
function TerrainBrush:OnSettings(p_Json)
	local s_Ok, s_Settings = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Settings) ~= 'table' then
		return
	end

	local s_WasActive = self.m_Active
	self.m_Active = s_Settings.active == true

	if m_Colors[s_Settings.op] ~= nil then
		self.m_Settings.op = s_Settings.op
	end

	local s_Radius = tonumber(s_Settings.radius)

	if s_Radius ~= nil then
		self.m_Settings.radius = math.max(TerrainEdits.MIN_RADIUS, math.min(TerrainEdits.MAX_RADIUS, s_Radius))
	end

	local s_Strength = tonumber(s_Settings.strength)

	if s_Strength ~= nil then
		self.m_Settings.strength = math.max(0.01, math.min(100, s_Strength))
	end

	self.m_Settings.target = type(s_Settings.target) == 'number' and s_Settings.target or nil
	self.m_Settings.layer = ReadIndex(s_Settings.layer)
	self.m_Settings.color = s_Settings.color
	self.m_Settings.material = ReadIndex(s_Settings.material)
	self.m_Settings.materialColors = s_Settings.materialColors

	if s_Settings.stroke ~= self.m_Settings.stroke then
		self.m_Settings.stroke = s_Settings.stroke
		self.m_SelectedOutline = nil
	end

	if s_WasActive and not self.m_Active then
		self:EndStroke()
		self.m_Hit = nil
	end
end

---MapEditor:TerrainBrushRay { x, y, z } -- world direction under the cursor, or {} when the cursor left
---the world (over a panel).
function TerrainBrush:OnRay(p_Json)
	local s_Ok, s_Dir = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Dir) ~= 'table' or s_Dir.x == nil then
		self.m_RayLocal = nil
		self.m_Hit = nil
		return
	end

	local s_Camera = ClientUtils:GetCameraTransform()

	if s_Camera == nil then
		return
	end

	local s_D = Vec3(tonumber(s_Dir.x) or 0, tonumber(s_Dir.y) or 0, tonumber(s_Dir.z) or 0)

	self.m_RayLocal = {
		s_D:Dot(s_Camera.left), s_D:Dot(s_Camera.up), s_D:Dot(s_Camera.forward)
	}
end

---MapEditor:TerrainBrushPaint { down, invert }
function TerrainBrush:OnPaint(p_Json)
	local s_Ok, s_Paint = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Paint) ~= 'table' then
		return
	end

	self.m_Invert = s_Paint.invert == true

	if s_Paint.down == true then
		local s_Can, s_Why = self:CanPaint()

		if self.m_Active and not s_Can then
			-- the toolbar already says so; say it again where the click went
			WebUpdater:AddUpdate('TerrainPaintRefused', { why = s_Why }, true)
			self:SendStatus()
		elseif self.m_Active then
			self.m_Painting = true
		end
	else
		self.m_Painting = false
		self:EndStroke()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Frame

function TerrainBrush:IsEditorOpen()
	return UIManager ~= nil and UIManager.m_ActiveMode == EditorMode.Editor
end

---@param p_Delta number
function TerrainBrush:OnUpdatePassPreSim(p_Delta)
	TerrainEdits:AgePreviews(p_Delta, PREVIEW_TIMEOUT, self.m_Stroke ~= nil and self.m_Stroke.id or nil)

	if not self.m_Active or not self:IsEditorOpen() then
		if self.m_Painting then
			self.m_Painting = false
			self:EndStroke()
		end

		self.m_Hit = nil
		return
	end

	local s_WasOnGround = self.m_Hit ~= nil
	self:UpdateHit()

	if self.m_Painting and self.m_Hit ~= nil then
		self:PaintStep(p_Delta, s_WasOnGround)
	end

	self:UpdateLayerHidden()
	self:UpdatePlumbs(p_Delta)
	self:UpdateStrokeOutline(p_Delta)
end

---Whether the selected layer is painted at the brush but the game has no shader that draws it there.
function TerrainBrush:UpdateLayerHidden()
	local s_Hit = self.m_Hit
	local s_Layer = self:Op() == 'paint' and self.m_Settings.layer or nil
	local s_Hidden = s_Hit ~= nil and s_Layer ~= nil and TerrainEditing:IsLayerHidden(s_Hit.x, s_Hit.z, s_Layer)

	if s_Hidden ~= self.m_LayerHidden then
		self.m_LayerHidden = s_Hidden
		self:SendStatus()
	end
end

---The first point of the terrain on a ray, also behind objects.
local function GroundOnRay(p_From, p_Dir)
	local s_From = p_From
	local s_To = p_From + p_Dir * MAX_RAY

	for _ = 1, MAX_OBJECTS do
		local s_Hit = RaycastManager:Raycast(s_From, s_To, RAY_FLAGS)

		if s_Hit == nil then
			return nil
		end

		if s_Hit.rigidBody ~= nil and s_Hit.rigidBody.typeInfo.name == 'TerrainPhysicsEntity' then
			return s_Hit.position
		end

		s_From = s_Hit.position + p_Dir * OBJECT_STEP
	end

	return nil
end

function TerrainBrush:UpdateHit()
	-- The camera of the last frame, because LevelView finds the view under the cursor with it.
	local s_Camera = LevelView.m_Eye ~= nil and LevelView.m_Eye.camera or nil

	if self.m_RayLocal == nil or s_Camera == nil or s_Camera.trans == Vec3(0, 0, 0) then
		self.m_Hit = nil
		return
	end

	local l = self.m_RayLocal
	local s_Dir = s_Camera.left * l[1] + s_Camera.up * l[2] + s_Camera.forward * l[3]
	local s_Eye, s_X, s_Y = LevelView:FindCursor(s_Camera.trans, s_Dir)

	self.m_Hit = s_Eye ~= nil and GroundOnRay(LevelView:GetRay(s_Eye, s_X, s_Y)) or nil
end

function TerrainBrush:Op()
	local s_Op = self.m_Settings.op

	if self.m_Invert then
		if s_Op == 'raise' then
			return 'lower'
		elseif s_Op == 'lower' then
			return 'raise'
		end
	end

	return s_Op
end

---Height of the terrain at a point.
function TerrainBrush:GroundAt(p_X, p_Z, p_Hint)
	local s_Ground = GroundOnRay(Vec3(p_X, p_Hint + 200, p_Z), Vec3(0, -1, 0))

	return s_Ground ~= nil and s_Ground.y or nil
end

---How much a dab changes in p_Delta seconds. Heights in metres, for flatten the most that the ground moves. Paint
---in coverage, held within -1 to 1, where the inverted brush erases. A material counts once.
function TerrainBrush:DabDelta(p_Dab, p_Delta)
	local s_Op = self:Op()
	local s_Step = self.m_Settings.strength * p_Delta

	if s_Op == 'material' then
		return p_Dab[4] == 0 and 1 or 0
	elseif not TerrainEdits.IsHeightOp(s_Op) then
		return math.max(-1, math.min(1, p_Dab[4] + (self.m_Invert and -s_Step or s_Step))) - p_Dab[4]
	elseif s_Op == 'raise' or s_Op == 'flatten' then
		return s_Step
	elseif s_Op == 'lower' then
		return -s_Step
	end

	-- smooth: toward the mean of the ground at half the radius (and the centre)
	local s_X, s_Z, s_Y = p_Dab[1], p_Dab[2], self.m_Hit.y
	local s_Here = self:GroundAt(s_X, s_Z, s_Y) or s_Y
	local s_Sum, s_N = s_Here, 1
	local s_R = self.m_Settings.radius * 0.5

	for i = 0, 7 do
		local a = i * math.pi / 4
		local y = self:GroundAt(s_X + math.cos(a) * s_R, s_Z + math.sin(a) * s_R, s_Y)

		if y ~= nil then
			s_Sum, s_N = s_Sum + y, s_N + 1
		end
	end

	local s_Diff = s_Sum / s_N - s_Here
	s_Step = s_Step * 0.5

	return math.max(-s_Step, math.min(s_Step, s_Diff))
end

function TerrainBrush:BeginStroke()
	local s_Hit = self.m_Hit
	local s_Op = self:Op()

	self.m_Stroke = {
		id = tostring(GenerateGuid()):upper(),
		op = s_Op,
		radius = TerrainEdits.QuantiseDab(0, 0, self.m_Settings.radius, 0)[3],
		dabs = {},
		target = s_Op == 'flatten' and (self.m_Settings.target or self:GroundAt(s_Hit.x, s_Hit.z, s_Hit.y) or s_Hit.y) or nil,
		layer = s_Op == 'paint' and self.m_Settings.layer or nil,
		color = s_Op == 'color' and self.m_Settings.color or nil,
		material = s_Op == 'material' and self.m_Settings.material or nil,
	}
end

---The dabs that this frame paints: the last one again, or new ones on the way to the cursor.
function TerrainBrush:NextDabs(p_WasOnGround)
	local s_Stroke = self.m_Stroke
	local s_Hit = self.m_Hit
	local s_Last = s_Stroke.dabs[#s_Stroke.dabs]
	local s_X, s_Z, s_Count = 0, 0, 1

	if s_Last ~= nil then
		s_X, s_Z = s_Last[1] - s_Hit.x, s_Last[2] - s_Hit.z
		s_Count = math.ceil(math.sqrt(s_X * s_X + s_Z * s_Z) / (s_Stroke.radius * SPACING))

		if s_Count <= 1 then
			return { s_Last }
		elseif s_Count > MAX_NEW_DABS or not p_WasOnGround then
			s_Count = 1
		end
	end

	local s_Dabs = {}

	for i = s_Count - 1, 0, -1 do
		local s_Way = i / s_Count
		table.insert(s_Dabs, TerrainEdits.QuantiseDab(s_Hit.x + s_X * s_Way, s_Hit.z + s_Z * s_Way, s_Stroke.radius, 0,
			s_Stroke.target))
	end

	return s_Dabs
end

function TerrainBrush:PaintStep(p_Delta, p_WasOnGround)
	if self.m_Stroke == nil then
		self:BeginStroke()
	end

	local s_Dabs = self:NextDabs(p_WasOnGround)
	local s_Deltas = {}

	-- Smooth reads the ground, and the first read after an edit computes the heights again. So all reads come first.
	for i, l_Dab in ipairs(s_Dabs) do
		s_Deltas[i] = self:DabDelta(l_Dab, p_Delta)
	end

	for i, l_Dab in ipairs(s_Dabs) do
		if math.abs(s_Deltas[i]) >= 0.00001 then
			self:PaintDab(l_Dab, s_Deltas[i])
		end
	end
end

function TerrainBrush:PaintDab(p_Dab, p_DabDelta)
	local s_Stroke = self.m_Stroke

	if p_Dab ~= s_Stroke.dabs[#s_Stroke.dabs] then
		if #s_Stroke.dabs >= TerrainEdits.MAX_DABS_PER_STROKE then
			-- Seamless split: this stroke is sent, painting carries on in a new one.
			self:EndStroke()
			self:BeginStroke()
			s_Stroke = self.m_Stroke
		end

		table.insert(s_Stroke.dabs, p_Dab)
	end

	if TerrainEdits:PreviewDab(s_Stroke, p_Dab, p_DabDelta) then
		p_Dab[4] = p_Dab[4] + p_DabDelta
	end
end

---Send the stroke being painted (if any) to the WebUI, which makes it one undoable command.
function TerrainBrush:EndStroke()
	local s_Stroke = self.m_Stroke
	self.m_Stroke = nil

	if s_Stroke == nil then
		return
	end

	local s_Dabs = {}

	for _, l_Dab in ipairs(s_Stroke.dabs) do
		local q = TerrainEdits.QuantiseDab(table.unpack(l_Dab))

		if q[4] ~= 0 then
			table.insert(s_Dabs, q)
		end
	end

	if #s_Dabs == 0 then
		TerrainEdits:DropPreview(s_Stroke.id)
		return
	end

	self.m_StrokesSent = self.m_StrokesSent + 1

	WebUpdater:AddUpdate('TerrainStrokeFinished', {
		id = s_Stroke.id,
		op = s_Stroke.op,
		dabs = TerrainEdits.EncodeDabs(s_Dabs),
		dabCount = #s_Dabs,
		layer = s_Stroke.layer,
		color = s_Stroke.color,
		material = s_Stroke.material,
	})
end

---Ground heights under PLUMB_COUNT points of the ring, for the plumb lines. Re-sampled a few times a
---second, or as soon as the brush moved.
function TerrainBrush:UpdatePlumbs(p_Delta)
	local s_Hit = self.m_Hit

	if s_Hit == nil then
		self.m_Plumbs = nil
		return
	end

	self.m_PlumbAge = self.m_PlumbAge + p_Delta

	local s_Moved = self.m_PlumbCenter == nil or
		(self.m_PlumbCenter.x - s_Hit.x) ^ 2 + (self.m_PlumbCenter.z - s_Hit.z) ^ 2 > 0.25

	if not s_Moved and self.m_PlumbAge < PLUMB_REFRESH then
		return
	end

	self.m_PlumbAge = 0
	self.m_PlumbCenter = Vec3(s_Hit.x, s_Hit.y, s_Hit.z)

	local s_Plumbs = {}
	local r = self.m_Settings.radius

	for i = 1, PLUMB_COUNT do
		local a = (i - 1) / PLUMB_COUNT * math.pi * 2
		local x, z = s_Hit.x + math.cos(a) * r, s_Hit.z + math.sin(a) * r
		s_Plumbs[i] = { x = x, z = z, y = self:GroundAt(x, z, s_Hit.y) }
	end

	self.m_Plumbs = s_Plumbs
end

-- ---------------------------------------------------------------------------------------------
-- Drawing (UI:DrawHud only: the one event DebugRenderer paints from)

local function Ring(p_Center, p_Y, p_R, p_Color, p_Segments)
	local s_Prev = nil

	for i = 0, p_Segments do
		local a = i / p_Segments * math.pi * 2
		local s_P = Vec3(p_Center.x + math.cos(a) * p_R, p_Y, p_Center.z + math.sin(a) * p_R)

		if s_Prev ~= nil then
			LevelView:DrawLine(s_Prev, s_P, p_Color)
		end

		s_Prev = s_P
	end
end

---How far each point of the ground is inside a stroke: [z][x] = distance to its border, in steps of p_Step metres.
---Points outside have a negative distance, -p_Step at most, or none.
local function DistanceInside(p_Dabs, p_Step)
	local s_Rows = {}

	for _, l_Dab in ipairs(p_Dabs) do
		local s_X, s_Z, s_R = l_Dab[1], l_Dab[2], l_Dab[3]

		for z = math.ceil((s_Z - s_R) / p_Step) - 1, math.floor((s_Z + s_R) / p_Step) + 1 do
			s_Rows[z] = s_Rows[z] or {}

			for x = math.ceil((s_X - s_R) / p_Step) - 1, math.floor((s_X + s_R) / p_Step) + 1 do
				local s_Distance = math.sqrt((x * p_Step - s_X) ^ 2 + (z * p_Step - s_Z) ^ 2)
				s_Rows[z][x] = math.max(s_Rows[z][x] or -p_Step, s_R - s_Distance)
			end
		end
	end

	return s_Rows
end

---The border of the ground that a stroke covers.
---@return table[] parts { vertices, center, radius } for each square of OUTLINE_PART metres. A line goes from every
---odd vertex to the next.
local function Outline(p_Dabs, p_Color)
	local s_Step = p_Dabs[1][3] / 6
	local s_Rows = DistanceInside(p_Dabs, s_Step)
	local s_Parts = {}

	local function AddCrossing(p_Line, p_X1, p_Z1, p_X2, p_Z2)
		local s_From = s_Rows[p_Z1] and s_Rows[p_Z1][p_X1] or -s_Step
		local s_To = s_Rows[p_Z2] and s_Rows[p_Z2][p_X2] or -s_Step

		if (s_From < 0) ~= (s_To < 0) then
			local s_Along = s_From / (s_From - s_To)
			local x, z = (p_X1 + (p_X2 - p_X1) * s_Along) * s_Step, (p_Z1 + (p_Z2 - p_Z1) * s_Along) * s_Step
			local s_Height = TerrainEdits.SampleHeight(x, z)

			if s_Height ~= nil then
				table.insert(p_Line, DebugVertex(Vec3(x, s_Height + 0.1, z), p_Color))
			end
		end
	end

	for z, l_Row in pairs(s_Rows) do
		for x in pairs(l_Row) do
			local s_Line = {}
			AddCrossing(s_Line, x, z, x + 1, z)
			AddCrossing(s_Line, x + 1, z, x + 1, z + 1)
			AddCrossing(s_Line, x + 1, z + 1, x, z + 1)
			AddCrossing(s_Line, x, z + 1, x, z)

			-- An end below an object has no height. That line is left out.
			if #s_Line % 2 == 0 then
				local s_Key = math.floor(x * s_Step / OUTLINE_PART) .. ',' .. math.floor(z * s_Step / OUTLINE_PART)
				local s_Vertices = s_Parts[s_Key] or {}
				s_Parts[s_Key] = s_Vertices

				for _, l_Vertex in ipairs(s_Line) do
					table.insert(s_Vertices, l_Vertex)
				end
			end
		end
	end

	local s_Outline = {}

	for _, l_Vertices in pairs(s_Parts) do
		if #l_Vertices > 0 then
			local s_Min, s_Max = l_Vertices[1].pos, l_Vertices[1].pos

			for _, l_Vertex in ipairs(l_Vertices) do
				local s_Pos = l_Vertex.pos
				s_Min = Vec3(math.min(s_Min.x, s_Pos.x), math.min(s_Min.y, s_Pos.y), math.min(s_Min.z, s_Pos.z))
				s_Max = Vec3(math.max(s_Max.x, s_Pos.x), math.max(s_Max.y, s_Pos.y), math.max(s_Max.z, s_Pos.z))
			end

			table.insert(s_Outline, {
				vertices = l_Vertices,
				center = (s_Min + s_Max) * 0.5,
				radius = (s_Max - s_Min).magnitude / 2
			})
		end
	end

	return s_Outline
end

---The outline of a material stroke in the color of its material.
function TerrainBrush:MaterialOutline(p_Stroke, p_Dabs)
	local s_Rgb = self.m_Settings.materialColors[tostring(p_Stroke.material)]

	return Outline(p_Dabs, s_Rgb and Vec4(s_Rgb[1] / 255, s_Rgb[2] / 255, s_Rgb[3] / 255, 1) or m_White)
end

---Makes the outlines of new strokes. A height stroke can move the ground under all of them.
function TerrainBrush:UpdateOutlines()
	local s_Strokes = TerrainEdits.m_Order
	local s_Last = s_Strokes[#s_Strokes]

	if #s_Strokes == self.m_OutlinedCount and s_Last == self.m_LastOutlined then
		return
	end

	local s_Materials = {}

	for _, l_Stroke in ipairs(s_Strokes) do
		if l_Stroke.op == 'material' then
			table.insert(s_Materials, l_Stroke)
		end
	end

	local s_Heights = #s_Strokes - #s_Materials
	local s_Known = s_Heights == self.m_OutlinedHeights and self.m_Outlines or {}
	self.m_OutlinedCount = #s_Strokes
	self.m_OutlinedHeights = s_Heights
	self.m_LastOutlined = s_Last
	self.m_SelectedOutline = nil
	self.m_Outlines = {}

	for _, l_Stroke in ipairs(s_Materials) do
		self.m_Outlines[l_Stroke.id] = s_Known[l_Stroke.id]
			or self:MaterialOutline(l_Stroke, TerrainEdits.DecodeDabs(l_Stroke.dabs))
	end
end

---The outline of the stroke that is selected in the panel. A heightmap has none.
function TerrainBrush:SelectedOutline()
	local s_Entry = TerrainEdits.m_Applied[self.m_Settings.stroke]

	if self.m_SelectedOutline == nil and s_Entry ~= nil and s_Entry.stroke.op ~= 'heightmap' then
		self.m_SelectedOutline = Outline(TerrainEdits.DecodeDabs(s_Entry.stroke.dabs), m_White)
	end

	return self.m_SelectedOutline or {}
end

function TerrainBrush:UpdateStrokeOutline(p_Delta)
	if self.m_Stroke == nil or self.m_Stroke.op ~= 'material' then
		self.m_StrokeOutline = nil
		return
	end

	self.m_StrokeOutlineAge = self.m_StrokeOutlineAge + p_Delta

	if self.m_StrokeOutline == nil or self.m_StrokeOutlineAge >= OUTLINE_REFRESH then
		self.m_StrokeOutline = self:MaterialOutline(self.m_Stroke, self.m_Stroke.dabs)
		self.m_StrokeOutlineAge = 0
	end
end

local function DrawOutline(p_Outline)
	for _, l_Part in ipairs(p_Outline) do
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

function TerrainBrush:OnDraw()
	if not self.m_Active or not self:IsEditorOpen() then
		return
	end

	-- The page selects a material only after it knows the colours.
	if self:Op() == 'material' and self.m_Settings.material ~= nil then
		self:UpdateOutlines()

		for _, l_Outline in pairs(self.m_Outlines) do
			DrawOutline(l_Outline)
		end

		if self.m_StrokeOutline ~= nil then
			DrawOutline(self.m_StrokeOutline)
		end
	end

	DrawOutline(self:SelectedOutline())

	if self.m_Hit == nil then
		return
	end

	local s_Hit = self.m_Hit
	local s_R = self.m_Settings.radius
	local s_Op = self:Op()
	local s_Color = self.m_LayerHidden and m_HiddenLayerColor or m_Colors[s_Op] or m_White
	local s_Y = s_Hit.y + 0.06

	-- Outer ring (the edit's radius). Painting: doubled and brighter.
	Ring(s_Hit, s_Y, s_R, s_Color, RING_SEGMENTS)

	if self.m_Painting then
		Ring(s_Hit, s_Y + 0.12, s_R * 1.004, s_Color, RING_SEGMENTS)
		Ring(s_Hit, s_Y + 0.24, s_R, m_White, RING_SEGMENTS)
	end

	-- Half-strength ring: 1 - smoothstep(0.5) = 0.5.
	Ring(s_Hit, s_Y, s_R * 0.5, Scaled(s_Color, 0.7, 0.55), 48)

	-- Centre cross.
	local c = s_R * 0.06 + 0.2
	LevelView:DrawLine(Vec3(s_Hit.x - c, s_Y, s_Hit.z), Vec3(s_Hit.x + c, s_Y, s_Hit.z), m_White)
	LevelView:DrawLine(Vec3(s_Hit.x, s_Y, s_Hit.z - c), Vec3(s_Hit.x, s_Y, s_Hit.z + c), m_White)

	-- Strength arrow: up for raise, down for lower, a bar for flatten/smooth. Length grows with
	-- strength (1 m/s = 10% of the radius), capped at the radius.
	local s_Len = math.min(s_R, math.max(0.5, self.m_Settings.strength * s_R * 0.1))
	local s_Dir = (s_Op == 'lower') and -1 or 1

	if s_Op == 'raise' or s_Op == 'lower' then
		local s_Tip = Vec3(s_Hit.x, s_Y + s_Dir * s_Len, s_Hit.z)
		LevelView:DrawLine(Vec3(s_Hit.x, s_Y, s_Hit.z), s_Tip, s_Color)
		local h = s_Len * 0.25
		LevelView:DrawLine(s_Tip, Vec3(s_Tip.x + h * 0.5, s_Tip.y - s_Dir * h, s_Tip.z), s_Color)
		LevelView:DrawLine(s_Tip, Vec3(s_Tip.x - h * 0.5, s_Tip.y - s_Dir * h, s_Tip.z), s_Color)
		LevelView:DrawLine(s_Tip, Vec3(s_Tip.x, s_Tip.y - s_Dir * h, s_Tip.z + h * 0.5), s_Color)
		LevelView:DrawLine(s_Tip, Vec3(s_Tip.x, s_Tip.y - s_Dir * h, s_Tip.z - h * 0.5), s_Color)
	else
		local s_Top = s_Y + s_Len
		LevelView:DrawLine(Vec3(s_Hit.x, s_Y, s_Hit.z), Vec3(s_Hit.x, s_Top, s_Hit.z), s_Color)
		Ring(s_Hit, s_Top, s_R * 0.12, s_Color, 16)

		if s_Op == 'flatten' and self.m_Stroke ~= nil and self.m_Stroke.target ~= nil then
			-- The height being flattened to.
			Ring(s_Hit, self.m_Stroke.target + 0.06, s_R * 0.75, Scaled(s_Color, 1.0, 0.5), 48)
		end
	end

	-- Plumb lines from the flat ring to the ground below/above it.
	for _, l_P in ipairs(self.m_Plumbs or {}) do
		if l_P.y ~= nil and math.abs(l_P.y - s_Y) > 0.15 then
			local s_Faint = Scaled(s_Color, 0.8, 0.45)
			LevelView:DrawLine(Vec3(l_P.x, s_Y, l_P.z), Vec3(l_P.x, l_P.y, l_P.z), s_Faint)
		end
	end

	self.m_DrawnFrames = self.m_DrawnFrames + 1
end

-- ---------------------------------------------------------------------------------------------
-- Layer from the server (join, project load)

---MapEditor:TerrainLayer { strokes, carry } -- a replace-the-layer message.
function TerrainBrush:OnLayer(p_Json)
	local s_Ok, s_Msg = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Msg) ~= 'table' then
		m_Logger:Error("TerrainLayer: undecodable message")
		return
	end

	local s_Strokes = s_Msg.strokes or {}
	local s_Applied, s_Reverted, s_Failed

	if s_Msg.carry == true then
		-- a project load: the layer rides the coming level reload (TerrainEdits:CarryIntoNextLevel)
		s_Applied, s_Reverted, s_Failed = TerrainEdits:CarryIntoNextLevel(s_Strokes)
	else
		s_Applied, s_Reverted, s_Failed = TerrainEdits:SetLayer(s_Strokes)
	end

	m_Logger:Write("Terrain layer from the server" .. (s_Msg.carry == true and " (carried into the reload)" or "") .. ": " ..
		#s_Strokes .. " stroke(s), " .. s_Applied .. " applied, " .. s_Reverted .. " reverted, " .. s_Failed .. " failed")

	WebUpdater:AddUpdate('SetTerrainLayer', TerrainEdits:Strokes(), true)
	self:SendStatus()
end

---Whether edits take on this level, here and on the server (the per-level probe, TerrainEdits.lua):
---the toolbar says so instead of letting strokes vanish silently.
function TerrainBrush:SendStatus()
	local s_Server = self.m_Server or {}

	WebUpdater:AddUpdate('TerrainStatus', {
		clientLive = TerrainEdits:IsLive(),
		clientFrozen = TerrainEdits:IsFrozen(),
		layerHidden = self.m_LayerHidden,
		levelLoads = TerrainEdits.m_LevelLoads,
		terrain = TerrainEdits.m_HasTerrain,
		serverLive = s_Server.live,
		serverFrozen = s_Server.frozen,
		serverLevelLoads = s_Server.levelLoads,
		serverCount = s_Server.count,
		buildOnly = s_Server.buildOnly,
		projectCount = s_Server.projectCount,
		boot = s_Server.boot,
		project = s_Server.project,
	}, true)
end

--- The WebUI finished booting (it boots on the first F1, usually after the layer arrived).
function TerrainBrush:OnUIReady()
	WebUpdater:AddUpdate('SetTerrainLayer', TerrainEdits:Strokes(), true)
	self:SendStatus()
end

-- ---------------------------------------------------------------------------------------------
-- WebUI requests (answered by the server, TerrainEditManager:OnRequest)

---MapEditor:TerrainRequest { id, kind, ... }
function TerrainBrush:OnRequest(p_Json)
	local s_Ok, s_Request = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Request) ~= 'table' or s_Request.id == nil then
		m_Logger:Error("TerrainRequest: undecodable request")
		return
	end

	NetEvents:SendLocal('MapEditor:TerrainRequest', p_Json)
end

---MapEditor:TerrainReply { id, reply } from the server answers the WebUI's request
function TerrainBrush:OnReply(p_Json)
	local s_Ok, s_Msg = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Msg) ~= 'table' or s_Msg.id == nil then
		m_Logger:Error("TerrainReply: undecodable reply")
		return
	end

	WebUpdater:Reply(s_Msg.id, s_Msg.reply)
end

-- ---------------------------------------------------------------------------------------------
-- Test / support hooks

---MapEditor:TerrainReport -> window.vext 'TerrainReport' (window.__terrainReport in the WebUI).
function TerrainBrush:OnReport()
	local s_Hit = self.m_Hit
	local s_Ids = {}

	for i, l_Stroke in ipairs(TerrainEdits:Strokes()) do
		s_Ids[i] = l_Stroke.id
	end

	local s_Previews = 0

	for _ in pairs(TerrainEdits.m_Previews) do
		s_Previews = s_Previews + 1
	end

	WebUpdater:AddUpdate('TerrainReport', {
		available = TerrainEdits:IsAvailable(),
		active = self.m_Active,
		editorOpen = self:IsEditorOpen(),
		op = self:Op(),
		radius = self.m_Settings.radius,
		strength = self.m_Settings.strength,
		hit = s_Hit ~= nil and { x = s_Hit.x, y = s_Hit.y, z = s_Hit.z } or nil,
		painting = self.m_Painting,
		drawnFrames = self.m_DrawnFrames,
		clientLive = TerrainEdits:IsLive(),
		clientFrozen = TerrainEdits:IsFrozen(),
		serverLive = self.m_Server.live,
		serverFrozen = self.m_Server.frozen,
		levelLoads = TerrainEdits.m_LevelLoads,
		strokesSent = self.m_StrokesSent,
		previews = s_Previews,
		layer = s_Ids,
	})
end

---MapEditor:TerrainProbe { points = [[x, z], ...] } -> 'TerrainProbeResult' { heights = [{x, z, y, kind}] }
---(the client's own physics heights, for checks that the client terrain matches the server's).
function TerrainBrush:OnProbe(p_Json)
	local s_Ok, s_Req = pcall(function() return json.decode(p_Json) end)
	local s_Out = {}

	if s_Ok and type(s_Req) == 'table' then
		for _, l_P in ipairs(s_Req.points or {}) do
			local x, z = tonumber(l_P[1]), tonumber(l_P[2])

			if x ~= nil and z ~= nil then
				local y, s_Kind = TerrainEdits.SampleHeight(x, z)
				table.insert(s_Out, { x = x, z = z, y = y, kind = s_Kind })
			end
		end
	end

	-- { test = {x, z, r, d} }: one raw engine edit on this client, measured and taken back out
	local s_Test = nil

	if s_Ok and type(s_Req) == 'table' and type(s_Req.test) == 'table' and TerrainEdits:IsAvailable() then
		local x, z = tonumber(s_Req.test[1]), tonumber(s_Req.test[2])
		local r, d = tonumber(s_Req.test[3]) or 12, tonumber(s_Req.test[4]) or 3

		if x ~= nil and z ~= nil then
			local s_Before = TerrainEdits.SampleHeight(x, z)
			local s_Id = TerrainEditing:ApplyHeightEdit(x, z, r, d)
			local s_After = TerrainEdits.SampleHeight(x, z)
			local s_Reverted = TerrainEditing:RevertEdit(s_Id)
			s_Test = { before = s_Before, after = s_After, back = TerrainEdits.SampleHeight(x, z), id = s_Id,
				reverted = s_Reverted }
		end
	end

	WebUpdater:AddUpdate('TerrainProbeResult', { heights = s_Out, test = s_Test, tag = s_Ok and s_Req and s_Req.tag or nil })
end

TerrainBrush = TerrainBrush()

return TerrainBrush
