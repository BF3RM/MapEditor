---@class ProjectDependencies
---@overload fun():ProjectDependencies
--
-- Installed game partitions from other levels (or from sublevels the running mode does not load) that the current
-- project places. Each record is a Rime catalog item: { id, name, type, source, bundles, revision }. On every level
-- load, server and clients mount each record's superbundle, load its bundle before the level bundle and add its
-- registry, so its blueprints can be spawned. Both realms must do the same, or their network registries differ.
--
-- The server owns the list (ProjectManager saves and loads it). It sends the list with NetEvents:BroadcastRetainedLocal,
-- so a client that joins gets it right after its scripts load and before it connects to the game. A joining client
-- inserts exactly what the server inserted into the running level. Later level loads use the server's plan per record.
ProjectDependencies = class 'ProjectDependencies'

local m_Logger = Logger("ProjectDependencies", false)

local MEDIA_HINT_AUXILIARY = 1

local function _Lower(p_Text)
	return tostring(p_Text):lower()
end

---The chunk superbundle the engine mounts only for levels of the same expansion (Level::loadLevelResources).
local function _ChunksSuperBundle(p_SuperBundle)
	local s_Expansion = p_SuperBundle:match('^[Ll]evels/[Xx][Pp](%d)_')

	return s_Expansion and ('Xp' .. s_Expansion .. 'Chunks') or nil
end

local function _IsLevelSuperBundle(p_SuperBundle)
	return _Lower(p_SuperBundle):sub(1, 7) == 'levels/'
end

-- Rime returns paths with the platform prefix. ResourceManager supplies it when mounting.
local function _BundleName(p_Path)
	return (p_Path:gsub('^[Ww][Ii][Nn]32/', ''))
end

---A record as the catalog sent it, or nil when a field is missing.
local function _ToRecord(p_Item)
	if type(p_Item) ~= 'table' or type(p_Item.id) ~= 'string' or type(p_Item.source) ~= 'string' or
		type(p_Item.bundles) ~= 'table' or p_Item.bundles[1] == nil then
		return nil
	end

	local s_Bundles = {}

	for _, l_Bundle in ipairs(p_Item.bundles) do
		table.insert(s_Bundles, _BundleName(tostring(l_Bundle)))
	end

	return {
		id = p_Item.id:lower(),
		name = tostring(p_Item.name or p_Item.id),
		type = tostring(p_Item.type or ''),
		source = _BundleName(p_Item.source),
		bundles = s_Bundles,
		revision = tostring(p_Item.revision or ''),
	}
end

function ProjectDependencies:__init()
	m_Logger:Write("Initializing ProjectDependencies")

	-- Records in the order they were added: { id, name, type, source, bundles, revision }
	self.m_Dependencies = {}
	-- id -> { state = 'pending'|'loaded'|'missing', reason = string|nil, load = plan|nil }, from this realm's level load
	self.m_States = {}
	-- Superbundles this module mounted, lowercase name -> name as mounted
	self.m_Mounted = {}
	-- Lowercase name of the level that is loading or running
	self.m_LevelName = nil
	-- What this realm inserted into that level: { level, superBundles, before, after, registries, registered }.
	-- registered holds the registries actually added, in order. nil until the level bundle list is requested.
	self.m_LevelLoad = nil

	-- Client only: the server's states by id, the server's m_LevelLoad, and the level load this client copies
	self.m_ServerStates = {}
	self.m_ServerLevelLoad = nil
	self.m_CopiedLevelLoad = nil
	self.m_HasLoadedLevel = false
	-- Client only: why this client's registries differ from the server's, or nil
	self.m_Mismatch = nil

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:RegisterEntityResources', self, self.OnRegisterEntityResources)
	Hooks:Install('ResourceManager:LoadBundles', 100, self, self.OnLoadBundles)

	if SharedUtils:IsClientModule() then
		Events:Subscribe('Level:Destroy', function()
			self.m_LevelLoad = nil
			self.m_Mismatch = nil
		end)
		NetEvents:Subscribe('ProjectDependencies:Set', self, self.OnReceive)
		NetEvents:Subscribe('ProjectDependencies:Result', self, self.OnResult)
	else
		NetEvents:Subscribe('ProjectDependencies:Request', self, self.OnRequest)
		NetEvents:Subscribe('ProjectDependencies:Remove', self, self.OnRemove)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Resolution against the installed superbundles

