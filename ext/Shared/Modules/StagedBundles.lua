---@class StagedBundles
---Bundles that Rime makes for the project while a level runs, such as an imported weapon model.
---
---The server and every client keep the files of the project's bundles (ResourceManager:StageBundle) and load them into the
---Game compartment: a new one at once, and all of them with the bundles of every later level. The files go out as
---retained messages, so a client that joins has them before its level loads. A bundle's name and files never change.
---
---A bundle that refers to what only another bundle of the game has, such as that of a game mode with its vehicles, loads
---into the compartment of that one. Its name begins with beside_ and has the hash of the lowercase name of each bundle that
---will do, because a vehicle can be in several game modes of a level.
---
---The bundle of an object (object_ID) has all that the object needs, also what the level or its game mode has already. It
---loads into the compartment of the game mode, after it, because the game finds what is there only from that compartment.
---With the level it would come before the mode in the next round and after it in this one, and the network ids of a player
---who joins now would differ from those of the server.
---
---Each client reports what it loaded. The server calls the p_Done of Add once the server and all clients have a new
---bundle, or once one of them could not load it. A client dispatches StagedBundles:LoadedLate once it has the bundles
---that it did not load with the level.
---
---The superbundles of a new map (MapProject), map_ID and map_ID_chunks, travel the same way. The level itself loads its
---bundles from there, so they are only mounted. The engine takes a level from any mounted superbundle that has it.
---Therefore only the map that was staged last is mounted while a level loads.
---
---A superbundle without a bundle of its own name has parts, such as the poses of a soldier in a seat (SeatPoses). It is only
---mounted, and LoadPart loads the one of its bundles that the level needs.
StagedBundles = class 'StagedBundles'

local ProjectLevel = require '__shared/ProjectLevel'

---@type Logger
local m_Logger = Logger("StagedBundles", false)

-- One retained message each, which clients subscribe to before they know the names.
local MAX_BUNDLES = 1000

---The name of the map that a superbundle belongs to, or nil.
local function _MapOf(p_Name)
	return p_Name:match('^map_%w+')
end

local function _Hash(p_Name)
	return ('%08x'):format(MathUtils:FNVHash(p_Name:lower()) & 0xFFFFFFFF)
end

---The compartment of a staged bundle, or nil when the level has none of the bundles that it loads beside.
---@param p_Places table<string, integer> the hash of a bundle's name -> its compartment. mode has that of the game mode.
local function _PlaceOf(p_Name, p_Places)
	if p_Name:match('^object_') then
		return p_Places.mode
	end

	local s_Hashes = p_Name:match('^beside_([%x_]+)_%x+$')

	if s_Hashes == nil then
		return ResourceCompartment.ResourceCompartment_Game
	end

	for l_Hash in s_Hashes:gmatch('%x+') do
		if p_Places[l_Hash] ~= nil then
			return p_Places[l_Hash]
		end
	end

	return nil
end

local function _IsMounted(p_Name)
	return #ResourceManager:GetBundlesFromMountedSuperBundle(p_Name) > 0
end

---Mounts a superbundle.
---@return boolean hasParts
local function _Mount(p_Name)
	ResourceManager:MountSuperBundle(p_Name)

	for _, l_Bundle in ipairs(ResourceManager:GetBundlesFromMountedSuperBundle(p_Name)) do
		if l_Bundle:lower():gsub('^win32/', '') == p_Name:lower() then
			return false
		end
	end

	return _IsMounted(p_Name)
end

---Drops the staged bundles that are not in p_Names. A map stays, because it can still be mounted (MountMap).
local function _Keep(p_Names)
	local s_Names = { table.unpack(p_Names) }

	for _, l_Name in ipairs(ResourceManager:GetStagedBundles()) do
		if _MapOf(l_Name) ~= nil then
			table.insert(s_Names, l_Name)
		end
	end

	ResourceManager:KeepStagedBundles(s_Names)
end

local function _Store(p_Name, p_Toc, p_Sb)
	if _MapOf(p_Name) ~= nil then
		-- A map that was staged before must become the last one again.
		local s_Others = {}

		for _, l_Name in ipairs(ResourceManager:GetStagedBundles()) do
			if l_Name ~= p_Name then
				table.insert(s_Others, l_Name)
			end
		end

		ResourceManager:KeepStagedBundles(s_Others)
	end

	return ResourceManager:StageBundle(p_Name, p_Toc, p_Sb)
end

