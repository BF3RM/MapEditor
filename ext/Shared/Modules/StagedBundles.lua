---@class StagedBundles
---Bundles that Rime makes for the project while a level runs, such as an imported weapon model.
---
---The server and every client keep the files of the project's bundles (ResourceManager:StageBundle) and load them into the
---Game compartment: a new one at once, and all of them with the bundles of every later level. The files go out as
---retained messages, so a client that joins has them before its level loads. A bundle's name and files never change.
---
---Each client reports what it loaded. The server calls the p_Done of Add once the server and all clients have a new
---bundle, or once one of them could not load it. A client dispatches StagedBundles:LoadedLate once it has the bundles
---that it did not load with the level.
StagedBundles = class 'StagedBundles'

---@type Logger
local m_Logger = Logger("StagedBundles", false)

-- One retained message each, which clients subscribe to before they know the names.
local MAX_BUNDLES = 1000

function StagedBundles:__init()
	-- Lowercase name of the level that is loading or running.
	self.m_LevelName = nil
	-- True once the level's bundle list has the staged bundles.
	self.m_Listed = false
	-- True from Level:Loaded until Level:Destroy.
	self.m_Active = false
	-- Bundle name -> true when this level has it, false when it did not load.
	self.m_Loaded = {}
	-- The bundle that loads into the running level: { name, operation }.
	self.m_Loading = nil
	-- True while a client loads bundles into the running level.
	self.m_HasLoadedLate = false

	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Hooks:Install('ResourceManager:LoadBundles', 100, self, self.OnLoadBundles)

	if SharedUtils:IsClientModule() then
		for i = 1, MAX_BUNDLES do
			NetEvents:Subscribe('StagedBundles:File' .. i, self, self.OnFile)
		end

		NetEvents:Subscribe('StagedBundles:Names', self, self.OnNames)
		NetEvents:Subscribe('StagedBundles:Load', self, self.LoadNext)
	else
		-- What finds the bundles in a project save (AddSource).
		self.m_Sources = {}
		-- The names of the project's bundles.
		self.m_Bundles = {}
		-- Bundle name -> label of each bundle that the project has but its files were not on this server at the load.
		self.m_Missing = {}
		-- Player id -> the m_Loaded of that client.
		self.m_Confirmed = {}
		-- Bundle name -> the p_Done of Add, until it is called.
		self.m_Waiting = {}

		NetEvents:Subscribe('StagedBundles:Confirm', self, self.OnConfirm)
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
	self.m_Confirmed = {}
end

---Lists the staged bundles after the level bundle, which holds what they refer to.
function StagedBundles:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	local s_IsLevel = false

	for _, l_Bundle in ipairs(p_Bundles) do
		s_IsLevel = s_IsLevel or l_Bundle:lower() == self.m_LevelName
	end

	if self.m_Listed or not s_IsLevel then
		return
	end

	self.m_Listed = true
	local s_Names = ResourceManager:GetStagedBundles()

	if #s_Names == 0 then
		return
	end

	for _, l_Name in ipairs(s_Names) do
		ResourceManager:MountSuperBundle(l_Name)
		table.insert(p_Bundles, l_Name)
		self.m_Loaded[l_Name] = true
	end

	p_Hook:Pass(p_Bundles, p_Compartment)
end

function StagedBundles:OnLevelLoaded()
	self.m_Active = true
	self:LoadNext()
end

function StagedBundles:OnLevelDestroy()
	self.m_Active = false
	self.m_Waiting = {}

	if self.m_Loading ~= nil then
		ResourceManager:CancelBundleOperation(self.m_Loading.operation)
	end
end

---Starts to load the next staged bundle that the running level does not have.
function StagedBundles:LoadNext()
	if not self.m_Active or self.m_Loading ~= nil then
		return
	end

	for _, l_Name in ipairs(ResourceManager:GetStagedBundles()) do
		if self.m_Loaded[l_Name] == nil then
			ResourceManager:MountSuperBundle(l_Name)
			self.m_Loading = { name = l_Name,
				operation = ResourceManager:BeginLoadData(ResourceCompartment.ResourceCompartment_Game, { l_Name }) }
			return
		end
	end

	if SharedUtils:IsClientModule() then
		NetEvents:SendLocal('StagedBundles:Confirm', self.m_Loaded)

		if self.m_HasLoadedLate then
			self.m_HasLoadedLate = false
			Events:DispatchLocal('StagedBundles:LoadedLate')
		end
	end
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
---the AssetCompiler store. The project's edits refer to partition when they use the bundle. label names its content for the
---author.
function StagedBundles:AddSource(p_List)
	table.insert(self.m_Sources, p_List)