---Mount a superbundle once for this module. The engine counts mounts, so mounting the running level's superbundle
---again is harmless. An unknown name mounts nothing.
function ProjectDependencies:Mount(p_SuperBundle)
	local s_Key = _Lower(p_SuperBundle)

	if self.m_Mounted[s_Key] ~= nil then
		return
	end

	local s_Hint = s_Key:sub(-6) == 'chunks' and MEDIA_HINT_AUXILIARY or 0
	ResourceManager:MountSuperBundle(p_SuperBundle, s_Hint, true)
	self.m_Mounted[s_Key] = p_SuperBundle
end

---Lowercase name -> name of every superbundle the records need.
function ProjectDependencies:NeededSuperBundles()
	local s_Needed = {}

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		s_Needed[_Lower(l_Dependency.source)] = l_Dependency.source

		local s_Chunks = _ChunksSuperBundle(l_Dependency.source)

		if s_Chunks ~= nil then
			s_Needed[_Lower(s_Chunks)] = s_Chunks
		end
	end

	return s_Needed
end

function ProjectDependencies:MountAll()
	for _, l_Name in pairs(self:NeededSuperBundles()) do
		self:Mount(l_Name)
	end
end

---Only between levels: a loaded bundle still reads from its superbundle.
function ProjectDependencies:UnmountUnused()
	local s_Needed = self:NeededSuperBundles()

	for l_Key, l_Name in pairs(self.m_Mounted) do
		if s_Needed[l_Key] == nil then
			ResourceManager:UnmountSuperBundle(l_Name)
			self.m_Mounted[l_Key] = nil
		end
	end
end

---The bundles and registry for one record, from the bundles its mounted superbundle actually lists.
---@return table|nil plan { superBundles, bundles, registry }, string|nil reason
function ProjectDependencies:Resolve(p_Dependency)
	local s_Available = {}

	for _, l_Bundle in pairs(ResourceManager:GetBundlesFromMountedSuperBundle(p_Dependency.source)) do
		s_Available[_Lower(l_Bundle)] = true
	end

	if next(s_Available) == nil then
		return nil, 'superbundle ' .. tostring(p_Dependency.source) .. ' is not installed'
	end

	local s_MainAvailable = s_Available[_Lower(p_Dependency.source)] == true
	local s_Registry = nil

	for _, l_Bundle in ipairs(p_Dependency.bundles) do
		if _Lower(l_Bundle) == _Lower(p_Dependency.source) and s_MainAvailable then
			s_Registry = l_Bundle
			break
		end

		if s_Registry == nil and s_Available[_Lower(l_Bundle)] then
			s_Registry = l_Bundle
		end
	end

	if s_Registry == nil then
		return nil, 'none of its bundles is in superbundle ' .. tostring(p_Dependency.source)
	end

	local s_Plan = { superBundles = { p_Dependency.source }, bundles = {}, registry = s_Registry }
	local s_Chunks = _ChunksSuperBundle(p_Dependency.source)

	if s_Chunks ~= nil then
		table.insert(s_Plan.superBundles, s_Chunks)
	end

	-- A sublevel bundle only holds what its level's main bundle does not.
	if _IsLevelSuperBundle(p_Dependency.source) and s_MainAvailable and _Lower(s_Registry) ~= _Lower(p_Dependency.source) then
		table.insert(s_Plan.bundles, p_Dependency.source)
	end

	table.insert(s_Plan.bundles, s_Registry)

	return s_Plan
end

---The load plan of any record, for the export. Mounts its superbundles until the next level load.
---@return table|nil plan
function ProjectDependencies:Plan(p_Dependency)
	local s_Record = _ToRecord(p_Dependency)

	if s_Record == nil then
		return nil
	end

	self:Mount(s_Record.source)

	local s_Chunks = _ChunksSuperBundle(s_Record.source)

	if s_Chunks ~= nil then
		self:Mount(s_Chunks)
	end

	return (self:Resolve(s_Record))
end