function StagedBundles:__init()
	-- Lowercase name of the level that is loading or running.
	self.m_LevelName = nil
	-- True once the level's bundle is in a list of bundles to load.
	self.m_Listed = false
	-- True from Level:Loaded until Level:Destroy.
	self.m_Active = false
	-- Bundle name -> true when this level has it, false when it did not load.
	self.m_Loaded = {}
	-- The hash of the lowercase name of each bundle of this level -> its compartment, and mode -> that of the game mode.
	self.m_Places = {}
	-- The names of the parts that this level needs (LoadPart).
	self.m_Parts = {}
	-- The names of the project's bundles. One can refer to those before it.
	self.m_Bundles = {}
	-- The bundle that loads into the running level: { name, operation }.
	self.m_Loading = nil
	-- True while a client loads bundles into the running level.
	self.m_HasLoadedLate = false

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	-- ProjectLevel puts the bundles of a Test Build in the order that they need, so it comes first.
	Hooks:Install('ResourceManager:LoadBundles', ProjectLevel.BUNDLES_PRIORITY - 1, self, self.OnLoadBundles)

	if SharedUtils:IsClientModule() then
		-- True when the server sent files that this client could not store.
		self.m_HasFailed = false

		for i = 1, MAX_BUNDLES do
			NetEvents:Subscribe('StagedBundles:File' .. i, self, self.OnFile)
		end

		NetEvents:Subscribe('StagedBundles:Names', self, self.OnNames)
		NetEvents:Subscribe('StagedBundles:Load', self, self.LoadNext)
		NetEvents:Subscribe('StagedBundles:Parts', self, self.OnParts)
		NetEvents:Subscribe('StagedBundles:Sent', self, self.OnSent)
	else
		-- What finds the bundles in a project save (AddSource).
		self.m_Sources = {}
		-- Bundle name -> label of each bundle that the project has but its files were not on this server at the load.
		self.m_Missing = {}
		-- Player id -> the m_Loaded of that client.
		self.m_Confirmed = {}
		-- Bundle name -> the p_Done of Add, until it is called.
		self.m_Waiting = {}
		-- The p_Done of WhenSent, until it is called, and the ids of the players that it waits for.
		self.m_Sent = nil
		self.m_Unsent = {}

		NetEvents:Subscribe('StagedBundles:Confirm', self, self.OnConfirm)
		NetEvents:Subscribe('StagedBundles:Received', self, self.OnReceived)
		Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Loading, on the server and on every client

function StagedBundles:OnLoadResources(p_LevelName)
	self.m_LevelName = p_LevelName:lower()
	self.m_Listed = false
	self.m_Active = false
	self.m_Loaded = {}
	self.m_Places = {}
	self.m_Confirmed = {}
	ProjectLevel.MountExpansionChunks()
	self:MountMap()
end

---Before a level loads, when nothing reads from the superbundles of the last one. A client's scripts start again with each
---level, so this only uses what the game knows.
function StagedBundles:MountMap()
	local s_Current = nil
	local s_Names = ResourceManager:GetStagedBundles()
	-- The superbundle of the chunks has no bundle, so its map tells whether it is mounted.
	local s_Mounted = {}

	for _, l_Name in ipairs(s_Names) do
		local s_Map = _MapOf(l_Name)

		if s_Map ~= nil then
			s_Current = s_Map
			s_Mounted[s_Map] = _IsMounted(s_Map)
		end
	end

	local s_Kept = {}

	for _, l_Name in ipairs(s_Names) do
		local s_Map = _MapOf(l_Name)

		if s_Map == nil then
			table.insert(s_Kept, l_Name)
		elseif s_Map == s_Current then
			table.insert(s_Kept, l_Name)

			if not s_Mounted[s_Map] then
				ResourceManager:MountSuperBundle(l_Name)
			end
		elseif s_Mounted[s_Map] then
			ResourceManager:UnmountSuperBundle(l_Name)
		end
	end

	ResourceManager:KeepStagedBundles(s_Kept)
end

---The staged bundles in the order of the project. The files reach a client that joins in any order.
---@return string[]
function StagedBundles:InOrder()
	local s_Places = {}

	for i, l_Name in ipairs(self.m_Bundles) do
		s_Places[l_Name] = i
	end

	local s_Names = ResourceManager:GetStagedBundles()
	table.sort(s_Names, function(p_First, p_Second)
		return (s_Places[p_First] or math.huge) < (s_Places[p_Second] or math.huge)
	end)

	return s_Names
end

