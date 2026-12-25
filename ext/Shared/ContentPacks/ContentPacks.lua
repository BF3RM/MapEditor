--[[
Content packs: the extra bundles, superbundles and registries a family of levels needs, loaded by
MapEditor itself so nobody has to install or configure a separate bundle-loader mod.

A pack is a folder under ext/Shared/ContentPacks/<Pack>/ holding Common.lua (every level),
Levels/<Level>.lua, Levels/<Level>/<GameMode>.lua and GameModes/<GameMode>.lua, in the format of
BF3RM/RMBundleLoader (MIT, (c) 2023 Flash_Hit a/k/a Bree_Arnold), whose loading logic this ports.
The RealityMod pack is copied from RMBundleLoader by tools/content_packs/sync_realitymod.sh.

Refs.lua maps catalog-backed bundles to terrain-free references. build_refs.py generates both locally;
without them every bundle comes from its native superbundle. Bundles
with embedded streaming assets stay in their native superbundles, with foreign visual terrains
filtered by OnVisualTerrainLoad.

Which packs a level loads is the project's choice (BundleManager: its manifest names the packs and
any extra mounts; the server sends it to every client before their level load). Within a pack, client
and server pick the same entries from nothing but the level and game mode.
--]]

---@class ContentPacks
---@overload fun():ContentPacks
ContentPacks = class 'ContentPacks'

local m_Logger = Logger("ContentPacks", false)

local UiBundleTypes = { Unknown = 0, Loading = 1, Playing = 2, PreEndOfRound = 3, EndOfRound = 4 }

local function _Require(p_Path)
	local s_Ok, s_Config = pcall(require, p_Path)
	return s_Ok and type(s_Config) == "table" and s_Config or {}
end

local function _Contains(p_Bundles, p_Bundle)
	p_Bundle = p_Bundle:lower()

	for _, l_Bundle in ipairs(p_Bundles) do
		if l_Bundle:lower() == p_Bundle then
			return true
		end
	end

	return false
end

---"levels/mp_001/" for "Levels/MP_001/MP_001", or nil.
local function _LevelFolder(p_Name)
	if type(p_Name) ~= "string" then
		return nil
	end

	return p_Name:lower():match("^(levels/[^/]+/)")
end

function ContentPacks:__init()
	self.m_DestructionMounted = {}
	self.m_Destruction = _Require('__shared/DestructionContent')
	self.m_Projects = _Require('__shared/ProjectContent')
	self.m_Packs = ME_CONFIG.CONTENT_PACKS or {}
	self.m_LayoutModes = {}
	self.m_PackModes = {}
	self.m_RuntimePaths = {}
	Events:Subscribe("CLL:MapGameModePaths", self, self.OnMapGameModePaths)
	self.m_Common = {}
	self.m_Active = {}             -- level, level+mode and mode configs of every pack, for this level
	self.m_CommonMounted = {}
	self.m_Refs = {}               -- pack -> Refs.lua: { superBundle, bundles = { [bundle] = clone } }
	self.m_RefsMounted = {}
	self.m_LevelSuperBundles = {}  -- mounted for this level only; unmounted at Level:Destroy

	for _, l_Pack in ipairs(self.m_Packs) do
		local s_Modes = _Require(string.format("__shared/ContentPacks/%s/Modes", l_Pack))
		if s_Modes.preferred then
			table.insert(self.m_PackModes, s_Modes)
		end
		for l_Key, l_Mode in pairs(s_Modes) do
			if l_Key ~= "preferred" then
				local s_Previous = self.m_LayoutModes[l_Key]
				if s_Previous == nil or s_Previous == l_Mode then
					self.m_LayoutModes[l_Key] = l_Mode
				else
					self.m_LayoutModes[l_Key] = false -- conflicting packs cannot share a layout
				end
			end
		end
		self.m_Common[l_Pack] = _Require(string.format("__shared/ContentPacks/%s/Common", l_Pack))
		self.m_Refs[l_Pack] = _Require(string.format("__shared/ContentPacks/%s/Refs", l_Pack))
	end

	-- Only the VISUAL terrain of another level is dropped. Cancelling Terrain:Load makes VU hand the
	-- engine a placeholder in place of the TerrainStreamingTree, and VU's terrain editing
	-- (TerrainEditing:ApplyHeightEdit) then walks a heightfield that does not exist and takes the
	-- client down. A streaming tree whose level world is never created is only data.
	Hooks:Install("VisualTerrain:Load", 999, self, self.OnVisualTerrainLoad)
	Hooks:Install("EntityFactory:CreateFromBlueprint", 999, self, self.OnEntityCreateFromBlueprint)
	Events:Subscribe("Level:RegisterEntityResources", self, self.OnRegisterEntityResources)
	Events:Subscribe("Level:Destroy", self, self.OnLevelDestroy)
