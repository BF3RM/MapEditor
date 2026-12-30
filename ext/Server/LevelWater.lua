---@class LevelWater
---The water that the author adds to the level, and whether the level keeps its own. Rime makes one model and one collision
---resource of all of it (build_object with water), so a player swims where he sees water. Each look, with its color and
---clarity, has a bundle of its own with its shader and textures. Every player loads the bundles while the level runs
---(StagedBundles), and then the server and every client change to the new water (ProjectLevel.ShowWater).
---
---The state is { level, waters }. level is whether the water of the level itself stays. A water is
---{ id, look, height, outline, color, clarity, waves }. outline has the corners { x, z }. Without it the water is a sea around
---the whole level. color (red, green, blue), clarity (meters) and waves (1 is as in the game) are there when they differ
---from the look.
LevelWater = class 'LevelWater'

---@type Logger
local m_Logger = Logger("LevelWater", false)

local ProjectLevel = require '__shared/ProjectLevel'
local EbxEdits = require '__shared/EbxEdits'

-- As far as the seas of the game go.
local SEA = 4096
local MAX_WATERS = 64
local MAX_CORNERS = 256
-- A new map has no ground below 0.
local MAX_HEIGHT = 2048
-- Heights of the ground read along one side of an outline.
local EDGE_SAMPLES = 32
local MIN_CLARITY, MAX_CLARITY = 0.1, 100 -- meters
local MAX_WAVES = 5

local function _Default()
	return { level = true, waters = {} }
end

function LevelWater:__init()
	-- What the author wants now, and what the level shows: { state, bundle }. bundle is { name, toc, sb }.
	self.m_State = _Default()
	self.m_Shown = nil
	-- The name of a look's bundle -> { name, toc, sb }.
	self.m_Looks = {}
	-- The collision resources of the level's own water.
	self.m_LevelResources = {}
	self.m_IsMaking = false
	self.m_IsLoaded = false
	-- DropBuild counts it up.
	self.m_BuildNumber = 0

	StagedBundles:AddSource(function(p_Save)
		return LevelWater.BundlesOf(LevelWater.InSave(p_Save))
	end)

	GameplayEdits:AddOp('water', function() return self:Reply() end, true)
	GameplayEdits:AddOp('waterHeight', function(_, p_Args) return { height = self:FittingHeight(p_Args.outline) } end, true)
	GameplayEdits:AddOp('setWater', function(_, p_Args)
		local s_Result, s_Error = self:OnSet(p_Args)
		ReadyObjects:SyncWater()

		return s_Result, s_Error
	end)
	GameplayEdits:AddOp('setLevelWater', function(_, p_Args) return self:OnSetLevel(p_Args) end)

	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	NetEvents:Subscribe('ClientTransactionManager:ClientReady', self, self.OnClientReady)
end

-- ---------------------------------------------------------------------------------------------
-- State