---Lists each staged bundle after the bundle of the level that has what it refers to.
function StagedBundles:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	-- What only this client shows, such as a held weapon, is not a part of the level.
	if p_Compartment >= ResourceCompartment.ResourceCompartment_Dynamic_ClientOnly_Begin_ then
		return
	end

	local s_IsListed = {}

	for _, l_Bundle in ipairs(p_Bundles) do
		s_IsListed[l_Bundle:lower()] = true
		self.m_Places[_Hash(l_Bundle)] = p_Compartment

		-- A client loads the picture of its loading screen before Level:LoadResources, when the last level is gone.
		if l_Bundle:match('_UiLoadingMp$') then
			self:MountMap()
		end
	end

	if p_Compartment > ResourceCompartment.ResourceCompartment_Game then
		self.m_Places.mode = self.m_Places.mode or p_Compartment
	end

	self.m_Listed = self.m_Listed or s_IsListed[self.m_LevelName] == true

	-- LoadNext loads those that come while the level runs.
	if not self.m_Listed or self.m_Active then
		return
	end

	local s_Count = #p_Bundles
	local s_IsDone = false

	-- A model for a vehicle of another map loads beside the staged bundle of that vehicle, which can come after it here.
	while not s_IsDone do
		s_IsDone = true

		for _, l_Name in ipairs(self:InOrder()) do
			if self.m_Loaded[l_Name] == nil and _PlaceOf(l_Name, self.m_Places) == p_Compartment then
				if _MapOf(l_Name) == nil and not s_IsListed[l_Name] and not _Mount(l_Name) then
					table.insert(p_Bundles, l_Name)
				end

				self.m_Loaded[l_Name] = true
				self.m_Places[_Hash(l_Name)] = p_Compartment
				s_IsDone = false
			end
		end
	end

	if #p_Bundles > s_Count then
		p_Hook:Pass(p_Bundles, p_Compartment)
	end
end

function StagedBundles:OnLevelLoaded()
	self.m_Active = true
	self.m_Places.mode = self.m_Places.mode or ResourceCompartment.ResourceCompartment_Game
	self:LoadNext()
end

function StagedBundles:OnLevelDestroy()
	self.m_Active = false
	self.m_Waiting = {}

	if self.m_Loading ~= nil then
		ResourceManager:CancelBundleOperation(self.m_Loading.operation)
	end

	if SharedUtils:IsClientModule() then
		self.m_LevelName = nil
	else
		self.m_Parts = {}
		NetEvents:BroadcastRetainedLocal('StagedBundles:Parts', self.m_Parts)
	end
end

---What the new scripts need when they are reloaded in a running level.
function StagedBundles:Keep()
	return { loaded = self.m_Loaded, places = self.m_Places, loading = self.m_Loading }
end

---Before the new scripts get Level:Loaded, or they would load every bundle again and into another compartment. The level of a
---client can still load, so what these scripts have already stays.
function StagedBundles:RestoreKept(p_Kept)
	self.m_LevelName = SharedUtils:GetLevelName():lower()
	self.m_Loading = p_Kept.loading

	for l_Name, l_IsLoaded in pairs(p_Kept.loaded) do
		self.m_Loaded[l_Name] = l_IsLoaded
	end

	for l_Bundle, l_Compartment in pairs(p_Kept.places) do
		self.m_Places[l_Bundle] = l_Compartment
	end
end

---Starts to load the next staged bundle that the running level does not have.
function StagedBundles:LoadNext()
	if not self.m_Active or self.m_Loading ~= nil then
		return
	end

	local s_Name = nil

	for _, l_Name in ipairs(self:InOrder()) do
		if s_Name == nil and self.m_Loaded[l_Name] == nil then
			if _MapOf(l_Name) ~= nil or _Mount(l_Name) then
				self.m_Loaded[l_Name] = true
			elseif _PlaceOf(l_Name, self.m_Places) == nil then
				self.m_Loaded[l_Name] = false
				m_Logger:Write('This game mode does not have what ' .. l_Name .. ' refers to')
			else
				s_Name = l_Name
			end
		end
	end

	for _, l_Name in ipairs(self.m_Parts) do
		if self.m_Loaded[l_Name] == nil then
			s_Name = s_Name or l_Name
		end
	end

	if s_Name ~= nil then
		self.m_Loading = { name = s_Name,
			operation = ResourceManager:BeginLoadData(_PlaceOf(s_Name, self.m_Places), { s_Name }) }
		return
	end

	if SharedUtils:IsClientModule() then
		NetEvents:SendLocal('StagedBundles:Confirm', self.m_Loaded)

		if self.m_HasLoadedLate then
			self.m_HasLoadedLate = false
			Events:DispatchLocal('StagedBundles:LoadedLate')
		end
	end
