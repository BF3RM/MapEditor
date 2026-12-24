---@class TerrainEdits
---Terrain edits: the shared state behind the editor's terrain mode, on both realms.
---
---What the engine gives us (VU TerrainEditing, Shared API, HeightfieldTree::applyHeightEditsToTile):
---  ApplyHeightEdit(x, z, radius, delta, height|nil) -> id   one circular raise/lower, full delta at the centre,
---                                               falloff 1 - smoothstep(d / radius), additive. With a height the ground
---                                               moves toward that height by at most the delta
---  ApplyLayerEdit(x, z, radius, amount, layer) -> id   the same shape for the mask of a visual layer, amount -1 to 1
---                                               of a full mask, held between empty and full after each edit
---  ApplyColorEdit(x, z, radius, amount, red, green, blue) -> id   blends the color map toward a color (0 to 255), with
---                                               the same falloff. A negative amount takes painted color away
---  ApplyMaterialEdit(x, z, radius, material) -> id   the physical material of a circle of ground, an index of the
---                                               level's material grid. The newest edit counts where circles overlap
---  RevertEdit(id) -> bool                       takes exactly that edit back out
---  RevertAll()                                  takes every edit back out
---  GetTerrainInfo() -> table|nil                the loaded heightfield's bounds and scale, nil without terrain
---The engine keeps one edit list per process and applies it to whatever terrain is loaded, also to terrain that
---loads later. A newer VU empties the list after Level:Destroy, VU build 21097 does not. On the dedicated server a ray of
---a script sees an edit at once. A client changes its heights at its next terrain update, one frame later.
---
---VU build 21097 only applies edits on the first level a process loads. A newer VU applies them on every level.
---projects.md asks for a measurement and not an assumption, so every level is PROBED:
---small edits are applied and the heights under them are measured, in the same frame and then on later
---frames until PROBE_WAIT has passed. IsLive() is nil until the probe answers, then true or false. A
---realm measured as not live is FROZEN: it keeps its layer equal to what the engine holds by refusing
---height strokes, so the layer a server sends a late joiner is what the server's physics has.
---
---Height edits are built from raise/lower "dabs" ({x, z, radius, delta}). A flatten dab has the height that it
---moves the ground toward as a fifth number. A STROKE (mouse down to mouse up) is an ordered list of dabs and is
---the unit of undo, replication and saving. Smooth is a brush that CHOOSES its dabs from sampled heights; once
---chosen, a stroke is just data, so every realm applies exactly the same thing and a revert is exact. Heightmap
---strokes are kept in the same layer and saved with it, but only the native terrain build applies them.
---
---Each realm keeps the LAYER: the strokes currently applied, in order, with the engine ids each one got
---here. The dabs go into the engine in the order of the layer, which is the same on every realm.
TerrainEdits = class 'TerrainEdits'

local m_Logger = Logger("TerrainEdits", true)

-- Dab encoding: "x,z,r,d;x,z,r,d;..." -- positions and radius in cm, delta in mm. A flatten dab ends with its height
-- in cm. Compact (a stroke crosses the network as one command, and reliable NetEvents stay under ~8 KB), exact to what
-- the engine was given, and the same text in Lua and in the WebUI.
local DAB_FORMAT = "%.2f,%.2f,%.2f,%.3f"
local FLATTEN_DAB_FORMAT = DAB_FORMAT .. ",%.2f"

-- Most dabs in one stroke. The brushes end a stroke there and start the next one seamlessly; it
-- keeps one stroke's command around 3.5 KB.
TerrainEdits.MAX_DABS_PER_STROKE = 150

-- Brush radius limits (metres). Below the heightfield's sample spacing (4 m on MP_001) an edit can
-- fall between samples and change nothing, so the floor is kept just above half of that.
TerrainEdits.MIN_RADIUS = 2.5
TerrainEdits.MAX_RADIUS = 200

