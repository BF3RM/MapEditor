--[[
Bundle Manager: which extra content a level loads with, chosen in MapEditor and saved with the project.

A manifest names content packs (ext/Shared/ContentPacks/<Pack>/, e.g. RealityMod) and extra mounts
(a superbundle and bundles from it, e.g. another level's sub-level). It is applied the way the game
loads its own content: at the level load, in ResourceManager:LoadBundles, on the server and on every
client alike. Nothing is loaded into a running level.

Why at the level load. Loading a bundle into a dynamic compartment at runtime works on the server, but
a client died within two seconds of BeginLoadData (AV in the engine, reproduced with clientOnly both
ways), and mounting a superbundle at runtime freezes a client for 10+ s. Changing the manifest
therefore reloads the level.

How the client knows. A client cannot read the server's settings, but a NetEvent sent on
Player:Authenticated arrives 2-3 s before the client's first LoadBundles (measured on three joins),
and one broadcast at the server's Level:Destroy or Level:LoadResources arrives before the client's
Level:Destroy on a map change. The client VM is not reloaded by a map change, so it keeps the last
manifest it was sent. Each client reports the manifest it actually loaded, and the server compares.

What "applied" means. A level reload on the SAME level and game mode (mapList.runNextRound with only
this level, restartRound -- how Apply and project loads reload) keeps the Game compartment: the
engine skips ResourceManager:LoadBundles for it, so a changed manifest silently loads nothing. VU's
ResourceManager:AlwaysClearGameCompartment(true) makes every level load a full one, and MapEditor keeps
it on (UpdateReloadMode): a kept-resources load also freezes VU's TerrainEditing for that level
(TerrainEdits.lua), and an editor must stay editable after any reload, an admin restartRound included.
The cost on MP_001: ~15 s server / ~33 s client per reload against ~9 s / ~18 s. The client follows the
server's choice (the level setup it receives). And "applied" is
taken from the bundle list the Game compartment's LoadBundles actually carried, not from the manifest:
when a load keeps resources it stays what the previous load really loaded.

The server is authoritative (ext/Server/BundleSync.lua); this file holds what both realms share.
--]]

---@class BundleManager
---@overload fun():BundleManager
BundleManager = class 'BundleManager'

local m_Logger = Logger("BundleManager", true)

local function _Lower(p_Value)
	return type(p_Value) == "string" and p_Value:lower() or nil
end

local function _Available(p_Pack)
	for _, l_Pack in ipairs(ME_CONFIG.CONTENT_PACKS or {}) do
		if l_Pack == p_Pack then
			return true
		end
	end

	return false
end

function BundleManager:__init()
	self.m_Catalog = nil
	-- The manifest the NEXT level load applies (server: its decision; client: the last one received).
	self.m_Manifest = self:Normalize({ packs = ME_CONFIG.DEFAULT_CONTENT_PACKS or {} })
	-- The manifest THIS level load asks for (snapshot at Level:LoadResources, cleared at Level:Destroy).
	self.m_Requested = nil
	-- What the Game compartment actually loaded: m_Requested filtered by the bundle list its
	-- LoadBundles carried. Kept across Level:Destroy: a load that keeps resources loads nothing new.
	self.m_Applied = nil
	-- Primary instances of mounted bundles that carry a registry, captured as they load.
	self.m_MountedPrimaries = {}

	-- why the next level load must be a full one although the manifest did not change (RequestFullReload)
	self.m_ForceFull = nil
	-- whether this level's load went through the Game compartment's LoadBundles (false: it kept resources)
	self.m_GameLoadedThisLevel = false
	self.m_FullReload = nil
	self:UpdateReloadMode()

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Level:RegisterEntityResources', self, self.OnRegisterEntityResources)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('BundleManager:Manifest', self, self.OnManifestReceived)
		Events:Subscribe('Level:Loaded', self, self.OnClientLevelLoaded)
	end
end

---A clean copy: packs MapEditor has (in order, once), mounts with lowercase names, no empty entries.
---@param p_Manifest table|nil
---@return table
function BundleManager:Normalize(p_Manifest)
	p_Manifest = type(p_Manifest) == "table" and p_Manifest or {}
	local s_Out = { packs = {}, mounts = {} }
	if p_Manifest.resolveProject == true then s_Out.resolveProject = true end
	-- Inferred projects load only providers of their dependencies. A manually
	-- selected pack without a list still exposes the entire editing library.
	if type(p_Manifest.packBundles) == 'table' then
		local names = {}
		for _, name in ipairs(p_Manifest.packBundles) do
			if type(name) == 'string' and (name:match('^levels/[%w_]+/[%w_]+$') or name:match('^mapeditor/[%w_]+/[%w_]+$')) then
				table.insert(names, name)
			end
		end
		if #names > 0 then
			table.sort(names)
			s_Out.packBundles = names
		end
	end
	local s_SeenPacks, s_SeenBundles = {}, {}

	for _, l_Pack in ipairs(type(p_Manifest.packs) == "table" and p_Manifest.packs or {}) do
		if type(l_Pack) == "string" and not s_SeenPacks[l_Pack] then
			s_SeenPacks[l_Pack] = true

			if _Available(l_Pack) then
				table.insert(s_Out.packs, l_Pack)
			else
				m_Logger:Warning("Content pack '" .. l_Pack .. "' is not in this MapEditor (ME_CONFIG.CONTENT_PACKS); left out")
			end
		end
	end

	for _, l_Mount in ipairs(type(p_Manifest.mounts) == "table" and p_Manifest.mounts or {}) do
		local s_SuperBundle = type(l_Mount) == "table" and _Lower(l_Mount.superBundle)

		if s_SuperBundle and s_SuperBundle ~= "" then
			local s_Mount = { superBundle = s_SuperBundle, bundles = {} }

			for _, l_Bundle in ipairs(type(l_Mount.bundles) == "table" and l_Mount.bundles or {}) do
				local s_Bundle = _Lower(l_Bundle)

				if s_Bundle and s_Bundle ~= "" and not s_SeenBundles[s_Bundle] then
					s_SeenBundles[s_Bundle] = true
					table.insert(s_Mount.bundles, s_Bundle)
				end
			end

			-- A level's sub-level bundles are deltas on its main bundle (levels/x/x): the main loads first.
			for l_Index, l_Bundle in ipairs(s_Mount.bundles) do
				if l_Bundle == s_SuperBundle and l_Index > 1 then
					table.remove(s_Mount.bundles, l_Index)
					table.insert(s_Mount.bundles, 1, l_Bundle)
					break
				end
			end

			if #s_Mount.bundles > 0 then
				table.insert(s_Out.mounts, s_Mount)
			end
		end
	end

	return s_Out
end

---A canonical one-line form: equal manifests give equal strings (used to compare realms).
---@param p_Manifest table normalized
---@return string
function BundleManager:Encode(p_Manifest)
	local s_Mounts = {}

	for _, l_Mount in ipairs(p_Manifest.mounts) do
		table.insert(s_Mounts, l_Mount.superBundle .. ":" .. table.concat(l_Mount.bundles, ","))
	end

	local scope = p_Manifest.packBundles and ";providers=" .. table.concat(p_Manifest.packBundles, ",") or ""
	return "packs=" .. table.concat(p_Manifest.packs, ",") .. ";mounts=" .. table.concat(s_Mounts, "|") .. scope
end

function BundleManager:IsEmpty(p_Manifest)
	return #p_Manifest.packs == 0 and #p_Manifest.mounts == 0
end

---@param p_Manifest table|nil
---@return boolean changed
function BundleManager:SetManifest(p_Manifest)
	local s_New = self:Normalize(p_Manifest)
	local s_Changed = self:Encode(s_New) ~= self:Encode(self.m_Manifest)
	self.m_Manifest = s_New
	self:UpdateReloadMode()
	return s_Changed
end

---A reload of the same level keeps the Game compartment (no LoadBundles) unless VU is told to clear it:
---ask for that exactly while the next manifest is not what the Game compartment holds (see the header).
function BundleManager:UpdateReloadMode()
	if ResourceManager.AlwaysClearGameCompartment == nil then
		if self.m_FullReload == nil then
			self.m_FullReload = false
			m_Logger:Warning("ResourceManager:AlwaysClearGameCompartment is missing: a reload of the same level keeps its old bundles")
		end

		return
	end

	-- Before the first level load nothing is held; that load is a full one anyway.
	local s_Changed = self.m_Applied ~= nil and self:Encode(self.m_Manifest) ~= self:Encode(self.m_Applied)
	-- Always full (see the header): the bundles may be unchanged and the terrain still must stay editable.
	local s_Full = true

	if s_Full ~= self.m_FullReload then
		self.m_FullReload = s_Full
		ResourceManager:AlwaysClearGameCompartment(s_Full)

		m_Logger:Write("Every level load is a full one (VU's AlwaysClearGameCompartment)")
	end

	if s_Changed then
		m_Logger:Write("The next level load reloads its bundles (" .. self:Encode(self.m_Applied) .. " -> " .. self:Encode(self.m_Manifest) .. ")")
	end
end

---Make the next level load a full one (it reloads the Game compartment) although the bundles do not
---change. A load that keeps resources also freezes VU's TerrainEditing for that level (TerrainEdits.lua).
---@param p_Reason string for the log
function BundleManager:RequestFullReload(p_Reason)
	self.m_ForceFull = p_Reason or "requested"
	self:UpdateReloadMode()
end

---Whether the next level load will be a full one.
function BundleManager:FullReloadPending()
	return self.m_FullReload == true
end

---Whether the current level's load kept the previous level's resources (no Game LoadBundles): a reload of
---the same level and game mode that nothing asked to be full. Only meaningful after Level:LoadResources.
function BundleManager:KeptResources()
	return self.m_Requested ~= nil and not self.m_GameLoadedThisLevel
end

function BundleManager:GetManifest()
	return self.m_Manifest
end

---What the loaded level really loaded (see m_Applied), or nil before the first Game bundle load.
function BundleManager:GetApplied()
	return self.m_Applied
end

---Called with the final Game-compartment bundle list of a level load (ContentPacks:GetBundles).
---@param p_Bundles string[]
---@param p_Substituted table|nil requested bundle (lowercase) -> the clone that loaded in its place
function BundleManager:OnGameBundles(p_Bundles, p_Substituted)
	local s_Requested = self.m_Requested or self.m_Manifest
	local s_Loaded = {}

	for _, l_Bundle in ipairs(p_Bundles) do
		s_Loaded[l_Bundle:lower()] = true
	end

	-- a mount loaded as its terrain-free clone (ContentPacks:RefFor) is still that mount
	for l_Bundle, l_Clone in pairs(p_Substituted or {}) do
		if s_Loaded[l_Clone:lower()] then
			s_Loaded[l_Bundle] = true
		end
	end

	local s_Applied = { packs = {}, mounts = {}, packBundles = s_Requested.packBundles, resolveProject = s_Requested.resolveProject }

	for _, l_Pack in ipairs(s_Requested.packs) do
		table.insert(s_Applied.packs, l_Pack)
	end

	for _, l_Mount in ipairs(s_Requested.mounts) do
		local s_Mount = { superBundle = l_Mount.superBundle, bundles = {} }

		for _, l_Bundle in ipairs(l_Mount.bundles) do
			if s_Loaded[l_Bundle] then
				table.insert(s_Mount.bundles, l_Bundle)
			else
				m_Logger:Warning("Mounted bundle '" .. l_Bundle .. "' is not in the level's bundle list")
			end
		end

		if #s_Mount.bundles > 0 then
			table.insert(s_Applied.mounts, s_Mount)
		end
	end

	self.m_Applied = s_Applied
	self.m_GameLoadedThisLevel = true
	self.m_ForceFull = nil
	m_Logger:Write("Game compartment loaded with " .. self:Encode(s_Applied))
	self:UpdateReloadMode()
end

---The packs this level loads (ContentPacks).
function BundleManager:ActivePackBundles()
	return (self.m_Requested or self.m_Manifest).packBundles
end

function BundleManager:ActivePacks()
	return (self.m_Requested or self.m_Manifest).packs
end

---The mounts as a content-pack config (ContentPacks loads them like any pack's level config).
---@return table
function BundleManager:MountsConfig()
	local s_Manifest = self.m_Requested or self.m_Manifest
	local s_SuperBundles, s_Bundles = {}, {}

	for _, l_Mount in ipairs(s_Manifest.mounts) do
		table.insert(s_SuperBundles, l_Mount.superBundle)

		for _, l_Bundle in ipairs(l_Mount.bundles) do
			table.insert(s_Bundles, l_Bundle)
		end
	end

	return {
		superBundles = s_SuperBundles,
		bundles = { [ResourceCompartment.ResourceCompartment_Game] = s_Bundles },
	}
end

---Every level superbundle and its mountable bundles (generated, ext/Shared/BundleManager/Catalog.lua).
function BundleManager:Catalog()
	if self.m_Catalog == nil then
		local s_Ok, s_Catalog = pcall(require, "__shared/BundleManager/Catalog")
		self.m_Catalog = s_Ok and type(s_Catalog) == "table" and s_Catalog or {}
	end

	return self.m_Catalog
end

function BundleManager:OnLoadResources()
	self.m_Requested = self:Normalize(self.m_Manifest)
	self.m_MountedPrimaries = {}
	-- Level:LoadResources comes before the level's Game LoadBundles, which a kept-resources load skips
	self.m_GameLoadedThisLevel = false

	if not self:IsEmpty(self.m_Requested) then
		m_Logger:Write("Level loads with " .. self:Encode(self.m_Requested))
	end
end

---Capture the primary instance of each mounted bundle: a level or sub-level's own partition is named
---like its bundle, and holds the registry the server needs to replicate what is spawned from it.
function BundleManager:OnPartitionLoaded(p_Partition)
	if self.m_Requested == nil or #self.m_Requested.mounts == 0 then
		return
	end

	local s_Name = p_Partition.name and p_Partition.name:lower()

	for _, l_Mount in ipairs(self.m_Requested.mounts) do
		for _, l_Bundle in ipairs(l_Mount.bundles) do
			if s_Name == l_Bundle then
				table.insert(self.m_MountedPrimaries, p_Partition.primaryInstance)
				return
			end
		end
	end
end

function BundleManager:OnRegisterEntityResources()
	for _, l_Instance in ipairs(self.m_MountedPrimaries) do
		local s_Ok, s_Err = pcall(function()
			local s_Typed = _G[l_Instance.typeInfo.name](l_Instance)

			if s_Typed.registryContainer ~= nil then
				ResourceManager:AddRegistry(s_Typed.registryContainer, ResourceCompartment.ResourceCompartment_Game)
			end
		end)

		if not s_Ok then
			m_Logger:Warning("Registry of a mounted bundle not added: " .. tostring(s_Err))
		end
	end

	self.m_MountedPrimaries = {}
end

function BundleManager:OnLevelDestroy()
	-- m_Manifest is kept: it is what the next level loads with. m_Requested goes, so what loads before
	-- the next Level:LoadResources (the loading screen's UI bundles) follows the next manifest.
	-- m_Applied stays: it is what is loaded until a Game bundle load replaces it.
	self.m_Requested = nil
	self.m_MountedPrimaries = {}
end

-- Client ------------------------------------------------------------------------------------------

function BundleManager:OnManifestReceived(p_Json)
	local s_Ok, s_Manifest = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Manifest) ~= "table" then
		m_Logger:Error("Bad manifest from the server: " .. tostring(p_Json))
		return
	end

	if self:SetManifest(s_Manifest) then
		m_Logger:Write("Next level loads with " .. self:Encode(self.m_Manifest))
	end
end

function BundleManager:OnClientLevelLoaded()
	if self.m_Applied ~= nil then
		NetEvents:SendLocal('BundleManager:Applied', self:Encode(self.m_Applied))
	end
end

BundleManager = BundleManager()

return BundleManager