end

---Whether a bundle loads into the running level. A preview that is made meanwhile can get models that are not complete,
---and the game can crash.
function StagedBundles:IsLoading()
	return self.m_Loading ~= nil
end

---The name of the bundle that loads into the running level, or nil.
---@return string|nil
function StagedBundles:Loading()
	return self.m_Loading and self.m_Loading.name
end

---Whether a bundle refers to an object that the level does not have.
function StagedBundles.IsBesideObject(p_Name)
	for _, l_Name in ipairs(ResourceManager:GetStagedBundles()) do
		if l_Name:match('^object_') and p_Name:match('^beside_') and p_Name:find(_Hash(l_Name), 1, true) then
			return true
		end
	end

	return false
end

---The registry of a bundle that the level has, or nil. The bundle's root partition has its name.
---@return RegistryContainer|nil
function StagedBundles.RegistryOf(p_Name)
	local s_Root = ResourceManager:SearchForDataContainer(p_Name)

	return s_Root and SubWorldData(s_Root).registryContainer
end

function StagedBundles:OnEngineUpdate()
	if not SharedUtils:IsClientModule() then
		self:ReportReady()
	end

	if self.m_Loading == nil or not ResourceManager:PollBundleOperation(self.m_Loading.operation) then
		return
	end

	local s_Name = self.m_Loading.name
	local s_Loaded = ResourceManager:EndLoadData(self.m_Loading.operation)
	self.m_Loading = nil

	if self.m_Active then
		self.m_Loaded[s_Name] = s_Loaded
		self.m_HasLoadedLate = true
		m_Logger:Write((s_Loaded and 'Loaded ' or 'Could not load ') .. s_Name)
		self:LoadNext()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Server

---Adds a function that lists the bundles of a project save as { name, toc, sb, partition, label }. toc and sb are files of
---the AssetCompiler store. The project's edits refer to partition when they use the bundle. The level of a new map has none.
---label names its content for the author.
function StagedBundles:AddSource(p_List)
	table.insert(self.m_Sources, p_List)
end

---Puts the files of a bundle on the server and sends them to every client, as the bundle of number p_Index.
function StagedBundles:Stage(p_Index, p_Name, p_Toc, p_Sb)
	-- The collector does work for every new byte, which takes longer than to read the files.
	return WithLuaCollectorPaused(function()
		local s_Toc, s_Sb = AssetCompiler:Read(p_Toc), AssetCompiler:Read(p_Sb)

		if s_Toc == nil or s_Sb == nil or not _Store(p_Name, s_Toc, s_Sb) then
			return false
		end

		NetEvents:BroadcastRetainedLocal('StagedBundles:File' .. p_Index, p_Name, s_Toc, s_Sb)

		return true
	end)
end