-- Seconds after Level:Loaded before this realm probes whether live edits take (TerrainEdits:ProbeLive)
local PROBE_DELAY = 1.0
-- Seconds the probe edits may take to show up in a measured height. A client applies edits at its next
-- terrain update, so the probe waits over a few frames before it calls the realm frozen.
local PROBE_WAIT = 1.0
local PROBE_RADIUS = 10
local PROBE_DELTA = 1
local PROBE_MIN_CHANGE = 0.3
-- A map can have places where the dedicated server loads only coarse ground, which a small edit does not move. Half of
-- MP_003 is such a place. One point that moves is enough.
local PROBE_POINTS = 20

-- Ops that change heights live (ApplyHeightEdit).
local HEIGHT_OPS = { raise = true, lower = true, flatten = true, smooth = true }
local OTHER_OPS = { paint = true, color = true, material = true, heightmap = true }

local function Round(p_Value, p_Step)
	return math.floor(p_Value / p_Step + 0.5) * p_Step
end

function TerrainEdits:__init()
	m_Logger:Write("Initializing TerrainEdits")
	self:ResetVars()

	-- An extension reload drops this Lua state but not the engine's edits, which would then be
	-- applied twice (orphans plus the re-sent layer). Start from a clean terrain.
	self:RevertEngine()

	-- per process, never reset: how many levels this process has loaded (status lines only)
	self.m_LevelLoads = 0
	-- does an edit change this realm's terrain on the current level: nil = not measured yet
	self.m_Live = nil
	self.m_ProbeIn = nil
	-- the probe edits waiting to show up: { points = a list of { id, x, z, before }, age }
	self.m_Probe = nil
	-- the current level has a loaded heightfield (TerrainEditing:GetTerrainInfo): nil = not known yet
	self.m_HasTerrain = nil
	-- set by CarryIntoNextLevel: the next Level:Destroy keeps the layer for the next level
	self.m_Carry = false
	-- strokes refused because this realm is frozen (a count for the status line)
	self.m_Refused = 0

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('UpdateManager:Update', self, self.OnUpdatePass)
end

function TerrainEdits:ResetVars()
	---@type table[] strokes in the order they were applied: { id, op, dabs (encoded), author }
	self.m_Order = {}
	---[strokeId] = { stroke, engineIds = { int... } }
	self.m_Applied = {}
	---Client only: [strokeId] = { engineIds = {...}, started = seconds } -- a brush's live preview of a
	---stroke it is still painting or has sent and not yet seen come back.
	self.m_Previews = {}
	self.m_Available = nil
end

---@return boolean
function TerrainEdits:IsAvailable()
	if self.m_Available == nil then
		self.m_Available = TerrainEditing ~= nil and TerrainEditing.ApplyHeightEdit ~= nil
	end

	return self.m_Available
end

function TerrainEdits:RevertEngine()
	if self:IsAvailable() then
		pcall(function() TerrainEditing:RevertAll() end)
	end
end

--- The editor's layer belongs to the level it was made on, so it is dropped -- unless a project load
--- asked for it to be carried (CarryIntoNextLevel): then OnLoadResources gives it to the next level.
--- No RevertAll here: during Level:Destroy it writes heights back into the level that goes, and the process died during
--- the next load (docs/terrain-editing.md).
function TerrainEdits:OnLevelDestroy()
	local s_Count = #self.m_Order
	local s_Frozen = self:IsFrozen()
	self:EndProbe(nil)
	self.m_Live = nil
	self.m_ProbeIn = nil
	self.m_HasTerrain = nil

	for l_Id in pairs(self.m_Previews) do
		self:DropPreview(l_Id)
	end

	if s_Frozen then
		-- The probe measured that reverts do not reach the engine here, so the layer keeps matching
		-- what the engine holds.
		self.m_Carry = false
		m_Logger:Write("Level destroyed: the " .. s_Count .. " terrain stroke(s) measured as frozen on this level stay")
		return
	end

	if self.m_Carry then
		self.m_Carry = false
		m_Logger:Write("Level destroyed: " .. s_Count .. " terrain stroke(s) carried into the next level")
		return
	end

	self:ResetVars()

	if s_Count > 0 then
		m_Logger:Write("Level destroyed: dropped " .. s_Count .. " terrain stroke(s)")
	end
end

---Only a carried layer has strokes here. The engine applies them when the terrain loads, so nothing pops.
function TerrainEdits:OnLoadResources()
	self:ApplyAgainFrom(1)
end