local function _IsPartitionLoaded(p_Id)
	local s_Ok, s_Partition = pcall(function()
		return ResourceManager:FindDatabasePartition(Guid(p_Id:upper()))
	end)

	return s_Ok and s_Partition ~= nil
end

---Resolve every record that has no state yet: 'loaded' when its partition is already in this level, else 'pending'
---(or 'missing' when nothing installed can provide it).
function ProjectDependencies:ResolveNew()
	self:MountAll()

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		if self.m_States[l_Dependency.id] == nil then
			local s_Plan, s_Reason = self:Resolve(l_Dependency)

			if s_Plan == nil then
				self.m_States[l_Dependency.id] = { state = 'missing', reason = s_Reason }
			elseif _IsPartitionLoaded(l_Dependency.id) then
				self.m_States[l_Dependency.id] = { state = 'loaded', load = s_Plan }
			else
				self.m_States[l_Dependency.id] = { state = 'pending', reason = 'Loads after the next level load', load = s_Plan }
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Level load, both realms

---Client: each record loads with the server's plan, and a record the server cannot load is skipped, so both realms
---insert the same bundles and add the same registries in the same order.
function ProjectDependencies:UseServerPlans()
	self:MountAll()

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		local s_Server = self.m_ServerStates[l_Dependency.id] or {}

		if s_Server.load ~= nil then
			self.m_States[l_Dependency.id] = { state = 'pending', load = s_Server.load }
		else
			self.m_States[l_Dependency.id] = { state = 'missing', reason = 'The server cannot load it: ' .. tostring(s_Server.reason) }
		end
	end
end

function ProjectDependencies:OnLoadResources(p_LevelName)
	self.m_LevelName = _Lower(p_LevelName)
	self.m_LevelLoad = nil
	self.m_CopiedLevelLoad = nil
	self.m_States = {}
	self:UnmountUnused()

	if SharedUtils:IsClientModule() then
		local s_ServerLoad = self.m_ServerLevelLoad

		-- A joining client loads the level the server runs, including records added or removed since that load.
		if not self.m_HasLoadedLevel and s_ServerLoad ~= nil and s_ServerLoad.level == self.m_LevelName then
			self.m_CopiedLevelLoad = s_ServerLoad

			for _, l_SuperBundle in ipairs(s_ServerLoad.superBundles) do
				self:Mount(l_SuperBundle)
			end
		end

		self.m_HasLoadedLevel = true
		self:UseServerPlans()
	else
		self:ResolveNew()
	end

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		local s_State = self.m_States[l_Dependency.id]

		if s_State.state ~= 'missing' then
			s_State.state = 'pending'
			s_State.reason = 'The level did not load it'
		else
			m_Logger:Warning('Dependency ' .. tostring(l_Dependency.name) .. ' cannot load: ' .. tostring(s_State.reason))
		end
	end

	-- A client that joins while this level loads must not copy the previous level's load.
	if not SharedUtils:IsClientModule() then
		self:Send(nil)
	end
end

---The bundles this level load inserts: each record's plan in record order, without the bundles already listed.
function ProjectDependencies:PlanLevelLoad(p_Present)
	local s_Load = { level = self.m_LevelName, superBundles = {}, before = {}, after = {}, registries = {} }
	local s_Added = {}
	local s_SuperBundles = {}

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		local s_Plan = (self.m_States[l_Dependency.id] or {}).load

		if s_Plan ~= nil then
			local s_Target = _Lower(l_Dependency.source) == self.m_LevelName and s_Load.after or s_Load.before

			for _, l_Bundle in ipairs(s_Plan.bundles) do
				local s_Key = _Lower(l_Bundle)

				if not p_Present[s_Key] and not s_Added[s_Key] then
					s_Added[s_Key] = true
					table.insert(s_Target, l_Bundle)

					if l_Bundle == s_Plan.registry then
						table.insert(s_Load.registries, l_Bundle)
					end
				end
			end

			for _, l_SuperBundle in ipairs(s_Plan.superBundles) do
				if not s_SuperBundles[_Lower(l_SuperBundle)] then
					s_SuperBundles[_Lower(l_SuperBundle)] = true
					table.insert(s_Load.superBundles, l_SuperBundle)
				end
			end
		end
	end

	return s_Load
