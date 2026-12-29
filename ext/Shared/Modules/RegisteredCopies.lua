---@class RegisteredCopies
---New records that need network ids while a level runs, such as a new weapon or projectile (GameplayEdits:MakeCopies), and
---the registry of a staged bundle (ProjectObjects), as a record { op = 'registry', bundle }. Also the values of changed
---vehicles (VehicleRecords): a client that does not have them before its first vehicle arrives loses the game. The prefabs of
---the project and the references that place them are the records { op = 'prefab' } and { op = 'reference' } of
---NetworkedPrefabs.
---
---A client that receives the id of a copy it has not registered loses its connection. So the server sends every copy
---of the level in retained messages, which also reach a joining client before its level loads. Each client makes
---the copies at its Level:Loaded, or at once in a running level, and confirms how many it has. Refusal says why a copy
---cannot be used yet. A client writes the values once, at its Level:Loaded. Later ones come with GameplayEdits:Apply.
---
---Both realms register the entries in the same order. The size of a network id on the wire grows with the number of ids in
---its compartment: with 1024 to 2047 ids it stays the same. So the entries share a compartment that starts with FILL empty
---records, and the next one begins when FILL more are used. Then an id that is on its way can still be read.
RegisteredCopies = class 'RegisteredCopies'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger("RegisteredCopies", false)

-- The engine has 100 compartments that both realms number alike (ResourceCompartment_Dynamic_Synchronized_End_).
local MAX_COMPARTMENTS = 80

local FILL = 1023

-- Each entry goes into the next of these retained messages, and the entry after the last one into the first again. So a new
-- entry does not send the old ones again.
local MAX_MESSAGES = 256

-- The records that NetworkedPrefabs makes.
local IS_PREFAB_OP = { prefab = true, reference = true, object = true }

-- Each registry counts its own ids. The entries are counted together, which is never too few.
local REGISTRIES = {
	{ field = 'entityRegistry', type = GameObjectData },
	{ field = 'assetRegistry', type = Asset },
	{ field = 'blueprintRegistry', type = Blueprint },
	{ field = 'referenceObjectRegistry', type = ReferenceObjectData },
}

function RegisteredCopies:__init()
	-- The EbxEdits records of each entry, in the order they were made in this level.
	self.m_Entries = {}
	-- EbxEdits records that a client writes after it made the entries.
	self.m_Values = {}
	-- Counts the levels. Client and server can leave a level at different times, and the files of a project (StagedBundles)
	-- can hold a message back until the client has loaded the next level. So each message has the number of its level.
	self.m_Level = 1
	-- The compartments that these scripts allocated. The engine clears those of the scripts before a reload.
	self.m_Compartments = {}
	-- { compartment, used } that the next entries go to, and how many compartments the level has. New scripts get both
	-- from the old ones.
	self.m_Shared = nil
	self.m_CompartmentCount = 0
	-- A registry in the partition of the level with the prefabs and references that scripts made. The engine finds a network
	-- id by the address of its container, so they outlive a reload of the scripts.
	self.m_Holder = nil
	-- Guid -> the prefabs and references in it that the scripts before a reload made
	self.m_Held = {}
	-- How many entries have network ids, and how many of them got theirs before the scripts were reloaded.
	self.m_Count = 0
	self.m_KeptCount = 0

	if SharedUtils:IsClientModule() then
		-- True from the client's Level:Loaded until the server leaves that level.
		self.m_Active = false
		-- True when this level has m_Values.
		self.m_HasValues = false

		for i = 1, MAX_MESSAGES do
			NetEvents:Subscribe('RegisteredCopies:Entries' .. i, self, self.OnEntries)
		end

		NetEvents:Subscribe('RegisteredCopies:Values', self, self.OnValues)
		Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
		Events:Subscribe('StagedBundles:LoadedLate', self, self.OnBundlesLoaded)
	else
		-- Player id -> { count, error } once the client has loaded the level.
		self.m_Confirmed = {}
		-- The keys of the copies of this level, and the records of those that Flush has yet to send.
		self.m_Made = {}
		self.m_New = {}
		NetEvents:Subscribe('RegisteredCopies:Confirm', self, self.OnConfirm)
		Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	end

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
end