---Gives the engine the strokes of the layer from p_Index on once more, so that they come after its other edits.
function TerrainEdits:ApplyAgainFrom(p_Index)
	for i = p_Index, #self.m_Order do
		local s_Stroke = self.m_Order[i]
		local s_Entry = self.m_Applied[s_Stroke.id]

		if TerrainEdits.IsLiveOp(s_Stroke.op) then
			self:RevertIds(s_Entry.engineIds)
			s_Entry.engineIds = self:ApplyDabs(TerrainEdits.DecodeDabs(s_Stroke.dabs), s_Stroke) or {}
		end
	end
end

function TerrainEdits:OnLevelLoaded()
	self.m_LevelLoads = self.m_LevelLoads + 1
	self.m_ProbeIn = PROBE_DELAY
end

---A project load: make p_Strokes this realm's layer NOW, on the level that is about to go, and keep
---it through the coming Level:Destroy for the next level. Returns SetLayer's counts.
function TerrainEdits:CarryIntoNextLevel(p_Strokes)
	local s_Applied, s_Reverted, s_Failed = self:SetLayer(p_Strokes)
	self.m_Carry = true

	return s_Applied, s_Reverted, s_Failed
end

---true / false: whether an edit changes this realm's terrain on the current level; nil: not known yet.
function TerrainEdits:IsLive()
	return self.m_Live
end

---true when the probe measured that edits do not change this realm's terrain on this level.
function TerrainEdits:IsFrozen()
	return self.m_Live == false
end

---The loaded heightfield's bounds and scale (TerrainEditing:GetTerrainInfo), or nil without terrain.
function TerrainEdits:TerrainInfo()
	if not self:IsAvailable() or TerrainEditing.GetTerrainInfo == nil then
		return nil
	end

	return TerrainEditing:GetTerrainInfo()
end

