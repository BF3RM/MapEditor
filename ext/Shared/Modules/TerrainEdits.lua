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
---AND, the limit everything below is shaped by: a level load that KEEPS the previous level's
---resources -- a reload of the same level and game mode (restartRound, a one-level map list) that
---nothing asked to be full -- freezes TerrainEditing for that level: ApplyHeightEdit, RevertEdit and
---RevertAll return ids / true and change nothing, on the server and the client alike. Any FULL load
---makes it live again: a level or game-mode change, or a same-level reload with the Game compartment
---cleared (BundleManager:RequestFullReload, VU's ResourceManager:AlwaysClearGameCompartment). Across
---every load, full or kept, the engine keeps its edits and re-applies them to the level's terrain: a
---+3 m edit survived full, kept and full reloads on MP_001, and RevertAll on the later live level took
---it out (measured 2026-12-18, server rcon + client e2e: 2 client edits took +3 m and reverted exactly
---on the 4th level of a process). This was long read as "the first level of a process only" (build
---21097, docs/terrain-editing.md) because every later level measured came through a same-level restart
---or was probed at a spot that does not take: on a full load an edit takes on most of a level's terrain
---but not everywhere (MP_003, even as the first level: -200,100 and -400,-400 take, 33,0 and 500,0 do
---not), while after a kept-resources restart no spot takes. Hence a probe of several spots (ProbeLive).
---
---So this realm is LIVE (edits take, revert exactly) or FROZEN (this level kept resources: the terrain
---is what the engine carried into it, and nothing changes it until the next full load). IsLive() says
---which (a probe per level, ProbeLive); before the probe, a level that kept resources is taken to be
---frozen (BundleManager:KeptResources). A frozen realm keeps its layer EQUAL to what the engine holds:
---it refuses new strokes and reverts instead of recording edits that do not exist, so the layer a
---server sends a late joiner is what the server's physics has. The layer follows the engine across a
---load of the same level (the engine re-applies it); a project load puts its layer in BEFORE the level
---goes down (CarryIntoNextLevel) and asks for a full reload, so the project's terrain arrives on a
---level that can still be edited.
---
---So everything the editor does is built from raise/lower "dabs" ({x, z, radius, delta}). A STROKE
---(mouse down to mouse up) is an ordered list of dabs and is the unit of undo, replication and
---saving. Flatten and smooth are brushes that CHOOSE their dabs from sampled heights; once chosen,
---a stroke is just data, so every realm applies exactly the same thing and a revert is exact.
---
---FOREIGN TERRAINS. A level that loads another level's terrain asset (a content pack such as
---RealityMod, or RMBundles, mounts 2-4 whole other levels for their assets) has their visual terrains
---cancelled in a VisualTerrain:Load hook, or the 32-bit client runs out of memory loading them (DXVK
---allocation failure, measured with the cancel off). A cancelled load hands the engine VU's 12-byte
---placeholder, and VU's TerrainEditManager adds every visual terrain the renderer prepares, that
---placeholder included, to the list each edit walks until the level ends. Any ApplyHeightEdit,
---RevertEdit or RevertAll then reads past it and kills the client (page fault at vu-core+0x223580):
---one edit on XP1_004 with the RealityMod pack killed a client that had been in for 13 minutes,
---within 10 s. So this realm watches every terrain name a level asks for (OnTerrainLoad, highest
---priority, before anything cancels one) and, when one belongs to another level, makes NO
---TerrainEditing call on that level: no probe, no strokes, no revert. The server does the same so
---its physics never holds ground the clients cannot show. IsFrozen() is true and FrozenError() says
---why. This lifts when the pack stops mounting whole levels (a bundle that references only the
---assets it uses from the player's own game files loads no foreign terrain).
---
---Another level's OBJECTS crash it too, with no terrain of theirs loaded: VU client build 21097's
---TerrainEditing:ApplyHeightEdit dies inside the call (exit 5, a lua_gettop on a garbage state from
---vu-core.dll) on XP1_004 with MP_013's main bundle loaded as a terrain-free clone, and takes three
---edits at the same spot without it (a minimal mod, no MapEditor: 2026-12-18). And so does content
---from no level at all: one references-only bundle of vehicle blueprints (no terrain, no level folder)
---on XP1_004 killed the client at its first edit in 2 of 3 runs (2026-12-19, VeniceUnleashed#945). So
---ANY bundle a mod adds to the level's compartments (ContentPacks reports its own, original or clone;
---OnLoadBundlesLast sees every other mod's) turns edits off the same way. The one exception is
---MapEditor's own shell bundle (ShellPool), loaded on every level the terrain e2e has ever edited.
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

-- Seconds after Level:Loaded before this realm probes whether live edits take (TerrainEdits:ProbeLive)
local PROBE_DELAY = 1.0

local function Round(p_Value, p_Step)
	return math.floor(p_Value / p_Step + 0.5) * p_Step
end

function TerrainEdits:__init()
	m_Logger:Write("Initializing TerrainEdits")
	-- the terrains the level being loaded asked for that belong to another level (see the header)
	self.m_ForeignTerrains = {}
	self.m_ForeignContent = nil   -- the first bundle from another level's folder this level loads
	self.m_LoadingLevel = nil
	self:ResetVars()

	-- An extension reload drops this Lua state but not the engine's edits, which would then be
	-- applied twice (orphans plus the re-sent layer). Start from a clean terrain.
	self:RevertEngine()

	-- per process, never reset: how many levels this process has loaded (for the log)
	self.m_LevelLoads = 0
	-- the level the layer's strokes were made on: a load of another level drops the layer
	self.m_LayerLevel = nil
	-- does an edit change this realm's terrain on the current level: nil = not probed yet
	self.m_Live = nil
	self.m_ProbeIn = nil
	-- set by CarryIntoNextLevel: the next Level:Destroy keeps the layer for the engine to carry over
	self.m_Carry = false
	-- strokes refused because this realm is frozen (a count for the status line)
	self.m_Refused = 0

	-- highest priority, so this sees a terrain before a hook that cancels it (RMBundles: 999)
	Hooks:Install('Terrain:Load', 65535, self, self.OnTerrainLoad)
	Hooks:Install('VisualTerrain:Load', 65535, self, self.OnTerrainLoad)
	-- The bundle list as the engine asked for it (first) and as it is loaded (last, after every mod's
	-- hook): another level's bundle added by ANY mod (MapEditor's content packs, RMBundles, ...) turns
	-- terrain editing off, not only the ones MapEditor added itself.
	Hooks:Install('ResourceManager:LoadBundles', 65535, self, self.OnLoadBundlesFirst)
	Hooks:Install('ResourceManager:LoadBundles', 1, self, self.OnLoadBundlesLast)
	Events:Subscribe('Level:LoadResources', self, self.OnLevelLoadResources)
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

---"levels/xp1_004/" for "Levels/XP1_004/XP1_004" (the folder a level's own assets live in), or nil.
function TerrainEdits.LevelFolder(p_LevelName)
	if type(p_LevelName) ~= 'string' or p_LevelName == '' then
		return nil
	end

	local s_Folder = p_LevelName:lower():match('^(levels/[^/]+/)')
	return s_Folder
end

---true when p_TerrainName belongs to another level than p_LevelName ("Levels/MP_012/..." on XP1_004).
function TerrainEdits.IsForeignTerrain(p_TerrainName, p_LevelName)
	local s_Folder = TerrainEdits.LevelFolder(p_LevelName)

	if s_Folder == nil or type(p_TerrainName) ~= 'string' then
		return false
	end

	-- A level's own terrain sits in a folder that STARTS with the level's folder name: XP4_Parl's is
	-- under levels/xp4_parliament/.
	local s_Name = p_TerrainName:lower()
	local s_Prefix = s_Folder:sub(1, -2)
	return s_Name:match('^levels/') ~= nil and s_Name:sub(1, #s_Prefix) ~= s_Prefix
end

function TerrainEdits:OnLevelLoadResources(p_LevelName)
	self.m_ForeignTerrains = {}
	self.m_ForeignContent = nil
	self.m_EngineFolders = nil
	self.m_LoadingLevel = p_LevelName

	-- The engine re-applies its edits to the same level's terrain on every load; another level's
	-- terrain does not show them (measured at the stroke's spot), so the layer does not follow there.
	if self.m_LayerLevel ~= nil and tostring(p_LevelName):lower() ~= self.m_LayerLevel and not self.m_Carry then
		if #self.m_Order > 0 then
			m_Logger:Write("Loading another level: dropped the " .. #self.m_Order .. " terrain stroke(s) made on " ..
				self.m_LayerLevel)
		end

		self:ResetVars()
	end

	self.m_Carry = false
	self.m_LayerLevel = nil
end

---Terrain:Load / VisualTerrain:Load: records, never changes what loads.
function TerrainEdits:OnTerrainLoad(p_Hook, p_TerrainName)
	local s_Level = self.m_LoadingLevel or SharedUtils:GetLevelName()

	if TerrainEdits.IsForeignTerrain(p_TerrainName, s_Level) then
		local s_Name = tostring(p_TerrainName)

		for _, l_Name in ipairs(self.m_ForeignTerrains) do
			if l_Name == s_Name then
				return
			end
		end

		table.insert(self.m_ForeignTerrains, s_Name)
		m_Logger:Warning("Level " .. tostring(s_Level) .. " loads another level's terrain (" .. s_Name .. "): terrain " ..
			"editing is off on this level (VU's TerrainEditing crashes the game with a foreign terrain loaded)")
	end
end

---true when the current level loaded another level's terrain: no TerrainEditing call is safe.
function TerrainEdits:HasForeignTerrain()
	return #self.m_ForeignTerrains > 0
end

---This level's bundles include one a mod added: another level's, a clone, or any other (see the header).
function TerrainEdits:OnForeignContent(p_Bundle)
	if self.m_ForeignContent == nil then
		self.m_ForeignContent = tostring(p_Bundle)
		m_Logger:Warning("Level loads content a mod adds (" .. self.m_ForeignContent .. "): terrain editing is off " ..
			"on this level (VU's TerrainEditing crashes the client with it loaded, VeniceUnleashed#945)")
	end
end

local function LevelFolder(p_Bundle)
	return tostring(p_Bundle):lower():match('^levels/([^/]+)/')
end

-- MapEditor's own bundle (ShellPool): on every level the terrain e2e has edited, so not foreign content.
local s_ShellsOk, s_Shells = pcall(require, '__shared/ShellManifest')
local OWN_BUNDLE = s_ShellsOk and type(s_Shells) == 'table' and type(s_Shells.bundle) == 'string' and s_Shells.bundle:lower() or nil

---The bundles the engine itself asked for in this call (the level's own), and their level folders.
function TerrainEdits:OnLoadBundlesFirst(p_Hook, p_Bundles, p_Compartment)
	-- per level (reset in OnLevelLoadResources): the level loads its compartments in several calls
	self.m_EngineFolders = self.m_EngineFolders or {}
	-- per call: OnLoadBundlesLast of the same call compares against it
	self.m_EngineBundles = {}
	local s_Level = LevelFolder(self.m_LoadingLevel or SharedUtils:GetLevelName() or '')

	if s_Level ~= nil then
		self.m_EngineFolders[s_Level] = true
	end

	for _, l_Bundle in ipairs(p_Bundles) do
		local s_Folder = LevelFolder(l_Bundle)
		self.m_EngineBundles[tostring(l_Bundle):lower()] = true

		if s_Folder ~= nil then
			self.m_EngineFolders[s_Folder] = true
		end
	end
end

---The list as it is loaded, after every mod's hook: a bundle the engine did not ask for is content a mod added
---(another level's, or none's: see the header), except MapEditor's own shells and the loading screens' UI.
function TerrainEdits:OnLoadBundlesLast(p_Hook, p_Bundles, p_Compartment)
	local s_Engine = self.m_EngineBundles or {}
	self.m_EngineBundles = nil

	if p_Compartment == ResourceCompartment.ResourceCompartment_Frontend then
		return
	end

	for _, l_Bundle in ipairs(p_Bundles) do
		local s_Name = tostring(l_Bundle):lower()

		if not s_Engine[s_Name] and s_Name ~= OWN_BUNDLE then
			self:OnForeignContent(l_Bundle)
			break
		end
	end
end

---true when no TerrainEditing call is safe on this level: another level's terrain or objects are loaded.
function TerrainEdits:HasForeignContent()
	return self:HasForeignTerrain() or self.m_ForeignContent ~= nil
end

function TerrainEdits:RevertEngine()
	if self:IsAvailable() and not self:HasForeignContent() then
		pcall(function() TerrainEditing:RevertAll() end)
	end
end

--- The layer stays with the engine: VU re-applies its edits to the same level's terrain on the next
--- load, full or kept (see the header), so the bookkeeping must stay equal to that. The next level's
--- Level:LoadResources drops it when that is ANOTHER level (its terrain does not show them), unless a
--- project load asked for it to be carried there (CarryIntoNextLevel).
---
--- No engine call here. RevertAll during Level:Destroy makes the dying level's heightfield write its
--- saved tile baselines back while it is being torn down, and the process then dies ~5-17 s into the
--- NEXT level's load (read fault in lua.dll as VU unloads the mods; no log line, no minidump). Bisected
--- on XP1_002 -> XP1_001: strokes without that revert survive, strokes with it die. The edits left in
--- the engine did not show on the other map (measured at the stroke's spot).
function TerrainEdits:OnLevelDestroy()
	local s_Count = #self.m_Order
	self.m_Live = nil
	self.m_ProbeIn = nil

	for l_Id in pairs(self.m_Previews) do
		self:DropPreview(l_Id)
	end

	self.m_LayerLevel = (SharedUtils:GetLevelName() or ''):lower()

	if s_Count > 0 then
		m_Logger:Write("Level destroyed: " .. s_Count .. " terrain stroke(s) stay with the engine for the next load" ..
			(self.m_Carry and " (a project load carries them)" or " of this level"))
	end
end

function TerrainEdits:OnLevelLoaded()
	self.m_LevelLoads = self.m_LevelLoads + 1

	-- Only the server probes by itself. VU's TerrainEditing paints the heightfield inside the Lua call
	-- while the client's render job reads it and terrain is still streaming in; a client that joined
	-- with other levels' terrain loaded (a content pack) died ~50 s after this probe, 2 of 2, and lived
	-- with it off. The client probes when terrain editing is first used (RequestProbe), long after the
	-- load. The server has no render job.
	if not SharedUtils:IsClientModule() then
		self.m_ProbeIn = PROBE_DELAY
	end
end

---Probe on the next frame if this level has not been probed yet (client: on first use of the brush).
function TerrainEdits:RequestProbe()
	if self.m_Live == nil and self.m_ProbeIn == nil then
		self.m_ProbeIn = 0
	end
end

---A project load: make p_Strokes this realm's layer NOW, on the level that is about to go, and keep
---it through the coming Level:Destroy so the engine re-applies it to the next level (the only way a
---layer reaches a level after the first, see the header). Returns SetLayer's counts.
function TerrainEdits:CarryIntoNextLevel(p_Strokes)
	local s_Applied, s_Reverted, s_Failed = self:SetLayer(p_Strokes)
	self.m_Carry = true

	return s_Applied, s_Reverted, s_Failed
end

---true / false: whether an edit changes this realm's terrain on the current level; nil: not known yet.
function TerrainEdits:IsLive()
	return self.m_Live
end

---true when this realm's terrain can no longer change on this level (see the header). Before this
---level's probe has run (its first second), a level whose load kept resources is taken to be frozen.
function TerrainEdits:IsFrozen()
	if self:HasForeignContent() then
		return true
	end

	if self.m_Live ~= nil then
		return self.m_Live == false
	end

	-- not probed yet: a load that kept resources is frozen (see the header)
	return BundleManager ~= nil and BundleManager:KeptResources() or false
end

---The realm's terrain state for status lines: { live, levelLoads, count, refused }
function TerrainEdits:Status()
	return { live = self.m_Live, frozen = self:IsFrozen(), levelLoads = self.m_LevelLoads, count = #self.m_Order,
		refused = self.m_Refused, foreignTerrain = self.m_ForeignTerrains[1], foreignContent = self.m_ForeignContent }
end

local FROZEN_ERROR = 'terrain edits cannot take effect on this level: it was reloaded keeping its resources, and ' ..
	'VU\'s TerrainEditing does not change a level loaded that way. Loading the project again reloads it fully'

function TerrainEdits:FrozenError()
	if self:HasForeignTerrain() then
		return 'terrain edits are off on this level: it loads another level\'s terrain (' .. self.m_ForeignTerrains[1] ..
			'), and VU\'s TerrainEditing crashes the game when one is loaded'
	end

	if self.m_ForeignContent ~= nil then
		return 'terrain edits are off on this level: it loads content a mod adds (' .. self.m_ForeignContent ..
			'), and VU\'s TerrainEditing crashes the client with it loaded (VeniceUnleashed#945)'
	end

	return FROZEN_ERROR
end

---One small edit at open terrain near the level's centre, measured and taken back out in the same
---frame (nothing is drawn in between).
function TerrainEdits:ProbeLive()
	if not self:IsAvailable() or self:HasForeignContent() then
		return false
	end

	-- Several spots: on a full load an edit takes on most of a level's terrain but not everywhere (MP_003:
	-- it took at -200,100 and -400,-400 and not at 33,0, 100,-300 or 500,0), so one spot cannot tell a
	-- frozen level (no spot takes: a load that kept resources) from such a patch. Spread over the rings,
	-- live as soon as one takes.
	local s_Tried, s_LastX, s_LastZ = 0, nil, nil

	for l_Ring = 0, 30, 3 do
		local s_Steps = math.max(1, l_Ring * 2)

		for k = 0, s_Steps - 1 do
			local a = 2 * math.pi * k / s_Steps
			local x, z = l_Ring * 33 * math.cos(a), l_Ring * 33 * math.sin(a)
			local s_Before, s_Kind = TerrainEdits.SampleHeight(x, z)

			if s_Kind == 'terrain' then
				local s_Id = TerrainEditing:ApplyHeightEdit(x, z, 10, 1)
				local s_After = TerrainEdits.SampleHeight(x, z)

				if s_Id ~= nil and s_Id >= 0 then
					TerrainEditing:RevertEdit(s_Id)
				end

				if s_After ~= nil and math.abs(s_After - s_Before) > 0.3 then
					return true, x, z
				end

				s_Tried, s_LastX, s_LastZ = s_Tried + 1, x, z

				if s_Tried >= 12 then
					return false, s_LastX, s_LastZ
				end

				break   -- one spot per ring: spread out
			end
		end
	end

	if s_Tried > 0 then
		return false, s_LastX, s_LastZ
	end

	return nil
end

function TerrainEdits:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass ~= UpdatePass.UpdatePass_PreSim or self.m_ProbeIn == nil then
		return
	end

	self.m_ProbeIn = self.m_ProbeIn - p_Delta

	if self.m_ProbeIn > 0 then
		return
	end

	self.m_ProbeIn = nil
	local s_Live, x, z = self:ProbeLive()
	self.m_Live = s_Live

	if s_Live == false and x == nil then   -- not probed: no TerrainEditing, or another level's terrain is loaded
		m_Logger:Warning(self:HasForeignContent() and self:FrozenError()
			or "Terrain edits are off on this level: VU's TerrainEditing is not available")
	elseif s_Live == false then
		m_Logger:Warning(string.format("Terrain edits do not take on this level (level %d of this process, probed at " ..
			"%.0f, %.0f; its load kept resources: %s). %d stroke(s) in effect are the ones the engine carried in.",
			self.m_LevelLoads, x, z, tostring(BundleManager:KeptResources()), #self.m_Order))
	else
		m_Logger:Write("Terrain edits live on this level (level " .. self.m_LevelLoads .. " of this process): " ..
			tostring(s_Live))
	end

	if self.OnLiveChanged ~= nil then
		self.OnLiveChanged(s_Live)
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
	if self:HasForeignContent() then
		return nil, self:FrozenError()
	end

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

	if self:HasForeignContent() then   -- no engine call (see the header); nothing was applied here anyway
		return #p_Ids
	end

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

	if self:IsFrozen() then
		-- ApplyHeightEdit would return ids and change nothing: do not record an edit that does not exist.
		self:DropPreview(s_Stroke.id)
		self.m_Refused = self.m_Refused + 1
		return false, self:FrozenError(), 'frozen'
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

	if self:IsFrozen() then
		-- RevertEdit would say true and leave the stroke in the terrain.
		self.m_Refused = self.m_Refused + 1
		return false, self:FrozenError(), 'frozen'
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

	if self:IsFrozen() then
		-- Count what would have to change; change nothing (the engine would not).
		if not self:SameLayer(p_Strokes) then
			s_Failed = 1
			m_Logger:Warning("SetLayer: this realm's terrain is frozen (" .. self:FrozenError() .. "); it keeps its " ..
				#self.m_Order .. " stroke(s) instead of the " .. #(p_Strokes or {}) .. " asked for")
		end

		return 0, 0, s_Failed
	end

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

---Apply one preview dab of a stroke that is being painted.
---@return boolean
function TerrainEdits:PreviewDab(p_StrokeId, p_X, p_Z, p_R, p_D)
	if not self:IsAvailable() or p_D == 0 or self:IsFrozen() then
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