local function m_KeyOf(p_Record)
	return p_Record.guid or p_Record.bundle or ''
end

local function m_LevelPartition()
	return ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName()).partition
end

---@return boolean ok, string|nil why nil when a bundle is not loaded yet
local function m_Make(p_Records)
	for _, l_Record in ipairs(p_Records) do
		local s_Done, s_Why

		if l_Record.op == 'registry' then
			s_Done = StagedBundles.RegistryOf(l_Record.bundle) ~= nil
		elseif IS_PREFAB_OP[l_Record.op] then
			s_Done, s_Why = NetworkedPrefabs:Make(l_Record)
		else
			s_Done, s_Why = EbxEdits.Apply(l_Record)
		end

		if not s_Done then
			return false, s_Why
		end
	end

	return true
end

---The empty records at the start of a shared compartment. They stay in the partition of the level, as m_Holder does.
local function m_GetFillers(p_Index)
	local s_Partition = m_LevelPartition()
	local s_Guid = Guid(EbxEdits.DeriveGuid('RegisteredCopies/' .. p_Index))
	local s_Fillers = s_Partition:FindInstance(s_Guid)

	if s_Fillers ~= nil then
		return RegistryContainer(s_Fillers)
	end

	s_Fillers = RegistryContainer(s_Guid)

	for _, l_Registry in ipairs(REGISTRIES) do
		for _ = 1, FILL do
			s_Fillers[l_Registry.field]:add(l_Registry.type())
		end
	end

	s_Partition:AddInstance(s_Fillers)

	return s_Fillers
end

---A prefab or a reference that the scripts registered before they were reloaded, or nil.
---@param p_Guid string
function RegisteredCopies:FindHeld(p_Guid)
	return self.m_Held[p_Guid]
end

---@return RegistryContainer registry with the prefabs and references of an entry
function RegisteredCopies:HoldPrefabs(p_Records)
	local s_Registry = RegistryContainer()

	for _, l_Record in ipairs(p_Records) do
		for _, l_Container in ipairs(NetworkedPrefabs:ContainersOf(l_Record)) do
			if self.m_Holder == nil then
				self.m_Holder = RegistryContainer(MathUtils:RandomGuid())
				m_LevelPartition():AddInstance(self.m_Holder)
			end

			EbxEdits.AddToRegistry(s_Registry, l_Container)
			EbxEdits.AddToRegistry(self.m_Holder, l_Container)
		end
	end

	return s_Registry
end

function RegisteredCopies:AllocateCompartment()
	self.m_CompartmentCount = self.m_CompartmentCount + 1

	local s_Compartment = ResourceManager:AllocateDynamicCompartment('RegisteredCopies' .. self.m_CompartmentCount,
		ResourceCompartment.ResourceCompartment_Game, false)
	table.insert(self.m_Compartments, s_Compartment)

	return s_Compartment
end

---@param p_Registries RegistryContainer[] those of one entry
function RegisteredCopies:GetCompartment(p_Registries)
	local s_Size = 0

	for _, l_Container in ipairs(p_Registries) do
		for _, l_Registry in ipairs(REGISTRIES) do
			s_Size = s_Size + #l_Container[l_Registry.field]
		end
	end

	-- Nothing else is added to its compartment, so its ids keep their size.
	if s_Size > FILL then
		return self:AllocateCompartment()
	end

	if self.m_Shared == nil or self.m_Shared.used + s_Size > FILL then
		self.m_Shared = { compartment = self:AllocateCompartment(), used = 0 }
		ResourceManager:AddRegistry(m_GetFillers(self.m_CompartmentCount), self.m_Shared.compartment)
	end

	self.m_Shared.used = self.m_Shared.used + s_Size

	return self.m_Shared.compartment
end