---The realm's terrain state for status lines: { live, frozen, terrain, levelLoads, count, buildOnly, refused }.
---buildOnly counts the heightmap strokes: the live terrain does not show them until a build.
function TerrainEdits:Status()
	local s_BuildOnly = 0

	for _, l_Stroke in ipairs(self.m_Order) do
		if not TerrainEdits.IsLiveOp(l_Stroke.op) then
			s_BuildOnly = s_BuildOnly + 1
		end
	end

	return { live = self.m_Live, frozen = self:IsFrozen(), terrain = self.m_HasTerrain, levelLoads = self.m_LevelLoads,
		count = #self.m_Order, buildOnly = s_BuildOnly, refused = self.m_Refused }
end

local FROZEN_ERROR = 'terrain edits do not change the terrain on this level: the probe measured no height change ' ..
	'(level %d of this game process)'

function TerrainEdits:FrozenError()
	return string.format(FROZEN_ERROR, self.m_LevelLoads)
end

---Small edits at open terrain, on a spiral from the terrain's centre: the first points whose vertical ray hits the
---terrain first. Returns a list of { id, x, z, before }.
local function ApplyProbe(p_Info)
	local s_CenterX, s_CenterZ = 0, 0

	if p_Info ~= nil then
		s_CenterX, s_CenterZ = (p_Info.minX + p_Info.maxX) * 0.5, (p_Info.minZ + p_Info.maxZ) * 0.5
	end

	local s_Points = {}

	for i = 0, 600 do
		-- With the golden angle the points spread evenly around the centre.
		local s_Angle, s_Distance = i * 2.4, 40 * math.sqrt(i)
		local x, z = s_CenterX + s_Distance * math.cos(s_Angle), s_CenterZ + s_Distance * math.sin(s_Angle)
		local s_Height, s_Kind = TerrainEdits.SampleHeight(x, z)

		if s_Kind == 'terrain' then
			table.insert(s_Points, { x = x, z = z, before = s_Height })
		end

		if #s_Points == PROBE_POINTS then
			break
		end
	end

	for _, l_Point in ipairs(s_Points) do
		l_Point.id = TerrainEditing:ApplyHeightEdit(l_Point.x, l_Point.z, PROBE_RADIUS, PROBE_DELTA)
	end

	return s_Points
end

local function RevertProbe(p_Points)
	for _, l_Point in ipairs(p_Points) do
		if l_Point.id ~= nil and l_Point.id >= 0 then
			TerrainEditing:RevertEdit(l_Point.id)
		end
	end
end

---The first point whose height changed, or nil.
local function ChangedPoint(p_Points)
	for _, l_Point in ipairs(p_Points) do
		local s_After = TerrainEdits.SampleHeight(l_Point.x, l_Point.z)

		if s_After ~= nil and math.abs(s_After - l_Point.before) > PROBE_MIN_CHANGE then
			return l_Point
		end
	end

	return nil
end

---Small edits at open terrain, measured and taken back out in the same frame (nothing is drawn in
---between). Only the dedicated server applies edits within the frame, so on a client this reads false
---even when edits work: the per-level probe (OnUpdatePass) also waits for later frames.
---@return boolean|nil changed (nil: no terrain found), number x, number z
function TerrainEdits:ProbeLive()
	if not self:IsAvailable() then
		return false
	end

	local s_Points = ApplyProbe(self:TerrainInfo())

	if #s_Points == 0 then
		return nil
	end

	local s_Changed = ChangedPoint(s_Points)
	RevertProbe(s_Points)

	local s_Point = s_Changed or s_Points[1]

	return s_Changed ~= nil, s_Point.x, s_Point.z
end

function TerrainEdits:StartProbe()
	if not self:IsAvailable() then
		self:SetLive(false)
		return
	end

	local s_Info = self:TerrainInfo()
	self.m_HasTerrain = s_Info ~= nil

	if s_Info == nil then
		m_Logger:Write("This level has no loaded terrain: terrain editing is unavailable")
		self:SetLive(nil)
		return
	end

	local s_Points = ApplyProbe(s_Info)

	if #s_Points == 0 then
		m_Logger:Warning("Terrain probe found no open terrain near the level centre; edits stay unmeasured")
		self:SetLive(nil)
		return
	end

	self.m_Probe = { points = s_Points, age = 0 }

	if ChangedPoint(s_Points) ~= nil then
		self:EndProbe(true)
	end
end

---Takes the probe edits back out and records the result (nil: just cancel).
function TerrainEdits:EndProbe(p_Live)
	local s_Probe = self.m_Probe

	if s_Probe == nil then
		return
	end

	self.m_Probe = nil
	RevertProbe(s_Probe.points)

	if p_Live == nil then
		return
	end

	if p_Live then
		m_Logger:Write(string.format("Terrain edits live on this level (level %d of this process, probe took %.2f s)",
			self.m_LevelLoads, s_Probe.age))
	else
		m_Logger:Warning(string.format("Terrain edits do not change the terrain on this level (level %d of this " ..
			"process, probed at %d points for %.1f s). Height strokes are refused here.", self.m_LevelLoads, #s_Probe.points,
			s_Probe.age))
	end

	self:SetLive(p_Live)
end

function TerrainEdits:SetLive(p_Live)
	self.m_Live = p_Live

	if self.OnLiveChanged ~= nil then
		self.OnLiveChanged(p_Live)
	end
end

function TerrainEdits:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass ~= UpdatePass.UpdatePass_PreSim then
		return
	end

	if self.m_Probe ~= nil then
		self.m_Probe.age = self.m_Probe.age + p_Delta

		if ChangedPoint(self.m_Probe.points) ~= nil then
			self:EndProbe(true)
		elseif self.m_Probe.age >= PROBE_WAIT then
			self:EndProbe(false)
		end

		return
	end

	if self.m_ProbeIn == nil then
		return
	end

	self.m_ProbeIn = self.m_ProbeIn - p_Delta

	if self.m_ProbeIn <= 0 then
		self.m_ProbeIn = nil
		self:StartProbe()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Encoding

---@param p_Dabs table[] { {x, z, r, d, height|nil}, ... }
---@return string
function TerrainEdits.EncodeDabs(p_Dabs)
	local s_Parts = {}

	for i, l_Dab in ipairs(p_Dabs) do
		s_Parts[i] = string.format(l_Dab[5] ~= nil and FLATTEN_DAB_FORMAT or DAB_FORMAT, table.unpack(l_Dab))
	end

	return table.concat(s_Parts, ";")
end

---@param p_Text string
---@return table[]|nil dabs, string|nil error
function TerrainEdits.DecodeDabs(p_Text)
	if type(p_Text) ~= 'string' then
		return nil, 'dabs is not a string'
	end

	local s_Dabs = {}

	for l_Dab in string.gmatch(p_Text, "[^;]+") do
		local x, z, r, d, s_Height = string.match(l_Dab,
			"^%s*([-%d%.eE]+),([-%d%.eE]+),([-%d%.eE]+),([-%d%.eE]+),?([-%d%.eE]*)%s*$")
		x, z, r, d = tonumber(x), tonumber(z), tonumber(r), tonumber(d)

		if x == nil or z == nil or r == nil or d == nil then
			return nil, 'bad dab "' .. tostring(l_Dab) .. '"'
		end

		if r <= 0 or r > TerrainEdits.MAX_RADIUS * 2 then
			return nil, 'dab radius out of range: ' .. tostring(r)
		end

		s_Dabs[#s_Dabs + 1] = { x, z, r, d, tonumber(s_Height) }
	end

	if #s_Dabs == 0 then
		return nil, 'stroke has no dabs'
	end

	return s_Dabs
end

--- Quantise one dab exactly as EncodeDabs will write it, so what a brush previews is what every
--- realm later applies from the text.
function TerrainEdits.QuantiseDab(p_X, p_Z, p_R, p_D, p_Height)
	return { Round(p_X, 0.01), Round(p_Z, 0.01), Round(p_R, 0.01), Round(p_D, 0.001), p_Height and Round(p_Height, 0.01) }
end

-- ---------------------------------------------------------------------------------------------
-- Engine application

---"#rrggbb" as three numbers from 0 to 255, or nil.
local function ReadColor(p_Color)
	local s_Red, s_Green, s_Blue = tostring(p_Color):match('^#(%x%x)(%x%x)(%x%x)$')

	if s_Red ~= nil then
		return tonumber(s_Red, 16), tonumber(s_Green, 16), tonumber(s_Blue, 16)
	end
end

---@param p_D number the change at the centre: the dab's own, or a part of it for a preview
---@param p_Stroke table the stroke of the dab
local function ApplyEdit(p_Dab, p_D, p_Stroke)
	if p_Stroke.op == 'paint' then
		return TerrainEditing:ApplyLayerEdit(p_Dab[1], p_Dab[2], p_Dab[3], p_D, p_Stroke.layer)
	elseif p_Stroke.op == 'color' then
		return TerrainEditing:ApplyColorEdit(p_Dab[1], p_Dab[2], p_Dab[3], p_D, ReadColor(p_Stroke.color))
	elseif p_Stroke.op == 'material' then
		return TerrainEditing:ApplyMaterialEdit(p_Dab[1], p_Dab[2], p_Dab[3], p_Stroke.material)
	end

	return TerrainEditing:ApplyHeightEdit(p_Dab[1], p_Dab[2], p_Dab[3], p_D, p_Dab[5])
end

---@param p_Dabs table[]
---@param p_Stroke table the stroke of the dabs
---@return table|nil engineIds, string|nil error
function TerrainEdits:ApplyDabs(p_Dabs, p_Stroke)
	if not self:IsAvailable() then
		return nil, 'TerrainEditing is not available on this VU build'
	end

	local s_Ids = {}

	for _, l_Dab in ipairs(p_Dabs) do
		local s_Id = ApplyEdit(l_Dab, l_Dab[4], p_Stroke)

		if s_Id == nil or s_Id < 0 then
			-- -1 for a dab that the engine does not take: take back what this call did.
			self:RevertIds(s_Ids)
			return nil, 'the engine returned ' .. tostring(s_Id)
		end

		s_Ids[#s_Ids + 1] = s_Id
	end

	return s_Ids
end

function TerrainEdits:RevertIds(p_Ids)
	local s_Missing = 0

	for i = #p_Ids, 1, -1 do
		if not TerrainEditing:RevertEdit(p_Ids[i]) then
			s_Missing = s_Missing + 1
		end
	end

	return s_Missing
end

-- ---------------------------------------------------------------------------------------------
-- Strokes

-- json.decode and SQLite give whole numbers as floats or strings.
local function ReadIndex(p_Value)
	local s_Number = tonumber(p_Value)
	local s_Index = s_Number ~= nil and math.tointeger(s_Number) or nil
	return s_Index ~= nil and s_Index >= 0 and s_Index or nil
end

---Whether the op changes heights live (ApplyHeightEdit).
function TerrainEdits.IsHeightOp(p_Op)
	return HEIGHT_OPS[p_Op] == true
end

---Whether the loaded terrain shows the op. Other ops only reach the native terrain build.
function TerrainEdits.IsLiveOp(p_Op)
	return p_Op ~= 'heightmap'
end

---Normalises a stroke from a command / save row: { id, op, dabs = "<encoded>", author, layer?, color?,
---material?, source? }. Paint strokes carry a native layer index, color strokes "#rrggbb", material strokes a material
---grid index and heightmap strokes the stored heightmap file name (no dabs).
---@return table|nil stroke, table|nil dabs, string|nil error
function TerrainEdits.ReadStroke(p_Stroke, p_Id)
	if type(p_Stroke) ~= 'table' then
		return nil, nil, 'no stroke data'
	end

	local s_Id = tostring(p_Id or p_Stroke.id or ''):upper()

	if s_Id == '' then
		return nil, nil, 'stroke has no id'
	end

	local s_Op = tostring(p_Stroke.op or 'raise')

	if not HEIGHT_OPS[s_Op] and not OTHER_OPS[s_Op] then
		return nil, nil, 'unknown terrain operation "' .. s_Op .. '"'
	end

	local s_Stroke = { id = s_Id, op = s_Op, dabs = p_Stroke.dabs, author = p_Stroke.author }

	if s_Op == 'heightmap' then
		if type(p_Stroke.source) ~= 'string' or not p_Stroke.source:match('^%x+%.r16$') then
			return nil, nil, 'heightmap stroke has no stored source file'
		end

		s_Stroke.dabs = ''
		s_Stroke.source = p_Stroke.source
		return s_Stroke, {}
	end

	local s_Dabs, s_Err = TerrainEdits.DecodeDabs(p_Stroke.dabs)

	if s_Dabs == nil then
		return nil, nil, s_Err
	end

	if s_Op == 'paint' then
		s_Stroke.layer = ReadIndex(p_Stroke.layer)

		if s_Stroke.layer == nil then
			return nil, nil, 'paint stroke has no layer'
		end
	elseif s_Op == 'color' then
		s_Stroke.color = p_Stroke.color

		if ReadColor(s_Stroke.color) == nil then
			return nil, nil, 'color stroke has no color'
		end
	elseif s_Op == 'material' then
		s_Stroke.material = ReadIndex(p_Stroke.material)

		if s_Stroke.material == nil then
			return nil, nil, 'material stroke has no material'
		end
	end

	return s_Stroke, s_Dabs
end

---The place of a stroke in the layer, or nil.
function TerrainEdits:IndexOf(p_Id)
	for i, l_Stroke in ipairs(self.m_Order) do
		if l_Stroke.id == p_Id then
			return i
		end
	end
end

---Apply a stroke to this realm. It becomes the last one, or goes in front of the stroke p_Stroke.before when that is
---still in the layer. Idempotent: a stroke that is already applied succeeds unchanged.
---On the client, a brush's preview of the same stroke is swapped for the real thing in the same
---frame, so the terrain does not flicker.
---@return boolean ok, string|nil error
function TerrainEdits:ApplyStroke(p_Stroke, p_Id)
	local s_Stroke, s_Dabs, s_Err = TerrainEdits.ReadStroke(p_Stroke, p_Id)

	if s_Stroke == nil then
		return false, s_Err
	end

	if self.m_Applied[s_Stroke.id] ~= nil then
		self:DropPreview(s_Stroke.id)
		return true
	end

	local s_Index = self:IndexOf(p_Stroke.before) or #self.m_Order + 1

	if not TerrainEdits.IsLiveOp(s_Stroke.op) then
		self.m_Applied[s_Stroke.id] = { stroke = s_Stroke, engineIds = {} }
		table.insert(self.m_Order, s_Index, s_Stroke)
		return true
	end

	if self:IsFrozen() then
		-- ApplyHeightEdit would return ids and change nothing: do not record an edit that does not exist.
		self:DropPreview(s_Stroke.id)
		self.m_Refused = self.m_Refused + 1
		return false, self:FrozenError(), 'frozen'
	end

	local s_Ids, s_ApplyErr = self:ApplyDabs(s_Dabs, s_Stroke)

	if s_Ids == nil then
		return false, s_ApplyErr
	end

	-- Preview out AFTER the real edits are in: both happen before the next frame is drawn.
	self:DropPreview(s_Stroke.id)

	self.m_Applied[s_Stroke.id] = { stroke = s_Stroke, engineIds = s_Ids }
	table.insert(self.m_Order, s_Index, s_Stroke)
	self:ApplyAgainFrom(s_Index + 1)

	return true
end

---@return boolean ok, string|nil error
function TerrainEdits:RevertStroke(p_Id)
	local s_Id = tostring(p_Id or ''):upper()
	self:DropPreview(s_Id)

	local s_Entry = self.m_Applied[s_Id]

	if s_Entry == nil then
		-- Not applied here (already reverted, or never reached this realm): nothing to take out.
		return true
	end

	if self:IsFrozen() and #s_Entry.engineIds > 0 then
		-- RevertEdit would say true and leave the stroke in the terrain.
		self.m_Refused = self.m_Refused + 1
		return false, self:FrozenError(), 'frozen'
	end

	local s_Missing = self:RevertIds(s_Entry.engineIds)
	table.remove(self.m_Order, self:IndexOf(s_Id))
	self.m_Applied[s_Id] = nil

	if s_Missing > 0 then
		m_Logger:Warning("RevertStroke " .. s_Id .. ": " .. s_Missing .. " engine edit(s) were already gone")
	end

	return true
end

---Make this realm's layer exactly p_Strokes (late join, project load). The strokes that both start with stay as
---they are. The others are reverted and applied, because the order counts.
---@return integer applied, integer reverted, integer failed
function TerrainEdits:SetLayer(p_Strokes)
	local s_Applied, s_Reverted, s_Failed = 0, 0, 0

	if self:IsFrozen() then
		-- Count what would have to change; change nothing (the engine would not).
		if not self:SameLayer(p_Strokes) then
			s_Failed = 1
			m_Logger:Warning("SetLayer: this realm's terrain is frozen (" .. self:FrozenError() .. "); it keeps its " ..
				#self.m_Order .. " stroke(s) instead of the " .. #(p_Strokes or {}) .. " asked for")
		end

		return 0, 0, s_Failed
	end

	local s_Same = 0

	for i, l_Stroke in ipairs(p_Strokes or {}) do
		if self.m_Order[i] == nil or self.m_Order[i].id ~= tostring(l_Stroke.id or ''):upper() then
			break
		end

		s_Same = i
	end

	for i = #self.m_Order, s_Same + 1, -1 do
		self:RevertStroke(self.m_Order[i].id)
		s_Reverted = s_Reverted + 1
	end

	for _, l_Stroke in ipairs(p_Strokes or {}) do
		local s_Id = tostring(l_Stroke.id or ''):upper()

		if self.m_Applied[s_Id] == nil then
			local s_Ok, s_Err = self:ApplyStroke(l_Stroke)

			if s_Ok then
				s_Applied = s_Applied + 1
			else
				s_Failed = s_Failed + 1
				m_Logger:Error("SetLayer: stroke " .. s_Id .. " not applied: " .. tostring(s_Err))
			end
		end
	end

	return s_Applied, s_Reverted, s_Failed
end

---A copy of the layer, in apply order: { {id, op, dabs, author, layer?, color?, material?, source?}, ... }
function TerrainEdits:Strokes()
	local s_Out = {}

	for i, l_Stroke in ipairs(self.m_Order) do
		s_Out[i] = { id = l_Stroke.id, op = l_Stroke.op, dabs = l_Stroke.dabs, author = l_Stroke.author,
			layer = l_Stroke.layer, color = l_Stroke.color, material = l_Stroke.material, source = l_Stroke.source }
	end

	return s_Out
end

function TerrainEdits:Count()
	return #self.m_Order
end

---Whether p_Strokes is exactly the layer this realm has (same stroke ids; order does not matter).
function TerrainEdits:SameLayer(p_Strokes)
	local s_Count = 0

	for _, l_Stroke in ipairs(p_Strokes or {}) do
		if type(l_Stroke) ~= 'table' or self.m_Applied[tostring(l_Stroke.id or ''):upper()] == nil then
			return false
		end

		s_Count = s_Count + 1
	end

	return s_Count == #self.m_Order
end

function TerrainEdits:IsApplied(p_Id)
	return self.m_Applied[tostring(p_Id or ''):upper()] ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- Previews (client brushes)

---Add p_D to the preview of a dab of a stroke that is being painted.
---@return boolean
function TerrainEdits:PreviewDab(p_Stroke, p_Dab, p_D)
	if not self:IsAvailable() or p_D == 0 or self:IsFrozen() then
		return false
	end

	local s_Id = p_Stroke.id
	local s_Preview = self.m_Previews[s_Id]

	if s_Preview == nil then
		s_Preview = { engineIds = {}, age = 0 }
		self.m_Previews[s_Id] = s_Preview
	end

	local s_Amount = p_D

	-- Colors blend, so the parts of a dab do not add up to the dab.
	if p_Stroke.op == 'color' and p_Dab[4] ~= 0 then
		TerrainEditing:RevertEdit(table.remove(s_Preview.engineIds))
		s_Amount = p_Dab[4] + p_D
	end

	local s_EngineId = ApplyEdit(p_Dab, s_Amount, p_Stroke)

	if s_EngineId == nil or s_EngineId < 0 then
		return false
	end

	table.insert(s_Preview.engineIds, s_EngineId)

	return true
end

function TerrainEdits:DropPreview(p_StrokeId)
	local s_Id = tostring(p_StrokeId or ''):upper()
	local s_Preview = self.m_Previews[s_Id]

	if s_Preview == nil then
		return
	end

	self:RevertIds(s_Preview.engineIds)
	self.m_Previews[s_Id] = nil
end

---Previews whose stroke never came back (the server refused it, or the command was lost) are
---taken out after p_Timeout seconds: the terrain must not keep an edit no other realm has.
function TerrainEdits:AgePreviews(p_Delta, p_Timeout, p_Painting)
	for l_Id, l_Preview in pairs(self.m_Previews) do
		if l_Id ~= p_Painting then
			l_Preview.age = l_Preview.age + p_Delta

			if l_Preview.age > p_Timeout then
				m_Logger:Warning("Terrain stroke " .. l_Id .. " was not confirmed by the server within " ..
					p_Timeout .. " s; its preview is reverted")
				self:DropPreview(l_Id)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Height sampling (flatten / smooth brushes, tests)

local TERRAIN_TYPE = 'TerrainPhysicsEntity'
local RAY_FLAGS = 52 -- DontCheckWater (4) + DontCheckRagdoll (16) + DontCheckCharacter (32)

---Terrain height at (x, z) by a vertical ray from p_Top down to p_Bottom, or nil when the first
---thing the ray meets is not the terrain (an object stands there) or nothing is hit.
---@return number|nil height, string kind ('terrain' | 'object' | 'none')
function TerrainEdits.SampleHeight(p_X, p_Z, p_Top, p_Bottom)
	local s_From = Vec3(p_X, p_Top or 1000, p_Z)
	local s_To = Vec3(p_X, p_Bottom or -500, p_Z)
	local s_Hits = nil

	local s_Ok = pcall(function()
		s_Hits = RaycastManager:DetailedRaycast(s_From, s_To, 4, 0, RAY_FLAGS)
	end)

	if not s_Ok or s_Hits == nil then
		return nil, 'none'
	end

	local s_Kind = 'none'

	for _, l_Hit in ipairs(s_Hits) do
		local s_Type = nil

		pcall(function() s_Type = l_Hit.rigidBody.typeInfo.name end)

		if s_Type == TERRAIN_TYPE then
			return l_Hit.position.y, 'terrain'
		end

		s_Kind = 'object'
	end

	return nil, s_Kind
end

TerrainEdits = TerrainEdits()

return TerrainEdits