---@return string|nil problem
local function _Problem(p_Water)
	local s_Look = ProjectLevel.WATER_LOOKS[p_Water.look]

	if s_Look == nil then
		return 'Unknown water look ' .. tostring(p_Water.look) .. '.'
	elseif type(p_Water.height) ~= 'number' or p_Water.height < -MAX_HEIGHT or p_Water.height > MAX_HEIGHT then
		return 'The height must be from ' .. -MAX_HEIGHT .. ' to ' .. MAX_HEIGHT .. '.'
	elseif p_Water.color ~= nil and #p_Water.color ~= 3 then
		return 'A color needs red, green and blue.'
	elseif p_Water.clarity ~= nil and (s_Look.clarity == nil or p_Water.clarity < MIN_CLARITY or p_Water.clarity > MAX_CLARITY) then
		return 'The clarity must be from ' .. MIN_CLARITY .. ' to ' .. MAX_CLARITY .. '.'
	elseif p_Water.waves ~= nil and (p_Water.waves < 0 or p_Water.waves > MAX_WAVES) then
		return 'The waves must be from 0 to ' .. MAX_WAVES * 100 .. '.'
	elseif p_Water.outline ~= nil and (#p_Water.outline < 3 or #p_Water.outline > MAX_CORNERS) then
		return 'An outline needs 3 to ' .. MAX_CORNERS .. ' corners.'
	end

	for _, l_Corner in ipairs(p_Water.outline or {}) do
		if math.abs(l_Corner[1]) > SEA or math.abs(l_Corner[2]) > SEA then
			return 'The corners must be less than ' .. SEA .. ' meters from the middle.'
		end
	end

	return nil
end

function LevelWater:Reply()
	local s_Clarity = {}

	for l_Look, l_Shader in pairs(ProjectLevel.WATER_LOOKS) do
		s_Clarity[l_Look] = l_Shader.clarity
	end

	return { water = self.m_State, hasLevelWater = #self.m_LevelResources > 0, making = self.m_IsMaking, clarity = s_Clarity }
end

function LevelWater:Push(p_Error)
	local s_Push = self:Reply()
	s_Push.event = 'water'
	s_Push.error = p_Error
	GameplayCatalog:Push(nil, s_Push)
end

---The lowest ground at some points.
local function _LowestGround(p_Points)
	local s_Lowest = nil

	for _, l_Point in ipairs(p_Points) do
		local s_Height = TerrainEdits.SampleHeight(l_Point[1], l_Point[2])

		if s_Height ~= nil then
			s_Lowest = math.min(s_Lowest or s_Height, s_Height)
		end
	end

	return s_Lowest or 0
end

---The height at which a new water starts: a lake at the lowest ground along its outline, a sea just below the ground in the
---middle of the level.
function LevelWater:FittingHeight(p_Outline)
	local s_Points = {}

	if p_Outline == nil then
		for l_X = -32, 32, 16 do
			for l_Z = -32, 32, 16 do
				table.insert(s_Points, { l_X, l_Z })
			end
		end

		return math.floor(_LowestGround(s_Points) + 0.5) - 1
	end

	for i, l_From in ipairs(p_Outline) do
		local s_To = p_Outline[i % #p_Outline + 1]

		for l_Step = 0, EDGE_SAMPLES - 1 do
			local s_Share = l_Step / EDGE_SAMPLES
			table.insert(s_Points, { l_From[1] + (s_To[1] - l_From[1]) * s_Share, l_From[2] + (s_To[2] - l_From[2]) * s_Share })
		end
	end

	return math.floor(_LowestGround(s_Points) * 10) / 10
end

local CHANGED = 'Someone else changed the water, so your change wasn\'t made.'

---One water of the level.
---@param p_Args table { before, after } before is the water that the author saw, nil for a new one. after is nil to remove it. A
---new water without an id gets one.
function LevelWater:OnSet(p_Args)
	local s_Before, s_After = p_Args.before, p_Args.after
	local s_Id = (s_Before or s_After).id
	local s_Waters = {}
	local s_Current = nil
	local s_LastId = 0

	for _, l_Water in ipairs(self.m_State.waters) do
		s_LastId = math.max(s_LastId, l_Water.id)

		if l_Water.id == s_Id then
			s_Current = l_Water
		else
			table.insert(s_Waters, l_Water)
		end
	end

	if not EbxEdits.SameValue(s_Current, s_Before) then
		return nil, CHANGED
	end

	if s_After ~= nil then
		local s_Problem = #s_Waters >= MAX_WATERS and 'A map can have ' .. MAX_WATERS .. ' waters.' or _Problem(s_After)

		if s_Problem ~= nil then
			return nil, s_Problem
		end

		s_After.id = s_Id or s_LastId + 1
		table.insert(s_Waters, s_After)
		table.sort(s_Waters, function(p_First, p_Second) return p_First.id < p_Second.id end)
	end

	return self:Change({ level = self.m_State.level, waters = s_Waters }, s_Before, s_After)
end

---Whether the level keeps its own water.
---@param p_Args table { before, after }
function LevelWater:OnSetLevel(p_Args)
	if self.m_State.level ~= p_Args.before then
		return nil, CHANGED
	end

	return self:Change({ level = p_Args.after, waters = self.m_State.waters }, p_Args.before, p_Args.after)
end

function LevelWater:Change(p_State, p_Before, p_After)
	if not self.m_IsLoaded then
		return nil, 'Wait for the level to finish loading.'
	end

	self.m_State = p_State
	BuildTest:Changed()
	self:Make()
	self:Push()

	return { before = p_Before, after = p_After }
end

-- ---------------------------------------------------------------------------------------------
-- Bundles

---The bundle with the look of a water: its name and the request for Rime.
local function _LookOf(p_Water)
	local s_Look = ProjectLevel.WATER_LOOKS[p_Water.look]
	local s_Name = 'waterlook_' .. p_Water.look
	local s_Request = { surface = s_Look.surface, source = s_Look.source, color = p_Water.color,
		clarity = p_Water.clarity ~= nil and p_Water.clarity / s_Look.clarity or nil }

	if p_Water.color ~= nil or p_Water.clarity ~= nil then
		local s_Values = table.concat(p_Water.color or {}, ' ') .. '\n' .. tostring(p_Water.clarity)
		s_Name = s_Name .. '_' .. AssetCompiler:Sha256(s_Values):sub(1, 16)
	end

	return s_Name, s_Request
end

function LevelWater:Request()
	local s_Areas = {}

	for _, l_Water in ipairs(self.m_State.waters) do
		table.insert(s_Areas, {
			look = _LookOf(l_Water),
			height = l_Water.height,
			waves = l_Water.waves or 1,
			outline = l_Water.outline or { { -SEA, -SEA }, { -SEA, SEA }, { SEA, SEA }, { SEA, -SEA } }
		})
	end

	-- An empty list has no text of its own in JSON, so it is left out.
	return { areas = s_Areas[1] and s_Areas, keep = self.m_State.level and self.m_LevelResources[1] and self.m_LevelResources or nil }
end

---The name of the bundle with a request, which is the same for the same water.
local function _NameOf(p_Request)
	local s_Parts = { table.concat(p_Request.keep or {}, ' ') }

	for _, l_Area in ipairs(p_Request.areas or {}) do
		table.insert(s_Parts, l_Area.look .. ' ' .. l_Area.height .. ' ' .. l_Area.waves)

		for _, l_Corner in ipairs(l_Area.outline) do
			table.insert(s_Parts, l_Corner[1] .. ' ' .. l_Corner[2])
		end
	end

	return 'water_' .. AssetCompiler:Sha256(table.concat(s_Parts, '\n')):sub(1, 32)
end

local function _HasFiles(p_Bundle)
	return p_Bundle ~= nil and AssetCompiler:HasFile(p_Bundle.toc) and AssetCompiler:HasFile(p_Bundle.sb)
end

---The bundles of a record of the project. The looks come first, because the water refers to them.
function LevelWater.BundlesOf(p_Record)
	local s_Bundles = {}

	for _, l_Bundle in ipairs(p_Record and p_Record.bundles or {}) do
		if _HasFiles(l_Bundle) then
			table.insert(s_Bundles, { name = l_Bundle.name, toc = l_Bundle.toc, sb = l_Bundle.sb, label = 'the water' })
		end
	end

	return s_Bundles
end

function LevelWater.InSave(p_Save)
	return (p_Save[WaterRecords.EXPORT_KEY] or {})[1]
end

---@param p_OnMade fun(p_Bundle: table) runs once every player has the bundle
function LevelWater:Bring(p_Request, p_OnMade)
	self.m_IsMaking = true
	local s_Number = self.m_BuildNumber

	local function Done(p_Error, p_Bundle)
		if self.m_BuildNumber ~= s_Number then
			return
		end

		self.m_IsMaking = false

		if p_Error ~= nil then
			self:Refuse(p_Error)
		else
			p_OnMade(p_Bundle)
		end
	end

	local s_Ok, s_Error = CompilerJobs:Submit('build_object', json.encode(p_Request), function(p_Result)
		if p_Result.status ~= 200 then
			Done(p_Result.message or 'The water couldn\'t be made.')
			return
		end

		local s_Bundle = { name = p_Request.name, toc = p_Result.outputs.toc, sb = p_Result.outputs.sb }
		local s_Added, s_Refused = StagedBundles:Add(s_Bundle.name, s_Bundle.toc, s_Bundle.sb, function(p_Error)
			Done(p_Error, s_Bundle)
		end)

		if not s_Added then
			Done(s_Refused)
		end
	end)

	if not s_Ok then
		Done(s_Error)
	end
end

---The first look of the state that the level does not have yet: the name of its bundle and the request for it.
function LevelWater:MissingLook()
	for _, l_Water in ipairs(self.m_State.waters) do
		local s_Name, s_Request = _LookOf(l_Water)

		if self.m_Looks[s_Name] == nil then
			return s_Name, s_Request
		end
	end

	return nil
end

---Makes the water that the author wants. A change that comes meanwhile is made after it.
function LevelWater:Make()
	if self.m_IsMaking or not self.m_IsLoaded then
		return
	end

	local s_State = self.m_State
	local s_Look, s_LookRequest = self:MissingLook()

	if s_Look ~= nil then
		self:Bring({ name = s_Look, waterLook = s_LookRequest }, function(p_Bundle)
			self.m_Looks[s_Look] = p_Bundle
			self:Make()
		end)

		return
	end

	local s_Request = self:Request()
	local s_Name = _NameOf(s_Request)

	if self.m_Shown ~= nil and self.m_Shown.bundle.name == s_Name then
		self:Show(s_State, self.m_Shown.bundle)
		return
	end

	self:Bring({ name = s_Name, water = s_Request }, function(p_Bundle)
		self:Show(s_State, p_Bundle)

		if self.m_State ~= s_State then
			self:Make()
		end
	end)
end

---The level keeps the water that it shows.
function LevelWater:Refuse(p_Error)
	m_Logger:Warning(p_Error)
	self.m_State = self.m_Shown and self.m_Shown.state or _Default()
	ReadyObjects:SyncWater()
	self:Push(p_Error)
end

-- ---------------------------------------------------------------------------------------------
-- The running level

---What ProjectLevel.ShowWater takes.
function LevelWater:ForLevel()
	return { name = self.m_Shown.bundle.name, hidesLevel = not self.m_Shown.state.level }
end

function LevelWater:Show(p_State, p_Bundle)
	self.m_Shown = { state = p_State, bundle = p_Bundle }

	local s_Water = self:ForLevel()

	if not ProjectLevel.ShowWater(s_Water) then
		m_Logger:Error('The level has no ' .. s_Water.name)
	end

	NetEvents:BroadcastLocal('LevelWater:Show', s_Water)
	self:Push()
end

function LevelWater:OnClientReady(p_Player)
	if self.m_Shown ~= nil and not BuildTest:IsLevelRunning() then
		NetEvents:SendToLocal('LevelWater:Show', p_Player, self:ForLevel())
	end
end

function LevelWater:OnLevelLoaded()
	self.m_IsLoaded = not BuildTest:IsLevelRunning()

	local s_Resources = ProjectLevel.LevelWater()

	if #s_Resources > 0 then
		self.m_LevelResources = s_Resources
	end

	if not self.m_IsLoaded then
		return
	elseif self.m_Shown ~= nil then
		self:Show(self.m_Shown.state, self.m_Shown.bundle)
	end

	self:MakeUnfinished()
end

---Makes the last change when the level or the scripts loaded again before it was made.
function LevelWater:MakeUnfinished()
	if not EbxEdits.SameValue(self.m_State, self.m_Shown and self.m_Shown.state or _Default()) then
		self:Make()
	end
end

function LevelWater:OnLevelDestroy()
	self.m_IsLoaded = false
	self:DropBuild()
end

---What Rime makes now is not used.
function LevelWater:DropBuild()
	self.m_IsMaking = false
	self.m_BuildNumber = self.m_BuildNumber + 1
end

-- ---------------------------------------------------------------------------------------------
-- The project

function LevelWater:ExportForProject()
	if EbxEdits.SameValue(self.m_State, _Default()) then
		return {}
	end

	local s_Bundles = {}
	local s_Listed = {}

	for _, l_Water in ipairs(self.m_State.waters) do
		local s_Look = _LookOf(l_Water)

		if self.m_Looks[s_Look] ~= nil and not s_Listed[s_Look] then
			s_Listed[s_Look] = true
			table.insert(s_Bundles, self.m_Looks[s_Look])
		end
	end

	local s_IsShown = self.m_Shown ~= nil and self.m_Shown.state == self.m_State

	if s_IsShown then
		table.insert(s_Bundles, self.m_Shown.bundle)
	end

	return { { state = self.m_State, resources = self.m_LevelResources, bundles = s_Bundles,
		shown = s_IsShown and self.m_Shown.bundle.name or nil } }
end

---The water of a project that is about to load. Its files load with the level (StagedBundles:Restore).
function LevelWater:RestoreFromProject(p_Records)
	local s_Record = p_Records[1] or {}

	-- The level before still runs for a while.
	self:DropBuild()
	self.m_State = s_Record.state or _Default()
	self.m_LevelResources = s_Record.resources or {}
	self.m_Shown = nil
	self.m_Looks = {}

	for _, l_Bundle in ipairs(s_Record.bundles or {}) do
		if _HasFiles(l_Bundle) then
			if l_Bundle.name == s_Record.shown then
				self.m_Shown = { state = self.m_State, bundle = l_Bundle }
			else
				self.m_Looks[l_Bundle.name] = l_Bundle
			end
		end
	end

	if self:MissingLook() ~= nil then
		self.m_Shown = nil
	end

	return #p_Records
end

LevelWater = LevelWater()

return LevelWater