function RegisteredCopies:Register(p_Records)
	self.m_Count = self.m_Count + 1

	if self.m_Count > self.m_KeptCount then
		local s_Registries = {}

		for _, l_Record in ipairs(p_Records) do
			if l_Record.op == 'registry' then
				table.insert(s_Registries, StagedBundles.RegistryOf(l_Record.bundle))
			end
		end

		table.insert(s_Registries, (EbxEdits.RegistryOf(p_Records)))
		table.insert(s_Registries, self:HoldPrefabs(p_Records))

		local s_Compartment = self:GetCompartment(s_Registries)

		for _, l_Registry in ipairs(s_Registries) do
			ResourceManager:AddRegistry(l_Registry, s_Compartment)
		end
	end

	-- The parts of a new vehicle belong to it, and not to the vehicle whose partition the copy is in.
	for _, l_Record in ipairs(p_Records) do
		local s_Copy = l_Record.op == 'duplicate' and
			EbxEdits.Find({ partition = l_Record.target.partition, instance = l_Record.guid }) or nil

		if s_Copy ~= nil and s_Copy:Is('VehicleBlueprint') then
			for _, l_Member in ipairs(EbxEdits.Members(s_Copy)) do
				InstanceParser:SetOwner(l_Member.instanceGuid, s_Copy.instanceGuid)
			end
		end
	end
end

