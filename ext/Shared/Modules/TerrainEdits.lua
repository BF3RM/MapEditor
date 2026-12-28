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
---Each realm has its own edit list. VU applies it to whatever terrain is loaded, also to terrain that loads later, and
---empties it after Level:Destroy. In a hosted game one terrain gets the lists of both realms, and an edit that both made
---with the same numbers counts once. On the dedicated server a ray of a script sees an edit at once.
---A client changes its heights at its next terrain update, one frame later.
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
	TerrainEditing:RevertAll()

	-- set by CarryIntoNextLevel: the next Level:Destroy keeps the layer for the next level
	self.m_Carry = false

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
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
end

--- The editor's layer belongs to the level it was made on, so it is dropped -- unless a project load
--- asked for it to be carried (CarryIntoNextLevel): then OnLoadResources gives it to the next level.
function TerrainEdits:OnLevelDestroy()
	local s_Count = #self.m_Order

	for l_Id in pairs(self.m_Previews) do
		self:DropPreview(l_Id)
	end

	if self.m_Carry then
		self.m_Carry = false
		m_Logger:Write("Level destroyed: " .. s_Count .. " terrain stroke(s) carried into the next level")
		return
	end

	TerrainEditing:RevertAll()
	self:ResetVars()

	if s_Count > 0 then
		m_Logger:Write("Level destroyed: reverted " .. s_Count .. " terrain stroke(s)")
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

---A project load: make p_Strokes this realm's layer NOW, on the level that is about to go, and keep
---it through the coming Level:Destroy for the next level. Returns SetLayer's counts.
function TerrainEdits:CarryIntoNextLevel(p_Strokes)
	local s_Applied, s_Reverted, s_Failed = self:SetLayer(p_Strokes)
	self.m_Carry = true

	return s_Applied, s_Reverted, s_Failed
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

function TerrainEdits:RevertStroke(p_Id)
	local s_Id = tostring(p_Id or ''):upper()
	self:DropPreview(s_Id)

	local s_Entry = self.m_Applied[s_Id]

	if s_Entry == nil then
		-- Not applied here (already reverted, or never reached this realm): nothing to take out.
		return
	end

	local s_Missing = self:RevertIds(s_Entry.engineIds)
	table.remove(self.m_Order, self:IndexOf(s_Id))
	self.m_Applied[s_Id] = nil

	if s_Missing > 0 then
		m_Logger:Warning("RevertStroke " .. s_Id .. ": " .. s_Missing .. " engine edit(s) were already gone")
	end
end

---Make this realm's layer exactly p_Strokes (late join, project load). The strokes that both start with stay as
---they are. The others are reverted and applied, because the order counts.
---@return integer applied, integer reverted, integer failed
function TerrainEdits:SetLayer(p_Strokes)
	local s_Applied, s_Reverted, s_Failed = 0, 0, 0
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

function TerrainEdits:IsApplied(p_Id)
	return self.m_Applied[tostring(p_Id or ''):upper()] ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- Previews (client brushes)

---Add p_D to the preview of a dab of a stroke that is being painted.
---@return boolean
function TerrainEdits:PreviewDab(p_Stroke, p_Dab, p_D)
	if p_D == 0 then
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

---The brush finished the stroke: preview the dabs that every realm applies, in place of the parts that were painted.
function TerrainEdits:FinishPreview(p_Stroke)
	local s_Preview = self.m_Previews[p_Stroke.id]
	local s_Ids = self:ApplyDabs(TerrainEdits.DecodeDabs(p_Stroke.dabs), p_Stroke)

	if s_Ids ~= nil then
		self:RevertIds(s_Preview.engineIds)
		s_Preview.engineIds = s_Ids
	end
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
-- The ground

local MAX_RAY = 3000
local RAY_FLAGS = 180 -- DontCheckWater 4 + DontCheckRagdoll 16 + DontCheckCharacter 32 + DontCheckPhantoms 128
local MAX_OBJECTS = 64 -- surfaces of objects in front of the ground
local OBJECT_STEP = 0.001 -- metres behind the surface of an object where the search goes on. The ground can be 5 mm below it
local SKY = 2100 -- metres, above every ground: the one of a large map can reach 1024, a lake 2048

---The first point of the terrain on a ray, also behind objects.
---@return Vec3|nil
function TerrainEdits.GroundOnRay(p_From, p_Dir)
	local s_From = p_From
	local s_To = p_From + p_Dir * MAX_RAY

	-- One ray leaves out the terrain behind some objects, so the next one starts behind what this one met.
	for _ = 1, MAX_OBJECTS do
		local s_Hit = RaycastManager:DetailedRaycast(s_From, s_To, 1, 0, RAY_FLAGS)[1]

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

---@return number|nil height of the terrain at a point, also under objects
function TerrainEdits.SampleHeight(p_X, p_Z)
	local s_Ground = TerrainEdits.GroundOnRay(Vec3(p_X, SKY, p_Z), Vec3(0, -1, 0))

	return s_Ground ~= nil and s_Ground.y or nil
end

TerrainEdits = TerrainEdits()

return TerrainEdits