end

---Puts the files of a bundle on the server and sends them to every client, as the bundle of number p_Index.
function StagedBundles:Stage(p_Index, p_Name, p_Toc, p_Sb)
	-- The collector does work for every new byte, which takes longer than to read the files.
	return WithLuaCollectorPaused(function()
		local s_Toc, s_Sb = AssetCompiler:Read(p_Toc), AssetCompiler:Read(p_Sb)

		if s_Toc == nil or s_Sb == nil or not ResourceManager:StageBundle(p_Name, s_Toc, s_Sb) then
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
		return false, 'This level has no room for more imported files. Save the project and load it again.'
	end

	if not self:Stage(#self.m_Bundles + 1, p_Name, p_Toc, p_Sb) then
		return false, 'The server could not store the files.'
	end

	table.insert(self.m_Bundles, p_Name)
	self.m_Waiting[p_Name] = p_Done
	NetEvents:BroadcastRetainedLocal('StagedBundles:Names', self.m_Bundles)
	NetEvents:BroadcastLocal('StagedBundles:Load')
	self:LoadNext()

	return true
end

---Before a level loads: its bundles are those of this project save, or none.
function StagedBundles:Restore(p_Save)
	local s_OldCount = #self.m_Bundles
	self.m_Bundles = {}
	self.m_Missing = {}
	self.m_Waiting = {}

	for _, l_Bundle in ipairs(self:InSave(p_Save)) do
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
	ResourceManager:KeepStagedBundles(self.m_Bundles)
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

	return 'The files of ' .. table.concat(s_Labels, ', ') .. ' were not on this server when the project was loaded. ' ..
		'Copy the folder Admin/Authoring/store from the server where the project was made. Then load the project again.'
end

---The bundles that a mod needs, { toc, sb } of each one that these parts of its data use.
---@param p_Problems table gets a text when files are missing
function StagedBundles:ForBuild(p_Save, p_Data, p_Problems)
	local s_Data = json.encode(p_Data):lower()
	local s_Bundles = {}
	local s_Missing = {}

	for _, l_Bundle in ipairs(self:InSave(p_Save)) do
		if s_Data:find(l_Bundle.partition, 1, true) then
			table.insert(s_Bundles, { toc = l_Bundle.toc, sb = l_Bundle.sb })
			s_Missing[l_Bundle.name] = self.m_Missing[l_Bundle.name]
		end
	end

	table.insert(p_Problems, self:MissingProblem(s_Missing))

	return s_Bundles
end

---Why a bundle cannot be used yet, or nil.
---@return string|nil refusal, boolean|nil failed waiting does not help
function StagedBundles:Refusal(p_Name)
	if self.m_Missing[p_Name] ~= nil then
		return 'Its files were not on the server when the project was loaded.', true
	elseif self.m_Loaded[p_Name] == false then
		return 'The server could not load it.', true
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
				return l_Player.name .. ' could not load it.', true
			elseif s_Confirmed[p_Name] == nil then
				return 'Wait for ' .. l_Player.name .. ' to receive it.'
			end
		end
	end

	return nil
end

function StagedBundles:ReportReady()
	for l_Name, l_Done in pairs(self.m_Waiting) do
		local s_Refusal, s_Failed = self:Refusal(l_Name)

		if s_Refusal == nil or s_Failed then
			self.m_Waiting[l_Name] = nil
			l_Done(s_Refusal)
		end
	end
end

function StagedBundles:OnConfirm(p_Player, p_Loaded)
	self.m_Confirmed[p_Player.id] = p_Loaded

	for _, l_Name in ipairs(self.m_Bundles) do
		if p_Loaded[l_Name] == nil then
			-- Its files are still on the way to the client, and this message arrives after them.
			NetEvents:SendToLocal('StagedBundles:Load', p_Player)
			return
		end
	end
end

function StagedBundles:OnPlayerLeft(p_Player)
	self.m_Confirmed[p_Player.id] = nil
end

-- ---------------------------------------------------------------------------------------------
-- Client

function StagedBundles:OnFile(p_Name, p_Toc, p_Sb)
	if p_Name ~= '' and not ResourceManager:StageBundle(p_Name, p_Toc, p_Sb) then
		m_Logger:Error('Could not store the files of ' .. p_Name)
		self.m_Loaded[p_Name] = false
	end
end

function StagedBundles:OnNames(p_Names)
	ResourceManager:KeepStagedBundles(p_Names)
end

StagedBundles = StagedBundles()

return StagedBundles