function RegisteredCopies:OnLevelDestroy()
	for _, l_Compartment in ipairs(self.m_Compartments) do
		ResourceManager:DestroyDynamicCompartment(l_Compartment)
	end

	self.m_Compartments = {}
	self.m_Shared = nil
	self.m_CompartmentCount = 0
	self.m_Count = 0
	self.m_KeptCount = 0

	if SharedUtils:IsClientModule() then
		if self.m_Active then
			self.m_Level = self.m_Level + 1
			self.m_Entries = {}
			self.m_Values = {}
		end

		self.m_Active = false
		self.m_HasValues = false
	else
		local s_Count = math.min(#self.m_Entries, MAX_MESSAGES)
		self.m_Entries = {}
		self.m_Values = {}
		self.m_Confirmed = {}
		self.m_Made = {}
		self.m_New = {}
		self.m_Level = self.m_Level + 1

		for i = 1, s_Count do
			self:SendEntry(i)
		end

		self:SendValues()
	end
end

---The entities of the last level are gone.
function RegisteredCopies:OnLoadResources()
	if self.m_Holder ~= nil then
		self.m_Holder.blueprintRegistry:clear()
		self.m_Holder.referenceObjectRegistry:clear()
		self.m_Holder.entityRegistry:clear()
		self.m_Holder = nil
		self.m_Held = {}
	end
end

---What new scripts of this realm need to go on in a running level, which keeps its network ids.
function RegisteredCopies:KeepIds()
	return { count = self.m_Count, shared = self.m_Shared, compartments = self.m_CompartmentCount,
		holder = self.m_Holder and tostring(self.m_Holder.instanceGuid) or nil }
end

function RegisteredCopies:RestoreIds(p_Kept)
	self.m_KeptCount = p_Kept.count
	self.m_Shared = p_Kept.shared
	self.m_CompartmentCount = p_Kept.compartments

	if p_Kept.holder ~= nil then
		self.m_Holder = RegistryContainer(m_LevelPartition():FindInstance(Guid(p_Kept.holder)))

		for _, l_Field in ipairs({ 'blueprintRegistry', 'referenceObjectRegistry' }) do
			for _, l_Container in ipairs(self.m_Holder[l_Field]) do
				self.m_Held[tostring(l_Container.instanceGuid):upper()] = EbxEdits.Typed(l_Container)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Server

---What the new scripts need when they are reloaded in a running level.
function RegisteredCopies:Keep()
	-- What was made in this frame. The new scripts would take it for sent.
	self:Flush()

	return { entries = self.m_Entries, values = self.m_Values, made = self.m_Made, ids = self:KeepIds() }
end

function RegisteredCopies:RestoreKept(p_Kept)
	self.m_Entries = p_Kept.entries
	self.m_Values = p_Kept.values
	self.m_Made = p_Kept.made
	self:RestoreIds(p_Kept.ids)

	for _, l_Records in ipairs(self.m_Entries) do
		for _, l_Record in ipairs(l_Records) do
			if IS_PREFAB_OP[l_Record.op] then
				NetworkedPrefabs:Make(l_Record)
			end
		end

		self:Register(l_Records)
	end

	for i = 1, math.min(#self.m_Entries, MAX_MESSAGES) do
		self:SendEntry(i)
	end

	self:SendValues()
end

---Sends an entry, and the others of its message.
function RegisteredCopies:SendEntry(p_Index)
	local s_First = (p_Index - 1) % MAX_MESSAGES + 1
	local s_Entries = {}

	for i = s_First, #self.m_Entries, MAX_MESSAGES do
		table.insert(s_Entries, self.m_Entries[i])
	end

	NetEvents:BroadcastRetainedLocal('RegisteredCopies:Entries' .. s_First, self.m_Level, s_First, json.encode(s_Entries))
end

---Sends the entries with these records again.
---@param p_IsChanged table<table, boolean> by record
function RegisteredCopies:SendChanged(p_IsChanged)
	for i, l_Records in ipairs(self.m_Entries) do
		for _, l_Record in ipairs(l_Records) do
			if p_IsChanged[l_Record] then
				self:SendEntry(i)
				break
			end
		end
	end
end

function RegisteredCopies:SendValues()
	NetEvents:BroadcastRetainedLocal('RegisteredCopies:Values', self.m_Level, json.encode(self.m_Values))
end

---Sets what a client that joins later writes before its first vehicle arrives.
---@param p_Records table[] EbxEdits records
function RegisteredCopies:SetValues(p_Records)
	if #p_Records > 0 or #self.m_Values > 0 then
		self.m_Values = p_Records
		self:SendValues()
	end
end

---Makes a copy on the server. Flush sends it. A copy that this level already has stays as it is.
---@param p_Records table[] the EbxEdits records of the copy, its duplicate record first
---@return boolean ok, string|nil why
function RegisteredCopies:Make(p_Records)
	local s_Key = m_KeyOf(p_Records[1])

	if self.m_Made[s_Key] then
		return true
	end

	if self.m_CompartmentCount >= MAX_COMPARTMENTS then
		return false, 'This level is full. Save the project and load the level again.'
	end

	local s_Ok, s_Why = m_Make(p_Records)

	if s_Ok then
		self.m_Made[s_Key] = true
		table.move(p_Records, 1, #p_Records, #self.m_New + 1, self.m_New)
	end

	return s_Ok, s_Why
end

---Whether this level has the copy that the first record of a list for Make makes.
---@param p_Key string its guid
function RegisteredCopies:Has(p_Key)
	return self.m_Made[p_Key] == true
end

---Sends the copies since the last call to every client as one entry.
function RegisteredCopies:Flush()
	if #self.m_New > 0 then
		self:Register(self.m_New)
		table.insert(self.m_Entries, self.m_New)
		self.m_New = {}
		self:SendEntry(#self.m_Entries)
	end
end

---Makes copies and sends them as one entry.
---@param p_Lists table[] the records of each copy, as for Make
---@return table failed why a list could not be made, by its index
function RegisteredCopies:Add(p_Lists)
	local s_Failed = {}

	for i, l_List in ipairs(p_Lists) do
		local s_Ok, s_Why = self:Make(l_List)

		if not s_Ok then
			s_Failed[i] = s_Why
		end
	end

	self:Flush()

	return s_Failed
end

---Why a registered copy cannot be used yet, or nil.
---@param p_IsForLoaded boolean|nil a client that still loads the level does not count, because it gets the copies before
---anything else of the level
---@return string|nil why, boolean|nil isFinal waiting does not help
function RegisteredCopies:Refusal(p_IsForLoaded)
	if #self.m_New > 0 then
		return 'Wait for the last change.'
	end

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		-- A bot has onlineId 0 and no client.
		if #self.m_Entries > 0 and l_Player.onlineId ~= 0 then
			local s_Confirmed = self.m_Confirmed[l_Player.id]

			if s_Confirmed == nil and p_IsForLoaded then
				-- It still loads.
			elseif s_Confirmed == nil then
				return 'Wait for ' .. l_Player.name .. ' to finish loading.'
			elseif s_Confirmed.error ~= nil then
				return l_Player.name .. ' couldn\'t load it: ' .. s_Confirmed.error, true
			elseif s_Confirmed.count < #self.m_Entries then
				return 'Wait for ' .. l_Player.name .. ' to receive it.'
			end
		end
	end

	return nil
end

---True when the client of a player has loaded the level.
function RegisteredCopies:HasLoaded(p_Player)
	return self.m_Confirmed[p_Player.id] ~= nil
end

function RegisteredCopies:OnConfirm(p_Player, p_Count, p_Error)
	self.m_Confirmed[p_Player.id] = { count = p_Count, error = p_Error }
end

function RegisteredCopies:OnPlayerLeft(p_Player)
	self.m_Confirmed[p_Player.id] = nil
end

-- ---------------------------------------------------------------------------------------------
-- Client

---Whether a message belongs to the level of the client, or to one that the client loads next.
function RegisteredCopies:IsCurrent(p_Level)
	if p_Level > self.m_Level then
		self.m_Active = false
		self.m_Level = p_Level
		self.m_Entries = {}
		self.m_Values = {}
	end

	return p_Level == self.m_Level
end

function RegisteredCopies:OnEntries(p_Level, p_First, p_Json)
	if not self:IsCurrent(p_Level) then
		return
	end

	for i, l_Records in ipairs(json.decode(p_Json)) do
		self.m_Entries[p_First + (i - 1) * MAX_MESSAGES] = l_Records
	end

	if self.m_Active then
		self:Update()
	end
end

function RegisteredCopies:OnValues(p_Level, p_Json)
	if not self:IsCurrent(p_Level) then
		return
	end

	self.m_Values = json.decode(p_Json)

	if self.m_Active then
		self:Update()
	end
end

function RegisteredCopies:OnLevelLoaded()
	self.m_Active = true
	self:Update()
end

function RegisteredCopies:OnBundlesLoaded()
	if self.m_Active then
		self:Update()
	end
end

function RegisteredCopies:Update()
	local s_Ok, s_Error = true, nil

	while s_Ok and self.m_Entries[self.m_Count + 1] ~= nil do
		local s_Records = self.m_Entries[self.m_Count + 1]
		s_Ok, s_Error = m_Make(s_Records)

		if s_Ok then
			self:Register(s_Records)
		end
	end

	if s_Error ~= nil then
		m_Logger:Error('Could not make copy ' .. (self.m_Count + 1) .. ': ' .. tostring(s_Error))
	end

	if s_Ok and not self.m_HasValues then
		self.m_HasValues = self:WriteValues()
	end

	-- The data of a bundle can be found before its meshes are there, and drawing an object without them stops the game.
	-- OnBundlesLoaded comes here again.
	if not StagedBundles:IsLoading() then
		NetEvents:SendLocal('RegisteredCopies:Confirm', self.m_Count, s_Error)
	end

	Events:DispatchLocal('RegisteredCopies:Updated')
end

---@return boolean done false when a record needs a bundle that is not loaded yet
function RegisteredCopies:WriteValues()
	-- In a listen server the server part wrote them for both.
	if SharedUtils:IsListenServer() then
		return true
	end

	local s_IsDone = true

	for _, l_Record in ipairs(self.m_Values) do
		local s_Done, s_Error = EbxEdits.Apply(l_Record)

		if not s_Done then
			m_Logger:Error('Could not write ' .. tostring(l_Record.id or l_Record.guid) .. ': ' .. tostring(s_Error))
			s_IsDone = false
		end
	end

	return s_IsDone
end

RegisteredCopies = RegisteredCopies()

return RegisteredCopies