end

---Every config that applies right now: each active pack's Common first, then its level, level+mode and
---mode configs -- the order RMBundleLoader uses -- then the project's mounts.
function ContentPacks:Configs()
	local s_Providers = BundleManager:ActivePackBundles()
	if s_Providers and self.m_Providers == s_Providers then return self.m_ScopedConfigs end
	local s_Configs = {}

	for _, l_Pack in ipairs(BundleManager:ActivePacks()) do
		s_Configs[#s_Configs + 1] = self.m_Common[l_Pack] or {}

		for _, l_Config in ipairs(self.m_Active[l_Pack] or {}) do
			s_Configs[#s_Configs + 1] = l_Config
		end
	end

	if s_Providers then
		-- Keep the pack's compartment assignments, ordering and chunk mounts.
		-- Never mutate shared configs, which are cached across level changes.
		for i, config in ipairs(s_Configs) do
			local scoped = {}
			for key, value in pairs(config) do scoped[key] = value end
			for _, key in ipairs({'bundles', 'registries'}) do
				scoped[key] = {}
				for compartment, names in pairs(config[key] or {}) do
					local selected = {}
					for _, name in ipairs(names) do
						if _Contains(s_Providers, name) then table.insert(selected, name) end
					end
					scoped[key][compartment] = selected
				end
			end
			s_Configs[i] = scoped
		end
	end

	-- The project's own mounts (Bundle Manager) last, like one more level config.
	s_Configs[#s_Configs + 1] = BundleManager:MountsConfig()

	self.m_Providers = s_Providers
	self.m_ScopedConfigs = s_Configs
	return s_Configs
end

local function _PackConfigs(l_Pack, s_LevelPath, s_Level, s_GameMode)
	local s_Root = "__shared/ContentPacks/" .. l_Pack
	local s_LevelConfig = _Require(string.format("%s/Levels/%s", s_Root, s_Level))
	local s_LevelModeConfig = _Require(string.format("%s/Levels/%s/%s", s_Root, s_Level, s_GameMode))
	local s_ModeConfig = _Require(string.format("%s/GameModes/%s", s_Root, s_GameMode))

	for _, l_Pattern in ipairs(s_ModeConfig.exceptionLevelList or {}) do
		if s_LevelPath:match(l_Pattern) then
			s_ModeConfig = {}
			break
		end
	end

	for _, l_Pattern in ipairs(s_LevelConfig.exceptionGameModeList or {}) do
		if s_GameMode:match(l_Pattern) then
			s_LevelConfig = {}
			break
		end
	end

	return { s_LevelConfig, s_LevelModeConfig, s_ModeConfig }
end

-- Gameplay variants can share a single authored layout. Scope each alias to its level.
function ContentPacks:LayoutMode(p_Map, p_Mode)
	local s_Level = (p_Map or ''):gsub('.*/', ''):lower()
	return (self.m_LayoutModes or {})[s_Level .. '/' .. (p_Mode or ''):lower()] or p_Mode
end

-- CustomLevelLoader providers publish their installed map/mode pairs. A layout
-- may be exported for more modes than the current gameplay mod implements.
function ContentPacks:OnMapGameModePaths(p_Paths)
	local s_Paths = {}
	for l_Path in pairs(p_Paths) do
		s_Paths[l_Path:lower()] = true
	end
	self.m_RuntimePaths = s_Paths
end

function ContentPacks:RuntimeMode(p_Map, p_Layout, p_Current, p_CurrentMap)
	local s_Level = p_Map:gsub('.*/', ''):lower()
	local s_Source = (p_CurrentMap or ''):gsub('.*/', ''):lower()
	local s_Current = (p_Current or ''):lower()
	-- Extensions may reload after Level:Loaded, before we have a current
	-- map or mode. Registered destination paths still constrain this load.
	local s_Live = next(self.m_RuntimePaths) ~= nil
	if p_Current and self:LayoutMode(p_Map, p_Current) == p_Layout and
		(not s_Live or self.m_RuntimePaths[s_Level .. '_' .. s_Current]) then
		return p_Current
	end

	local s_Selected, s_KnownLayout
	for _, l_Modes in ipairs(self.m_PackModes) do
		local s_Choices = (s_Live or l_Modes[s_Source .. '/' .. s_Current]) and l_Modes.preferred[s_Level .. '/' .. p_Layout:lower()]
		if s_Choices then s_KnownLayout = true end
		for _, l_Mode in ipairs(s_Choices or {}) do
			if self:LayoutMode(p_Map, l_Mode) == p_Layout and
				(not s_Live or self.m_RuntimePaths[s_Level .. '_' .. l_Mode:lower()]) then
				if s_Selected and s_Selected ~= l_Mode then return nil end
				s_Selected = l_Mode
				break
			end
		end
	end
	if s_Live and s_KnownLayout and not s_Selected then return nil end
	return s_Selected or p_Layout
end

-- Server only. Match declared dependencies and exact Rime partition membership.
function ContentPacks:InferManifest(p_Header, p_Data)
	local s_Path = p_Header.mapName or ''
	local s_Level = s_Path:gsub('.*/', '')
	local s_Mode = self:LayoutMode(s_Level, p_Header.gameModeName) or ''
	if not s_Level:match('^[%w_]+$') or not s_Mode:match('^[%w_]*$') then return nil end
	local s_Folder = 'levels/' .. s_Level:lower() .. '/'
	local s_Native = { [s_Folder .. s_Level:lower()] = true }
	local s_Key = s_Level:lower() .. '/' .. s_Mode:lower()
	local s_Project = (self.m_Projects.levels or {})[s_Key]
	local s_Wanted = {}
	for l_Key, l_Value in pairs(p_Header.requiredBundles or {}) do
		local s_Name = type(l_Key) == 'number' and l_Value or l_Key
		if l_Value and _LevelFolder(s_Name) then
			if _LevelFolder(s_Name) == s_Folder then
				s_Native[s_Name:lower()] = true
			else
				s_Wanted[s_Name:lower()] = true
			end
		end
	end
	-- What the level itself or the mapper's own mounts already bring needs no other provider.
	local s_Mounted = {}
	for _, l_Mount in ipairs((p_Header.bundleManifest or {}).mounts or {}) do
		for _, l_Bundle in ipairs(l_Mount.bundles or {}) do s_Mounted[l_Bundle:lower()] = true end
	end
	local s_Index = _Require('BlueprintBundles')
	if not next(s_Index) and #self.m_Packs > 0 then
		m_Logger:Warning('Missing server blueprint index. Run tools/content_packs/prepare_editor.py before staging.')
	end
	for _, l_Record in ipairs(p_Data or {}) do
		local s_Ref = l_Record.blueprintCtrRef
		if l_Record.origin == GameObjectOriginType.Custom and not l_Record.isDeleted and s_Ref and s_Ref.name then
			local s_Owners = s_Index[s_Ref.name:lower()] or {}
			local s_Loaded, s_InMount = false, false
			for _, l_Name in ipairs(s_Owners) do
				s_Loaded = s_Loaded or s_Native[l_Name] or false
				s_InMount = s_InMount or s_Mounted[l_Name] or false
			end
			if not s_Loaded then
				for _, l_Name in ipairs(s_Owners) do s_Wanted[l_Name] = true end
			end
			-- An object the prepared bundle lacks replaces it with whole levels, which can fill the client's
			-- 32-bit address space. Only do that for content which would otherwise be missing.
			if s_Project and not s_Project.roots[tostring(s_Ref.partitionGuid):lower()]
				and #s_Owners > 0 and not s_Loaded and not s_InMount then
				s_Project = nil
			end
		end
	end
	local s_Packs, s_Providers, s_Declared = {}, {}, {}
	for _, l_Pack in ipairs(self.m_Packs) do
		local s_Configs = _PackConfigs(l_Pack, s_Path, s_Level, s_Mode)
		table.insert(s_Configs, self.m_Common[l_Pack])
		local s_Match = false
		for _, l_Config in ipairs(s_Configs) do
			for _, l_Bundles in pairs(l_Config.bundles or {}) do
				for _, l_Name in ipairs(l_Bundles) do
					s_Declared[l_Name:lower()] = true
					if s_Wanted[l_Name:lower()] then
						s_Match = true
						s_Providers[l_Name:lower()] = true
					end
				end
			end
		end
		if s_Match then table.insert(s_Packs, l_Pack) end
	end
	if #s_Packs == 0 then return nil end
	-- Prepared projects carry their complete dependency graph in one bundle.
	if s_Project and s_Project.bundle == '' then return { packs = {}, resolveProject = true } end
	if s_Project then return { packs = s_Packs, packBundles = { s_Project.bundle }, resolveProject = true } end
	-- Sub-worlds reference their parent level. Resolve it through the game's
	-- bundle catalog, then intersect with the pack at load time.
	local s_Names = {}
	for l_Main, l_Bundles in pairs(BundleManager:Catalog()) do
		for _, l_Bundle in ipairs(l_Bundles) do
			if s_Declared[l_Main] and s_Providers[l_Bundle] then
				s_Providers[l_Main] = true
				break
			end
		end
	end
	for l_Name in pairs(s_Providers) do table.insert(s_Names, l_Name) end
	table.sort(s_Names)
	return { packs = s_Packs, packBundles = s_Names }
end

function ContentPacks:UpdateConfig()
	local s_LevelPath = SharedUtils:GetLevelName() or ""
	local s_Level = s_LevelPath:gsub(".*/", "")
	local s_GameMode = SharedUtils:GetCurrentGameMode() or ""

	self.m_Providers, self.m_ScopedConfigs = nil, nil
	self.m_Active = {}
	self.m_Project = nil
	local s_Project = (self.m_Projects.levels or {})[s_Level:lower() .. '/' .. self:LayoutMode(s_Level, s_GameMode):lower()]
	if s_Project and _Contains(BundleManager:ActivePackBundles() or {}, s_Project.bundle) then
		self.m_Project = s_Project
		return
	end

	for _, l_Pack in ipairs(BundleManager:ActivePacks()) do
		self.m_Active[l_Pack] = _PackConfigs(l_Pack, s_LevelPath, s_Level, s_GameMode)
	end
end

function ContentPacks:MountSuperBundles()
	for _, l_Pack in ipairs(BundleManager:ActivePacks()) do
		-- Common superbundles stay mounted for the whole session.
		if not self.m_CommonMounted[l_Pack] then
			for _, l_SuperBundle in ipairs((self.m_Common[l_Pack] or {}).superBundles or {}) do
				ResourceManager:MountSuperBundle(l_SuperBundle)
			end

			self.m_CommonMounted[l_Pack] = true
		end

		for _, l_Config in ipairs(self.m_Active[l_Pack] or {}) do
			for _, l_SuperBundle in ipairs(l_Config.superBundles or {}) do
				ResourceManager:MountSuperBundle(l_SuperBundle)
				self.m_LevelSuperBundles[#self.m_LevelSuperBundles + 1] = l_SuperBundle
			end
		end
	end
end

-- Manual mounts are independent of the prepared project slice.
function ContentPacks:MountProjectSuperBundles()
	for _, l_SuperBundle in ipairs(BundleManager:MountsConfig().superBundles) do
		ResourceManager:MountSuperBundle(l_SuperBundle)
		self.m_LevelSuperBundles[#self.m_LevelSuperBundles + 1] = l_SuperBundle
	end
end

local function _UiBundleType(p_Bundles)
	for _, l_Bundle in ipairs(p_Bundles) do
		if l_Bundle:match("UiLoading") then return UiBundleTypes.Loading end
		if l_Bundle:match("UiPlaying") then return UiBundleTypes.Playing end
		if l_Bundle:match("UiPreEndOfRound") then return UiBundleTypes.PreEndOfRound end
		if l_Bundle:match("UiEndOfRound") then return UiBundleTypes.EndOfRound end
	end

	return UiBundleTypes.Unknown
end

---The destruction physics a level load gets from its own bundles and from sources that have no prepared copy
---(DestructionContent.lua: expansion levels, whose copies are big and built on request).
---A second copy of a Havok destruction resource crashes the server while it creates the building, so such a
---source loads only when nothing before it brought the same resource. Base game sources come second: they
---always have a copy without the shared resources.
---@param p_Own string[]
---@param p_Sources string[] in load order
---@return table<string, boolean> physics, table<string, string> refused source -> the expansion level to prepare
function ContentPacks:ClaimPhysics(p_Own, p_Sources)
	local s_Index = self.m_Destruction.bundles or {}
	local s_Physics, s_Refused, s_Seen = {}, {}, {}

	for _, l_Name in ipairs(p_Own) do
		local s_Entry = s_Index[l_Name:lower()]
		s_Seen[l_Name:lower()] = true
		for _, l_Key in ipairs(s_Entry and s_Entry.physics or {}) do s_Physics[l_Key] = true end
	end

	for _, l_Name in ipairs(p_Sources) do
		l_Name = l_Name:lower()
		local s_Entry = s_Index[l_Name]

		if s_Entry and s_Entry.missing and not s_Seen[l_Name] then
			for _, l_Key in ipairs(s_Entry.physics) do
				if s_Physics[l_Key] then s_Refused[l_Name] = s_Entry.missing end
			end
			if not s_Refused[l_Name] then
				for _, l_Key in ipairs(s_Entry.physics) do s_Physics[l_Key] = true end
			end
		end

		s_Seen[l_Name] = true
	end

	return s_Physics, s_Refused
end

---@param p_Map string
---@param p_Mode string
---@param p_Manifest table normalized
---@return string|nil error why this level cannot load with this manifest
function ContentPacks:CheckCopies(p_Map, p_Mode, p_Manifest)
	local s_Level = p_Map:gsub('.*/', '')
	local s_Folder = 'levels/' .. s_Level:lower() .. '/'
	local s_Own, s_Sources = {}, {}

	for l_Name in pairs(self.m_Destruction.bundles or {}) do
		if _LevelFolder(l_Name) == s_Folder or _Contains(p_Manifest.packBundles or {}, l_Name) and not _LevelFolder(l_Name) then
			table.insert(s_Own, l_Name)
		end
	end

	local function _Add(p_Config, p_Providers)
		for _, l_Name in ipairs((p_Config.bundles or {})[ResourceCompartment.ResourceCompartment_Game] or {}) do
			if _LevelFolder(l_Name) ~= s_Folder and (not p_Providers or _Contains(p_Providers, l_Name)) then
				table.insert(s_Sources, l_Name)
			end
		end
	end

	for _, l_Pack in ipairs(p_Manifest.packs) do
		_Add(self.m_Common[l_Pack] or {}, p_Manifest.packBundles)
		for _, l_Config in ipairs(_PackConfigs(l_Pack, p_Map, s_Level, p_Mode)) do
			_Add(l_Config, p_Manifest.packBundles)
		end
	end
	for _, l_Mount in ipairs(p_Manifest.mounts) do
		_Add({ bundles = { [ResourceCompartment.ResourceCompartment_Game] = l_Mount.bundles } })
	end

	local _, s_Refused = self:ClaimPhysics(s_Own, s_Sources)
	local s_Levels, s_Seen = {}, {}
	for _, l_Level in pairs(s_Refused) do
		if not s_Seen[l_Level] then table.insert(s_Levels, l_Level) end
		s_Seen[l_Level] = true
	end
	if #s_Levels == 0 then return nil end
	table.sort(s_Levels)

	return string.format("%s has the same destructible buildings as this level or another source. Loading both needs a prepared copy, " ..
		"which this server does not have. In the MapEditor checkout run: python3 tools/content_packs/prepare_editor.py --expansions %s " ..
		"Then install the mod again and restart the server. Each copy is a one-time download of up to 150 MB for every player.",
		table.concat(s_Levels, ', '), table.concat(s_Levels, ','))
end

---The bundle list for this compartment: the packs' bundles ahead of the engine's own, as
---RMBundleLoader orders them. Returns nil when no pack adds anything.
---@param p_Bundles string[]
---@param p_Compartment ResourceCompartment|integer
---@return string[]|nil
function ContentPacks:GetBundles(p_Bundles, p_Compartment)
	if p_Compartment == ResourceCompartment.ResourceCompartment_Game then
		self:UpdateConfig()
		if self.m_Project then
			if not self.m_ProjectMounted then
				ResourceManager:MountSuperBundle(self.m_Projects.mount)
				self.m_ProjectMounted = true
			end
			TerrainEdits:OnForeignContent(self.m_Project.bundle)
		else
			self:MountSuperBundles()
		end
		self:MountProjectSuperBundles()
	end

	local s_Bundles = {}
	local s_Added = 0
	local s_Own = _LevelFolder(SharedUtils:GetLevelName())
	local s_Substituted = {}   -- requested bundle -> its clone, for BundleManager's applied record

	-- Track who owns which destruction physics, for this load only.
	self.m_ProjectBundleNames = {}
	local s_Index = self.m_Destruction.bundles or {}
	local s_Native, s_Sources = {}, {}
	for _, l_Name in ipairs(p_Bundles) do table.insert(s_Native, l_Name) end
	if self.m_Project then table.insert(s_Native, self.m_Project.bundle) end
	for _, l_Config in ipairs(p_Compartment == ResourceCompartment.ResourceCompartment_Game and self:Configs() or {}) do
		for _, l_Name in ipairs((l_Config.bundles or {})[p_Compartment] or {}) do
			if _LevelFolder(l_Name) ~= s_Own then table.insert(s_Sources, l_Name) end
		end
	end
	local s_Physics, s_Refused = self:ClaimPhysics(s_Native, s_Sources)

	local function _Resolve(p_Name)
		local s_Entry = s_Index[p_Name:lower()]
		if not s_Entry or not s_Entry.clone or p_Compartment ~= ResourceCompartment.ResourceCompartment_Game then
			return self:RefFor(p_Name)
		end

		local s_Overlap = false
		for _, l_Key in ipairs(s_Entry.physics) do
			if s_Physics[l_Key] then s_Overlap = true break end
		end

		if not s_Overlap then
			for _, l_Key in ipairs(s_Entry.physics) do s_Physics[l_Key] = true end
			return self:RefFor(p_Name)
		end

		local function _Mount(p_Mount)
			if not self.m_DestructionMounted[p_Mount] then
				ResourceManager:MountSuperBundle(p_Mount)
				self.m_DestructionMounted[p_Mount] = true
			end
		end

		_Mount(s_Entry.mount)
		for _, l_Key in ipairs(s_Entry.physics) do
			if not s_Physics[l_Key] then
				_Mount(self.m_Destruction.mount)
				self.m_ProjectBundleNames[l_Key] = false
				table.insert(s_Bundles, l_Key)
			end
			s_Physics[l_Key] = true
		end

		return s_Entry.clone
	end

	local function _Add(p_List)
		for _, l_Bundle in ipairs(p_List or {}) do
			-- Already in the list (the engine's own, or another loader such as RMBundles at a higher priority
			-- added the original): its clone would load the same objects a second time.
			if _Contains(p_Bundles, l_Bundle) or _Contains(s_Bundles, l_Bundle) or s_Substituted[l_Bundle:lower()] then
				goto continue
			end

			if s_Refused[l_Bundle:lower()] then
				-- The editor refuses this up front (CheckCopies); a map change by an admin gets here.
				m_Logger:Error(string.format("Left out %s: this level has the same destructible buildings. Run " ..
					"python3 tools/content_packs/prepare_editor.py --expansions %s", l_Bundle, s_Refused[l_Bundle:lower()]))
				goto continue
			end

			if _LevelFolder(l_Bundle) ~= s_Own then
				-- another level's objects: VU's terrain editing crashes with them loaded (TerrainEdits header)
				if _LevelFolder(l_Bundle) ~= nil and p_Compartment == ResourceCompartment.ResourceCompartment_Game then
					TerrainEdits:OnForeignContent(l_Bundle)
				end

				local s_Clone = _Resolve(l_Bundle)

				if s_Clone ~= l_Bundle then
					self.m_ProjectBundleNames[s_Clone] = l_Bundle
					s_Substituted[l_Bundle:lower()] = s_Clone
					l_Bundle = s_Clone
				end
			end

			if not _Contains(s_Bundles, l_Bundle) and not _Contains(p_Bundles, l_Bundle) then
				s_Bundles[#s_Bundles + 1] = l_Bundle
				s_Added = s_Added + 1
			end

			::continue::
		end
	end

	local s_UiType = p_Compartment == ResourceCompartment.ResourceCompartment_Frontend and _UiBundleType(p_Bundles) or nil

	for _, l_Config in ipairs(self:Configs()) do
		_Add(l_Config.bundles and l_Config.bundles[p_Compartment])

		if s_UiType and l_Config.uiBundles then
			_Add(l_Config.uiBundles[s_UiType])
		end
	end

	-- Rime excluded dependencies supplied by the main level. The new
	-- bundle must be in the same compartment and after the main bundle.
	if self.m_Project and p_Compartment == ResourceCompartment.ResourceCompartment_Game then
		local s_Merged = {}
		for _, l_Name in ipairs(p_Bundles) do
			table.insert(s_Merged, l_Name)
			if l_Name:lower() == self.m_Project.main then
				table.insert(s_Merged, self.m_Project.bundle)
				s_Added = s_Added + 1
			end
		end
		p_Bundles = s_Merged
	end

	if s_Added == 0 then
		if p_Compartment == ResourceCompartment.ResourceCompartment_Game then
			BundleManager:OnGameBundles(p_Bundles, s_Substituted)
		end

		return nil
	end

	m_Logger:Write(string.format("Compartment %s: +%d bundle(s) from content packs", tostring(p_Compartment), s_Added))

	for _, l_Bundle in ipairs(p_Bundles) do
		s_Bundles[#s_Bundles + 1] = l_Bundle
	end

	if p_Compartment == ResourceCompartment.ResourceCompartment_Game then
		BundleManager:OnGameBundles(s_Bundles, s_Substituted)
	end

	return s_Bundles
end

---The terrain-free clone standing for another level's bundle (any pack's Refs.lua),
---its superbundle mounted for the session; the bundle itself when there is none.
---@param p_Bundle string
---@return string
function ContentPacks:RefFor(p_Bundle)
	local s_Key = p_Bundle:lower()

	for _, l_Pack in ipairs(self.m_Packs) do
		local s_Refs = self.m_Refs[l_Pack] or {}
		local s_Clone = s_Refs.bundles and s_Refs.bundles[s_Key]

		if s_Clone and s_Refs.superBundle then
			if not self.m_RefsMounted[l_Pack] then
				ResourceManager:MountSuperBundle(s_Refs.superBundle)
				self.m_RefsMounted[l_Pack] = true
			end

			return s_Clone
		end
	end

	return p_Bundle
end

function ContentPacks:OnRegisterEntityResources(p_LevelData)
	if self.m_Project then
		local s_Registry = RegistryContainer()
		for l_Field, l_Refs in pairs(self.m_Project.registry) do
			for _, l_Ref in ipairs(l_Refs) do
				local s_Instance = ResourceManager:FindInstanceByGuid(Guid(l_Ref[1]), Guid(l_Ref[2]))
				if not s_Instance then error('Missing project registry entry ' .. l_Ref[2]) end
				s_Registry[l_Field]:add(_G[s_Instance.typeInfo.name](s_Instance))
			end
		end
		ResourceManager:AddRegistry(s_Registry, ResourceCompartment.ResourceCompartment_Game)
	end
	for _, l_Config in ipairs(self:Configs()) do
		for l_Compartment, l_Names in pairs(l_Config.registries or {}) do
			for _, l_Name in ipairs(l_Names) do
				local s_Container = ResourceManager:SearchForDataContainer(l_Name)

				if s_Container == nil then
					m_Logger:Warning("No container '" .. l_Name .. "' for its registry")
				else
					s_Container = _G[s_Container.typeInfo.name](s_Container)

					if s_Container.registryContainer ~= nil then
						ResourceManager:AddRegistry(s_Container.registryContainer, l_Compartment)
					else
						m_Logger:Warning("'" .. l_Name .. "' has no registry container")
					end
				end
			end
		end
	end
end

---Folders ("levels/sp_tank/") of the other levels whose bundles the active packs inject.
function ContentPacks:InjectedLevelFolders()
	local s_Own = _LevelFolder(SharedUtils:GetLevelName())
	local s_Folders = {}

	for _, l_Config in ipairs(self:Configs()) do
		for _, l_Bundles in pairs(l_Config.bundles or {}) do
			for _, l_Bundle in ipairs(l_Bundles) do
				local s_Folder = _LevelFolder(l_Bundle)

				if s_Folder and s_Folder ~= s_Own then
					s_Folders[s_Folder] = true
				end
			end
		end
	end

	return s_Folders
end

---A level config can name its terrain; otherwise the terrains of the injected levels are dropped and
---everything else draws (a level's own terrain is not always under its own folder: XP4_Parl's is
---under Levels/XP4_Parliament/).
function ContentPacks:OnVisualTerrainLoad(p_HookCtx, p_TerrainName)
	local s_Name = p_TerrainName:lower()

	for _, l_Pack in ipairs(BundleManager:ActivePacks()) do
		local s_Active = self.m_Active[l_Pack] or {}

		-- Level+mode first, then level, as RMBundleLoader does.
		for _, l_Config in ipairs({ s_Active[2] or {}, s_Active[1] or {} }) do
			if l_Config.terrainAssetName then
				if not s_Name:find(l_Config.terrainAssetName:lower(), 1, true) then
					p_HookCtx:Return()
				end

				return
			end
		end
	end

	for l_Folder, _ in pairs(self:InjectedLevelFolders()) do
		if s_Name:sub(1, #l_Folder) == l_Folder then
			p_HookCtx:Return()
			return
		end
	end
end

function ContentPacks:OnEntityCreateFromBlueprint(p_HookCtx, p_Blueprint)
	local s_Guid = tostring(p_Blueprint.instanceGuid)

	for _, l_Config in ipairs(self:Configs()) do
		if l_Config.blueprintGuidsToBlock and l_Config.blueprintGuidsToBlock[s_Guid] then
			p_HookCtx:Return()
			return
		end
	end
end

function ContentPacks:OnLevelDestroy()
	self.m_Project = nil
	for _, l_SuperBundle in ipairs(self.m_LevelSuperBundles) do
		ResourceManager:UnmountSuperBundle(l_SuperBundle)
	end

	self.m_LevelSuperBundles = {}
	self.m_Providers, self.m_ScopedConfigs = nil, nil
	self.m_Active = {}
end

ContentPacks = ContentPacks()

return ContentPacks
