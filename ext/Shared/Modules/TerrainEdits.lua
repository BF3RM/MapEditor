---@class TerrainEdits
---Terrain height edits: the shared state behind the editor's terrain mode, on both realms.
---
---What the engine gives us (VU TerrainEditing, VEXT build 20939+, Shared API):
---  ApplyHeightEdit(x, z, radius, delta) -> id   one circular raise/lower, full delta at the centre,
---                                               smoothstep falloff to zero at the radius, additive
---  RevertEdit(id) -> bool                       takes exactly that edit back out
---  RevertAll()                                  takes every edit back out
---That is all there is: no height read, no flatten/smooth, no replication. Edits only change the
---process that applies them, and they SURVIVE a level load (they are re-applied to the next level).
---
---Measured on build 21097 (MP_001, docs/terrain-editing.md): physics heights change in the same
---frame, on the server and the client alike; RevertEdit restores the exact prior height (difference
---0.0 after +5 m, +5 m stacked and reverted out of order); 200 edits cost 4 ms on the server and
---20 ms on the client; the falloff is 1 - smoothstep(d / radius), evaluated on the heightfield's
---sample grid (4 m on MP_001).
---
---So everything the editor does is built from raise/lower "dabs" ({x, z, radius, delta}). A STROKE
---(mouse down to mouse up) is an ordered list of dabs and is the unit of undo, replication and
---saving. Flatten and smooth are brushes that CHOOSE their dabs from sampled heights; once chosen,
---a stroke is just data, so every realm applies exactly the same thing and a revert is exact.
---
---Each realm keeps the LAYER: the strokes currently applied, in order, with the engine ids each
---one got here. Because dabs are additive, the order strokes are applied in does not change the
---result, which is what makes late joins and out-of-order undo safe.
TerrainEdits = class 'TerrainEdits'

local m_Logger = Logger("TerrainEdits", true)

-- Dab encoding: "x,z,r,d;x,z,r,d;..." -- positions and radius in cm, delta in mm. Compact (a stroke
-- crosses the network as one command, and reliable NetEvents stay under ~8 KB), exact to what the
-- engine was given, and the same text in Lua and in the WebUI.
local DAB_FORMAT = "%.2f,%.2f,%.2f,%.3f"

-- Most dabs in one stroke. The brushes end a stroke there and start the next one seamlessly; it
-- keeps one stroke's command around 3.5 KB.
TerrainEdits.MAX_DABS_PER_STROKE = 150

-- Brush radius limits (metres). Below the heightfield's sample spacing (4 m on MP_001) an edit can
-- fall between samples and change nothing, so the floor is kept just above half of that.
TerrainEdits.MIN_RADIUS = 2.5
TerrainEdits.MAX_RADIUS = 200

local function Round(p_Value, p_Step)
	return math.floor(p_Value / p_Step + 0.5) * p_Step
end

function TerrainEdits:__init()
	m_Logger:Write("Initializing TerrainEdits")
	self:ResetVars()

	-- An extension reload drops this Lua state but not the engine's edits, which would then be
	-- applied twice (orphans plus the re-sent layer). Start from a clean terrain.
	self:RevertEngine()

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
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

--- The engine keeps edits across a level load and re-applies them to the next level. The editor's
--- layer belongs to the level it was made on (a project load re-applies it), so drop everything.
function TerrainEdits:OnLevelDestroy()
	local s_Count = #self.m_Order
	self:RevertEngine()
	self:ResetVars()

	if s_Count > 0 then
		m_Logger:Write("Level destroyed: reverted " .. s_Count .. " terrain stroke(s)")
	end
end

-- ---------------------------------------------------------------------------------------------
-- Encoding