---Adds a bundle to the project and loads it into the running level, on the server and on every client.
---@param p_Name string the superbundle and its one bundle, in lowercase letters, digits and _
---@param p_Toc string a file of the AssetCompiler store
---@param p_Sb string a file of the AssetCompiler store
---@param p_Done fun(p_Error: string|nil) runs once every player has the bundle, unless the level goes away first
---@return boolean ok, string|nil error
function StagedBundles:Add(p_Name, p_Toc, p_Sb, p_Done)
	if #self.m_Bundles >= MAX_BUNDLES then
		return false, 'This level can\'t load more imported files. Save the project and load it again.'
	end

	if not self:Stage(#self.m_Bundles + 1, p_Name, p_Toc, p_Sb) then
		return false, 'The server couldn\'t store the files.'
	end

	table.insert(self.m_Bundles, p_Name)
	self.m_Missing[p_Name] = nil
	self.m_Waiting[p_Name] = p_Done
	NetEvents:BroadcastRetainedLocal('StagedBundles:Names', self.m_Bundles)
	NetEvents:BroadcastLocal('StagedBundles:Load')
	self:LoadNext()

	return true
end

---@param p_Done fun(p_Error: string|nil) as in Add, for a bundle that Restore staged
function StagedBundles:WhenLoaded(p_Name, p_Done)
	self.m_Waiting[p_Name] = p_Done
end

---Loads a part of a superbundle that Add or Restore staged into the running level, on the server and on every client.
---@param p_Name string the name of the bundle
---@param p_Done fun(p_Error: string|nil) as in Add
function StagedBundles:LoadPart(p_Name, p_Done)
	-- After a reload of the scripts the level can have the part already, but a client that joins needs the list.
	table.insert(self.m_Parts, p_Name)
	NetEvents:BroadcastRetainedLocal('StagedBundles:Parts', self.m_Parts)
	self.m_Waiting[p_Name] = p_Done
	self:LoadNext()
end

---Before a level loads: its bundles are those of this project save, or none.
function StagedBundles:Restore(p_Save)
	self:Use(self:InSave(p_Save))
end

---Before a level loads: its bundles are these, in the form of AddSource.
function StagedBundles:Use(p_Bundles)
	local s_OldCount = #self.m_Bundles
	self.m_Bundles = {}
	self.m_Missing = {}
	self.m_Waiting = {}

	for _, l_Bundle in ipairs(p_Bundles) do
		if self:Stage(#self.m_Bundles + 1, l_Bundle.name, l_Bundle.toc, l_Bundle.sb) then
			table.insert(self.m_Bundles, l_Bundle.name)
		else
			self.m_Missing[l_Bundle.name] = l_Bundle.label
		end
	end

	local s_Problem = self:MissingProblem()

	if s_Problem ~= nil then
		m_Logger:Error(s_Problem)
	end

	for i = #self.m_Bundles + 1, s_OldCount do
		NetEvents:BroadcastRetainedLocal('StagedBundles:File' .. i, '', '', '')
	end

	NetEvents:BroadcastRetainedLocal('StagedBundles:Names', self.m_Bundles)
	_Keep(self.m_Bundles)
end

---Runs p_Done once every player that is here now has the files of Restore or Use.
---@param p_Done fun(p_Error: string|nil)
function StagedBundles:WhenSent(p_Done)
	self.m_Sent = p_Done
	self.m_Unsent = {}

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		-- A bot has onlineId 0 and no client.
		if l_Player.onlineId ~= 0 then
			self.m_Unsent[l_Player.id] = true
		end
	end

	NetEvents:BroadcastLocal('StagedBundles:Sent')
	self:ReportSent()
end

function StagedBundles:IsSending()
	return self.m_Sent ~= nil
end

function StagedBundles:ReportSent(p_Error)
	if self.m_Sent ~= nil and (p_Error ~= nil or next(self.m_Unsent) == nil) then
		local s_Done = self.m_Sent
		self.m_Sent = nil
		s_Done(p_Error)
	end
end

function StagedBundles:OnReceived(p_Player, p_Ok)
	self.m_Unsent[p_Player.id] = nil
	self:ReportSent(not p_Ok and p_Player.name .. ' couldn\'t store the files.' or nil)
end

---The bundles of a project save, each once.
function StagedBundles:InSave(p_Save)
	local s_Bundles = {}
	local s_Listed = {}

	for _, l_List in ipairs(self.m_Sources) do
		for _, l_Bundle in ipairs(l_List(p_Save)) do
			if not s_Listed[l_Bundle.name] then
				s_Listed[l_Bundle.name] = true
				table.insert(s_Bundles, l_Bundle)
			end
		end
	end

	return s_Bundles
end

---What the level does not have because the files were not on the server when the project was loaded, and what to do. Or nil.
---@param p_Missing table|nil bundle name -> label, when not all of the project
---@return string|nil
function StagedBundles:MissingProblem(p_Missing)
	local s_Labels = {}
	local s_Listed = {}

	for _, l_Label in pairs(p_Missing or self.m_Missing) do
		if not s_Listed[l_Label] then
			s_Listed[l_Label] = true
			table.insert(s_Labels, l_Label)
		end
	end

	if #s_Labels == 0 then
		return nil
	end

	table.sort(s_Labels)

	return 'The files of ' .. table.concat(s_Labels, ', ') .. ' weren\'t on this server when the project was loaded. ' ..
		'Copy the folder Admin/Authoring/store from the server where the project was made. Then load the project again.'
end

---The bundles that a mod needs, those of the save that these parts of its data use.
---@param p_Problems table gets a text when files are missing
function StagedBundles:ForBuild(p_Save, p_Data, p_Problems)
	local s_Data = json.encode(p_Data):lower()
	local s_Bundles = {}
	local s_Missing = {}

	for _, l_Bundle in ipairs(self:InSave(p_Save)) do
		if l_Bundle.partition ~= nil and s_Data:find(l_Bundle.partition, 1, true) then
			table.insert(s_Bundles, l_Bundle)
			s_Missing[l_Bundle.name] = self.m_Missing[l_Bundle.name]
		end
	end

	table.insert(p_Problems, self:MissingProblem(s_Missing))

	return s_Bundles
end

---Which game modes have what a bundle refers to, when this one does not. Or nil.
---@return string|nil
function StagedBundles:PlaceProblem(p_Name)
	if _PlaceOf(p_Name, self.m_Places) ~= nil then
		return nil
	end

	local s_Modes = {}

	for _, l_Bundle in ipairs(ResourceManager:GetBundlesFromMountedSuperBundle(self.m_LevelName)) do
		local s_Name = l_Bundle:lower():gsub('^win32/', '')

		if _PlaceOf(p_Name, { [_Hash(s_Name)] = 0 }) ~= nil then
			table.insert(s_Modes, (s_Name:match('[^/]+$'):gsub('_', ' ')))
		end
	end

	return 'This game mode doesn\'t have its vehicle.' ..
		(#s_Modes > 0 and ' On this level it is in ' .. table.concat(s_Modes, ', ') .. '.' or '')
end

---Why a bundle cannot be used yet, or nil.
---@return string|nil refusal, boolean|nil failed waiting does not help
function StagedBundles:Refusal(p_Name)
	if self.m_Missing[p_Name] ~= nil then
		return 'Its files weren\'t on the server when the project was loaded.', true
	elseif self.m_Loaded[p_Name] == false then
		return self:PlaceProblem(p_Name) or 'The server couldn\'t load it.', true
	elseif self.m_Loaded[p_Name] == nil then
		return 'Wait for the server to load it.'
	end

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		-- A bot has onlineId 0 and no client.
		if l_Player.onlineId ~= 0 then
			local s_Confirmed = self.m_Confirmed[l_Player.id]

			if s_Confirmed == nil then
				return 'Wait for ' .. l_Player.name .. ' to finish loading.'
			elseif s_Confirmed[p_Name] == false then
				return l_Player.name .. ' couldn\'t load it.', true
			elseif s_Confirmed[p_Name] == nil then
				return 'Wait for ' .. l_Player.name .. ' to receive it.'
			end
		end
	end

	return nil
end

function StagedBundles:ReportReady()
	local s_Ready = {}

	for l_Name, l_Done in pairs(self.m_Waiting) do
		local s_Refusal, s_Failed = self:Refusal(l_Name)

		if s_Refusal == nil or s_Failed then
			self.m_Waiting[l_Name] = nil
			table.insert(s_Ready, { done = l_Done, refusal = s_Refusal })
		end
	end

	-- They can load the next part.
	for _, l_Ready in ipairs(s_Ready) do
		l_Ready.done(l_Ready.refusal)
	end
end

function StagedBundles:OnConfirm(p_Player, p_Loaded)
	self.m_Confirmed[p_Player.id] = p_Loaded

	for _, l_List in ipairs({ self.m_Bundles, self.m_Parts }) do
		for _, l_Name in ipairs(l_List) do
			if p_Loaded[l_Name] == nil then
				-- Its files are still on the way to the client, and this message arrives after them.
				NetEvents:SendToLocal('StagedBundles:Load', p_Player)
				return
			end
		end
	end
end

function StagedBundles:OnPlayerLeft(p_Player)
	self.m_Confirmed[p_Player.id] = nil
	self.m_Unsent[p_Player.id] = nil
	self:ReportSent()
end

-- ---------------------------------------------------------------------------------------------
-- Client

function StagedBundles:OnFile(p_Name, p_Toc, p_Sb)
	if p_Name ~= '' and not _Store(p_Name, p_Toc, p_Sb) then
		m_Logger:Error('Could not store the files of ' .. p_Name)
		self.m_HasFailed = true
		self.m_Loaded[p_Name] = false
	end
end

function StagedBundles:OnNames(p_Names)
	self.m_Bundles = p_Names
	_Keep(p_Names)
end

function StagedBundles:OnParts(p_Names)
	self.m_Parts = p_Names

	-- The list becomes empty when the server's level ends. What is staged then is for the next level.
	if #p_Names > 0 then
		self:LoadNext()
	end
end

---The server's files arrive in order, so all that it sent before this are here.
function StagedBundles:OnSent()
	NetEvents:SendLocal('StagedBundles:Received', not self.m_HasFailed)
	self.m_HasFailed = false
end

StagedBundles = StagedBundles()

return StagedBundles