end

local function _AppendMissing(p_List, p_Bundles, p_Present)
	for _, l_Bundle in ipairs(p_Bundles) do
		if not p_Present[_Lower(l_Bundle)] then
			table.insert(p_List, l_Bundle)
		end
	end
end

---Insert the dependency bundles directly before the level bundle, keeping what other hooks added. A sublevel bundle
---of the running level goes after the level bundle, which is its main bundle. Only the first call that lists the
---level bundle counts.
function ProjectDependencies:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	if self.m_LevelName == nil or self.m_LevelLoad ~= nil then
		return
	end

	local s_LevelIndex = nil
	local s_Present = {}

	for l_Index, l_Bundle in ipairs(p_Bundles) do
		s_Present[_Lower(l_Bundle)] = true

		if _Lower(l_Bundle) == self.m_LevelName then
			s_LevelIndex = l_Index
		end
	end

	if s_LevelIndex == nil then
		return
	end

	local s_Copied = self.m_CopiedLevelLoad
	local s_Load = s_Copied or self:PlanLevelLoad(s_Present)

	if s_Copied ~= nil then
		s_Load = {
			level = s_Copied.level,
			superBundles = s_Copied.superBundles,
			before = s_Copied.before,
			after = s_Copied.after,
			registries = s_Copied.registered or s_Copied.registries,
		}
	end

	self.m_LevelLoad = s_Load

	if #s_Load.before == 0 and #s_Load.after == 0 then
		return
	end

	local s_New = {}

	for l_Index, l_Bundle in ipairs(p_Bundles) do
		if l_Index == s_LevelIndex then
			_AppendMissing(s_New, s_Load.before, s_Present)
		end

		table.insert(s_New, l_Bundle)

		if l_Index == s_LevelIndex then
			_AppendMissing(s_New, s_Load.after, s_Present)
		end
	end

	m_Logger:Write('Loading dependency bundles: ' .. table.concat(s_Load.before, ', ') .. ' | after the level: ' .. table.concat(s_Load.after, ', '))
	p_Hook:Pass(s_New, p_Compartment)
end

function ProjectDependencies:OnRegisterEntityResources(p_LevelData)
	local s_Load = self.m_LevelLoad or { level = self.m_LevelName, superBundles = {}, before = {}, after = {}, registries = {} }
	self.m_LevelLoad = s_Load
	s_Load.registered = {}

	for _, l_Bundle in ipairs(s_Load.registries) do
		local s_Container = ResourceManager:SearchForDataContainer(l_Bundle)

		if s_Container ~= nil and s_Container:Is('SubWorldData') and SubWorldData(s_Container).registryContainer ~= nil then
			ResourceManager:AddRegistry(SubWorldData(s_Container).registryContainer, ResourceCompartment.ResourceCompartment_Game)
			table.insert(s_Load.registered, l_Bundle)
		else
			m_Logger:Warning('No registry found in dependency bundle ' .. tostring(l_Bundle))
		end
	end

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		local s_State = self.m_States[l_Dependency.id] or { state = 'missing', reason = 'The list arrived after this level loaded' }
		self.m_States[l_Dependency.id] = s_State

		if s_State.state ~= 'missing' then
			if _IsPartitionLoaded(l_Dependency.id) then
				s_State.state = 'loaded'
				s_State.reason = nil
			else
				s_State.state = 'missing'
				s_State.reason = 'Partition ' .. tostring(l_Dependency.name) .. ' did not load from bundle ' .. tostring(s_State.load.registry)
			end
		end

		if s_State.state == 'missing' then
			m_Logger:Warning('Dependency ' .. tostring(l_Dependency.name) .. ': ' .. tostring(s_State.reason))
		end
	end

	if SharedUtils:IsClientModule() then
		self:CheckServerLevelLoad()
		self:UpdateWebUI()
	else
		self:Send(nil)
	end
end