---@param p_Dabs table[] { {x, z, r, d}, ... }
---@return string
function TerrainEdits.EncodeDabs(p_Dabs)
	local s_Parts = {}

	for i, l_Dab in ipairs(p_Dabs) do
		s_Parts[i] = string.format(DAB_FORMAT, l_Dab[1], l_Dab[2], l_Dab[3], l_Dab[4])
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
		local x, z, r, d = string.match(l_Dab, "^%s*([-%d%.eE]+),([-%d%.eE]+),([-%d%.eE]+),([-%d%.eE]+)%s*$")
		x, z, r, d = tonumber(x), tonumber(z), tonumber(r), tonumber(d)

		if x == nil or z == nil or r == nil or d == nil then
			return nil, 'bad dab "' .. tostring(l_Dab) .. '"'
		end

		if r <= 0 or r > TerrainEdits.MAX_RADIUS * 2 then
			return nil, 'dab radius out of range: ' .. tostring(r)
		end

		s_Dabs[#s_Dabs + 1] = { x, z, r, d }
	end

	if #s_Dabs == 0 then
		return nil, 'stroke has no dabs'
	end

	return s_Dabs
end

--- Quantise one dab exactly as EncodeDabs will write it, so what a brush previews is what every
--- realm later applies from the text.
function TerrainEdits.QuantiseDab(p_X, p_Z, p_R, p_D)
	return { Round(p_X, 0.01), Round(p_Z, 0.01), Round(p_R, 0.01), Round(p_D, 0.001) }
end

-- ---------------------------------------------------------------------------------------------
-- Engine application

---@param p_Dabs table[]
---@return table|nil engineIds, string|nil error
function TerrainEdits:ApplyDabs(p_Dabs)
	if not self:IsAvailable() then
		return nil, 'TerrainEditing is not available on this VU build'
	end

	local s_Ids = {}

	for _, l_Dab in ipairs(p_Dabs) do
		local s_Id = TerrainEditing:ApplyHeightEdit(l_Dab[1], l_Dab[2], l_Dab[3], l_Dab[4])

		if s_Id == nil or s_Id < 0 then
			-- "-1 if the terrain editing system is unavailable": take back what this call did.
			self:RevertIds(s_Ids)
			return nil, 'ApplyHeightEdit returned ' .. tostring(s_Id)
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

---Normalises a stroke from a command / save row: { id, op, dabs = "<encoded>" , author }.
---@return table|nil stroke, table|nil dabs, string|nil error
function TerrainEdits.ReadStroke(p_Stroke, p_Id)
	if type(p_Stroke) ~= 'table' then
		return nil, nil, 'no stroke data'
	end

	local s_Id = tostring(p_Id or p_Stroke.id or ''):upper()

	if s_Id == '' then
		return nil, nil, 'stroke has no id'
	end

	local s_Dabs, s_Err = TerrainEdits.DecodeDabs(p_Stroke.dabs)

	if s_Dabs == nil then
		return nil, nil, s_Err
	end

	return { id = s_Id, op = tostring(p_Stroke.op or 'raise'), dabs = p_Stroke.dabs, author = p_Stroke.author }, s_Dabs
end

---Apply a stroke to this realm. Idempotent: a stroke that is already applied succeeds unchanged.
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

	local s_Ids, s_ApplyErr = self:ApplyDabs(s_Dabs)

	if s_Ids == nil then
		return false, s_ApplyErr
	end

	-- Preview out AFTER the real edits are in: both happen before the next frame is drawn.
	self:DropPreview(s_Stroke.id)

	self.m_Applied[s_Stroke.id] = { stroke = s_Stroke, engineIds = s_Ids }
	table.insert(self.m_Order, s_Stroke)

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

	local s_Missing = self:RevertIds(s_Entry.engineIds)
	self.m_Applied[s_Id] = nil

	for i, l_Stroke in ipairs(self.m_Order) do
		if l_Stroke.id == s_Id then
			table.remove(self.m_Order, i)
			break
		end
	end

	if s_Missing > 0 then
		m_Logger:Warning("RevertStroke " .. s_Id .. ": " .. s_Missing .. " engine edit(s) were already gone")
	end

	return true
end

---Make this realm's layer exactly p_Strokes (late join, project load). Strokes already applied
---stay as they are; others are reverted or applied. Order does not matter (dabs are additive).
---@return integer applied, integer reverted, integer failed
function TerrainEdits:SetLayer(p_Strokes)
	local s_Want = {}
	local s_Applied, s_Reverted, s_Failed = 0, 0, 0

	for _, l_Stroke in ipairs(p_Strokes or {}) do
		if type(l_Stroke) == 'table' and l_Stroke.id ~= nil then
			s_Want[tostring(l_Stroke.id):upper()] = l_Stroke
		end
	end

	for _, l_Stroke in ipairs(self:Strokes()) do
		if s_Want[l_Stroke.id] == nil then
			self:RevertStroke(l_Stroke.id)
			s_Reverted = s_Reverted + 1
		end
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

---A copy of the layer, in apply order: { {id, op, dabs, author}, ... }
function TerrainEdits:Strokes()
	local s_Out = {}

	for i, l_Stroke in ipairs(self.m_Order) do
		s_Out[i] = { id = l_Stroke.id, op = l_Stroke.op, dabs = l_Stroke.dabs, author = l_Stroke.author }
	end

	return s_Out
end

function TerrainEdits:Count()
	return #self.m_Order
end

function TerrainEdits:IsApplied(p_Id)
	return self.m_Applied[tostring(p_Id or ''):upper()] ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- Previews (client brushes)

---Apply one preview dab of a stroke that is being painted.
---@return boolean
function TerrainEdits:PreviewDab(p_StrokeId, p_X, p_Z, p_R, p_D)
	if not self:IsAvailable() or p_D == 0 then
		return false
	end

	local s_Id = tostring(p_StrokeId):upper()
	local s_Preview = self.m_Previews[s_Id]

	if s_Preview == nil then
		s_Preview = { engineIds = {}, age = 0 }
		self.m_Previews[s_Id] = s_Preview
	end

	local s_EngineId = TerrainEditing:ApplyHeightEdit(p_X, p_Z, p_R, p_D)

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