---Client: the registries this client added must be the server's, in the same order, or the network ids of every
---later registry entry differ. Checked again on each list from the server, as its final level load can arrive later.
function ProjectDependencies:CheckServerLevelLoad()
	local s_Own = self.m_LevelLoad
	local s_Server = self.m_ServerLevelLoad
	self.m_Mismatch = nil

	if s_Own == nil or s_Own.registered == nil or s_Server == nil or s_Server.registered == nil or
		s_Server.level ~= s_Own.level then
		return
	end

	local s_OwnList = table.concat(s_Own.registered, ', ')
	local s_ServerList = table.concat(s_Server.registered, ', ')

	if s_OwnList:lower() ~= s_ServerList:lower() then
		self.m_Mismatch = 'This client added the registries of [' .. s_OwnList .. '] but the server added [' ..
			s_ServerList .. ']. Rejoin the server.'
		m_Logger:Error(self.m_Mismatch)
	end
end

-- ---------------------------------------------------------------------------------------------
-- The list

---{ id, name, type, source, bundles, revision } per record, the shape the database and the export store.
function ProjectDependencies:Get()
	return self.m_Dependencies
end

---Records with their state and, when resolved, their load plan (the export's shape). A client shows the server's state
---until it loads a level with the record, and while the server waits for the next level load.
function ProjectDependencies:GetWithState()
	local s_List = {}
	local s_IsClient = SharedUtils:IsClientModule()

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		local s_State = self.m_States[l_Dependency.id]

		if s_IsClient then
			local s_Server = self.m_ServerStates[l_Dependency.id] or {}

			if s_State == nil or s_Server.state == 'pending' then
				s_State = s_Server
			end

			if self.m_Mismatch ~= nil then
				s_State = { state = 'missing', reason = self.m_Mismatch, load = s_State.load }
			end
		end

		s_State = s_State or {}

		table.insert(s_List, {
			id = l_Dependency.id,
			name = l_Dependency.name,
			type = l_Dependency.type,
			source = l_Dependency.source,
			bundles = l_Dependency.bundles,
			revision = l_Dependency.revision,
			state = s_State.state,
			reason = s_State.reason,
			load = s_State.load,
		})
	end

	return s_List
end

---Whether every record is loaded in this level.
function ProjectDependencies:AllLoaded()
	for _, l_Dependency in ipairs(self.m_Dependencies) do
		if (self.m_States[l_Dependency.id] or {}).state ~= 'loaded' then
			return false
		end
	end

	return true
end

---Server: replace the list with a project's records (ProjectManager, on project load) and send it to every client.
function ProjectDependencies:Set(p_Records)
	self.m_Dependencies = {}
	self.m_States = {}

	for _, l_Item in ipairs(p_Records or {}) do
		local s_Record = _ToRecord(l_Item)

		if s_Record ~= nil then
			table.insert(self.m_Dependencies, s_Record)
		end
	end

	-- At server start no level is loading yet: the first level's Level:LoadResources resolves them.
	if SharedUtils:GetLevelName() ~= nil then
		self:ResolveNew()
	end

	self:Send(nil)
end

-- Use only paths inserted at level load. Pending changes apply on the next reload.
function ProjectDependencies:CompilerBundles()
	local s_Load = self.m_LevelLoad
	if not s_Load then
		return {}, {}
	end

	local s_Bundles = {}
	for _, l_List in ipairs({ s_Load.before, s_Load.after }) do
		for _, l_Bundle in ipairs(l_List) do
			table.insert(s_Bundles, l_Bundle)
		end
	end
	return s_Load.superBundles, s_Bundles
end

---Server: the list with states and what this level load inserted (false before the level bundles are requested), to
---one player or to everyone. Clients that join later get the last broadcast before they connect to the game.
function ProjectDependencies:Send(p_Player)
	local s_LevelLoad = self.m_LevelLoad or false

	if p_Player == nil then
		NetEvents:BroadcastRetainedLocal('ProjectDependencies:Set', self:GetWithState(), s_LevelLoad)
	else
		NetEvents:SendToLocal('ProjectDependencies:Set', p_Player, self:GetWithState(), s_LevelLoad)
	end
end

function ProjectDependencies:OnRequest(p_Player)
	self:Send(p_Player)
end

---Server: the outcome of one Add or Remove, to the player who asked: { op, id, ok, reason }.
function ProjectDependencies:Answer(p_Player, p_Op, p_Id, p_Reason)
	if p_Reason ~= nil then
		m_Logger:Warning(p_Op .. ' ' .. tostring(p_Id) .. ': ' .. p_Reason)
	end

	NetEvents:SendToLocal('ProjectDependencies:Result', p_Player, { op = p_Op, id = p_Id, ok = p_Reason == nil, reason = p_Reason })
end

---The object that a player wants to place comes with the next level load, when it cannot load now (ProjectObjects).
function ProjectDependencies:Add(p_Player, p_Item)
	local s_Record = _ToRecord(p_Item)

	if BuildTest:IsActive() then
		self:Answer(p_Player, 'add', type(p_Item) == 'table' and p_Item.id or nil, BuildTest.RUNNING_ERROR)
		return
	end

	if s_Record == nil then
		self:Answer(p_Player, 'add', type(p_Item) == 'table' and p_Item.id or nil, 'The item has no id, superbundle or bundles')
		return
	end

	for _, l_Dependency in ipairs(self.m_Dependencies) do
		if l_Dependency.id == s_Record.id then
			self:Answer(p_Player, 'add', s_Record.id, nil)
			return
		end
	end

	if _IsPartitionLoaded(s_Record.id) then
		self:Answer(p_Player, 'add', s_Record.id, s_Record.name .. ' is already loaded in this level')
		return
	end

	table.insert(self.m_Dependencies, s_Record)
	BuildTest:Changed()
	self:ResolveNew()
	m_Logger:Write('Added dependency ' .. s_Record.name .. ' (' .. tostring(self.m_States[s_Record.id].state) .. ')')
	self:Send(nil)
	self:Answer(p_Player, 'add', s_Record.id, nil)
end

---Refused while a placed object uses the partition: it would not load after the next level load.
function ProjectDependencies:OnRemove(p_Player, p_Id)
	local s_Id = tostring(p_Id):lower()

	if BuildTest:IsActive() then
		self:Answer(p_Player, 'remove', s_Id, BuildTest.RUNNING_ERROR)
		return
	end

	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		local s_Ref = l_GameObject.blueprintCtrRef

		if s_Ref ~= nil and tostring(s_Ref.partitionGuid):lower() == s_Id then
			self:Answer(p_Player, 'remove', s_Id, 'It is used by ' .. tostring(l_GameObject.name))
			return
		end
	end

	for _, l_Record in ipairs(ServerTransactionManager:GetUnplacedRecords()) do
		if l_Record.blueprintCtrRef ~= nil and tostring(l_Record.blueprintCtrRef.partitionGuid):lower() == s_Id then
			self:Answer(p_Player, 'remove', s_Id, 'It is used by ' .. tostring(l_Record.name) .. ', which this level could not place')
			return
		end
	end

	for l_Index, l_Dependency in ipairs(self.m_Dependencies) do
		if l_Dependency.id == s_Id then
			table.remove(self.m_Dependencies, l_Index)
			self.m_States[s_Id] = nil
			BuildTest:Changed()
			break
		end
	end

	self:Send(nil)
	self:Answer(p_Player, 'remove', s_Id, nil)
end

-- ---------------------------------------------------------------------------------------------
-- Client

---The server's list with its states, and the server's level load. The records drive this client's later level loads.
function ProjectDependencies:OnReceive(p_List, p_LevelLoad)
	self.m_Dependencies = {}
	self.m_ServerStates = {}

	for _, l_Item in ipairs(p_List) do
		local s_Record = _ToRecord(l_Item)

		if s_Record ~= nil then
			table.insert(self.m_Dependencies, s_Record)
			self.m_ServerStates[s_Record.id] = { state = l_Item.state, reason = l_Item.reason, load = l_Item.load }
		end
	end

	self.m_ServerLevelLoad = p_LevelLoad or nil
	self:CheckServerLevelLoad()
	self:UpdateWebUI()
end

function ProjectDependencies:OnResult(p_Result)
	WebUpdater:AddUpdate('DependencyResult', p_Result)
end

function ProjectDependencies:UpdateWebUI()
	WebUpdater:AddUpdate('SetDependencies', self:GetWithState())
end

ProjectDependencies = ProjectDependencies()

return ProjectDependencies
